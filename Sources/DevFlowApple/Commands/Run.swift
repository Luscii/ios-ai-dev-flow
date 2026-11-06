import DevFlow
import Foundation

// MARK: - LaunchOptions

/// run.sh's launch options: --no-icloud and --flag <name>
public struct LaunchOptions {
  public var noICloud = false
  public var flags: [String] = []
  /// Every other argument, for the target options
  public var rest: [String] = []

  /// The DevelopmentFlag source, or the one DEVELOPMENT_FLAG_SOURCE names
  public static func source(_ ctx: Context) -> String {
    ctx.environment["DEVELOPMENT_FLAG_SOURCE"].flatMap { $0.isEmpty ? nil : $0 }
      ?? "\(ctx.root)/FeatureFlagKit/Sources/FeatureFlagKit/DevelopmentFlag.swift"
  }

  /// The DevelopmentFlag case names
  public static func flagNames(in source: String, _ ctx: Context) -> [String] {
    let pattern = #"^\s*case\s+([A-Za-z_][A-Za-z0-9_]*)"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return []
    }

    return (ctx.lines(of: source) ?? []).compactMap { line in
      guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let range = Range(match.range(at: 1), in: line)
      else {
        return nil
      }

      return String(line[range])
    }
  }

  /// Exits on an unknown development flag
  public static func parse(_ arguments: [String], _ ctx: Context) throws -> LaunchOptions {
    var options = LaunchOptions()
    var rest = arguments[...]
    while let argument = rest.popFirst() {
      switch argument {
      case "--no-icloud":
        options.noICloud = true

      case "--flag":
        let source = source(ctx)
        try ctx.requireFile(source)
        let names = flagNames(in: source, ctx)
        // Compare the whole name literally, never as a pattern
        let flag = rest.popFirst() ?? ""
        guard flag.isEmpty == false, names.contains(flag) else {
          throw Failure("Unknown development flag '\(flag)'. The flags are: \(names.joined(separator: ", ")).")
        }

        options.flags.append(flag)

      default:
        options.rest.append(argument)
      }
    }
    return options
  }
}

// MARK: - RunCommand

