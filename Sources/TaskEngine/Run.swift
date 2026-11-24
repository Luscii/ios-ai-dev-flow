import Foundation

// MARK: - RunLog

/// A run's own log, kept apart from the task's state so that no command saving a copy of the state it loaded earlier
/// writes over it: the session's notes, the agents' hook's denials and the run review's outcome, an entry per line,
/// which task.sh and the hook only ever append. The engine makes and checks each entry; DevFlow reads and appends
/// the file.
public struct RunLog: Equatable {
  // MARK: Lifecycle

  public init(entries: [JSON]) {
    self.entries = entries
  }

  // MARK: Public

  /// The entries, oldest first
  public let entries: [JSON]

  /// The run review's outcome: the tickets it logged, as wikilinks to their notes, nothing to log with what it looked
  /// at, or not reviewed. The first review counts
  public var outcome: String {
    guard let review = entries.first(where: { $0["kind"] == "review" }) else {
      return "not reviewed"
    }

    if let nothing = review["nothing"].string {
      return "nothing to log: \(nothing)"
    }

    return "logged \(review["logged"].elements.compactMap(\.string).map(Self.link).joined(separator: ", "))"
  }

  public var reviewed: Bool {
    entries.contains { $0["kind"] == "review" }
  }

  /// A note's entry: what broke, needed a workaround or showed a skill gap, at the stage and time given, as one line
  /// of the run's record, each of its lines trimmed and joined. An empty one is refused
  public static func note(_ text: String, stage: String, at: String) throws -> JSON {
    let line = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.isEmpty == false }
      .joined(separator: " ")
    guard line.isEmpty == false else {
      throw TaskError("Say what broke, needed a workaround or showed a skill gap: task.sh note \"<what happened>\"")
    }

    return ["kind": "note", "text": .string(line), "stage": .string(stage), "at": .string(at)]
  }

  /// A denial's entry: the call's first line, cut at 200 characters, and marked cut when it's longer or has more
  /// lines, with the hook's reason
  public static func denial(command: String, reason: String, stage: String, at: String) -> JSON {
    let call = command.trimmingCharacters(in: .whitespacesAndNewlines)
    let first = call.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    return [
      "kind": "denial", "command": .string(first.count > 200 || first != call ? "\(first.prefix(200))…" : first),
      "reason": .string(reason), "stage": .string(stage), "at": .string(at),
    ]
  }

  /// The review's entry, once per run: the tickets it logged, by their notes, or none, with what it looked at
  public func review(logged: [String], nothing: String, at: String) throws -> JSON {
    if reviewed {
      throw TaskError("The run's review is recorded already: \(outcome)")
    }
    if logged.isEmpty == nothing.isEmpty {
      throw TaskError(
        "Record the tickets the run's review logged, or that it logged none and what it looked at: task.sh run-review --logged <note>, once for each note, or task.sh run-review --nothing-to-log --reason <what it looked at>"
      )
    }

    return [
      "kind": "review", "logged": .array(logged.map(JSON.string)),
      "nothing": nothing.isEmpty ? .null : .string(nothing), "at": .string(at),
    ]
  }

  // MARK: Internal

  /// A note as a wikilink gives it: its file's name without its extension
  static func link(_ path: String) -> String {
    "[[\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)]]"
  }
}

extension TaskState {
  // MARK: The run's review

  /// The stage the task is at: the active or blocked one, or else the first pending one, or else the last
  public var currentStage: String {
    let stage =
      stages.first { $0["status"].isIn("active", "blocked") } ?? stages.first { $0["status"] == "pending" }
      ?? stages.last
    return stage?["id"].string ?? ""
  }

  /// The open findings the developer accepted, of the code's review and the design's, as right but not fixed here,
  /// which the run's review offers the developer to log
  public var accepted: [JSON] {
    (openFindings + openDesignFindings).filter { $0["decision"]["kind"] == "accept" }
  }

  /// The Low findings the run leaves open with no decision that settles them, of the code's review and the design's,
  /// which the run's review offers the developer
  public var waitingLows: [JSON] {
    (openFindings + openDesignFindings).filter { $0["severity"].string == "Low" && Self.settled($0) == false }
  }

  /// The findings the run leaves, one line each, for the run's review: each accepted one with what the developer said,
  /// and each waiting Low with its remedy
  public func leftFindings() -> [String] {
    let lead = { (finding: JSON) in
      "\(finding["id"].string ?? "") \(finding["severity"].string ?? "") \(finding["part"].string ?? "") · \(finding["location"].string ?? "")"
    }
    return accepted.map { "\(lead($0)) · accepted by the developer: \($0["decision"]["reason"].string ?? "")" }
      + waitingLows.map { "\(lead($0)) · left unfixed: \($0["remedy"].string ?? "")" }
  }

  /// The run's notes and the hook's denials from its log, with the anomalies the task's record shows, oldest first,
  /// one line each with its time, for the run's review
  public func runRecord(_ log: RunLog) -> [String] {
    let logged = log.entries.compactMap { entry -> (at: String, what: String)? in
      let at = entry["at"].string ?? ""
      let stage = entry["stage"].string ?? ""
      switch entry["kind"].string {
      case "note":
        return (at, "Note at \(stage): \(entry["text"].string ?? "")")

      case "denial":
        return (
          at, "The agents' hook denied \(entry["command"].string ?? "") at \(stage): \(entry["reason"].string ?? "")",
        )

      default:
        return nil
      }
    }
    return (logged + anomalies)
      .enumerated()
      .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
      .map { "\($0.element.at) · \($0.element.what)" }
  }

