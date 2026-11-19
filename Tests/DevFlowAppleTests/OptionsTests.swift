@testable import DevFlow
@testable import DevFlowApple
import Foundation
import TaskEngine
import Testing

// MARK: - LaunchOptionsTests

/// run's launch options: --keep-data and --flag <name>, against a checkout whose sources declare the config's
/// DevelopmentFlag with two flags
struct LaunchOptionsTests {
  static let source = """
    /// Local flags. A comment mentioning case notAFlag must not count.
    public enum DevelopmentFlag: String, CaseIterable, Sendable {
      /// Hyrox race logging.
      case hyrox
      case raceForm

      var defaultsKey: String {
        "developmentFlag.\\(rawValue)"
      }
    }
    """

  static func context() -> (Fixture, Context) {
    let fixture = Fixture()
    fixture.write("App/Sources/DevelopmentFlag.swift", source)
    fixture.repository()
    return (fixture, fixture.context)
  }

  @Test func `a known flag is accepted`() throws {
    let (_, ctx) = Self.context()
    let options = try LaunchOptions.parse(["--flag", "hyrox"], ctx)
    #expect(options.keepData == false)
    #expect(options.flags == ["hyrox"])
    #expect(options.rest == [])
  }

  @Test func `repeated flags combine with --keep-data and keep the target options`() throws {
    let (_, ctx) = Self.context()
    let options = try LaunchOptions.parse(
      ["--simulator", "Summit race", "--flag", "hyrox", "--keep-data", "--flag", "raceForm"], ctx,
    )
    #expect(options.keepData == true)
    #expect(options.flags == ["hyrox", "raceForm"])
    #expect(options.rest == ["--simulator", "Summit race"])
  }

  @Test func `--no-icloud is no launch option, so it goes to the target options, which refuse it`() throws {
    let (_, ctx) = Self.context()
    #expect(try LaunchOptions.parse(["--no-icloud"], ctx).rest == ["--no-icloud"])
  }

  @Test(arguments: [["hyr.x"], [".*"], ["hyro"], ["hyrox2"], ["notAFlag"], ["unknown"], [], ["--keep-data"]])
  func `anything but a whole flag name is rejected`(value: [String]) {
    let (_, ctx) = Self.context()
    #expect(throws: Failure.self) {
      try LaunchOptions.parse(["--flag"] + value, ctx)
    }
    do {
      _ = try LaunchOptions.parse(["--flag"] + value, ctx)
    } catch let failure as Failure {
      #expect(failure.message.hasPrefix("Unknown development flag"))
      #expect(failure.message.hasSuffix("The flags are: hyrox, raceForm."))
    } catch {
      Issue.record("A Failure was expected, not \(error)")
    }
  }

  @Test func `a config without flags refuses --flag, naming the key`() {
    let (fixture, ctx) = Self.context()
    fixture.write(Project.configFile, "{}\n")
    do {
      _ = try LaunchOptions.parse(["--flag", "hyrox"], ctx)
      Issue.record("--flag was accepted without flags in the config")
    } catch let failure as Failure {
      #expect(failure.message.hasPrefix("--flag needs the project's development flags"))
      #expect(failure.message.hasSuffix(#"as "flags": {"type": <enum>, "gate": <call>}"#))
    } catch {
      Issue.record("A Failure was expected, not \(error)")
    }
  }
}

// MARK: - TestOptionsTests

/// test's --kit option and its default simulator, against a Project.swift with two Kits in AllTests and a test
/// target outside it
struct TestOptionsTests {
  static let project = """
    let allTestTargets: [TestableTarget] = [
      "DesignKitTests",
      "ModelKitTests",
    ]

    let otherTargets = [
      "WidgetKitTests",
    ]
    """

  static let summit = "8060F782-48FB-4E66-90DE-3367E7556669"
  static let olderPhone = "11111111-1111-4111-8111-111111111111"
  static let newerPhone = "22222222-2222-4222-8222-222222222222"

  static func context() -> (Fixture, Context) {
    let fixture = Fixture()
    fixture.write("Project.swift", project)
    // simctl lists devices.txt and devices.json, and every call is logged. Summit's create lists made.txt and
    // made.json from then on, when they exist
    fixture.fakeTool(
      "xcrun",
      """
      echo "xcrun $*" >> "\(fixture.root)/calls.log"
      case "$*" in
        "simctl list devices available") cat "\(fixture.root)/devices.txt" ;;
        "simctl list devices"*"--json") cat "\(fixture.root)/devices.json" ;;
        "simctl create Summit "*)
          [ ! -e "\(fixture.root)/made.txt" ] || mv "\(fixture.root)/made.txt" "\(fixture.root)/devices.txt"
          [ ! -e "\(fixture.root)/made.json" ] || mv "\(fixture.root)/made.json" "\(fixture.root)/devices.json"
          ;;
      esac
      """,
    )
    return (fixture, fixture.context.with(["TEST_TARGET_SOURCE": "\(fixture.root)/Project.swift"]))
  }

