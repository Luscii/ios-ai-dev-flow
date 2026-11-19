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
      return "nothing to log: \(nothing.replacing(/\.+$/, with: ""))"
    }

    let notes = review["logged"].elements.compactMap(\.string).map { path in
      "[[\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)]]"
    }
    return "logged \(notes.joined(separator: ", "))"
  }

  public var reviewed: Bool {
    entries.contains { $0["kind"] == "review" }
  }

  /// A note's entry: what broke or needed a workaround, or a lesson a skill should carry, at the stage and time
  /// given, as one line of the run's record, each of its lines trimmed and joined. An empty one is refused
  public static func note(_ text: String, stage: String, at: String) throws -> JSON {
    let line = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.isEmpty == false }
      .joined(separator: " ")
    guard line.isEmpty == false else {
      throw TaskError(
        "Say what broke or needed a workaround, or what a skill should have told you: dev task note \"<what happened>\""
      )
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
        "Record the tickets the run's review logged, or that it logged none and what it looked at: dev task run-review --logged <note>, once for each note, or dev task run-review --nothing-to-log --reason <what it looked at>"
      )
    }

    return [
      "kind": "review", "logged": .array(logged.map(JSON.string)),
      "nothing": nothing.isEmpty ? .null : .string(nothing), "at": .string(at),
    ]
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
  var anomalies: [(at: String, what: String)] {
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
        "Step \(step["name"].string ?? "") at \(step["stage"].string ?? "") exited with \(step["exit"].int ?? 0)",
      )
    }
    for event in json["events"].elements {
      let reason = event["reason"].string ?? ""
      if event["event"] == "back", event["stage"] == "S4", event["fixing"].elements.isEmpty {
        add(event["at"], "Back to S4\(event["by"] == "developer" ? ", as the developer asked" : ""): \(reason)")
      } else if event["event"] == "classify", let escape = Self.escapes(ofClassification: event).first {
        add(event["at"], escape)
      } else if event["event"] == "ticket-stop" {
        add(
          event["at"],
          "dev flow stopped at \(event["stage"].string ?? ""): the ticket's note changed (\(event["diff"].string ?? ""))",
        )
      } else if event["event"] == "ticket" {
        add(
          event["at"],
          "The ticket's note changed, taken at \(event["stage"].string ?? "") by \(event["by"].string ?? ""): \(reason) (\(event["diff"].string ?? ""))",
        )
      } else if event["event"] == "ticket-move" {
        add(
          event["at"],
          "The ticket's note moved from \(event["from"].string ?? "") to \(event["to"].string ?? ""): \(reason)",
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
    if let none = json["hook"]["none"].string {
      add(json["created"], "Started with --no-hook: \(none)")
    }
    if ticket == "" {
      let context = json["context"].elements.compactMap(\.string).joined(separator: ", ")
      add(json["created"], "Started with --no-ticket, as a chore with no ticket's gates: \(context)")
    }
    for approval in json["sizeApprovals"].elements {
      add(
        approval["at"],
        "PR_SIZE_OVERRIDE approved \(approval["count"].int ?? 0) counted lines past the \(approval["limit"].int ?? 0)-line limit: \(approval["reason"].string ?? "")",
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
  static func escapes(ofClassification classification: JSON) -> [String] {
    let unchanged = classification["unchanged"].elements.compactMap(\.string)
    return unchanged.isEmpty
      ? []
      : [
        "Classified with --logic-unchanged \(unchanged.joined(separator: ", ")): \(classification["reason"].string ?? "")"
      ]
  }

  /// The reasons an S4 completion passed its gates with
  static func escapes(ofS4 result: JSON) -> [String] {
    var escapes: [String] = []
    if let none = result["tests"]["none"].string {
      let sources = result["tests"]["sources"].elements.compactMap(\.string).joined(separator: ", ")
      escapes.append("S4 completed with --no-tests for \(sources): \(none)")
    }
    if let shared = result["sharedPR"]["reason"].string {
      let paths = result["sharedPR"]["paths"].elements.compactMap(\.string).joined(separator: ", ")
      escapes.append("S4 completed with --shared-pr for \(paths): \(shared)")
    }
    return escapes
  }

  /// The reasons a candidate passed its gates with
  static func escapes(ofCandidate candidate: JSON) -> [String] {
    let id = candidate["id"].int ?? 0
    let ui = candidate["ui"]
    var escapes: [String] = []
    if let what = ui["override"].string {
      escapes.append("Candidate \(id) passed ui.detect with --no-ui-reason: \(what)")
    }
    if let why = ui["previews"]["reason"].string {
      let uncovered = ui["previews"]["uncovered"].elements.compactMap(\.string).joined(separator: ", ")
      escapes.append("Candidate \(id) passed with --no-preview for \(uncovered): \(why)")
    }
    if let why = candidate["changelog"]["reason"].string {
      escapes.append("Candidate \(id) passed with --no-changelog-reason: \(why)")
    }
    if let why = candidate["pages"]["reason"].string {
      escapes.append("Candidate \(id) passed with --no-pages-reason: \(why)")
    }
    return escapes
  }

  /// A run's status, with its reason when it gives one
  private static func outcome(_ run: JSON) -> String {
    let reason = run["reason"].string ?? ""
    return "\(run["status"].string ?? "")\(reason.isEmpty ? "" : ". \(reason)")"
  }
}
