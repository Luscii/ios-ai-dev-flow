import DevFlow
import Foundation

/// The simulators and devices the scripts build for, run on, and take screenshots with. Every listing is read
/// whole before it's matched.
public enum Simulators {
  // MARK: Public

  /// The --device and --simulator options build, test, run and analyze take
  public struct Target {
    public var useDevice = false
    public var deviceID: String?
    public var simulator: String?
    /// The Mac itself, for the app's macOS destination
    public var useMac = false

    /// parse_target_args: -h shows the usage, and an unknown option fails. A Mac-only app targets the Mac unless
    /// given a device or a simulator
    public static func parse(_ arguments: [String], script: String, usage: String, _ ctx: Context) throws -> Target {
      var target = Target()
      var rest = arguments[...]
      while let argument = rest.popFirst() {
        switch argument {
        case "--help",
          "-h":
          throw Usage.show(usage)

        case "--device",
          "-d":
          target.useDevice = true
          if let next = rest.first, next.isEmpty == false, next.hasPrefix("-") == false {
            target.deviceID = next
            rest.removeFirst()
          }

        case "--simulator",
          "-s":
          guard let next = rest.first, next.isEmpty == false, next.hasPrefix("-") == false else {
            throw Failure("--simulator requires a name")
          }

          target.simulator = next
          rest.removeFirst()

        case "--mac",
          "-m":
          target.useMac = true

        default:
          Log.error("Unknown option: \(argument)")
          Log.write("Run '\(script) --help' for usage")
          throw Exit(1)
        }
      }
      if target.useDevice, target.simulator != nil {
        throw Failure("--device and --simulator are mutually exclusive")
      }
      if target.useMac, target.useDevice || target.simulator != nil {
        throw Failure("--mac takes no device or simulator")
      }
      if ctx.project.isMacOnly, target.useDevice == false, target.simulator == nil {
        target.useMac = true
      }
      return target
    }
  }

  /// check_simulator_exists: whether a simulator with the name is listed, with the iPhones listed when it isn't
  public static func check(_ name: String, _ ctx: Context) throws -> Bool {
    let listing = try available(ctx)
    guard named(name, in: listing) != nil else {
      Log.error("Simulator '\(name)' not found")
      Log.info("Available simulators:")
      for line in listing where line.contains("iPhone") {
        Log.write("  \(line)")
      }
      return false
    }

    Log.debug("Found simulator: \(name)")
    return true
  }

  public static func require(_ name: String, _ ctx: Context) throws {
    if try check(name, ctx) == false {
      throw Exit(1)
    }
  }

  /// Waits for the simulator to boot, a second at a time
  public static func waitForBoot(_ name: String, maxWait: Int = 30, _ ctx: Context) -> Bool {
    Log.debug("Waiting for simulator to boot...")
    for waited in 0..<maxWait {
      let listing = ctx.capture(["xcrun", "simctl", "list", "devices"], errorOutput: .terminal).lines
      if named(name, in: listing)?.line.contains("(Booted)") == true {
        Log.debug("Simulator booted in \(waited)s")
        return true
      }
      sleep(1)
    }
    Log.error("Simulator failed to boot within \(maxWait)s")
    return false
  }

  /// The simulator this checkout runs on and takes screenshots with: the project's name in the main checkout, and in a
  /// worktree one of its own, "<name> <worktree folder>", so two tickets' checks never install over each other.
  /// Its Watch pair is "<name> Watch". See "Parallel agents" in Docs/development-process.md.
  public static func checkoutName(_ ctx: Context) -> String {
    guard ctx.isLinkedWorktree else {
      return ctx.project.name
    }

    // The worktree's own folder, the top of its repository, even where the project is a subfolder of it
    let top = ctx.git(["rev-parse", "--show-toplevel"]) ?? ctx.root
    return "\(ctx.project.name) \((top as NSString).lastPathComponent)"
  }