/// run.sh: the app on a simulator or a device
public enum RunCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    // The launch options come out before the shared target parser, which rejects unknown options. --no-icloud
    // (DEBUG only) launches with <PREFIX>_DISABLE_ICLOUD=1 so the CloudKit sync engine never starts. Each --flag
    // <name> is passed in <PREFIX>_DEVELOPMENT_FLAGS, and the app persists it. The prefix is the project's.
    let launch = try LaunchOptions.parse(arguments, ctx)
    let appName = ctx.project.name
    let bundleID = ctx.project.devBundleID
    let configuration = ctx.project.configuration
    let prefix = ctx.project.environmentPrefix
    let target = try Simulators.Target.parse(launch.rest, script: "run.sh", usage: usage, ctx)
    let flags = launch.flags.joined(separator: ",")
    let start = Date()

    if target.useDevice {
      guard let udid = Simulators.resolveDevice(target.deviceID, ctx) else {
        throw Exit(1)
      }

      try ctx.requireXcodeTool("devicectl")
      Log.step("Looking for \(appName).app in DerivedData (iphoneos)...")
      guard let appPath = Xcode.app(named: appName, configuration: configuration, sdk: "iphoneos", ctx) else {
        throw Exit(1)
      }

      Log.info("App path: \(appPath)")
      guard let bundle = Xcode.bundleIdentifier(of: appPath, expected: bundleID) else {
        throw Exit(1)
      }

      Log.step("Installing app on device...")
      let install = ["xcrun", "devicectl", "device", "install", "app", "--device", udid, appPath]
      guard ctx.run(install, errorOutput: FileHandle.standardOutput) == 0 else {
        Log.error("Failed to install app on device")
        throw Exit(1)
      }

      Log.success("App installed on device")
      Log.step("Launching app on device...")
      var launchArguments = ["xcrun", "devicectl", "device", "process", "launch", "--device", udid]
      var variables: [String] = []
      if launch.noICloud {
        Log.info("iCloud disabled for this run (\(prefix)_DISABLE_ICLOUD=1)")
        variables.append("\"\(prefix)_DISABLE_ICLOUD\":\"1\"")
      }
      if flags.isEmpty == false {
        Log.info("Development flags on: \(flags)")
        variables.append("\"\(prefix)_DEVELOPMENT_FLAGS\":\"\(flags)\"")
      }
      if variables.isEmpty == false {
        launchArguments += ["--environment-variables", "{\(variables.joined(separator: ","))}"]
      }
      launchArguments.append(bundle)
      guard ctx.run(launchArguments, errorOutput: FileHandle.standardOutput) == 0 else {
        Log.error("Failed to launch app on device")
        throw Exit(1)
      }

      Log.duration("App deployment", since: start)
      Log.success("App launched on device")
      return
    }

    if target.useMac {
      Log.step("Looking for \(appName).app in DerivedData (macOS)...")
      guard let appPath = Xcode.app(named: appName, configuration: configuration, sdk: "macosx", ctx) else {
        throw Exit(1)
      }

      Log.info("App path: \(appPath)")
      var open = ["open", "-n", appPath]
      if launch.noICloud {
        Log.info("iCloud disabled for this run (\(prefix)_DISABLE_ICLOUD=1)")
        open += ["--env", "\(prefix)_DISABLE_ICLOUD=1"]
      }
      if flags.isEmpty == false {
        Log.info("Development flags on: \(flags)")
        open += ["--env", "\(prefix)_DEVELOPMENT_FLAGS=\(flags)"]
      }
      guard ctx.run(open) == 0 else {
        Log.error("Failed to launch the app")
        throw Exit(1)
      }

      Log.duration("App launch", since: start)
      Log.success("App launched on the Mac")
      return
    }

    let simulator: String
    if let name = target.simulator {
      simulator = name
    } else {
      guard let name = Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      simulator = name
    }
    try ctx.requireXcodeTool("simctl")
    try Simulators.require(simulator, ctx)
    Log.step("Looking for \(appName).app in DerivedData...")
    guard let appPath = Xcode.app(named: appName, configuration: configuration, ctx) else {
      throw Exit(1)
    }

    Log.info("Using simulator: \(simulator)")
    Log.info("App path: \(appPath)")

    // The simulator's helpers keep their output on the terminal, or in /dev/null, as bash left it: none of
    // them is read through a pipe, which a helper that outlives the command would keep open
    Log.step("Booting simulator...")
    if ctx.run(["xcrun", "simctl", "boot", simulator], errorOutput: FileHandle.nullDevice) == 0 {
      Log.info("Simulator booted")
    } else {
      Log.debug("Simulator already booted")
    }
    // Some Xcode installs ship without the Simulator app; the simulator still runs without its window.
    if ctx.run(["open", "-a", "Simulator"], errorOutput: FileHandle.nullDevice) != 0 {
      Log.info("Simulator app not found; the simulator runs without a window")
    }
    guard Simulators.waitForBoot(simulator, ctx), let bundle = Xcode.bundleIdentifier(of: appPath, expected: bundleID)
    else {
      throw Exit(1)
    }

    Log.debug("Uninstalling old version...")
    ctx.run(["xcrun", "simctl", "uninstall", simulator, bundle], errorOutput: FileHandle.nullDevice)

    Log.step("Installing app...")
    guard ctx.run(["xcrun", "simctl", "install", simulator, appPath]) == 0 else {
      Log.error("Failed to install app")
      throw Exit(1)
    }

    Log.success("App installed successfully")

    // SIMCTL_CHILD_* variables are forwarded to the launched process
    Log.step("Launching app...")
    var variables: [String: String?] = [:]
    if launch.noICloud {
      Log.info("iCloud disabled for this run (\(prefix)_DISABLE_ICLOUD=1)")
      variables["SIMCTL_CHILD_\(prefix)_DISABLE_ICLOUD"] = "1"
    }
    if flags.isEmpty == false {
      Log.info("Development flags on: \(flags)")
      variables["SIMCTL_CHILD_\(prefix)_DEVELOPMENT_FLAGS"] = flags
    }
    let launched = ctx.with(variables).run(
      ["xcrun", "simctl", "launch", simulator, bundle], output: FileHandle.nullDevice,
    )
    guard launched == 0 else {
      Log.error("Failed to launch app")
      throw Exit(1)
    }

    Log.duration("App deployment", since: start)
    Log.success("App launched successfully")
    Log.write("")
    Log.info("Use './Scripts/logs.sh' to stream logs")
  }

  // MARK: Internal

  static let usage = """
    Usage: run.sh [OPTIONS]

    Run the app on the iOS Simulator, a real device, or the Mac

    Options:
      -h, --help               Show this help message
      -d, --device [UUID]      Run on a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Run on a specific simulator
      -m, --mac                Run the Mac build (build.sh --mac first), the default for a Mac-only app
          --no-icloud          DEBUG: launch with CloudKit sync disabled (local-only)
          --flag <name>        Turn on a development flag (repeatable). It stays on across
                               relaunches until switched off in developer tools.

    Environment:
      DEBUG=1                  Enable verbose output

    Examples:
      run.sh                              # auto-detect simulator
      run.sh --device                     # auto-detect connected device
      run.sh --device 00001234-ABCDEF     # specific device
      run.sh --simulator "iPhone 16"      # specific simulator
      run.sh --mac                        # the Mac build
    """
}
