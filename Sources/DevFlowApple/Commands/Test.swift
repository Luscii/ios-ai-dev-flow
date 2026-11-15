import DevFlow
import Foundation

// MARK: - TestOptions

/// test.sh's --kit <Kit>, --ui, --watch, --only <test> and --skip <test> options, and the simulator it tests on by
/// default. Tests run on their own simulator: a test run shuts down the simulator it uses, and the main
/// checkout's is the one kept running for screenshots.
public struct TestOptions {
  public var kits: [String] = []
  /// xcodebuild's -only-testing arguments, --kit's and --only's
  public var onlyTesting: [String] = []
  /// xcodebuild's -skip-testing arguments, --skip's
  public var skipTesting: [String] = []
  /// --ui: the UI tests, and --watch with it, only the Watch's
  public var ui = false
  public var watch = false
  /// Every other argument, for the target options
  public var rest: [String] = []

  public static func simulator(_ ctx: Context) -> String {
    Simulators.testName(ctx)
  }

  /// The test targets a Tuist Project.swift lists in allTestTargets: the Kits with tests, which --kit runs
  public static func testTargetNames(in source: String, _ ctx: Context) -> [String] {
    var names: [String] = []
    var inList = false
    for line in ctx.lines(of: source) ?? [] {
      if line.hasPrefix("let allTestTargets") {
        inList = true
      }
      guard inList else {
        continue
      }

      if let match = line.range(of: #"^\s*"([A-Za-z0-9_]+)",?\s*$"#, options: .regularExpression) {
        let quoted = line[match].split(separator: "\"")
        if quoted.count >= 2 {
          names.append(String(quoted[1]))
        }
      }
      if line.hasPrefix("]") {
        break
      }
    }
    return names
  }

