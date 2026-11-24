import DevFlow
import Foundation

// MARK: - SimulatorsCommand

/// simulators.sh: this checkout's simulators, the iPhone it runs on and takes screenshots with, its Watch pair, and
/// its iPad, each created on first use and deleted with the worktree. Tests: Scripts/tests/test-simulators.sh
public enum SimulatorsCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    guard let command = arguments.first, Usage.asked(arguments) == false else {
      throw Usage.show(usage)
    }

    var rest = arguments.dropFirst()[...]
    var wantsUDID = false
    if rest.first == "--udid", ["phone", "watch", "ipad"].contains(command) {
      wantsUDID = true
      rest.removeFirst()
    }
    var boots: String?
    if command == "boot", let option = rest.first, ["--ipad", "--watch"].contains(option) {
      boots = option
      rest.removeFirst()
    }
    // The iPad a ticket names, for the two commands that give the iPad
    var device: String?
    if command == "ipad" || boots == "--ipad", rest.first == "--device" {
      rest.removeFirst()
      guard let named = rest.popFirst(), named.isEmpty == false else {
        throw Failure("--device needs an iPad, such as \"iPad Pro 11-inch\"")
      }

      device = named
    }
    try Usage.takeNone(rest, usage)

    switch command {
    case "phone":
      guard let name = try Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      if wantsUDID {
        guard let udid = try Simulators.udid(of: name, ctx) else {
          throw Exit(1)
        }

        Log.write(udid)
      } else {
        Log.write(name)
      }

    case "watch",
      "boot" where boots == "--watch":
      guard let phone = try Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      // After the checkout, as its iPad is, whichever iPhone a main checkout without its own runs on
      let name = "\(Simulators.checkoutName(ctx)) Watch"
      _ = try Simulators.made(name, ctx) {
        guard let (type, runtime) = try watchDeviceType(ctx) else {
          throw Failure(
            "No watchOS runtime with an Apple Watch Series simulator. Install one in Xcode → Settings → Components."
          )
        }

        try Simulators.create(name, type: type, runtime: runtime, ctx)
        return true
      }
      guard let watchUDID = try Simulators.udid(of: name, ctx), let phoneUDID = try Simulators.udid(of: phone, ctx)
      else {
        throw Exit(1)
      }

      // Paired once: simctl refuses to pair a watch twice, so a pair that fails counts once the listing has it, as
      // another run's made meanwhile, and otherwise is named with simctl's error and the remedy for a Watch paired
      // with an iPhone the checkout ran on before. A listing that fails after the pair is an error of its own,
      // printed after simctl's, and the pair counts as failed, with the same remedy.
      // A Watch made before a listing failed is found and paired by the next run
      if try isPaired(watch: watchUDID, phone: phoneUDID, ctx) == false {
        Log.step("Pairing \(name) with \(phone)...", to: .stderr)
        var paired = try Simulators.simctl(["pair", watchUDID, phoneUDID], ctx, output: FileHandle.nullDevice) == 0
        do {
          paired = try paired || isPaired(watch: watchUDID, phone: phoneUDID, ctx)
        } catch let error as Failure {
          Log.error(error.message)
        }
        guard paired else {
          throw Failure(
            "\(name) didn't pair with \(phone): simctl's error above says why. simctl pairs no Watch paired already, as with an iPhone this checkout ran on before: for that, delete it, xcrun simctl delete \(watchUDID), and the next run makes a new one and pairs it"
          )
        }
      }
      if command == "boot" {
        try boot([(phone, phoneUDID), (name, watchUDID)], ctx)
        return
      }
      Log.write(wantsUDID ? watchUDID : name)

    case "ipad":
      let name = try iPad(ctx, device: device)
      guard let udid = try Simulators.udid(of: name, ctx) else {
        throw Exit(1)
      }

      Log.write(wantsUDID ? udid : name)

    case "boot":
      guard let name = try boots == "--ipad" ? iPad(ctx, device: device) : Simulators.resolveDefault(ctx),
        let udid = try Simulators.udid(of: name, ctx)
      else {
        throw Exit(1)
      }

      try boot([(name, udid)], ctx)

    case "delete":
      // Only the main checkout's Git directory is the one its worktrees share
      guard ctx.isLinkedWorktree else {
        throw Failure(
          "This is the main checkout, whose simulators stay. Run this in the worktree you're about to remove."
        )
      }

      // One listing, before any is deleted, so one that fails changes nothing: every simulator's, since one whose
      // runtime is gone goes too
      let listing = try Simulators.listing(["list", "devices"], ctx).lines
      var deleted = 0
      for simulator in checkoutSimulators(ctx, in: listing) {
        for udid in Simulators.everyNamed(simulator, in: listing).map(\.udid) {
          _ = try Simulators.simctl(["shutdown", udid], ctx, errorOutput: FileHandle.nullDevice)
          guard try Simulators.simctl(["delete", udid], ctx) == 0 else {
            throw Exit(1)
          }

          Xcode.removeLock(Xcode.simulatorLock(udid, kind: "boot-", ctx))
          Log.success("Deleted the \(simulator) simulator")
          deleted += 1
        }
        Xcode.removeLock(Xcode.simulatorLock(simulator, ctx))
      }
      if deleted == 0 {
        Log.success("This worktree has no simulators to delete")
      }

    case "shutdown":
      // Every booted one of each name, from one listing, before any is shut down, so one that fails changes nothing
      let listing = try Simulators.available(ctx)
      let running = checkoutSimulators(ctx, in: listing).flatMap { name in
        Simulators.running(in: listing).filter { $0.name == name }
      }
      let down = shutDown(running.map(\.udid), ctx)
      for (simulator, down) in zip(running, down) where down {
        Log.success("Shut down the \(simulator.name) simulator")
      }
      let left = zip(running, down).filter { $0.1 == false }.map(\.0.name)
      if left.isEmpty == false {
        throw Failure("Couldn't shut down \(left.joined(separator: ", ")): still booted")
      }
      if running.isEmpty {
        Log.success("None of this checkout's simulators is booted")
      }

    default:
      throw Failure("Unknown command: \(command). See: simulators.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: simulators.sh phone [--udid]
           simulators.sh watch [--udid]
           simulators.sh ipad [--udid] [--device <iPad>]
           simulators.sh boot [--ipad [--device <iPad>] | --watch]
           simulators.sh shutdown
           simulators.sh delete

    phone prints this checkout's iPhone simulator, "<name>" in the main checkout and "<name> <worktree>"
    in a worktree, created on first use with the device type and runtime of "<name>". Without "<name>",
    it's the first iPhone, by its device type, of the newest iOS runtime that has one, which a worktree's
    is created like, and with no iPhone on the Mac the checkout's own, created as the newest runtime's
    newest iPhone. watch prints its Watch simulator, "<name> Watch" or "<name> <worktree> Watch", created on
    first use with the newest Apple Watch Series the newest watchOS runtime supports, and paired with the
    phone. Each is made under its name's lock, so two first uses at once make one. ipad prints its
    iPad simulator, "<name> iPad" or "<name> <worktree> iPad", created on first use as the newest iOS
    runtime's newest iPad Pro. With --device <iPad>, the iPad a ticket names, as "iPad Pro 11-inch", it prints
    the checkout's simulator for that one, "<name> iPad Pro 11-inch (M5) (16GB)", created on first use on the
    newest iOS runtime that has it: the iPad it lists with that name, whatever its case, or else its first
    with that name before a parenthesis, and a name none has is refused with the iPads to name.
    --udid prints the UDID instead of the name, for simctl. boot boots the phone, with --ipad the iPad, the
    one --device names with it, or with --watch the phone and its Watch, made as watch makes it, each created on
    first use as above, at once, as run.sh does. It leaves one booted already as it is,
    and returns once simctl bootstatus says each finished booting, and 5 s more after its own boot, which
    simctl boot alone doesn't wait for. shutdown shuts down
    this checkout's simulators that are booted, its tests' and its Watch UI tests' too, and creates none: a
    project's idle step, which the flow runs once a task's candidate is recorded and at each stop of flow.sh
    for the developer, not at a question asked in the chat. delete removes this worktree's simulators, its tests' and its Watch UI tests' too, and refuses
    to run in the main checkout. Both read one listing first, and fail, changing nothing, when simctl can't list,
    and act on every simulator of a name, the iPads made with --device too. delete's is of every simulator, so
    one whose runtime is gone goes too.

    Options:
      -h, --help    Show this help message
    """

  /// Boots the simulators as run.sh boots before it installs, and says which it booted
  static func boot(_ simulators: [Simulators.Simulator], _ ctx: Context) throws {
    let booted = try Simulators.boot(simulators, ctx)
    for (name, udid) in simulators {
      Log.success(
        booted.contains(udid)
          ? "Booted the \(name) simulator" : "The \(name) simulator was booted already, and is left as it is"
      )
    }
  }

  /// Shuts the simulators down at once, each on a thread of its own, as the captures' readers are, and says which
  /// are shut down now, in their order. So one that won't shut down, or whose check's listing stalls, takes none of
  /// the others' time, and however many there are, the last ends within one shutdown's limit and one listing's,
  /// inside the two minutes the idle step has
  static func shutDown(_ udids: [String], _ ctx: Context) -> [Bool] {
    let results = Shutdowns(count: udids.count)
    let threads = DispatchGroup()
    for (index, udid) in udids.enumerated() {
      threads.enter()
      Thread.detachNewThread {
        results.set(index, Simulators.shutDown(udid: udid, ctx))
        threads.leave()
      }
    }
    threads.wait()
    return results.down
  }

  /// This checkout's iPad simulator, for a check a ticket's criteria give the iPad, the checkout's own like its phone,
  /// created on first use as the newest iOS runtime's newest iPad Pro
  static func iPad(_ ctx: Context) throws -> String {
    let name = "\(Simulators.checkoutName(ctx)) iPad"
    _ = try Simulators.made(name, ctx) {
      guard let (type, runtime) = try Simulators.newestType("iPad-Pro", ctx) else {
        throw Failure("No iOS runtime with an iPad Pro simulator. Install one in Xcode → Settings → Components.")
      }

      try Simulators.create(name, type: type, runtime: runtime, ctx)
      return true
    }
    return name
  }

  /// This checkout's simulator for the iPad a ticket names, as "iPad Pro 11-inch", or its iPad without one:
  /// "<checkout> <the device type's name>", created on first use on the newest iOS runtime that has the device.
  /// The words are a device type's whole name, whatever their case, or else its name up to a parenthesis, its
  /// generation or its memory: "iPad Pro 11-inch" is "iPad Pro 11-inch (M5) (16GB)", and "iPad Pro" is neither
  static func iPad(_ ctx: Context, device: String?) throws -> String {
    guard let device else {
      return try iPad(ctx)
    }

    let runtimes = try Simulators.deviceTypes(ctx).map { runtime, types in
      (runtime, types.filter { $0.identifier.contains("SimDeviceType.iPad") })
    }
    let wanted = device.lowercased()
    for (runtime, iPads) in runtimes {
      let whole = iPads.first { $0.name.lowercased() == wanted }
      if let type = whole ?? iPads.first(where: { $0.name.lowercased().hasPrefix("\(wanted) (") }) {
        let name = "\(Simulators.checkoutName(ctx)) \(type.name)"
        _ = try Simulators.made(name, ctx) {
          try Simulators.create(name, type: type.identifier, runtime: runtime, ctx)
          return true
        }
        return name
      }
    }
    let known = runtimes.flatMap { $0.1.map(\.name) }.reduce(into: [String]()) { names, name in
      if names.contains(name) == false {
        names.append(name)
      }
    }
    throw Failure(
      known.isEmpty
        ? "No iOS runtime with an iPad simulator. Install one in Xcode → Settings → Components."
        : "No iOS runtime here has an iPad named \"\(device)\". The iPads to name: \(known.joined(separator: ", "))"
    )
  }

  /// This checkout's simulators by name, whether or not each exists: its Watch, its iPad, the iPads the listing has
  /// that it made for a device a ticket names, "<checkout> iPad …" as every iPad's name starts, its iPhone, the Watch
  /// its Watch UI tests run on, and the one its tests run on
  static func checkoutSimulators(_ ctx: Context, in listing: [String]) -> [String] {
    let name = Simulators.checkoutName(ctx)
    let named = Simulators.listed(in: listing).map(\.name).filter { $0.hasPrefix("\(name) iPad ") }
    return ["\(name) Watch", "\(name) iPad"] + Set(named).sorted()
      + [name, Simulators.testWatchName(ctx), Simulators.testName(ctx)]
  }

  /// The newest Apple Watch Series the newest watchOS runtime supports, and that runtime
  static func watchDeviceType(_ ctx: Context) throws -> (type: String, runtime: String)? {
    let json = try Simulators.listing(["list", "runtimes", "--json"], ctx).stdout
    guard let data = json.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let runtimes = root["runtimes"] as? [[String: Any]]
    else {
      return nil
    }

    func version(_ runtime: [String: Any]) -> [Int] {
      (runtime["version"] as? String ?? "").split(separator: ".").map { Int($0) ?? 0 }
    }
    let watchOS =
      runtimes
      .filter { $0["platform"] as? String == "watchOS" && $0["isAvailable"] as? Bool == true }
      .sorted { version($0).lexicographicallyPrecedes(version($1)) }
    guard let newest = watchOS.last, let identifier = newest["identifier"] as? String,
      let types = newest["supportedDeviceTypes"] as? [[String: Any]],
      let series = types.compactMap({ $0["identifier"] as? String })
        .filter({ $0.contains("Apple-Watch-Series") })
        .max(by: { seriesRank($0).lexicographicallyPrecedes(seriesRank($1)) })
    else {
      return nil
    }

    return (series, identifier)
  }

  /// A Watch's Series, then its case size, from an identifier as ...Apple-Watch-Series-10-46mm, newest and largest
  /// last: simctl lists the types newest first
  static func seriesRank(_ identifier: String) -> [Int] {
    identifier.split(separator: "-").compactMap { Int($0.replacing("mm", with: "")) }
  }

  static func isPaired(watch: String, phone: String, _ ctx: Context) throws -> Bool {
    let json = try Simulators.listing(["list", "pairs", "--json"], ctx).stdout
    guard let data = json.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let pairs = root["pairs"] as? [String: [String: Any]]
    else {
      return false
    }

    return pairs.values.contains { pair in
      (pair["watch"] as? [String: Any])?["udid"] as? String == watch
        && (pair["phone"] as? [String: Any])?["udid"] as? String == phone
    }
  }
}

// MARK: - Shutdowns

/// Whether each of the simulators shut down at once is down, which each one's thread sets at its place
private final class Shutdowns: @unchecked Sendable {
  // MARK: Lifecycle

  init(count: Int) {
    values = Array(repeating: false, count: count)
  }

  // MARK: Internal

  var down: [Bool] {
    lock.withLock { values }
  }

  func set(_ index: Int, _ down: Bool) {
    lock.withLock { values[index] = down }
  }

  // MARK: Private

  private let lock: NSLock = .init()
  private var values: [Bool]
}