  /// The simulator this checkout's tests run on: "<name> Tests" in the main checkout, and in a worktree one of its
  /// own, "<name> <worktree folder> Tests", so two worktrees' runs never install over each other on one simulator,
  /// which xcodebuild's clones kept apart until test.sh stopped making them
  public static func testName(_ ctx: Context) -> String {
    if ctx.isLinkedWorktree {
      "\(checkoutName(ctx)) Tests"
    } else {
      ctx.project.testSimulator
    }
  }

  /// The Watch simulator this checkout's Watch UI tests run on, "<test simulator> Watch", unpaired
  public static func testWatchName(_ ctx: Context) -> String {
    "\(testName(ctx)) Watch"
  }

  /// The UDID of the simulator of that name while it's booted or booting, and nil otherwise
  public static func running(_ name: String, _ ctx: Context) throws -> String? {
    try running(name, in: available(ctx))
  }

  /// Whether an available simulator has exactly that name
  public static func exists(_ name: String, _ ctx: Context) throws -> Bool {
    try named(name, in: available(ctx)) != nil
  }

  /// Creates a simulator with the base simulator's device type and runtime, and returns its UDID
  public static func createLike(_ name: String, _ base: String, _ ctx: Context) throws -> String? {
    guard let baseUDID = try udid(of: base, ctx) else {
      return nil
    }

    let json = try listing(["list", "devices", "--json"], ctx).stdout
    var found: (type: String, runtime: String)?
    if let data = json.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let runtimes = root["devices"] as? [String: [[String: Any]]]
    {
      for (runtime, devices) in runtimes {
        for device in devices where device["udid"] as? String == baseUDID {
          if let type = device["deviceTypeIdentifier"] as? String, type.isEmpty == false {
            found = (type, runtime)
          }
        }
      }
    }
    guard let found else {
      Log.error("Could not read the device type and runtime of simulator '\(base)'")
      return nil
    }

    Log.step("Creating the \(name) simulator, with the device type and runtime of \(base)...", to: .stderr)
    let created = ctx.capture(["xcrun", "simctl", "create", name, found.type, found.runtime], errorOutput: .terminal)
    return created.succeeded ? created.text : nil
  }

  /// This checkout's own simulator when it exists, created on first use in a worktree like the main checkout's.
  /// Otherwise the first iPhone of the newest iOS runtime that has one, by its device type, since a Mac's iPhones may
  /// all be named after projects, so the pipeline never depends on a booted simulator from an older runtime. With no
  /// iPhone on the Mac, the checkout's own, created as the newest runtime's newest iPhone
  public static func resolveDefault(_ ctx: Context) throws -> String? {
    let name = checkoutName(ctx)
    if try exists(name, ctx) {
      Log.debug("Using preferred simulator: \(name)", to: .stderr)
      return name
    }
    if name != ctx.project.name, try exists(ctx.project.name, ctx) {
      guard try createLike(name, ctx.project.name, ctx) != nil else {
        return nil
      }

      return name
    }
    guard let chosen = try newestIPhone(ctx) else {
      guard let (type, runtime) = try newestType("iPhone", ctx) else {
        Log.error("No iPhone simulator, and no iOS runtime to create one from")
        Log.info("Install one in Xcode → Settings → Components")
        return nil
      }

      return create(name, type: type, runtime: runtime, ctx) != nil ? name : nil
    }

    // A worktree gets one of its own, like it, so parallel tickets never install over each other
    if name != ctx.project.name {
      return try createLike(name, chosen, ctx) != nil ? name : nil
    }

    Log.debug("Using available simulator: \(chosen)", to: .stderr)
    return chosen
  }

  /// The simulator's UDID. simctl lists runtimes oldest to newest, so the last match is the newest runtime's
  /// when a name exists more than once.
  public static func udid(of name: String, _ ctx: Context) throws -> String? {
    if let found = try named(name, in: available(ctx)) {
      return found.udid
    }
    Log.error("Could not resolve the UDID for simulator '\(name)'")
    return nil
  }