  /// The simulators simctl lists, all with these device types and runtimes, in its JSON those the listing names
  static func devices(_ fixture: Fixture, _ listing: String) {
    fixture.write("devices.txt", listing + "\n")
    let known = [
      ("iOS-26-0", "iPhone 16", olderPhone, "iPhone-16"),
      ("iOS-27-0", "Summit", summit, "iPhone-18-Pro-Max"),
      ("iOS-27-0", "iPhone 17 Pro", newerPhone, "iPhone-17-Pro"),
    ]
    var runtimes: [String: [[String: String]]] = [:]
    for (runtime, name, udid, type) in known where listing.contains(udid) {
      runtimes["com.apple.CoreSimulator.SimRuntime.\(runtime)", default: []].append([
        "name": name, "udid": udid, "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.\(type)",
      ])
    }
    let json = (try? JSONSerialization.data(withJSONObject: ["devices": runtimes])) ?? Data()
    fixture.write("devices.json", String(decoding: json, as: UTF8.self))
    fixture.remove("calls.log")
  }

  @Test func `a Kit's tests run on their own`() throws {
    let (_, ctx) = Self.context()
    let options = try TestOptions.parse(["--kit", "ModelKit"], ctx)
    #expect(options.kits == ["ModelKit"])
    #expect(options.onlyTesting == ["-only-testing:ModelKitTests"])
    #expect(options.rest == [])
  }

  @Test func `repeated Kits combine and keep the target options`() throws {
    let (_, ctx) = Self.context()
    let options = try TestOptions.parse(["--kit", "ModelKit", "--simulator", "iPhone 16", "--kit", "DesignKit"], ctx)
    #expect(options.kits == ["ModelKit", "DesignKit"])
    #expect(options.onlyTesting == ["-only-testing:ModelKitTests", "-only-testing:DesignKitTests"])
    #expect(options.rest == ["--simulator", "iPhone 16"])
  }

  @Test func `the UI tests' options read, each test to run or leave out repeatable, and keep the target options`()
    throws
  {
    let (_, ctx) = Self.context()
    let options = try TestOptions.parse(
      [
        "--ui", "--only", "AppUITests/Workout", "--simulator", "iPhone 16", "--skip", "AppUITests/Sweep", "--watch",
        "--only", "AppUITests/Races/testLog",
      ],
      ctx,
    )
    #expect(options.ui && options.watch)
    #expect(options.onlyTesting == ["-only-testing:AppUITests/Workout", "-only-testing:AppUITests/Races/testLog"])
    #expect(options.skipTesting == ["-skip-testing:AppUITests/Sweep"])
    #expect(options.rest == ["--simulator", "iPhone 16"])
  }

  @Test(arguments: [["--only"], ["--skip"], ["--only", ""], ["--skip", "--ui"], ["--only", "-d"]])
  func `--only and --skip need a test`(arguments: [String]) {
    let (_, ctx) = Self.context()
    #expect(throws: Failure.self) { try TestOptions.parse(arguments, ctx) }
  }

  @Test func `without --kit every test runs`() throws {
    let (_, ctx) = Self.context()
    let options = try TestOptions.parse(["--device"], ctx)
    #expect(options.kits.isEmpty)
    #expect(options.rest == ["--device"])
  }

  @Test(arguments: [["Model"], ["ModelKitTests"], ["Model.*"], ["WidgetKit"], [], ["--device"]])
  func `anything but a whole Kit with tests in AllTests is rejected`(value: [String]) {
    let (_, ctx) = Self.context()
    do {
      _ = try TestOptions.parse(["--kit"] + value, ctx)
      Issue.record("\(value) was accepted")
    } catch let failure as Failure {
      #expect(failure.message.contains("The Kits with tests are: DesignKit, ModelKit."))
    } catch {
      Issue.record("A Failure was expected, not \(error)")
    }
  }

  @Test func `an existing test simulator is used as it is`() throws {
    let (fixture, ctx) = Self.context()
    Self.devices(
      fixture,
      "-- iOS 27.0 --\n    Summit (\(Self.summit)) (Booted)\n    Summit Tests (33333333-3333-4333-8333-333333333333) (Shutdown)",
    )
    #expect(try TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    #expect(fixture.calls.contains { $0.contains("simctl create") } == false)
  }

