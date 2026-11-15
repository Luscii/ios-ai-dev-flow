import DevFlow
import Foundation

/// The limit on booted simulators across the Mac, and the wait for a free slot of it. A slot is a booted or
/// booting simulator, read from simctl, whoever booted it: the flow keeps no record of its own that could go
/// stale. See "Parallel agents" in Docs/development-process.md.
enum SimulatorSlots {
  /// A booted or booting simulator, as a listing names it
  typealias Running = (name: String, udid: String)

  /// The sets simctl keeps simulators in: the ordinary one, the parallel testing clones' and the previews'. Each
  /// with its option, what a list calls its simulators, and its folder under the home folder, by which a listing
  /// that fails is told from a set that isn't there. simctl resolves the set's name itself
  static let sets: [(options: [String], label: String, folder: String?)] = [
    ([], "", nil),
    (["--set", "testing"], " (a test clone)", "Library/Developer/XCTestDevices"),
    (["--set", "previews"], " (a preview)", "Library/Developer/Xcode/UserData/Previews/Simulator Devices"),
  ]

  /// How many booted simulators a Mac with that much memory takes: one for each 8 GB, and at least 1
  static func limit(memory bytes: UInt64) -> Int {
    max(1, Int(bytes / (8 << 30)))
  }

  /// This Mac's limit: DEV_FLOW_SIMULATORS in the computer's settings, a whole number from 1 up, or else the one
  /// its memory gives
  static func limit(_ ctx: Context) throws -> Int {
    if let setting = ctx.computerSetting("DEV_FLOW_SIMULATORS") {
      guard let limit = Int(setting.value), limit >= 1 else {
        throw Failure(
          "\(ctx.settingsFile):\(setting.line): DEV_FLOW_SIMULATORS=\(setting.value) isn't a whole number from 1 up"
        )
      }

      return limit
    }
    let memory = ctx.capture(["sysctl", "-n", "hw.memsize"], errorOutput: .discard).text
    return limit(memory: UInt64(memory) ?? 0)
  }

