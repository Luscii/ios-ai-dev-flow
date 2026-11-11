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
      // For a check a ticket's criteria give the iPad, the checkout's own like its phone
      let name = "\(Simulators.checkoutName(ctx)) iPad"
      if Simulators.exists(name, ctx) == false {
        guard let (type, runtime) = Simulators.newestType("iPad-Pro", ctx) else {
          throw Failure("No iOS runtime with an iPad Pro simulator. Install one in Xcode → Settings → Components.")
        }
        guard Simulators.create(name, type: type, runtime: runtime, ctx) != nil else {
          throw Exit(1)
        }
      }
      guard let udid = Simulators.udid(of: name, ctx) else {
        throw Exit(1)
      }

      Log.write(wantsUDID ? udid : name)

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

    default:
      throw Failure("Unknown command: \(command). See: simulators.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: simulators.sh phone [--udid]
           simulators.sh watch [--udid]
           simulators.sh ipad [--udid]
           simulators.sh shutdown
           simulators.sh delete

    phone prints this checkout's iPhone simulator, "<name>" in the main checkout and "<name> <worktree>"
    in a worktree, created on first use with the device type and runtime of "<name>". Without "<name>",
    it's the first iPhone, by its device type, of the newest iOS runtime that has one, which a worktree's
    is created like, and with no iPhone on the Mac the checkout's own, created as the newest runtime's
    newest iPhone. watch prints its Watch simulator, "<phone> Watch", created on first use with the newest
    Apple Watch Series the newest watchOS runtime supports, and paired with the phone. ipad prints its
    iPad simulator, "<name> iPad" or "<name> <worktree> iPad", created on first use as the newest iOS
    runtime's newest iPad Pro. --udid prints the UDID instead of the name, for simctl. shutdown shuts down
    this checkout's simulators that are booted, its tests' too, and creates none: a project's idle step, which
    the flow runs once a task's candidate is recorded and when it stops for the developer. delete removes this
    worktree's simulators, its tests' too, and refuses to run in the main checkout.

    Options:
      -h, --help    Show this help message
    """

  /// This checkout's simulators by name, whether or not each exists: its Watch, its iPad, its iPhone and the one
  /// its tests run on
  static func checkoutSimulators(_ ctx: Context) -> [String] {
    let name = Simulators.checkoutName(ctx)
    return ["\(name) Watch", "\(name) iPad", name, Simulators.testName(ctx)]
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