  @Test func `the test simulator is created like Summit`() throws {
    let (fixture, ctx) = Self.context()
    Self.devices(
      fixture,
      "-- iOS 27.0 --\n    Summit (\(Self.summit)) (Booted)\n    Summit Watch (44444444-4444-4444-8444-444444444444) (Booted)",
    )
    #expect(try TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    #expect(
      fixture.calls.filter { $0.contains("simctl create") }
        == [
          "xcrun simctl create Summit Tests com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max com.apple.CoreSimulator.SimRuntime.iOS-27-0"
        ]
    )
  }

  @Test func `without Summit it's made first, like the newest iPhone, and the test simulator like it`() throws {
    let (fixture, ctx) = Self.context()
    let phones =
      "-- iOS 26.0 --\n    iPhone 16 (\(Self.olderPhone)) (Shutdown)\n-- iOS 27.0 --\n    iPhone 17 Pro (\(Self.newerPhone)) (Shutdown)"
    // The listings once Summit is made
    Self.devices(fixture, phones + "\n    Summit (\(Self.summit)) (Shutdown)")
    try FileManager.default.moveItem(atPath: "\(fixture.root)/devices.txt", toPath: "\(fixture.root)/made.txt")
    try FileManager.default.moveItem(atPath: "\(fixture.root)/devices.json", toPath: "\(fixture.root)/made.json")
    Self.devices(fixture, phones)
    #expect(try TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    let creates = fixture.calls.filter { $0.contains("simctl create") }
    #expect(
      creates.first
        == "xcrun simctl create Summit com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0"
    )
    #expect(creates.count == 2 && creates[1].hasPrefix("xcrun simctl create Summit Tests "))
  }

  @Test func `a simulator missing from the JSON listing is reported, not guessed`() throws {
    let (fixture, ctx) = Self.context()
    Self.devices(fixture, "-- iOS 27.0 --\n    Summit (55555555-5555-4555-8555-555555555555) (Booted)")
    let messages = Log.Capture()
    let resolved = try Log.$capture.withValue(messages) {
      try TestOptions.resolveTestSimulator(ctx)
    }
    #expect(resolved == nil)
    #expect(messages.contains("Could not read the device type and runtime of simulator 'Summit'"))
    #expect(fixture.calls.contains { $0.contains("simctl create") } == false)
  }
}

// MARK: - TestRunsTests

/// The schemes a run of test.sh tests: the UI tests' and then the Watch's on a plain --ui, the first alone once a
/// test or a destination is named, since xcodebuild refuses an -only-testing for a target its scheme lacks
struct TestRunsTests {
  static let both: Project = .init(
    json: ["project": ["name": "Summit", "uiTestScheme": "SummitUITests", "watchUITestScheme": "WatchUITests"]]
  )
  static let ui = TestCommand.Run(scheme: "SummitUITests", ui: true, watch: false)
  static let watch = TestCommand.Run(scheme: "WatchUITests", ui: true, watch: true)

  static func options(watch: Bool = false, only: [String] = [], skip: [String] = []) -> TestOptions {
    var options = TestOptions()
    options.ui = true
    options.watch = watch
    options.onlyTesting = only
    options.skipTesting = skip
    return options
  }

  static func target(_ change: (inout Simulators.Target) -> Void = { _ in }) -> Simulators.Target {
    var target = Simulators.Target()
    change(&target)
    return target
  }

  static func refusal(_ options: TestOptions, _ target: Simulators.Target = target(), _ project: Project = both)
    -> String
  {
    do {
      _ = try TestCommand.runs(options, target, project)
      return "accepted"
    } catch let failure as Failure {
      return failure.message
    } catch {
      return "\(error)"
    }
  }