  /// The iPhones xctrace lists as connected devices
  public static func connectedDevices(_ ctx: Context) -> [String] {
    devices(ctx).filter { $0.lowercased().contains("iphone") }
  }

  /// The UDID of the device given, by its exact UDID among xctrace's connected devices, whatever its name, or of the
  /// first connected iPhone
  public static func resolveDevice(_ identifier: String?, _ ctx: Context) -> String? {
    if let identifier, identifier.isEmpty == false {
      let listed = devices(ctx)
      guard listed.contains(where: { $0.hasSuffix("(\(identifier))") }) else {
        Log.error("Device '\(identifier)' not connected")
        Log.info("Connected devices:")
        if listed.isEmpty {
          Log.write("  (none)")
        }
        for device in listed {
          Log.write("  \(device)")
        }
        return nil
      }

      return identifier
    }
    guard let first = connectedDevices(ctx).first else {
      Log.error("No connected iOS devices found")
      Log.info("Connect a device via USB or enable wireless development in Xcode")
      return nil
    }

    var udid = first
    if first.hasSuffix(")"), let open = first.lastIndex(of: "(") {
      udid = String(first[first.index(after: open)..<first.index(before: first.endIndex)])
    }
    var name = first
    if let open = first.firstIndex(of: "(") {
      name = String(first[..<open]).trimmingCharacters(in: .whitespaces)
    }
    Log.info("Auto-detected device: \(name) (\(udid))", to: .stderr)
    return udid
  }

  /// The xcodebuild destination: the Mac, the device, or the simulator named or the default one
  public static func destination(
    useDevice: Bool, deviceID: String?, simulator: String?, useMac: Bool = false, _ ctx: Context,
  ) throws
    -> String
  {
    if useMac {
      return "platform=macOS"
    }
    if useDevice {
      guard let udid = resolveDevice(deviceID, ctx) else {
        throw Exit(1)
      }

      return "platform=iOS,id=\(udid)"
    }
    return try "platform=iOS Simulator,id=\(simulatorUDID(simulator, ctx))"
  }

  /// The UDID of the simulator a command runs on: the one named, or the checkout's default. It has to exist
  public static func simulatorUDID(_ simulator: String?, _ ctx: Context) throws -> String {
    let name: String
    if let simulator, simulator.isEmpty == false {
      name = simulator
    } else {
      guard let resolved = try resolveDefault(ctx) else {
        throw Exit(1)
      }

      name = resolved
    }
    try require(name, ctx)
    guard let udid = try udid(of: name, ctx) else {
      throw Exit(1)
    }

    return udid
  }

  // MARK: Internal

  /// A simulator by its name and its UDID
  typealias Simulator = (name: String, udid: String)