  /// The booted and booting simulators of a `simctl list devices` listing. simctl writes a space after the state,
  /// and a name may have parentheses of its own
  static func running(in listing: [String]) -> [Running] {
    let regex = try? NSRegularExpression(pattern: #"^\s+(.+) \(([0-9A-Fa-f-]{36})\) \((Booted|Booting)\)"#)
    return listing.compactMap { line in
      guard let match = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let name = Range(match.range(at: 1), in: line), let udid = Range(match.range(at: 2), in: line)
      else {
        return nil
      }

      return (String(line[name]), String(line[udid]))
    }
  }

  /// The booted and booting simulators the three sets' listings confirm, each listing within the time limit, and
  /// whether every one answered. A listing that fails or runs past the limit leaves the count incomplete, which
  /// is never a free slot, unless it's of a set whose folder isn't there, as on a Mac that never ran a preview
  static func state(_ ctx: Context, within limit: TimeInterval) -> (running: [Running], complete: Bool) {
    var running: [Running] = []
    var complete = true
    for set in sets {
      let listing = Shell.capture(
        ["xcrun", "simctl"] + set.options + ["list", "devices"], environment: ctx.environment,
        errorOutput: .discard, timeout: limit,
      )
      if listing.output.succeeded, listing.timedOut == false {
        let found = Self.running(in: listing.output.lines)
        // When a preview booted, which tells one session's renders from another's
        let used = set.label == " (a preview)" && found.isEmpty == false ? previewsLastUsed(ctx, within: limit) : [:]
        running += found.map { simulator in
          let label = used[simulator.udid].map { " (a preview, \(booted($0)))" } ?? set.label
          return ("\(simulator.name)\(label)", simulator.udid)
        }
      } else if set.folder.map({ ctx.directoryExists("\(ctx.home)/\($0)") }) ?? true {
        complete = false
      }
    }
    return (running, complete)
  }

  /// Each preview simulator's boot, by its UDID, from its lastUsedAt in the previews' JSON listing within the time
  /// limit: simctl sets it when the simulator boots, and no render moves it (iOS 27.2, 2026-11-12). Empty when the
  /// listing fails, so the line reads as it did without them
  static func previewsLastUsed(_ ctx: Context, within limit: TimeInterval) -> [String: Date] {
    let listing = Shell.capture(
      ["xcrun", "simctl", "--set", "previews", "list", "devices", "--json"], environment: ctx.environment,
      errorOutput: .discard, timeout: limit,
    )
    guard listing.output.succeeded, listing.timedOut == false, let data = listing.output.stdout.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let runtimes = root["devices"] as? [String: [[String: Any]]]
    else {
      return [:]
    }

    let dates = ISO8601DateFormatter()
    var used: [String: Date] = [:]
    for device in runtimes.values.joined() {
      if let udid = device["udid"] as? String, let date = (device["lastUsedAt"] as? String).flatMap(dates.date(from:)) {
        used[udid] = date
      }
    }
    return used
  }

  /// A simulator's boot, as "booted 5 minutes ago", in hours from two hours on
  static func booted(_ date: Date, now: Date = Date()) -> String {
    "booted \(ago(now.timeIntervalSince(date)))"
  }

  /// A time that far back, as "5 minutes ago", in hours from two hours on
  static func ago(_ seconds: TimeInterval) -> String {
    let minutes = max(0, Int(seconds / 60))
    return minutes < 120 ? "\(minutes) minute\(minutes == 1 ? "" : "s") ago" : "\(minutes / 60) hours ago"
  }

  /// How long ago each preview simulator's newest process under its app containers started, by its UDID, from ps
  /// within the time limit: XCPreviewAgent, or the app's own for an app target's previews, which Xcode starts again
  /// at a render of changed code (iOS 27.2, 2026-11-14), so it says when a session last rendered there. nil when
  /// ps fails, which tells no preview idle
  static func previewProcesses(_ ctx: Context, within limit: TimeInterval) -> [String: TimeInterval]? {
    let ps = Shell.capture(
      ["ps", "-axo", "etime=,command="], environment: ctx.environment, errorOutput: .discard, timeout: limit,
    )
    guard ps.output.succeeded, ps.timedOut == false else {
      return nil
    }

    let regex = try? NSRegularExpression(
      pattern: #"^\s*(\S+)\s+.*/Simulator Devices/([0-9A-Fa-f-]{36})/data/Containers/Bundle/Application/"#
    )
    var agents: [String: TimeInterval] = [:]
    for line in ps.output.lines {
      guard let match = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let time = Range(match.range(at: 1), in: line), let udid = Range(match.range(at: 2), in: line),
        let elapsed = elapsed(String(line[time]))
      else {
        continue
      }

      agents[String(line[udid])] = min(elapsed, agents[String(line[udid])] ?? .infinity)
    }
    return agents
  }

  /// ps's elapsed time, [[dd-]hh:]mm:ss, in seconds
  static func elapsed(_ text: String) -> TimeInterval? {
    let parts = text.split(separator: "-", maxSplits: 1)
    let days = parts.count == 2 ? Int(parts[0]) : 0
    let clock = (parts.last ?? "").split(separator: ":").map { Int($0) }
    guard let days, (2...3).contains(clock.count), clock.allSatisfy({ $0 != nil }) else {
      return nil
    }

    return TimeInterval(clock.compactMap(\.self).reduce(0) { $0 * 60 + $1 } + days * 86400)
  }

  /// The booted preview simulators no session has rendered changed code on for an hour, with why: their newest
  /// preview process started over an hour ago, or none runs and they booted over an hour ago. Only those the
  /// previews' listing gives a boot time, and none when ps fails, since an idle one can't be told from one in use then
  static func idlePreviews(_ running: [Running], _ ctx: Context, within limit: TimeInterval, now: Date = Date())
    -> [(simulator: Running, why: String)]
  {
    let boots = previewsLastUsed(ctx, within: limit)
    let previews = running.filter { boots[$0.udid] != nil }
    guard previews.isEmpty == false, let processes = previewProcesses(ctx, within: limit) else {
      return []
    }

    var idle: [(simulator: Running, why: String)] = []
    for simulator in previews {
      if let started = processes[simulator.udid] {
        if started > 3600 {
          idle.append((simulator, "its newest preview process started \(ago(started))"))
        }
      } else if let boot = boots[simulator.udid], now.timeIntervalSince(boot) > 3600 {
        idle.append((simulator, "it \(booted(boot, now: now)) and runs no preview process"))
      }
    }
    return idle
  }

  /// Runs the body once the Mac has a free slot, under the Mac's lock, so no two scripts count the same slot as
  /// free, and gives true. With targets, simulators' UDIDs, a slot each, it gives false without a slot or the body
  /// once a listing confirms them booted or booting, read under the lock at every turn: another script may have
  /// booted one meanwhile. It says at once, and then once a minute, what holds the slots, and fails after 30
  /// minutes. DEV_FLOW_SLOT_TIMEOUT and DEV_FLOW_SLOT_REPORT give the two in seconds for the suites, and it asks
  /// again every twelfth of the second. The body gets how many are booted, the limit and the targets to boot. Only
  /// a worktree has simulators of its own to free: the main checkout's are the developer's
  @discardableResult
  static func admit(_ targets: [String], _ ctx: Context, _ body: (Int, Int, [String]) throws -> Void) throws -> Bool {
    let limit = try limit(ctx)
    let timeout = Double(ctx.environment["DEV_FLOW_SLOT_TIMEOUT"] ?? "") ?? 30 * 60
    let report = Double(ctx.environment["DEV_FLOW_SLOT_REPORT"] ?? "") ?? 60
    let takes = "this Mac takes \(limit) booted simulator\(limit == 1 ? "" : "s")"
    let own = ctx.isLinkedWorktree ? Set(SimulatorsCommand.checkoutSimulators(ctx)) : []
    let start = Date()
    var reported: Date?
    var needed = max(1, targets.count)
    // The idle previews this wait tried to shut down, each once, so one that won't shut down isn't tried each turn
    var tried = Set<String>()
    while true {
      var holding = "another script is booting one"
      var remedy = "Note it on the task (./Scripts/task.sh note) and ask the developer"
      if let lock = try lock(ctx) {
        // Released at the end of this turn, after the body when it runs
        defer { close(lock) }
        let state = state(ctx, within: min(30, timeout))
        let missing = targets.filter { target in state.running.contains { $0.udid == target } == false }
        if targets.isEmpty == false, missing.isEmpty {
          return false
        }
        needed = max(1, missing.count)
        if state.complete, state.running.count + needed <= limit {
          if reported != nil {
            Log.duration(
              "The wait for \(needed == 1 ? "a simulator slot" : "\(needed) simulator slots")", since: start,
            )
          }
          try body(state.running.count, limit, missing)
          return true
        }
        // A preview simulator no session has rendered on for an hour frees its slot, and the count runs again
        let previews = state.complete && state.running.contains { $0.name.contains(" (a preview") }
        let idle = previews ? idlePreviews(state.running, ctx, within: min(30, timeout)) : []
        let fresh = idle.filter { tried.insert($0.simulator.udid).inserted }
        for preview in fresh {
          let shutdown = Shell.capture(
            ["xcrun", "simctl", "--set", "previews", "shutdown", preview.simulator.udid], environment: ctx.environment,
            errorOutput: .discard, timeout: 60,
          )
          if shutdown.output.succeeded, shutdown.timedOut == false {
            Log.info(
              "Shut down \(preview.simulator.name), which no session has rendered changed code on for an hour: \(preview.why)"
            )
          } else {
            Log.warning(
              "Couldn't shut down \(preview.simulator.name): xcrun simctl --set previews shutdown \(preview.simulator.udid) failed, so it still holds a slot"
            )
          }
        }
        if fresh.isEmpty == false {
          continue
        }
        let names = state.running.map(\.name).joined(separator: ", ")
        holding =
          state.complete
          ? "these hold them: \(names)"
          : "simctl doesn't list every booted one" + (names.isEmpty ? "" : ", only \(names)")
        // This checkout's own among them, which it can free itself. A listing that isn't whole may hide what
        // else holds a slot, so the developer is still asked
        let mine = state.running.map(\.name).filter(own.contains)
        if mine.isEmpty == false {
          holding +=
            ". ./Scripts/simulators.sh shutdown frees this checkout's own among them, once no check here is using them: \(mine.joined(separator: ", "))"
          if state.complete {
            remedy = "Shut those down and run this again"
          }
        }
      }
      guard Date().timeIntervalSince(start) < timeout else {
        let waited = timeout < 60 ? "\(Int(timeout)) seconds" : "\(Int(timeout / 60)) minutes"
        throw Failure(
          "\(needed == 1 ? "No simulator slot" : "Not \(needed) simulator slots") freed in \(waited): \(takes), and \(holding). \(remedy): never boot one with simctl boot around the limit."
        )
      }

      if reported.map({ Date().timeIntervalSince($0) >= report }) ?? true {
        Log.info(
          "Waiting for \(needed == 1 ? "a free simulator slot" : "\(needed) free simulator slots"): \(takes), and \(holding)"
        )
        reported = Date()
      }
      Thread.sleep(forTimeInterval: report / 12)
    }
  }

  /// Boots the simulators in a free slot each, waiting for them, and gives those it booted: none for one a listing
  /// confirms booted or booting, which needs no slot. It calls `starting` just before simctl, from when the
  /// simulator is the caller's to shut down, however the boot ends. simctl's output is never read through a pipe,
  /// which a helper that outlives it would hold open, and each is stopped after two minutes, so nothing holds the
  /// Mac's lock for longer
  @discardableResult
  static func boot(udids: [String], _ ctx: Context, starting: () -> Void = {}) throws -> [String] {
    var booted: [String] = []
    try admit(udids, ctx) { _, _, missing in
      starting()
      for udid in missing {
        let boot = Shell.stream(
          ["xcrun", "simctl", "boot", udid], environment: ctx.environment, errorOutput: FileHandle.nullDevice,
          timeout: 120,
        )
        guard boot.status == 0, boot.timedOut == false else {
          throw Failure("Couldn't boot the simulator \(udid)")
        }

        booted.append(udid)
      }
    }
    return booted
  }

  /// The Mac's lock, exclusive, beside the build gates' and the test simulators', or nil while another script
  /// holds it. It's never waited on in flock, so a waiter can always say why it waits and stop at its limit. The
  /// system releases it however its holder ends. Its path is what makes two versions of the flow queue together
  static func lock(_ ctx: Context) throws -> Int32? {
    let folder = (Xcode.gateFolder(ctx) as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let lock = open("\(folder)/simulators.lock", O_CREAT | O_RDWR, 0o644)
    guard lock >= 0 else {
      throw Failure("Couldn't open the simulators' lock, \(folder)/simulators.lock")
    }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
      close(lock)
      return nil
    }

    return lock
  }
}
