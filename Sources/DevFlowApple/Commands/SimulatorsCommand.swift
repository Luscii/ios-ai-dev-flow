import DevFlow
import Foundation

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
    if rest.first == "--udid" {
      wantsUDID = true
      rest.removeFirst()
    }
    var boots: String?
    if command == "boot", let option = rest.first, ["--ipad", "--watch"].contains(option) {
      boots = option
      rest.removeFirst()
    }
    if let extra = rest.first {
      throw Failure("Unknown option: \(extra)")
    }
    // shutdown and delete make none, and run as every Apple project's idle and after-merge steps
    if ctx.project.isMacOnly, ["phone", "watch", "ipad", "boot"].contains(command) {
      throw Failure(
        "\(ctx.project.name) ships only on the Mac (project.platforms), so it has no simulators: run it, test it and render its previews on the Mac."
      )
    }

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
      guard let phone = try Simulators.resolveDefault(ctx), let phoneUDID = try Simulators.udid(of: phone, ctx) else {
        throw Exit(1)
      }

      let name = "\(phone) Watch"
      // Made and paired under its lock, so two scripts at once make one and pair it once: simctl refuses to pair a
      // watch twice. A Watch made before a listing failed is found and paired by the next run
      let watchUDID = try Simulators.locked(name, ctx) {
        if try Simulators.exists(name, ctx) == false {
          guard let (type, runtime) = try watchDeviceType(ctx) else {
            throw Failure(
              "No watchOS runtime with an Apple Watch Series simulator. Install one in Xcode → Settings → Components."
            )
          }

          try Simulators.create(name, type: type, runtime: runtime, ctx)
        }
        guard let watchUDID = try Simulators.udid(of: name, ctx) else {
          throw Exit(1)
        }

        if try isPaired(watch: watchUDID, phone: phoneUDID, ctx) == false {
          Log.step("Pairing \(name) with \(phone)...", to: .stderr)
          _ = try Simulators.listing(["pair", watchUDID, phoneUDID], ctx)
        }
        return watchUDID
      }
      if command == "boot" {
        try boot([(phone, phoneUDID), (name, watchUDID)], ctx)
        return
      }
      Log.write(wantsUDID ? watchUDID : name)

    case "ipad":
      let name = try iPad(ctx)
      guard let udid = try Simulators.udid(of: name, ctx) else {
        throw Exit(1)
      }

      Log.write(wantsUDID ? udid : name)

    case "boot":
      guard let name = try boots == "--ipad" ? iPad(ctx) : Simulators.resolveDefault(ctx),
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

      // One listing, before any is deleted, so one that fails changes nothing
      let listing = try Simulators.available(ctx)
      let simulators = checkoutSimulators(ctx)
      var deleted = 0
      for simulator in simulators {
        guard let udid = Simulators.named(simulator, in: listing)?.udid else {
          continue
        }

        _ = Simulators.shutDown(udid: udid, ctx)
        guard try Simulators.simctl(["delete", udid], ctx) == 0 else {
          throw Exit(1)
        }

        Log.success("Deleted the \(simulator) simulator")
        // Its boot's lock, by its UDID, at once: a run after a later delete failed no longer lists it
        Xcode.removeLocks([Xcode.simulatorLock(udid, boot: true, ctx)])
        deleted += 1
      }
      if deleted == 0 {
        Log.success("This worktree has no simulators to delete")
      }
      Xcode.removeLocks(simulators.map { Xcode.simulatorLock($0, ctx) } + ["\(Xcode.gateFolder(ctx)).lock"])

    case "shutdown":
      // From one listing, before any is shut down, so one that fails changes nothing. Each booted one is tried at
      // once, so one that's stuck, however long its stop takes, keeps neither the others up nor the idle step past
      // its limit
      let listing = try Simulators.available(ctx)
      let running = checkoutSimulators(ctx).compactMap { name in
        Simulators.running(name, in: listing).map { (name: name, udid: $0) }
      }
      let stopped = Simulators.shutDown(udids: running.map(\.udid), ctx)
      for (simulator, done) in zip(running, stopped) where done {
        Log.success("Shut down the \(simulator.name) simulator")
      }
      let left = zip(running, stopped).filter { $0.1 == false }.map(\.0.name)
      if left.isEmpty == false {
        throw Failure("Couldn't shut down \(left.joined(separator: ", ")): still booted")
      }
      if running.isEmpty {
        Log.success("None of this checkout's simulators is booted")
      }

    default:
      throw Failure("Unknown command: \(command). See: dev simulators --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: dev simulators phone [--udid]
           dev simulators watch [--udid]
           dev simulators ipad [--udid]
           dev simulators boot [--ipad | --watch]
           dev simulators shutdown
           dev simulators delete

    phone prints this checkout's iPhone simulator, "<name>" in the main checkout and "<name> <worktree>"
    in a worktree, created on first use: a worktree's with the device type and runtime of "<name>", and
    otherwise, or without "<name>", like the first iPhone, by its device type, of the newest iOS runtime
    that has one, or with no iPhone on the Mac as the newest runtime's newest iPhone. Each simulator is
    found or created under its lock, so two scripts at once make one. watch prints its Watch simulator,
    "<phone> Watch", created on first use with the newest Apple Watch Series the newest watchOS runtime
    supports, and paired with the phone. ipad prints its
    iPad simulator, "<name> iPad" or "<name> <worktree> iPad", created on first use as the newest iOS
    runtime's newest iPad Pro. --udid prints the UDID instead of the name, for simctl. boot boots the phone,
    with --ipad the iPad, or with --watch the phone and its Watch, made as watch makes it, each created on
    first use as above. It leaves one booted already as it is,
    and returns once simctl bootstatus says each finished booting, and 5 s more after its own boot: no
    simulator boots with simctl boot. shutdown shuts down
    this checkout's simulators that are booted, at once, its tests' and its Watch UI tests' too, and creates none: a
    project's idle step, which the flow runs once a task's candidate is recorded and at each stop of dev flow
    for the developer, not at a wait recorded in the chat with dev task wait start. delete removes this worktree's simulators, its tests' and its Watch UI tests' too, then
    the lock files of its simulators and its build gate, and refuses to run in the main checkout. Both read
    one listing first, and fail, changing nothing, when simctl can't list. A Mac-only app has no simulators:
    phone, watch, ipad and boot refuse, and shutdown and delete find none.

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

  /// This checkout's iPad simulator, for a check a ticket's criteria give the iPad, the checkout's own like its phone,
  /// found, or created on first use as the newest iOS runtime's newest iPad Pro, under its lock
  static func iPad(_ ctx: Context) throws -> String {
    let name = "\(Simulators.checkoutName(ctx)) iPad"
    try Simulators.locked(name, ctx) {
      if try Simulators.exists(name, ctx) == false {
        guard let (type, runtime) = try Simulators.newestType("iPad-Pro", ctx) else {
          throw Failure("No iOS runtime with an iPad Pro simulator. Install one in Xcode → Settings → Components.")
        }

        try Simulators.create(name, type: type, runtime: runtime, ctx)
      }
    }
    return name
  }

  /// This checkout's simulators by name, whether or not each exists: its Watch, its iPad, its iPhone, the Watch its
  /// Watch UI tests run on, and the one its tests run on
  static func checkoutSimulators(_ ctx: Context) -> [String] {
    let name = Simulators.checkoutName(ctx)
    return ["\(name) Watch", "\(name) iPad", name, Simulators.testWatchName(ctx), Simulators.testName(ctx)]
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