  /// Boots each simulator, unless a listing shows it booted or booting, opens the Simulator app when Xcode has
  /// one, and waits until simctl bootstatus says it finished booting, and a margin more after a boot it made, under
  /// the simulator's own lock, which another script on it waits for. Those it booted, by UDID. The simulator's
  /// helpers keep their output on the terminal, or in /dev/null: none of them is read through a pipe, which a
  /// helper that outlives it would hold open
  static func boot(_ simulators: [Simulator], _ ctx: Context) throws -> [String] {
    // Taken in the order of their UDIDs, so two scripts booting the same pair never hold one each
    let locks = try simulators.map(\.udid).sorted().map { try Xcode.holdBootLock($0, ctx) }
    defer { locks.forEach { $0.release() } }
    let booted = try boot(udids: simulators.map(\.udid), ctx)
    // Some Xcode installs ship without the Simulator app; the simulator still runs without its window. In the
    // background, so it never takes the focus from what the developer is doing
    if ctx.run(["open", "-g", "-a", "Simulator"], errorOutput: FileHandle.nullDevice) != 0 {
      Log.info("Simulator app not found; the simulator runs without a window")
    }
    // The listing says Booted long before the system has started, and an app installed then is never registered for
    // notifications (iOS 27.2). DEV_FLOW_BOOT_TIMEOUT gives the limit in seconds for the suites
    let limit = Double(ctx.environment["DEV_FLOW_BOOT_TIMEOUT"] ?? "") ?? 180
    for (name, udid) in simulators {
      let wait = Shell.stream(["xcrun", "simctl", "bootstatus", udid], environment: ctx.environment, timeout: limit)
      guard wait.status == 0, wait.timedOut == false else {
        throw Failure(
          wait.timedOut
            ? "The \(name) simulator didn't finish booting in \(Int(limit)) seconds: xcrun simctl bootstatus \(udid)"
            : "Couldn't tell whether the \(name) simulator finished booting: xcrun simctl bootstatus \(udid) exited with \(wait.status)"
        )
      }
    }

    // bootstatus comes back about 2 s into a cold boot. On iOS 27.2 an app installed 5 s in got no notifications (2 of
    // 2), and one installed 10 s in did (3 of 3), so a boot made here waits 5 s more (the developer, 2026-11-12).
    // DEV_FLOW_BOOT_MARGIN gives it in seconds for the suites
    let margin = Double(ctx.environment["DEV_FLOW_BOOT_MARGIN"] ?? "") ?? 5
    if booted.isEmpty == false, margin > 0 {
      Log.info(
        "Waiting \(Int(margin)) s more for the system to finish starting, past bootstatus: an app installed in a boot's first seconds gets no notifications"
      )
      Thread.sleep(forTimeInterval: margin)
    }

    return booted
  }

  /// How long a shutdown may take, in seconds: two minutes, or 20 seconds from an interruption's cleanup, which
  /// DEV_FLOW_SHUTDOWN_TIMEOUT gives for the suites
  static func shutdownLimit(_ ctx: Context, interrupted: Bool = false) -> TimeInterval {
    Double(ctx.environment["DEV_FLOW_SHUTDOWN_TIMEOUT"] ?? "") ?? (interrupted ? 20 : 120)
  }

  /// Boots each of those simulators that no listing shows booted or booting, and returns the ones it booted, by
  /// UDID. `starting` runs before the first boot, from which a run owns the simulators it boots: a boot that fails
  /// may leave one booting. With none to boot, it isn't called. The caller holds each simulator's boot lock, so no
  /// other script boots one between the listing and the boot
  @discardableResult
  static func boot(udids: [String], _ ctx: Context, starting: () -> Void = {}) throws -> [String] {
    let missing = try udids.filter { try isRunning(udid: $0, ctx) == false }
    guard missing.isEmpty == false else {
      return []
    }

    starting()
    for udid in missing {
      let boot = Shell.stream(
        ["xcrun", "simctl", "boot", udid], environment: ctx.environment, errorOutput: FileHandle.nullDevice,
        timeout: 120,
      )
      guard boot.status == 0, boot.timedOut == false else {
        throw Failure("Couldn't boot the simulator \(udid)")
      }
    }
    return missing
  }

  /// Whether the simulator with that UDID is booted or booting
  static func isRunning(udid: String, _ ctx: Context) throws -> Bool {
    try available(ctx).contains { $0.contains("(\(udid)) (Booted)") || $0.contains("(\(udid)) (Booting)") }
  }

  /// The UDID of the simulator of that name in the listing while it's booted or booting, and nil otherwise
  static func running(_ name: String, in listing: [String]) -> String? {
    guard let found = named(name, in: listing), found.line.contains("(Booted)") || found.line.contains("(Booting)")
    else {
      return nil
    }

    return found.udid
  }

