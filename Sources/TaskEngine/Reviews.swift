import Foundation

extension TaskState {
  // MARK: Reviews, as the review command records them

  /// Starts a review of the task: its record, with the reviewer that runs it, its command-line tool, and
  /// Claude's session id, taken up front so even an interrupted review can be resumed. Codex names its session
  /// once it starts.
  public mutating func startReview(id: Int, type: String, reviewer: JSON, cli: String, session: String?) {
    json["reviews"].append([
      "id": .int(id), "type": .string(type), "reviewer": reviewer, "cli": .string(cli),
      "session": session.map { .string($0) } ?? .null, "started": .string(now), "runs": [],
    ])
  }

  /// A run of the review starts, on the commit the worktree holds
  public mutating func startRun(
    reviewID: Int, run: Int, candidate: String, design: JSON, handoff: String, result: String, log: String,
    coverage: JSON,
  ) {
    let stamp = now
    updateReview(reviewID) { review in
      review["runs"].append([
        "run": .int(run), "candidate": .string(candidate), "started": .string(stamp), "status": "running",
        "design": design["version"], "handoff": .string(handoff), "result": .string(result), "log": .string(log),
        "coverage": coverage,
      ])
    }
    // The coverage the session gave is this run's to take
    if review(reviewID)["type"] == "code" {
      json["givenCoverage"] = .null
    }
  }

  /// The revision of the ticket's change the run's handoff listed, read with the handoff, which the run's answer
  /// clears: a change taken after the handoff was written waits for the next review
  public mutating func recordRunTicket(reviewID: Int, run: Int, revision: JSON) {
    updateReview(reviewID) { review in
      var runs = review["runs"].elements
      if let index = runs.lastIndex(where: { $0["run"].int == run }) {
        runs[index]["ticket"] = revision
      }
      review["runs"] = .array(runs)
    }
  }

  /// How the review's last run ended, and the reviewer's session to resume: the one the run named, or for a
  /// Claude review whose runs never reached the model, as on an expired login, none
  public mutating func finishRun(reviewID: Int, status: String, reason: String, reached: Bool, session: String) {
    let last = review(reviewID)["runs"].elements.last?["run"].int ?? 0
    finishRun(reviewID: reviewID, run: last, status: status, reason: reason, reached: reached, session: session)
  }

  /// How the run given ended, not the review's last one, which another review.sh may have started since
  public mutating func finishRun(
    reviewID: Int, run: Int, status: String, reason: String, reached: Bool, session: String,
  ) {
    let stamp = now
    updateReview(reviewID) { review in
      var runs = review["runs"].elements
      if let index = runs.lastIndex(where: { $0["run"].int == run }) {
        runs[index].merge([
          "status": .string(status), "reason": .string(reason), "finished": .string(stamp), "reached": .bool(reached),
        ])
      }
      review["runs"] = .array(runs)
      if session.isEmpty == false {
        review["session"] = .string(session)
      } else if review["cli"].string != "codex", runs.contains(where: { $0["reached"].bool == true }) == false {
        review["session"] = .null
      }
    }
  }

  /// The run whose answer the flow refused, as one not in its schema's shape or that loses an earlier finding: two
  /// in a row start a fresh review, whatever their refusals name
  public mutating func refuseAnswer(reviewID: Int, run: Int) {
    updateReview(reviewID) { review in
      var runs = review["runs"].elements
      if let index = runs.lastIndex(where: { $0["run"].int == run }) {
        runs[index]["refused"] = true
      }
      review["runs"] = .array(runs)
    }
  }

