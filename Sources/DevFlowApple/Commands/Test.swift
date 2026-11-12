import DevFlow
import Foundation

// MARK: - TestOptions

/// test.sh's --kit <Kit> option, and the simulator it tests on by default. Tests run on their own simulator: a
/// test run shuts down the simulator it uses, and the main checkout's is the one kept running for screenshots.
public struct TestOptions {
  public var kits: [String] = []
  /// xcodebuild's -only-testing arguments
  public var onlyTesting: [String] = []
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
      guard argument == "--kit" else {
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
}

// MARK: - TestCommand

/// test.sh: every test, or a Kit's, on the checkout's test simulator, one run at a time, shut down after
public enum TestCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    let options = try TestOptions.parse(arguments, ctx)
    var target = try Simulators.Target.parse(options.rest, script: "test.sh", usage: usage, ctx)
    // One run at a time on a simulator, by its name, from before it's found, or made on first use, until it's
    // shut down again
    let onSimulator = target.useDevice == false && target.useMac == false
    let lock = onSimulator ? try Xcode.holdTestLock(target.simulator ?? TestOptions.simulator(ctx), ctx) : nil
    defer {
      if let lock {
        close(lock)
      }
    }
    // Tests run on their own simulator unless another destination is given
    if onSimulator, target.simulator == nil {
      guard let simulator = TestOptions.resolveTestSimulator(ctx) else {
        throw Exit(1)
      }

      target.simulator = simulator
    }
    // The UDID the destination names is the one whose state the run reads and that it shuts down, whichever
    // simulator has the name by then
    let udid = onSimulator ? try Simulators.simulatorUDID(target.simulator, ctx) : nil
    let destination =
      try udid.map { "platform=iOS Simulator,id=\($0)" }
      ?? Simulators.destination(
        useDevice: target.useDevice, deviceID: target.deviceID, simulator: target.simulator, useMac: target.useMac,
        ctx,
      )
    Log.info("Destination: \(destination)")
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try ctx.requireXcodeTool("xcodebuild")
    try Xcode.requireContainer(ctx)
    let scheme = ctx.project.testScheme
    try Xcode.requireScheme(scheme, ctx)

    // The Kits given with --kit, such as "ModelKit, DesignKit", or every test
    let kitList = options.kits.isEmpty ? nil : options.kits.joined(separator: ", ")
    Log.step("Running \(kitList ?? "all") tests with scheme \(scheme)...")
    let start = Date()
    let testArguments =
      ["xcodebuild", "test"] + Xcode.containerOptions(ctx) + [
        "-scheme", scheme, "-configuration", ctx.project.configuration, "-destination", destination,
        // One simulator a run, and so one booted: xcodebuild's clones are off
        "-parallel-testing-enabled", "NO",
      ] + options.onlyTesting
    let code = try leavingShutDown(udid, ctx) {
      if ctx.which("xcbeautify") != nil {
        return Shell.pipeline(testArguments, ["xcbeautify"], environment: ctx.environment)
      }
      Log.warning("xcbeautify not found, output will be verbose")
      return ctx.run(testArguments)
    }
    Log.duration("\(kitList ?? "All") tests", since: start)
    guard code == 0 else {
      // xcodebuild's log names each failed test, and the run's result bundle why
      let failures = Xcode.testResults(since: start, ctx).map { Xcode.testFailures(inResults: $0, ctx) } ?? []
      if failures.isEmpty == false {
        Log.write("Why the tests failed:")
        failures.forEach { Log.write("  \($0)") }
      }
      Log.error("Tests failed (exit code: \(code))")
      throw Exit(code)
    }

    Log.success("\(kitList ?? "All") tests passed")
    if kitList != nil {
      Log.warning("Only those Kits' tests ran. Run every test with ./Scripts/test.sh before pushing.")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: test.sh [OPTIONS]

    Run the test scheme, project.testScheme in .dev/config.json (the app's scheme by default), in
    project.configuration, by default on this checkout's test simulator: "<name> Tests" in the main
    checkout, and "<name> <worktree> Tests" in a worktree. It's created on first use with the device
    type and runtime of the simulator the other scripts default to. A run takes one simulator, with none
    of xcodebuild's clones, waits for another run on it to end, and shuts down the one it booted. It
    boots it itself, once the Mac has a free slot of its limit on booted simulators, which it waits for,
    up to 30 minutes.

    Options:
      -h, --help               Show this help message
      --kit <Kit>              Run only that Kit's tests, while iterating (repeatable), one of
                               the Kits a Tuist Project.swift lists in allTestTargets.
                               Run every test before pushing.
      -d, --device [UUID]      Test on a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Test on a specific simulator
      -m, --mac                Test on the Mac, with no simulator, the default for a Mac-only app

    Environment:
      DEBUG=1                  Enable verbose output

    Examples:
      test.sh                              # every test, on the checkout's test simulator
      test.sh --kit ModelKit               # only ModelKit's tests
      test.sh --device                     # auto-detect connected device
      test.sh --simulator "iPhone 16"      # specific simulator
      test.sh --mac                        # on the Mac
    """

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
    try SimulatorSlots.boot(udid: udid, ctx) { owned = true }
    return tests()
  }
}