  /// Shuts a running simulator down, and says whether it's shut down now. One another run shut down meanwhile
  /// counts, since simctl fails the shutdown of a simulator already shut down, but only once a listing says so
  static func shutDown(udid: String, _ ctx: Context) -> Bool {
    let call = Shell.capture(
      ["xcrun", "simctl", "shutdown", udid], environment: ctx.environment, errorOutput: .discard,
      timeout: shutdownLimit(ctx),
    )
    return call.output.succeeded || (try? isRunning(udid: udid, ctx)) == false
  }

  /// A simctl query, as `xcrun simctl list devices available`, read whole, within 30 seconds, which
  /// DEV_FLOW_SIMCTL_TIMEOUT gives for the suites. One that fails or doesn't answer fails the script, naming it: it's
  /// never read as an empty listing, which would make a second simulator of a name, or say none is booted
  static func listing(_ arguments: [String], _ ctx: Context) throws -> Output {
    let command = ["xcrun", "simctl"] + arguments
    let limit = simctlLimit(30, ctx)
    let call = Shell.capture(command, environment: ctx.environment, timeout: limit)
    guard call.timedOut == false else {
      throw Failure("\(command.joined(separator: " ")) didn't answer in \(Int(limit)) seconds")
    }
    guard call.output.succeeded else {
      let error = call.output.stderr.split(separator: "\n").last.map(String.init) ?? "exit \(call.output.status)"
      throw Failure("\(command.joined(separator: " ")) failed: \(error)")
    }

    return call.output
  }

  /// Runs a simctl call that changes a simulator, as `xcrun simctl install`, with its output on the terminal unless
  /// given, never read through a pipe a helper could hold open, and its exit. One that doesn't answer in 5 minutes,
  /// or DEV_FLOW_SIMCTL_TIMEOUT's seconds in the suites, is stopped, and fails the script, naming it
  static func simctl(
    _ arguments: [String], _ ctx: Context, output: FileHandle? = nil, errorOutput: FileHandle? = nil,
  ) throws -> Int32 {
    let command = ["xcrun", "simctl"] + arguments
    let limit = simctlLimit(300, ctx)
    let call = Shell.stream(
      command, environment: ctx.environment, output: output, errorOutput: errorOutput, timeout: limit,
    )
    guard call.timedOut == false else {
      throw Failure("\(command.joined(separator: " ")) didn't answer in \(Int(limit)) seconds")
    }

    return call.status
  }

  /// A simctl call's time limit, in seconds: the one given, or DEV_FLOW_SIMCTL_TIMEOUT's for the suites
  static func simctlLimit(_ seconds: TimeInterval, _ ctx: Context) -> TimeInterval {
    Double(ctx.environment["DEV_FLOW_SIMCTL_TIMEOUT"] ?? "") ?? seconds
  }

  /// Whether the app with that bundle identifier is installed on the booted simulator with that UDID, from
  /// simctl listapps, a property list keyed by bundle identifier. A listing that fails or can't be read throws, since
  /// it can't say the app is gone
  static func installed(_ bundle: String, on udid: String, _ ctx: Context) throws -> Bool {
    let apps = try listing(["listapps", udid], ctx).stdout
    guard let plist = try? PropertyListSerialization.propertyList(from: Data(apps.utf8), format: nil),
      let installed = plist as? [String: Any]
    else {
      throw Failure("Couldn't read the apps xcrun simctl listapps \(udid) lists")
    }

    return installed[bundle] != nil
  }

  /// The listing's line of the simulator with exactly that name, and its UDID: past its indent, the whole name
  /// followed by the device's UDID in parentheses, as simctl lists a device, so a name that only starts with it, as
  /// "Summit race 2" or "Summit race (archive)" does for "Summit race", never matches. The last such line, which is
  /// the newest runtime's, since simctl lists runtimes oldest to newest
  static func named(_ name: String, in listing: [String]) -> (line: String, udid: String)? {
    let pattern = #"^\s+"# + NSRegularExpression.escapedPattern(for: name) + #" \(([0-9A-Fa-f-]{36})\) \("#
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return nil
    }

