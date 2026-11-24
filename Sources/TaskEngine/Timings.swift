import Foundation

// MARK: - Timings

/// Where a task's time went, replayed from its events
public struct Timings {
  public var spent: [String: Double]
  public var visits: [String: Int]
  public var total: Double
  public var waiting: Double
  public var reviewRuns: Int
  public var reviewTime: Double
  /// The review runs and their time by what they judged, in that order: a design, a candidate's code, or a visual
  /// candidate's captures, the UI's
  public var reviewKinds: [(kind: String, runs: Int, time: Double)]
  public var checkRuns: Int
  public var checkTime: Double

  /// Seconds since 1970 of a timestamp the engine wrote, "2026-10-26T20:10:00Z"
  public static func seconds(_ timestamp: String) -> Double? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: timestamp)?.timeIntervalSince1970
  }

  /// Seconds as the checklist shows them: 45s, 12m, 2h 14m
  public static func minutes(_ seconds: Double) -> String {
    let whole = Int(seconds.rounded(.down))
    if whole < 60 {
      return "\(whole)s"
    }
    if whole < 3600 {
      return "\(whole / 60)m"
    }
    return "\(whole / 3600)h \(whole % 3600 / 60)m"
  }
}

extension TaskState {
  /// Each event leaves a stage active, or none between stages, or "blocked" while a stage waits on the developer, and
  /// the time until the next event goes to it, up to `end`. A wait flow.sh records at a stop for the developer's answer
  /// counts as "waiting" while it lasts, whatever stage the events leave active meanwhile.
  public func timings(end: Double) -> Timings {
    var stage: String?
    var waiting = false
    var since: Double?
    var spent: [String: Double] = [:]
    var visits: [String: Int] = [:]
    // The stage a block stopped, which returning to is no new visit
    var blockedFrom: String?
    let events = json["events"].elements
    for event in events {
      guard let time = Timings.seconds(event["at"].string ?? "") else {
        continue
      }

      if let active = waiting ? "waiting" : stage, let since {
        spent[active, default: 0] += time - since
      }
      since = time
      if event["event"].string == "wait" {
        waiting = event["status"].string == "start"
        continue
      }
      let next: String? =
        switch event["event"].string ?? "" {
        case "start":
          stages.first?["id"].string

        case "stage":
          switch event["status"].string {
          case "active":
            event["stage"].string
          case "blocked":
            "blocked"
          default:
            nil
          }

        case "classify":
          event["as"].string == "design" ? "S2" : nil

        case "back":
          event["stage"].string

        case "candidate":
          nil

        // A publish that left the PR stage active keeps counting its time there, and a complete one starts the
        // developer's review, whether or not a flow.sh run sets S9 active
        case "published":
          event["complete"].bool == false ? "PR" : "S9"

        default:
          stage
        }
      if let next, next != stage, stage != "blocked" || next != blockedFrom {
        visits[next, default: 0] += 1
      }
      if next == "blocked", stage != "blocked" {
        blockedFrom = stage
      }
      stage = next
    }
    if let active = waiting ? "waiting" : stage, let since {
      spent[active, default: 0] += end - since
    }
    let first = events.first.flatMap { Timings.seconds($0["at"].string ?? "") } ?? end
    var reviewKinds = ["design", "code", "UI"].map { (kind: $0, runs: 0, time: 0.0) }
    for review in reviews {
      for run in review["runs"].elements {
        guard let from = Timings.seconds(run["started"].string ?? ""),
          let to = Timings.seconds(run["finished"].string ?? "")
        else {
          continue
        }

        let kind = review["type"] == "architecture" ? 0 : run["captures"].bool == true ? 2 : 1
        reviewKinds[kind].runs += 1
        reviewKinds[kind].time += to - from
      }
    }
    let checks = json["checks"].elements.compactMap { check -> Double? in
      guard let started = Timings.seconds(check["started"].string ?? ""),
        let at = Timings.seconds(check["at"].string ?? "")
      else {
        return nil
      }

      return at - started
    }
    return Timings(
      spent: spent, visits: visits, total: end - first,
      waiting: (spent["blocked"] ?? 0) + (spent["waiting"] ?? 0)
        + stages.filter { $0["owner"] == "developer" }.compactMap { spent[$0["id"].string ?? ""] }.reduce(0, +),
      reviewRuns: reviewKinds.map(\.runs).reduce(0, +), reviewTime: reviewKinds.map(\.time).reduce(0, +),
      reviewKinds: reviewKinds.filter { $0.runs > 0 }, checkRuns: checks.count, checkTime: checks.reduce(0, +),
    )
  }

  /// The timings as text: the stages in order with their time and visits, then the reviews and the checks, or
  /// one line of it all for the PR's report
  public func timingsText(end: Double, summary: Bool) -> String {
    let timings = timings(end: end)
    let stageLines = stages.compactMap { stage -> (id: String, title: String, spent: Double, visits: Int)? in
      guard let id = stage["id"].string, let spent = timings.spent[id] else {
        return nil
      }

      return (id, stage["title"].string ?? "", spent, timings.visits[id] ?? 1)
    }
    func runs(_ count: Int) -> String {
      if count == 1 {
        "run"
      } else {
        "runs"
      }
    }
    // The review runs by kind, the code review's and the UI review's apart
    let kinds =
      timings.reviewKinds.isEmpty
      ? ""
      : " (\(timings.reviewKinds.map { "\($0.kind) \($0.runs), \(Timings.minutes($0.time))" }.joined(separator: "; ")))"
    if summary {
      return stageLines.map { "\($0.id) \(Timings.minutes($0.spent))" }.joined(separator: ", ")
        + "; \(timings.reviewRuns) review \(runs(timings.reviewRuns)), \(Timings.minutes(timings.reviewTime))\(kinds)"
        + "; \(timings.checkRuns) check \(runs(timings.checkRuns)), \(Timings.minutes(timings.checkTime))"
        + "; \(Timings.minutes(timings.waiting)) waiting on the developer; \(Timings.minutes(timings.total)) since the start"
    }
    var lines = [
      "\(json["task"].string ?? ""): \(Timings.minutes(timings.total)) since the start, \(Timings.minutes(timings.waiting)) waiting on the developer"
    ]
    for stage in stageLines {
      var line =
        "  \(stage.id)\(String(repeating: " ", count: max(4 - stage.id.count, 0)))\(stage.title) · \(Timings.minutes(stage.spent))"
      if stage.visits > 1 {
        line += " · \(stage.visits) visits"
      }
      lines.append(line)
    }
    if let blocked = timings.spent["blocked"] {
      lines.append("  Blocked, waiting on the developer · \(Timings.minutes(blocked))")
    }
    if let waiting = timings.spent["waiting"] {
      lines.append("  Waiting on the developer's answer in the chat · \(Timings.minutes(waiting))")
    }
    lines.append(
      "  Reviews: \(timings.reviewRuns) \(runs(timings.reviewRuns)), \(Timings.minutes(timings.reviewTime))\(kinds) · Checks: \(timings.checkRuns) \(runs(timings.checkRuns)), \(Timings.minutes(timings.checkTime))"
    )
    return lines.joined(separator: "\n")
  }
}
