import DevFlow
import Foundation

/// simulators.sh: this checkout's simulators, the iPhone it runs on and takes screenshots with, its Watch pair, and
/// its iPad, each created on first use and deleted with the worktree, and the wait for a free slot of the Mac's
/// limit on booted ones. Tests: Scripts/tests/test-simulators.sh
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
    // The phone and its Watch take a slot each, which a Mac whose limit is 1 never has
    if boots == "--watch", try SimulatorSlots.limit(ctx) < 2 {
      throw Failure(
        "boot --watch boots the phone and its Watch together, which takes 2 simulator slots, and this Mac takes 1: DEV_FLOW_SIMULATORS=<n> in \(ctx.settingsFile) sets how many it takes"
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
      guard let phone = try Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      let name = "\(phone) Watch"
      if try Simulators.exists(name, ctx) == false {
        guard let (type, runtime) = try watchDeviceType(ctx) else {
          throw Failure(
            "No watchOS runtime with an Apple Watch Series simulator. Install one in Xcode → Settings → Components."
          )
        }
        guard Simulators.create(name, type: type, runtime: runtime, ctx) != nil else {
          throw Exit(1)
        }
      }
      guard let watchUDID = try Simulators.udid(of: name, ctx), let phoneUDID = try Simulators.udid(of: phone, ctx)
      else {
        throw Exit(1)
      }

      // Paired once: simctl refuses to pair a watch twice. A Watch made before a listing failed is found and paired
      // by the next run
      if try isPaired(watch: watchUDID, phone: phoneUDID, ctx) == false {
        Log.step("Pairing \(name) with \(phone)...", to: .stderr)
        guard ctx.capture(["xcrun", "simctl", "pair", watchUDID, phoneUDID], errorOutput: .terminal).succeeded else {
          throw Exit(1)
        }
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
      var deleted = 0
      for simulator in checkoutSimulators(ctx) {
        guard let udid = Simulators.named(simulator, in: listing)?.udid else {
          continue
        }

        _ = ctx.capture(["xcrun", "simctl", "shutdown", udid], errorOutput: .discard)
        guard ctx.run(["xcrun", "simctl", "delete", udid]) == 0 else {
          throw Exit(1)
        }

        Log.success("Deleted the \(simulator) simulator")
        deleted += 1
      }
      if deleted == 0 {
        Log.success("This worktree has no simulators to delete")
      }

    case "shutdown":
      // Each is tried, so one that stays booted doesn't keep the others up, from one listing, before any is shut
      // down, so one that fails changes nothing
      let listing = try Simulators.available(ctx)
      var left: [String] = []
      var stopped = 0
      for simulator in checkoutSimulators(ctx) {
        guard let udid = Simulators.running(simulator, in: listing) else {
          continue
        }

        if Simulators.shutDown(udid: udid, ctx) {
          Log.success("Shut down the \(simulator) simulator")
          stopped += 1
        } else {
          left.append(simulator)
        }
      }
      if left.isEmpty == false {
        throw Failure("Couldn't shut down \(left.joined(separator: ", ")): still booted")
      }
      if stopped == 0 {
        Log.success("None of this checkout's simulators is booted")
      }

    case "wait":
      try SimulatorSlots.admit([], ctx) { running, limit, _ in
        Log.success("A simulator slot is free: \(running) of \(limit) booted")
      }

    default:
      throw Failure("Unknown command: \(command). See: simulators.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: simulators.sh phone [--udid]
           simulators.sh watch [--udid]
           simulators.sh ipad [--udid]
           simulators.sh boot [--ipad | --watch]
           simulators.sh shutdown
           simulators.sh delete
           simulators.sh wait

    phone prints this checkout's iPhone simulator, "<name>" in the main checkout and "<name> <worktree>"
    in a worktree, created on first use with the device type and runtime of "<name>". Without "<name>",
    it's the first iPhone, by its device type, of the newest iOS runtime that has one, which a worktree's
    is created like, and with no iPhone on the Mac the checkout's own, created as the newest runtime's
    newest iPhone. watch prints its Watch simulator, "<phone> Watch", created on first use with the newest
    Apple Watch Series the newest watchOS runtime supports, and paired with the phone. ipad prints its
    iPad simulator, "<name> iPad" or "<name> <worktree> iPad", created on first use as the newest iOS
    runtime's newest iPad Pro. --udid prints the UDID instead of the name, for simctl. boot boots the phone,
    with --ipad the iPad, or with --watch the phone and its Watch, made as watch makes it, each created on
    first use as above, in a free slot of the Mac's limit each, waiting for them as run.sh does, the two in one
    turn once two are free, which a Mac whose limit is 1 never has. It leaves one booted already as it is,
    and returns once simctl bootstatus says each finished booting, and 5 s more after its own boot: no
    simulator boots with simctl boot. shutdown shuts down
    this checkout's simulators that are booted, its tests' and its Watch UI tests' too, and creates none: a
    project's idle step, which the flow runs once a task's candidate is recorded and at each stop of flow.sh
    for the developer, not at a wait recorded in the chat with task.sh wait start. delete removes this worktree's simulators, its tests' and its Watch UI tests' too, and refuses
    to run in the main checkout. Both read one listing first, and fail, changing nothing, when simctl can't list.

    wait exits once the Mac has a free slot of its limit on booted simulators: its memory in GB over 8, or
    DEV_FLOW_SIMULATORS=<n> in ~/.config/dev-flow/settings. Every booted or booting simulator counts,
    whoever booted it, the parallel testing clones and the previews' too. While none is free it shuts down
    a preview simulator no session has rendered changed code on for an hour, says once a minute which
    simulators hold the slots, and after 30 minutes it fails. Inside an S5 check (DEV_FLOW_CHECK), whose
    output only its log shows, a wait whose holders include this worktree's own fails at once instead, naming
    them. One that passes after 10 minutes notes itself on the checkout's task. run.sh and test.sh wait this
    way themselves before they boot one. wait is for a project whose checks are its own scripts, put before
    them in a check step: it holds nothing, so a script that boots after it can meet a slot another took.

    Options:
      -h, --help    Show this help message
    """

  /// Boots the simulators as run.sh boots before it installs, the phone and its Watch in one turn of the Mac's lock,
  /// and says which it booted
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
  /// created on first use as the newest iOS runtime's newest iPad Pro
  static func iPad(_ ctx: Context) throws -> String {
    let name = "\(Simulators.checkoutName(ctx)) iPad"
    if try Simulators.exists(name, ctx) == false {
      guard let (type, runtime) = try Simulators.newestType("iPad-Pro", ctx) else {
        throw Failure("No iOS runtime with an iPad Pro simulator. Install one in Xcode → Settings → Components.")
      }
      guard Simulators.create(name, type: type, runtime: runtime, ctx) != nil else {
        throw Exit(1)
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