    for line in listing.reversed() {
      if let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let range = Range(match.range(at: 1), in: line)
      {
        return (line, String(line[range]))
      }
    }
    return nil
  }

  /// The devices xctrace lists as connected, each line ending with its UDID in parentheses: up to the next section,
  /// "== Devices Offline ==" or "== Simulators ==", so an offline one isn't taken
  static func devices(_ ctx: Context) -> [String] {
    let listing = ctx.capture(["xcrun", "xctrace", "list", "devices"], errorOutput: .merge).lines
    guard let start = listing.firstIndex(of: "== Devices ==") else {
      return []
    }

    let rest = listing[start...].dropFirst()
    return rest.prefix { $0.hasPrefix("==") == false }.filter { $0.isEmpty == false }
  }

  /// The simulators simctl lists as available
  static func available(_ ctx: Context) throws -> [String] {
    try listing(["list", "devices", "available"], ctx).lines
  }

  /// The first available simulator whose device type is an iPhone, whatever its name, of the newest iOS runtime that
  /// has one
  static func newestIPhone(_ ctx: Context) throws -> String? {
    let json = try listing(["list", "devices", "available", "--json"], ctx).stdout
    guard let data = json.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let runtimes = root["devices"] as? [String: [[String: Any]]]
    else {
      return nil
    }

    for runtime in runtimes.keys.filter({ $0.contains("SimRuntime.iOS-") }).sorted(by: newer) {
      let iPhone = runtimes[runtime]?.first {
        ($0["deviceTypeIdentifier"] as? String)?.contains("SimDeviceType.iPhone-") == true
      }
      if let name = iPhone?["name"] as? String {
        return name
      }
    }
    return nil
  }

  /// The newest available iOS runtime with a device type of the kind, as "iPhone" or "iPad-Pro", and that runtime's
  /// newest one, the first it lists
  static func newestType(_ kind: String, _ ctx: Context) throws -> (type: String, runtime: String)? {
    let json = try listing(["list", "runtimes", "--json"], ctx).stdout
    guard let data = json.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let runtimes = root["runtimes"] as? [[String: Any]]
    else {
      return nil
    }

    var types: [String: [String]] = [:]
    for runtime in runtimes where runtime["platform"] as? String == "iOS" && runtime["isAvailable"] as? Bool == true {
      if let identifier = runtime["identifier"] as? String {
        let supported = runtime["supportedDeviceTypes"] as? [[String: Any]] ?? []
        types[identifier] = supported.compactMap { $0["identifier"] as? String }
      }
    }
    for runtime in types.keys.sorted(by: newer) {
      if let type = types[runtime]?.first(where: { $0.contains("SimDeviceType.\(kind)-") }) {
        return (type, runtime)
      }
    }
    return nil
  }

  /// Whether the first iOS runtime is newer than the second, by the version its identifier ends in, as
  /// ...SimRuntime.iOS-27-2. A runtime made for one device, as ...iOS-27-2-iPhone19-4 for a foldable, has the general
  /// one's version and comes after it
  static func newer(_ first: String, _ second: String) -> Bool {
    func version(_ runtime: String) -> [Int] {
      let parts = runtime.components(separatedBy: "SimRuntime.iOS-").last?.split(separator: "-") ?? []
      return parts.prefix { Int($0) != nil }.compactMap { Int($0) }
    }
    let one = version(first)
    let other = version(second)
    return one == other ? first < second : other.lexicographicallyPrecedes(one)
  }

  /// Creates the simulator with that device type and runtime, saying which model it is, and returns its UDID
  static func create(_ name: String, type: String, runtime: String, _ ctx: Context) -> String? {
    let model = type.components(separatedBy: "SimDeviceType.").last?.replacing("-", with: " ") ?? type
    Log.step("Creating the \(name) simulator, an \(model)...", to: .stderr)
    let created = ctx.capture(["xcrun", "simctl", "create", name, type, runtime], errorOutput: .terminal)
    return created.succeeded ? created.text : nil
  }
}