  /// Records an architecture review's answer on S3, with its findings, which keep their ids across rechecks as a code
  /// review's do, and returns its outcome: changes-required while a Critical or High one needs action, which returns
  /// the task to S2; needs-input while the answer asks the developer; and accepted otherwise
  public mutating func recordArchitectureReview(reviewID: Int, run: Int, design: JSON, answer: JSON) throws -> String {
    let s3 = try position("S3")
    // Only while S3 is active: a return to S2 during the review leaves it
    guard stages[s3]["status"] == "active" else {
      throw TaskError(
        "S3 isn't active, so review \(reviewID) run \(run)'s answer, which came after the task left S3, isn't recorded: the review runs again once S3 is active"
      )
    }

    // Only review.sh's own run, still running, of the design recorded now: a design recorded again during the
    // review is one its answer doesn't cover
    let current = review(reviewID)["runs"].elements.last ?? .null
    guard current["run"].int == run, current["status"] == "running", design["version"] == self.design["version"],
      design["sha"] == self.design["sha"]
    else {
      throw TaskError(
        "Review \(reviewID) run \(run) isn't the architecture review running on design v\(self.design["version"].int ?? 0), so its answer isn't recorded: the review runs again on that design"
      )
    }

    try merge(
      answer, into: "designFindings", parts: ["design"], reviewID: reviewID, run: run, unit: design["version"],
      fixing: [],
    )
    let todo = designNeedsAction
    let blocking = todo.filter { $0["severity"].isIn("Critical", "High") }
    let outcome =
      blocking.isEmpty ? (answer["questions"].elements.isEmpty ? "accepted" : "needs-input") : "changes-required"
    update(stage: s3) { stage in
      stage["review"] = [
        "id": .int(reviewID), "run": .int(run), "design": design["version"], "sha": design["sha"],
        "outcome": .string(outcome), "medium": .int(todo.count(where: { $0["severity"].string == "Medium" })),
        "findings": true,
      ]
    }
    // The send-back is the one return after which S2 completes on the same design, once the developer decides each
    // finding that blocked it
    if outcome == "changes-required" {
      let version = "design v\(design["version"].int ?? 0)"
      try back(to: "S2", reason: "Architecture review \(reviewID) sent \(version) back", fixes: [], by: "")
      json["designSentBack"] = [
        "review": .int(reviewID), "design": design["version"], "sha": design["sha"],
        "findings": .array(blocking.map { $0["id"] }),
      ]
    }
    return outcome
  }

  /// The ticket note the task started with: its path, "" for a chore with none, or nil for a task started
  /// without saying, before 1.2.0
  public var ticket: String? {
    json["ticket"].string
  }

  public mutating func recordTicket(_ path: String) {
    json["ticket"] = .string(path)
  }

  /// The ticket's note as the task takes it, by the hash of its scope. A change taken gets the next revision,
  /// pending until a code review hands it off, which S7 and the final gate wait for, and its event with its diff
  public mutating func recordTicketScope(_ sha: String, change: (by: String, reason: String, diff: String)?) {
    json["ticketSha"] = .string(sha)
    guard let change else {
      return
    }

    let revision = (json["ticketRevision"].int ?? 0) + 1
    json["ticketRevision"] = .int(revision)
    let taken: [String: JSON] = [
      "revision": .int(revision), "stage": .string(currentStage), "by": .string(change.by),
      "reason": .string(change.reason), "diff": .string(change.diff),
    ]
    json["ticketPending"] = .object(taken.merging(["at": .string(now)]) { $1 })
    record(event: taken.merging(["event": "ticket"]) { $1 })
  }

  /// flow.sh's stop on the ticket's note changed to the version that hash names, with its diff, once per change: from
  /// the version the task took, to that one
  public mutating func recordTicketStop(sha: String, diff: String) {
    let from = json["ticketSha"]
    if json["events"].elements.contains(where: {
      $0["event"] == "ticket-stop" && $0["sha"].string == sha && $0["from"] == from
    }) == false {
      record(event: [
        "event": "ticket-stop", "stage": .string(currentStage), "sha": .string(sha), "from": from,
        "diff": .string(diff),
      ])
    }
  }

  /// The ticket's note moved or renamed in the vault: the task and its reviews read it at its new path, with no change
  /// of its text taken. Its event, with where it was, is for every handoff and the run's review
  public mutating func moveTicket(to path: String, reason: String) {
    let from = json["ticket"]
    json["ticket"] = .string(path)
    json["context"] = .array(json["context"].elements.map { $0 == from ? .string(path) : $0 })
    record(event: ["event": "ticket-move", "from": from, "to": .string(path), "reason": .string(reason)])
  }

  /// The context files kept with the task, which every review gets
  public mutating func addContext(_ files: [String]) {
    let all = Set(json["context"].elements.compactMap(\.string) + files).sorted()
    json["context"] = .array(all.map { .string($0) })
  }

  public var reviews: [JSON] {
    json["reviews"].elements
  }

  public func review(_ id: Int) -> JSON {
    reviews.first { $0["id"].int == id } ?? .null
  }

  private mutating func updateReview(_ id: Int, _ change: (inout JSON) -> Void) {
    json["reviews"] = .array(
      reviews.map { review in
        guard review["id"].int == id else {
          return review
        }

        var review = review
        change(&review)
        return review
      }
    )
  }
}
