@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

// MARK: - LaunchOptionsTests

/// run's launch options: --no-icloud and --flag <name>, against a checkout whose sources declare the config's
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
    #expect(options.noICloud == false)
    #expect(options.flags == ["hyrox"])
    #expect(options.rest == [])
  }

  @Test func `repeated flags combine with --no-icloud and keep the target options`() throws {
    let (_, ctx) = Self.context()
    let options = try LaunchOptions.parse(
      ["--simulator", "iPhone 16", "--flag", "hyrox", "--no-icloud", "--flag", "raceForm"], ctx,
    )
    #expect(options.noICloud == true)
    #expect(options.flags == ["hyrox", "raceForm"])
    #expect(options.rest == ["--simulator", "iPhone 16"])
  }

  @Test(arguments: [["hyr.x"], [".*"], ["hyro"], ["hyrox2"], ["notAFlag"], ["unknown"], [], ["--no-icloud"]])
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
    // simctl lists devices.txt and devices.json, and every call is logged
    fixture.fakeTool(
      "xcrun",
      """
      echo "xcrun $*" >> "\(fixture.root)/calls.log"
      case "$*" in
        "simctl list devices available") cat "\(fixture.root)/devices.txt" ;;
        "simctl list devices"*"--json") cat "\(fixture.root)/devices.json" ;;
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

  @Test func `an existing test simulator is used as it is`() {
    let (fixture, ctx) = Self.context()
    Self.devices(
      fixture,
      "-- iOS 27.0 --\n    Summit (\(Self.summit)) (Booted)\n    Summit Tests (33333333-3333-4333-8333-333333333333) (Shutdown)",
    )
    #expect(TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    #expect(fixture.calls.contains { $0.contains("simctl create") } == false)
  }

  @Test func `the test simulator is created like Summit`() {
    let (fixture, ctx) = Self.context()
    Self.devices(
      fixture,
      "-- iOS 27.0 --\n    Summit (\(Self.summit)) (Booted)\n    Summit Watch (44444444-4444-4444-8444-444444444444) (Booted)",
    )
    #expect(TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    #expect(
      fixture.calls.filter { $0.contains("simctl create") }
        == [
          "xcrun simctl create Summit Tests com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max com.apple.CoreSimulator.SimRuntime.iOS-27-0"
        ]
    )
  }

  @Test func `without Summit it's created like the newest iPhone`() {
    let (fixture, ctx) = Self.context()
    Self.devices(
      fixture,
      "-- iOS 26.0 --\n    iPhone 16 (\(Self.olderPhone)) (Shutdown)\n-- iOS 27.0 --\n    iPhone 17 Pro (\(Self.newerPhone)) (Shutdown)",
    )
    #expect(TestOptions.resolveTestSimulator(ctx) == "Summit Tests")
    #expect(
      fixture.calls.contains(
        "xcrun simctl create Summit Tests com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0"
      )
    )
  }

  @Test func `a simulator missing from the JSON listing is reported, not guessed`() {
    let (fixture, ctx) = Self.context()
    Self.devices(fixture, "-- iOS 27.0 --\n    Summit (55555555-5555-4555-8555-555555555555) (Booted)")
    let messages = Log.Capture()
    Log.$capture.withValue(messages) {
      #expect(TestOptions.resolveTestSimulator(ctx) == nil)
    }
    #expect(messages.contains("Could not read the device type and runtime of simulator 'Summit'"))
    #expect(fixture.calls.contains { $0.contains("simctl create") } == false)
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