  /// What the task's record shows went wrong, or passed a gate by a reason, each with its time: the checks that
  /// didn't pass, the review runs that didn't answer, the steps that failed, the returns to S4 that fixed no finding,
  /// and every reason given to pass a gate. Read from the record as it is, so nothing is kept twice
  internal var anomalies: [(at: String, what: String)] {
    var found = [(at: String, what: String)]()
    func add(_ at: JSON, _ what: String) {
      found.append((at.string ?? "", what))
    }
    for check in json["checks"].elements where check["status"] != "passed" {
      let commit = (check["commit"].string ?? "").prefix(7)
      add(check["at"], "Check \(check["name"].string ?? "") on \(commit): \(Self.outcome(check))")
    }
    for review in reviews {
      // A run still running once the run is reviewed ended without recording how, as one killed does
      for run in review["runs"].elements where run["status"].isIn("failed", "interrupted", "running") {
        let which = "Review \(review["id"].int ?? 0) (\(review["type"].string ?? "")) run \(run["run"].int ?? 0)"
        let what = run["status"] == "running" ? "never finished, as when its process is killed" : Self.outcome(run)
        add(run["finished"] == .null ? run["started"] : run["finished"], "\(which): \(what)")
      }
    }
    for step in json["steps"].elements where step["status"] == "failed" {
      add(
        step["at"],
        "Step \(step["name"].string ?? "") at \(step["stage"].string ?? "") \(step["reason"].string ?? "exited with \(step["exit"].int ?? 0)")",
      )
    }
    for event in json["events"].elements {
      let reason = event["reason"].string ?? ""
      if event["event"] == "back", event["by"] == "developer" {
        add(event["at"], "Back to \(event["stage"].string ?? ""), as the developer asked: \(reason)")
      } else if event["event"] == "back", event["stage"] == "S4", event["fixing"].elements.isEmpty {
        add(event["at"], "Back to S4: \(reason)")
      } else if event["event"] == "classify", let escape = Self.escapes(ofClassification: event).first {
        add(event["at"], escape)
      } else if event["event"] == "ticket" {
        add(
          event["at"],
          "The ticket's note changed, taken at \(event["stage"].string ?? "") by \(event["by"].string ?? ""): \(reason) (\(event["diff"].string ?? ""))",
        )
      } else if event["event"] == "ticket-move" {
        add(
          event["at"],
          "The ticket's note moved from \(event["from"].string ?? "") to \(event["to"].string ?? "")",
        )
      }
    }
    // Each of S4's escapes once: the flow's own return to S4 completes it again with the reason that still covers it
    for result in (try? stage("S4")).map({ $0["history"].elements + [$0] }) ?? [] {
      for escape in Self.escapes(ofS4: result) where found.contains(where: { $0.what == escape }) == false {
        add(result["at"], escape)
      }
    }
    // S7 skipped, on the developer's reason
    for result in (try? stage("S7")).map({ $0["history"].elements + [$0] }) ?? [] where result["status"] == "skipped" {
      add(result["at"], "S7 skipped: \(result["reason"].string ?? "")")
    }
    for approval in json["sizeApprovals"].elements {
      add(
        approval["at"],
        "pr-size.sh --up-to approved a size up to \(approval["count"].int ?? 0) lines, past the \(approval["limit"].int ?? 0)-line limit: \(approval["reason"].string ?? "")",
      )
    }
    for candidate in json["candidates"].elements {
      for escape in Self.escapes(ofCandidate: candidate) {
        add(candidate["at"], escape)
      }
    }
    return found
  }

  /// The reasons that passed the gates behind the last candidate, the classification's, its S4 completion's and its
  /// own, as the run's record words them, for the PR's report, which shows them for a candidate no reviewer read too
  public var lastEscapes: [String] {
    Self.escapes(ofClassification: json["classification"]) + ((try? stage("S4")).map(Self.escapes(ofS4:)) ?? [])
      + Self.escapes(ofCandidate: lastCandidate)
  }

  /// The reason a classification passed S4's risk gate with: the risks whose paths the changes touch with their logic
  /// unchanged
  internal static func escapes(ofClassification classification: JSON) -> [String] {
    let unchanged = classification["unchanged"].elements.compactMap(\.string)
    return unchanged.isEmpty
      ? []
      : [
        "Classified with --logic-unchanged \(unchanged.joined(separator: ", ")): \(classification["reason"].string ?? "")"
      ]
  }

  /// The reasons an S4 completion passed its gates with
  internal static func escapes(ofS4 result: JSON) -> [String] {
    var escapes: [String] = []
    if let none = result["tests"]["none"].string {
      let sources = result["tests"]["sources"].elements.compactMap(\.string).joined(separator: ", ")
      escapes.append("S4 completed with --no-tests for \(sources): \(none)")
    }
    return escapes
  }

  /// The reasons a candidate passed its gates with
  internal static func escapes(ofCandidate candidate: JSON) -> [String] {
    let id = candidate["id"].int ?? 0
    let ui = candidate["ui"]
    var escapes: [String] = []
    if let what = ui["override"].string {
      escapes.append("Candidate \(id) passed ui.detect with --no-ui-reason: \(what)")
    }
    return escapes
  }

  /// A run's status, with its reason when it gives one
  private static func outcome(_ run: JSON) -> String {
    let reason = run["reason"].string ?? ""
    return "\(run["status"].string ?? "")\(reason.isEmpty ? "" : ". \(reason)")"
  }
}
