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
    var wantsIPad = false
    if command == "boot", rest.first == "--ipad" {
      wantsIPad = true
      rest.removeFirst()
    }
    if let extra = rest.first {
      throw Failure("Unknown option: \(extra)")
    }

    switch command {
    case "phone":
      guard let name = Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      if wantsUDID {
        guard let udid = Simulators.udid(of: name, ctx) else {
          throw Exit(1)
        }

        Log.write(udid)
      } else {
        Log.write(name)
      }

    case "watch":
      guard let phone = Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      let name = "\(phone) Watch"
      if Simulators.exists(name, ctx) == false {
        guard let (type, runtime) = watchDeviceType(ctx) else {
          throw Failure(
            "No watchOS runtime with an Apple Watch Series simulator. Install one in Xcode → Settings → Components."
          )
        }
        guard Simulators.create(name, type: type, runtime: runtime, ctx) != nil else {
          throw Exit(1)
        }
      }
      guard let watchUDID = Simulators.udid(of: name, ctx), let phoneUDID = Simulators.udid(of: phone, ctx) else {
        throw Exit(1)
      }

      // Paired once: simctl refuses to pair a watch twice
      if isPaired(watch: watchUDID, phone: phoneUDID, ctx) == false {
        Log.step("Pairing \(name) with \(phone)...", to: .stderr)
        guard ctx.capture(["xcrun", "simctl", "pair", watchUDID, phoneUDID], errorOutput: .terminal).succeeded else {
          throw Exit(1)
        }
      }
      Log.write(wantsUDID ? watchUDID : name)

    case "ipad":
      let name = try iPad(ctx)
      guard let udid = Simulators.udid(of: name, ctx) else {
        throw Exit(1)
      }

      Log.write(wantsUDID ? udid : name)

    case "boot":
      // For a check with no app to run, booted as run.sh boots before it installs
      guard let name = try wantsIPad ? iPad(ctx) : Simulators.resolveDefault(ctx) else {
        throw Exit(1)
      }

      if try Simulators.boot(name, ctx) {
        Log.success("Booted the \(name) simulator")
      } else {
        Log.success("The \(name) simulator was booted already, and is left as it is")
      }

    case "delete":
      // Only the main checkout's Git directory is the one its worktrees share
      guard ctx.isLinkedWorktree else {
        throw Failure(
          "This is the main checkout, whose simulators stay. Run this in the worktree you're about to remove."
        )
      }

      var deleted = 0
      for simulator in checkoutSimulators(ctx) where Simulators.exists(simulator, ctx) {
        guard let udid = Simulators.udid(of: simulator, ctx) else {
          throw Exit(1)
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
      // Each is tried, so one that stays booted doesn't keep the others up
      var left: [String] = []
      var stopped = 0
      for simulator in checkoutSimulators(ctx) {
        guard let udid = Simulators.running(simulator, ctx) else {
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
      try SimulatorSlots.admit(nil, ctx) { running, limit in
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
           simulators.sh boot [--ipad]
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
    or with --ipad the iPad, each created on first use as above, in a free slot of the Mac's limit, waiting
    for one as run.sh does, and leaves one booted already as it is, returning once simctl bootstatus says it
    finished booting, and 5 s more after its own boot: for a check with no app to run, such as one in dev-flow's own checkout or one of a
    system app, which never boots with simctl boot. shutdown shuts down
    this checkout's simulators that are booted, its tests' and its Watch UI tests' too, and creates none: a
    project's idle step, which the flow runs once a task's candidate is recorded and at each stop of flow.sh
    for the developer, not at a wait recorded in the chat with task.sh wait start. delete removes this worktree's simulators, its tests' and its Watch UI tests' too, and refuses
    to run in the main checkout.

    wait exits once the Mac has a free slot of its limit on booted simulators: its memory in GB over 8, or
    DEV_FLOW_SIMULATORS=<n> in ~/.config/dev-flow/settings. Every booted or booting simulator counts,
    whoever booted it, the parallel testing clones and the previews' too. While none is free it says once
    a minute which simulators hold the slots, and after 30 minutes it fails. run.sh and test.sh wait this
    way themselves before they boot one. wait is for a project whose checks are its own scripts, put before
    them in a check step: it holds nothing, so a script that boots after it can meet a slot another took.

    Options:
      -h, --help    Show this help message
    """

  /// This checkout's iPad simulator, for a check a ticket's criteria give the iPad, the checkout's own like its phone,
  /// created on first use as the newest iOS runtime's newest iPad Pro
  static func iPad(_ ctx: Context) throws -> String {
    let name = "\(Simulators.checkoutName(ctx)) iPad"
    if Simulators.exists(name, ctx) == false {
      guard let (type, runtime) = Simulators.newestType("iPad-Pro", ctx) else {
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
  static func watchDeviceType(_ ctx: Context) -> (type: String, runtime: String)? {
    let json = ctx.capture(["xcrun", "simctl", "list", "runtimes", "--json"], errorOutput: .terminal).stdout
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

  static func isPaired(watch: String, phone: String, _ ctx: Context) -> Bool {
    let json = ctx.capture(["xcrun", "simctl", "list", "pairs", "--json"], errorOutput: .terminal).stdout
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