  public static func source(_ ctx: Context) -> String {
    ctx.environment["TEST_TARGET_SOURCE"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(ctx.root)/Project.swift"
  }

  public static func parse(_ arguments: [String], _ ctx: Context) throws -> TestOptions {
    var options = TestOptions()
    var rest = arguments[...]
    while let argument = rest.popFirst() {
      switch argument {
      case "--ui":
        options.ui = true
        continue

      case "--watch":
        options.watch = true
        continue

      case "--only",
        "--skip":
        guard let test = rest.popFirst(), test.isEmpty == false, test.hasPrefix("-") == false else {
          throw Failure(
            "\(argument) requires a test, as xcodebuild's -only-testing takes it: <target>, <target>/<class> or <target>/<class>/<test>"
          )
        }

        if argument == "--only" {
          options.onlyTesting.append("-only-testing:\(test)")
        } else {
          options.skipTesting.append("-skip-testing:\(test)")
        }
        continue

      case "--kit":
        break

      default:
        options.rest.append(argument)
        continue
      }

      let source = source(ctx)
      guard ctx.fileExists(source) else {
        throw Failure(
          "--kit reads the Kits with tests from allTestTargets in a Tuist Project.swift, and there's no \(ctx.relative(source)): run ./Scripts/test.sh for every test"
        )
      }

      let kits = testTargetNames(in: source, ctx).map { $0.hasSuffix("Tests") ? String($0.dropLast(5)) : $0 }
      // Compare the whole name literally, never as a pattern
      let kit = rest.popFirst() ?? ""
      guard kit.isEmpty == false, kits.contains(kit) else {
        throw Failure("No tests for Kit '\(kit)'. The Kits with tests are: \(kits.joined(separator: ", ")).")
      }

      options.kits.append(kit)
      options.onlyTesting.append("-only-testing:\(kit)Tests")
    }
    return options
  }

  /// The test simulator's name, created first if it doesn't exist, with the device type and runtime of the
  /// simulator the other scripts default to (the main checkout's when it exists)
  public static func resolveTestSimulator(_ ctx: Context) -> String? {
    let listing = ctx.capture(["xcrun", "simctl", "list", "devices", "available"], errorOutput: .discard).lines
    let simulator = simulator(ctx)
    if Simulators.named(simulator, in: listing) != nil {
      return simulator
    }
    guard let base = Simulators.resolveDefault(ctx) else {
      return nil
    }
    guard Simulators.createLike(simulator, base, ctx) != nil else {
      Log.error("Could not create the \(simulator) simulator")
      return nil
    }

    return simulator
  }

  /// The test Watch simulator's name, created unpaired on first use with the Watch type and runtime
  /// simulators.sh watch picks
  public static func resolveTestWatch(_ ctx: Context) -> String? {
    let name = Simulators.testWatchName(ctx)
    if Simulators.exists(name, ctx) {
      return name
    }
    guard let (type, runtime) = SimulatorsCommand.watchDeviceType(ctx) else {
      Log.error(
        "No watchOS runtime with an Apple Watch Series simulator. Install one in Xcode → Settings → Components."
      )
      return nil
    }

    return Simulators.create(name, type: type, runtime: runtime, ctx) != nil ? name : nil
  }
}

// MARK: - TestCommand

/// test.sh: every test, or a Kit's, or the UI tests, on the checkout's test simulator, one run at a time, shut
/// down after
public enum TestCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    let options = try TestOptions.parse(arguments, ctx)
    let target = try Simulators.Target.parse(options.rest, script: "test.sh", usage: usage, ctx)
    let runs = try runs(options, target, ctx.project)
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try ctx.requireXcodeTool("xcodebuild")
    try Xcode.requireContainer(ctx)
    // Every scheme, before the first run, so a missing Watch scheme never waits for the iPhone's tests
    for run in runs {
      try Xcode.requireScheme(run.scheme, ctx)
    }
    var previous: String?
    for run in runs {
      if let udid = previous {
        try requireShutDown(udid, ctx)
      }
      previous = try test(run, options, target, ctx)
    }
  }

  // MARK: Internal

  /// A scheme a run of test.sh tests, and whether it's the UI tests' or the Watch's UI tests'
  struct Run: Equatable {
    let scheme: String
    let ui: Bool
    let watch: Bool
  }

  static let usage = """
    Usage: test.sh [OPTIONS]

    Run the test scheme, project.testScheme in .dev/config.json (the app's scheme by default), in
    project.configuration, by default on this checkout's test simulator: "<name> Tests" in the main
    checkout, and "<name> <worktree> Tests" in a worktree. It's created on first use with the device
    type and runtime of the simulator the other scripts default to. A run takes one simulator, with none
    of xcodebuild's clones, waits for another run on it to end, and shuts down the one it booted. It
    boots it itself, once the Mac has a free slot of its limit on booted simulators, which it waits for,
    up to 30 minutes, shutting down meanwhile a preview simulator no session has rendered changed code on
    for an hour.

    --ui runs the UI tests the same way, of the scheme project.uiTestScheme names, and runs a failed test
    once more: one that passes on its retry passes the run, which names it and notes it on the checkout's
    task when one is started (task.sh note), for the run's review. A run reads its own result bundle,
    which it keeps beside the build gate's folder, so Xcode's Reports don't list it, and fails when it
    can't. With project.watchUITestScheme, --ui then runs that scheme on the checkout's test Watch
    simulator, "<test simulator> Watch", created unpaired on first use as simulators.sh watch picks its
    type, once the first run's simulator is shut down: it stops when that one is still booted. --only,
    --simulator, --device and --mac run the first scheme alone, and --watch the Watch's alone.

    Options:
      -h, --help               Show this help message
      --kit <Kit>              Run only that Kit's tests, while iterating (repeatable), one of
                               the Kits a Tuist Project.swift lists in allTestTargets.
                               Run every test before pushing.
      --ui                     Run the UI tests, project.uiTestScheme's, retrying a failed test once
      --watch                  With --ui, run only the Watch's UI tests, project.watchUITestScheme's
      --only <test>            Run only that test, xcodebuild's -only-testing (repeatable):
                               <target>, <target>/<class> or <target>/<class>/<test>
      --skip <test>            Leave that test out, xcodebuild's -skip-testing (repeatable)
      -d, --device [UUID]      Test on a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Test on a specific simulator
      -m, --mac                Test on the Mac, with no simulator, the default for a Mac-only app

    Environment:
      DEBUG=1                  Enable verbose output
      TEST_RUNNER_<NAME>=<v>   Reaches the tests as <NAME>, as xcodebuild passes it itself, so a
                               project's script can set a pass's language, appearance or text size

    Examples:
      test.sh                              # every test, on the checkout's test simulator
      test.sh --kit ModelKit               # only ModelKit's tests
      test.sh --ui                         # the UI tests, then the Watch's
      test.sh --ui --skip AppUITests/Sweep # the UI tests but one
      test.sh --ui --watch                 # only the Watch's UI tests
      test.sh --device                     # auto-detect connected device
      test.sh --simulator "iPhone 16"      # specific simulator
      test.sh --mac                        # on the Mac
    """

  /// The schemes a run of test.sh tests, in order: the test scheme, or with --ui the UI tests' and then, on a run
  /// that names no test or destination, the Watch's, or with --watch the Watch's alone. xcodebuild refuses an
  /// -only-testing that names a target the scheme lacks, so --only goes to the first alone
  static func runs(_ options: TestOptions, _ target: Simulators.Target, _ project: Project) throws -> [Run] {
    guard options.ui else {
      if options.watch {
        throw Failure("--watch runs the Watch's UI tests: give it with --ui")
      }
      return [Run(scheme: project.testScheme, ui: false, watch: false)]
    }
    guard options.kits.isEmpty else {
      throw Failure("--kit is for the unit tests' Kits: give a UI test with --only")
    }

    let watch = project.watchUITestScheme.map { Run(scheme: $0, ui: true, watch: true) }
    let elsewhere = target.useDevice || target.useMac || target.simulator != nil
    if options.watch {
      guard elsewhere == false else {
        throw Failure(
          "--watch runs on this checkout's test Watch simulator: it takes no --device, --simulator or --mac"
        )
      }
      guard let watch else {
        throw Failure(
          "test.sh --ui --watch runs the Watch's UI tests, of the scheme project.watchUITestScheme names in \(Project.configFile), and it names none"
        )
      }

      return [watch]
    }
    guard let scheme = project.uiTestScheme else {
      throw Failure(
        "test.sh --ui runs the UI tests, of the scheme project.uiTestScheme names in \(Project.configFile), and it names none"
      )
    }

    let first = Run(scheme: scheme, ui: true, watch: false)
    return elsewhere || options.onlyTesting.isEmpty == false ? [first] : [first] + (watch.map { [$0] } ?? [])
  }

  /// One scheme's run, and the UDID of the simulator it ran on. One run at a time on a simulator, by its name, from
  /// before it's found, or made on first use, until it's shut down again
  static func test(_ run: Run, _ options: TestOptions, _ target: Simulators.Target, _ ctx: Context) throws -> String? {
    var target = target
    let onSimulator = target.useDevice == false && target.useMac == false
    let own = run.watch ? Simulators.testWatchName(ctx) : TestOptions.simulator(ctx)
    let lock = onSimulator ? try Xcode.holdTestLock(target.simulator ?? own, ctx) : nil
    defer { lock?.release() }
    // Tests run on their own simulator unless another destination is given
    if onSimulator, target.simulator == nil {
      guard let simulator = run.watch ? TestOptions.resolveTestWatch(ctx) : TestOptions.resolveTestSimulator(ctx)
      else {
        throw Exit(1)
      }

      target.simulator = simulator
    }
    // The UDID the destination names is the one whose state the run reads and that it shuts down, whichever
    // simulator has the name by then
    let udid = onSimulator ? try Simulators.simulatorUDID(target.simulator, ctx) : nil
    let platform = run.watch ? "watchOS Simulator" : "iOS Simulator"
    let destination =
      try udid.map { "platform=\(platform),id=\($0)" }
      ?? Simulators.destination(
        useDevice: target.useDevice, deviceID: target.deviceID, simulator: target.simulator, useMac: target.useMac,
        ctx,
      )
    Log.info("Destination: \(destination)")

    // The Kits given with --kit, such as "ModelKit, DesignKit", or every test, or the UI tests
    let kitList = options.kits.isEmpty ? nil : options.kits.joined(separator: ", ")
    let what = run.watch ? "the Watch's UI" : run.ui ? "the UI" : kitList ?? "all"
    let titled = what.prefix(1).uppercased() + what.dropFirst()
    Log.step("Running \(what) tests with scheme \(run.scheme)...")
    let start = Date()
    // A UI run's own result bundle, which no other run writes, and one retry of a failed test
    let bundle = run.ui ? "\(Xcode.testResultsFolder(ctx))/\(UUID().uuidString).xcresult" : nil
    if let bundle {
      try FileManager.default.createDirectory(
        atPath: (bundle as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
      )
    }
    let testArguments =
      ["xcodebuild", "test"] + Xcode.containerOptions(ctx) + [
        "-scheme", run.scheme, "-configuration", ctx.project.configuration, "-destination", destination,
        // One simulator a run, and so one booted: xcodebuild's clones are off
        "-parallel-testing-enabled", "NO",
      ] + (bundle.map { ["-resultBundlePath", $0, "-retry-tests-on-failure", "-test-iterations", "2"] } ?? [])
      + options.onlyTesting + options.skipTesting
    let code = try leavingShutDown(udid, ctx) {
      if ctx.which("xcbeautify") != nil {
        return Shell.pipeline(testArguments, ["xcbeautify"], environment: ctx.environment)
      }
      Log.warning("xcbeautify not found, output will be verbose")
      return ctx.run(testArguments)
    }
    Log.duration("\(titled) tests", since: start)
    // The tests that passed only on their retry, a failing run's too, named and noted before its exit is handled
    if let bundle {
      let retried = Xcode.retriedTests(inResults: bundle, ctx)
      try noteRetried(retried ?? [], scheme: run.scheme, ctx)
      if retried == nil, code == 0 {
        throw Failure(
          "Couldn't read the tests of this run's result bundle, \(bundle), so a test that passed only on its retry can't be named. Run it again."
        )
      }
    }
    guard code == 0 else {
      // xcodebuild's log names each failed test, and the run's result bundle why
      let failures =
        (bundle ?? Xcode.testResults(since: start, ctx)).map { Xcode.testFailures(inResults: $0, ctx) } ?? []
      if failures.isEmpty == false {
        Log.write("Why the tests failed:")
        failures.forEach { Log.write("  \($0)") }
      }
      if let bundle {
        Log.info("The run's result bundle: \(bundle)")
      }
      Log.error("Tests failed (exit code: \(code))")
      throw Exit(code)
    }

    Log.success("\(titled) tests passed")
    if kitList != nil {
      Log.warning("Only those Kits' tests ran. Run every test with ./Scripts/test.sh before pushing.")
    }
    return udid
  }

  /// Passes only once simctl lists the iPhone's test simulator shut down, so the Watch's run boots its simulator with
  /// no other of the checkout's tests booted. One booted before the run stays booted, as a run leaves a simulator it
  /// didn't boot, and so does one whose shutdown failed. A listing that fails, or doesn't list it, says neither
  static func requireShutDown(_ udid: String, _ ctx: Context) throws {
    let listing = ctx.capture(["xcrun", "simctl", "list", "devices", "available"], errorOutput: .discard)
    let line = listing.succeeded ? listing.lines.first { $0.contains("(\(udid)) (") } : nil
    if line?.contains("(\(udid)) (Shutdown)") == true {
      return
    }
    let simulator = TestOptions.simulator(ctx)
    let remedy = "then run ./Scripts/test.sh --ui --watch."
    guard let line else {
      throw Failure(
        "simctl couldn't say whether \(simulator) is shut down, so the Watch's UI tests didn't run: check it with xcrun simctl list devices, \(remedy)"
      )
    }

    Log.debug(line)
    throw Failure(
      "\(simulator) is still booted, so the Watch's UI tests didn't run: this checkout's test runs keep one simulator booted at a time. Shut it down with ./Scripts/simulators.sh shutdown once no check here is using it, \(remedy)"
    )
  }

  /// Names each test that passed only on its retry, and notes it on the checkout's task when one is started, as
  /// task.sh note does, for the run's review
  static func noteRetried(_ tests: [String], scheme: String, _ ctx: Context) throws {
    let started = (try? DevFlow.Task.current(ctx))?.exists == true
    for test in tests {
      Log.warning("Passed only on its retry, so it may be flaky: \(test)")
      if started {
        try TaskCommand.run(["note", "test.sh --ui: \(test), of \(scheme), passed only on its retry"], ctx: ctx)
      }
    }
  }

  /// Runs the tests, and leaves their simulator as the run found it. The run boots one that isn't booted itself,
  /// in a free slot of the Mac's limit, waiting for one, so xcodebuild never boots one outside the Mac's lock. The
  /// simulator is the run's own from the moment that boot starts, and from then on it's shut down however the run
  /// ends: after xcodebuild, after a boot that fails, which may leave it booting, or from an interruption. One
  /// booted before the run stays, as does one the run only waited for. A device or the Mac, given as nil, just runs.
  static func leavingShutDown(_ udid: String?, _ ctx: Context, _ tests: () -> Int32) throws -> Int32 {
    guard let udid else {
      return tests()
    }

    var owned = false
    // An interruption's cleanup can't run a tool as the commands do, which hold for the exit under way
    let cleanup = Interrupts.shared.push {
      guard owned else {
        return
      }

      Shell.duringInterruption(
        ["xcrun", "simctl", "shutdown", udid], environment: ctx.environment,
        limit: Simulators.shutdownLimit(ctx, interrupted: true),
      )
    }
    defer {
      // The cleanup stays through the shutdown, so a run interrupted during it still shuts its simulator down
      if owned, Simulators.shutDown(udid: udid, ctx) == false {
        Log.warning("Couldn't shut down the simulator this run booted, \(udid)")
      }
      Interrupts.shared.pop(cleanup)
    }
    try SimulatorSlots.boot(udids: [udid], ctx) { owned = true }
    return tests()
  }
}