  @Test func `without --ui the test scheme runs, as before`() throws {
    #expect(
      try TestCommand.runs(TestOptions(), Self.target(), Self.both) == [
        TestCommand.Run(scheme: "Summit", ui: false, watch: false)
      ]
    )
  }

  @Test func `--ui runs the UI tests, then the Watch's, and --skip keeps both`() throws {
    #expect(try TestCommand.runs(Self.options(), Self.target(), Self.both) == [Self.ui, Self.watch])
    #expect(
      try TestCommand.runs(Self.options(skip: ["-skip-testing:A"]), Self.target(), Self.both) == [Self.ui, Self.watch]
    )
    let alone = Project(json: ["project": ["name": "Summit", "uiTestScheme": "SummitUITests"]])
    #expect(try TestCommand.runs(Self.options(), Self.target(), alone) == [Self.ui])
  }

  @Test func `--only or another destination runs the UI tests alone`() throws {
    #expect(try TestCommand.runs(Self.options(only: ["-only-testing:A"]), Self.target(), Self.both) == [Self.ui])
    for target in [
      Self.target { $0.simulator = "Summit iPad" }, Self.target { $0.useDevice = true },
      Self.target { $0.useMac = true },
    ] {
      #expect(try TestCommand.runs(Self.options(), target, Self.both) == [Self.ui])
    }
  }

  @Test func `--watch runs the Watch's UI tests alone, with --only`() throws {
    #expect(
      try TestCommand.runs(Self.options(watch: true, only: ["-only-testing:W"]), Self.target(), Self.both) == [
        Self.watch
      ]
    )
  }

  @Test func `a missing key, or an option that can't apply, is refused before anything runs`() {
    let none = Project(json: ["project": ["name": "Summit"]])
    #expect(
      Self.refusal(Self.options(), Self.target(), none).contains(
        "project.uiTestScheme names in .dev/config.json, and it names none"
      )
    )
    #expect(
      Self.refusal(
        Self.options(watch: true), Self.target(), Project(json: ["project": ["uiTestScheme": "SummitUITests"]]),
      )
      .contains("project.watchUITestScheme names in .dev/config.json, and it names none")
    )
    var watchAlone = TestOptions()
    watchAlone.watch = true
    #expect(Self.refusal(watchAlone) == "--watch runs the Watch's UI tests: give it with --ui")
    var kits = Self.options()
    kits.kits = ["ModelKit"]
    #expect(Self.refusal(kits) == "--kit is for the unit tests' Kits: give a UI test with --only")
    #expect(
      Self.refusal(Self.options(watch: true), Self.target { $0.simulator = "Summit iPad" }).contains(
        "it takes no --device, --simulator or --mac"
      )
    )
  }

  @Test func `a test that passed only on its retry is noted on a started task, at its stage, and only there`() throws {
    let fixture = Fixture()
    fixture.repository(branch: "feat/lamp")
    let ctx = fixture.context
    let task = try DevFlow.Task.current(ctx)
    try TestCommand.noteRetried(["LampUITests/testLights()"], scheme: "LanternUITests", ctx)
    #expect(task.exists == false && task.runLog().entries.isEmpty)

    let config = try JSONDecoder().decode(JSON.self, from: Data(Fixture.config.utf8))
    try task.save(
      TaskState.start(
        task: task.name, kind: "ticket", branch: "feat/lamp", model: "claude-opus-5-5", effort: "high", config: config,
        now: "2026-11-12T10:00:00Z",
      )
    )
    try TestCommand.noteRetried(["LampUITests/testLights()", "LampUITests/testDims()"], scheme: "LanternUITests", ctx)
    let notes = task.runLog().entries.filter { $0["kind"] == "note" }
    #expect(
      notes.map { $0["text"].string } == [
        "dev test --ui: LampUITests/testLights(), of LanternUITests, passed only on its retry",
        "dev test --ui: LampUITests/testDims(), of LanternUITests, passed only on its retry",
      ]
    )
    #expect(notes.allSatisfy { $0["stage"] == "S1" })
  }
}

// MARK: - TargetOptionsTests

/// The target options build, test, run and analyze share, for an app whose platforms the config lists: a Mac-only
/// app targets the Mac unless it's given a device or a simulator
struct TargetOptionsTests {
  static func context(platforms: [String]) -> Context {
    let fixture = Fixture()
    let listed = platforms.lazy.map { "\"\($0)\"" }.joined(separator: ", ")
    fixture.write(Project.configFile, #"{"project": {"name": "Lantern", "platforms": [\#(listed)]}}"#)
    return fixture.context
  }

  static func parse(_ arguments: [String], platforms: [String]) throws -> Simulators.Target {
    try Simulators.Target.parse(arguments, script: "build.sh", usage: "", context(platforms: platforms))
  }

  @Test func `a Mac-only app targets the Mac with no option`() throws {
    #expect(try Self.parse([], platforms: ["macos"]).useMac)
  }

  @Test func `an app for the iPhone and the Mac targets the Mac only when asked`() throws {
    #expect(try Self.parse([], platforms: ["ios", "macos"]).useMac == false)
    #expect(try Self.parse(["--mac"], platforms: ["ios", "macos"]).useMac)
  }

  @Test func `a Mac-only app keeps the simulator or the device it's given`() throws {
    let simulator = try Self.parse(["--simulator", "iPhone 17"], platforms: ["macos"])
    #expect(simulator.useMac == false)
    #expect(simulator.simulator == "iPhone 17")
    let device = try Self.parse(["--device"], platforms: ["macos"])
    #expect(device.useMac == false)
    #expect(device.useDevice)
  }
}
