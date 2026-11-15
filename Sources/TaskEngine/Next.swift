import Foundation

extension TaskState {
  /// What the task needs next, and who does it, for flow.sh: a flow step is one flow.sh takes itself, through
  /// task.sh and review.sh, and the session's turn and the developer's stop it, with what to do
  public func next(designSha: String, head: String, tree: String, coverageGiven: Bool, changed: [String]) throws -> JSON
  {
    try next(
      designSha: designSha, head: head, tree: tree, coverageGiven: coverageGiven, changed: changed, uncounted: [],
    )
  }

  /// As next(designSha:head:tree:coverageGiven:changed:), with the paths changed since the last candidate reviewed
  /// that the size leaves out, such as a test a fix adds, which never make its recheck full
  public func next(
    designSha: String, head: String, tree: String, coverageGiven: Bool, changed: [String], uncounted: [String],
  ) throws -> JSON {
    func turn(_ actor: String, _ stage: String?, _ say: String) -> JSON {
      ["actor": .string(actor), "stage": stage.map { .string($0) } ?? .null, "say": .string(say)]
    }
    func step(_ stage: String, _ step: String) -> JSON {
      ["actor": "flow", "stage": .string(stage), "step": .string(step)]
    }
    // A review continues the reviewer session of the last one of its type, while the task has the same reviewer and
    // review command.
    // One whose last two runs failed the same way, or whose last two answers were refused, whatever they named,
    // starts afresh: a resumed reviewer repeats the answer that failed
    func review(_ stage: String, _ type: String) -> JSON {
      var result = step(stage, "review")
      result["type"] = .string(type)
      let last = json["reviews"].elements.last { $0["type"].string == type }
      let runs = last?["runs"].elements.suffix(2) ?? []
      let failed = runs.count == 2 && runs.allSatisfy { $0["status"].string == "failed" }
      let same = runs.first?["reason"] == runs.last?["reason"]
      if let last, failed, same || runs.allSatisfy({ $0["refused"].bool == true }) {
        result["resume"] = .null
        result["afresh"] = .string(
          "review \(last["id"].int ?? 0)'s last two \(same ? "runs failed the same way" : "answers were refused"): \(runs.last?["reason"].string ?? "")"
        )
      } else if let last, last["reviewer"] == json["reviewer"], last["session"] != .null,
        json["reviewCommand"] == .null || last["cli"] == json["reviewCommand"]
      {
        result["resume"] = last["id"]
      } else {
        result["resume"] = .null
      }
      return result
    }

    // What the findings that need action wait on: the developer for a fix beyond the ticket, and the session otherwise
    func fix(_ stage: String) -> JSON {
      let todo = needsAction
      let beyond = todo.filter { $0["inScope"].bool == false && $0["decision"]["kind"].string != "extend" }
      let designStage = isDesignTask ? "S2" : "S1"
      if beyond.isEmpty == false {
        return turn(
          "developer", stage,
          "Fixing \(Self.ids(beyond)) goes beyond the ticket. Ask the developer, and record their answer: task.sh decide <id> <extend|accept|reject> --reason <what the developer decided>",
        )
      }
      let designFindings = todo.filter { $0["route"].string == "design" }
      if designFindings.isEmpty == false {
        return turn(
          "session", stage,
          "\(Self.ids(designFindings)) change the design, so the fix starts from \(designStage): task.sh back \(designStage) --reason <why>",
        )
      }
      return turn(
        "session", stage,
        "Fix \(Self.ids(todo)): task.sh back S4 --reason <why>, then fix them, commit, and complete S4. A Medium one can go to the developer instead: task.sh decide <id> accept --reason <what the developer decided>",
      )
    }

    // A tree S4's rules didn't see, as a commit after S4 gives, or a task 2.2.0 took past S4 with none, goes back
    // through them: the flow returns to S4 and completes it on this commit, keeping the reasons that still cover it
    func unseen() throws -> JSON? {
      guard try stage("S4")["tree"].string != tree else {
        return nil
      }

      var result = step("S4", "back")
      result["reason"] = .string("its rules haven't seen \(head.prefix(7))'s tree")
      return result
    }

    let design = design
    let candidate = lastCandidate
    let blocked = stages.first { $0["status"].string == "blocked" }
    let active = stages.first { $0["status"].string == "active" }
    let pending = stages.first { $0["status"].string == "pending" }
    var missing: [String] = []
    if isDesignTask {
      let approved = json["approvals"].elements.filter { $0["design"] == design["version"] }.compactMap {
        $0["risk"].string
      }
      missing = classifiedRisks.filter { config["risks"][$0]["approval"] != .null && approved.contains($0) == false }
    }
    let pr = json["pr"]
    // The PR to open, while the task has none: at the PR stage's turn, or after a first publish that stopped
    let open = "publish.sh --title <title> --body <the filled-in PR template> [--screenshot <capture id>]..."
    let opening = turn("session", "PR", "Open the PR: \(open)")

    guard isTicket else {
      return turn("session", nil, "A release works its S11–S12 with task.sh --release <version>, not flow.sh")
    }

    if let blocked {
      let id = blocked["id"].string ?? ""
      if let review = blocked["asks"]["review"].int {
        return turn(
          "developer", id,
          "\(id) is blocked: \(blocked["reason"].string ?? ""). Once the developer answers, record their answer, which sets \(id) active again: task.sh answer \(review) --reason <what the developer answered>. Then run flow.sh",
        )
      }
      if blocked["capped"] == true {
        return turn(
          "developer", id,
          "\(id) is blocked: \(blocked["reason"].string ?? ""). Ask the developer, and record what they decide, which sets \(id) active again: \(Self.roundCap). Then run flow.sh",
        )
      }
      return turn(
        "developer", id,
        "\(id) is blocked: \(blocked["reason"].string ?? ""). Once the developer answers, record it, set \(id) active again (task.sh stage \(id) active), and run flow.sh",
      )
    }
    guard let active else {
      guard let pending else {
        return turn("developer", nil, "Every stage is done")
      }

      let id = pending["id"].string ?? ""
      if id == "PR", pr != .null {
        return turn(
          "session", "PR",
          "Update PR #\(pr["number"].int ?? 0) with the candidate: publish.sh [--screenshot <capture id>]...",
        )
      }
      if id == "PR" {
        return opening
      }
      if id == "S10" {
        return turn("developer", "S10", "Only the developer merges PR #\(pr["number"].int ?? 0)")
      }
      if id == "S4", missing.isEmpty == false {
        let approvals = missing.compactMap { config["risks"][$0]["approval"].string }.joined(separator: "; ")
        return turn(
          "developer", "S4",
          "\(approvals), for design v\(design["version"].int ?? 0). Ask the developer, then: task.sh approve \(missing[0]) --reason <what the developer approved, and where>",
        )
      }
      return step(id, "activate")
    }

    switch active["id"].string ?? "" {
    case "S1":
      return turn(
        "session", "S1",
        "Classify the task from its ticket: task.sh classify <routine|design> [--risk <kind>]... --reason <why>",
      )

    case "S2":
      // S3's rounds, as S7's: past those the developer allows, the next revision is theirs to grant
      if let cap = designCap {
        return turn(
          "developer", "S2",
          "\(cap). Ask the developer for another round, and record it: task.sh decide round --reason <what the developer decided>",
        )
      }
      // A design sent back goes on as it is once the developer decided each finding that blocked it
      if design != .null, design["sha"].string == designSha, resolvedSendBack {
        return step("S2", "complete")
      }
      // S2 hands its design to review once one is recorded after S2 last became active, so a design sent back,
      // or one a fix returns to, waits for its revision
      let events = json["events"].elements
      let since = events.lastIndex { event in
        let kind = event["event"].string ?? ""
        if kind == "classify", event["as"].string == "design" {
          return true
        }
        return (kind == "back" || kind == "stage") && event["stage"].string == "S2"
          && (event["status"].string ?? "active") == "active"
      }
      let recorded = events[((since ?? -1) + 1)...].contains { $0["event"].string == "design" }
      if design != .null, design["sha"].string == designSha, recorded {
        return step("S2", "complete")
      }
      return turn(
        "session", "S2",
        "Write the technical design, answering the S2 checklist in Docs/development-process.md (isolation contracts, state lifetime, injected failures), and record it once it is ready for review: task.sh design <file>",
      )

    case "S3":
      let verdict = designVerdict
      let record = verdict.review
      if design["sha"].string != designSha {
        return turn(
          "session", "S3",
          "\(design["file"].string ?? "") changed after design v\(design["version"].int ?? 0) was recorded. Record it again from S2: task.sh back S2 --reason <why>",
        )
      }
      if record == .null || record["outcome"].string == "needs-input" {
        return review("S3", "architecture")
      }
      // Past the rounds the developer allows, a Medium finding is theirs too: another round, or their decision, on
      // each finding of a review this version recorded, or on the risk of one an earlier version did
      let decided = record["findings"].bool == true
      if verdict.medium > 0, let cap = designCap {
        let decision =
          decided
          ? "their decision on each finding, task.sh decide <id> <accept|reject> --reason <what the developer decided>"
          : "their acceptance of the risk, task.sh stage S3 completed --reason <what the developer decided>"
        return turn(
          "developer", "S3",
          "\(cap). Ask the developer: another round, task.sh decide round --reason <what the developer decided>, or \(decision)",
        )
      }
      if verdict.medium > 0, decided {
        return turn(
          "session", "S3",
          "Review \(record["id"].int ?? 0) has Medium findings, \(Self.ids(designNeedsAction)). Revise the design: task.sh back S2 --reason <why>. They can go to the developer instead: task.sh decide <id> accept --reason <what the developer decided>",
        )
      }
      if verdict.medium > 0 {
        return turn(
          "session", "S3",
          "Review \(record["id"].int ?? 0) has Medium findings. Revise the design: task.sh back S2 --reason <why>. They can go to the developer instead: task.sh stage S3 completed --reason <what the developer decided>",
        )
      }
      return step("S3", "complete")

    case "S4":
      return turn(
        "session", "S4",
        "Implement the ticket with its tests, commit, and complete S4: task.sh stage S4 completed [--no-tests --reason <why the change needs none>]",
      )

    case "S5":
      if head == "dirty" {
        return turn("session", "S5", "Commit the changes, so the checks cover a commit")
      }
      if let back = try unseen() {
        return back
      }
      let missingChecks = try unchecked(head)
      if missingChecks.isEmpty == false {
        var result = step("S5", "check")
        result["checks"] = .array(missingChecks.map { .string($0) })
        return result
      }
      return step("S5", "complete")

    case "S6":
      // A commit after the checks passed, such as a note added at S6, is the commit the candidate would be, so
      // the task returns to S4 and completes it on that commit, and the checks run again
      if head != "dirty", try unchecked(head).isEmpty == false {
        let checked = json["checks"].elements.last?["commit"].string ?? ""
        var result = step("S4", "back")
        result["reason"] = .string(
          checked == head
            ? "A check didn't pass on \(head.prefix(7)) after S5 completed on it"
            : "HEAD moved to \(head.prefix(7)) after the checks passed on \(checked.prefix(7))"
        )
        return result
      }
      if head != "dirty", let back = try unseen() {
        return back
      }
      return turn(
        "session", "S6",
        "Record the candidate: task.sh candidate, which takes verify-ui's captures and those kept with evidence.sh add <preview|simulator> <image>... --caption <what it shows>. When nothing a screen shows changed: task.sh candidate --no-ui --reason <why>, plus --no-ui-reason <what keeps every screen the same> if the changes match ui.detect",
      )

    case "S7":
      let record = try stage("S7")["review"]
      // The coverage a run of this candidate saved, so a recheck that stopped resumes without asking again: a run
      // started since it was recorded, as one of an earlier candidate on its commit is that candidate's
      let saved =
        json["reviews"]
        .elements
        .filter { $0["type"].string == "code" }
        .flatMap { $0["runs"].elements }
        .filter {
          $0["candidate"] == candidate["commit"] && $0["coverage"] != .null
            && ($0["started"].string ?? "") >= (candidate["at"].string ?? "")
        }
        .last?["coverage"] ?? .null
      let reviewed = json["reviewed"].elements
      // A change of the ticket's note no review has had yet passes neither way below: the reviewer reads it first
      let ticket = json["ticketPending"]
      // The change the developer asked for, exactly as asked, passes without the reviewer
      if ticket == .null, candidate["directed"] != .null, record == .null || record["commit"] != candidate["commit"] {
        return blocking.isEmpty ? step("S7", "complete") : fix("S7")
      }
      // A change of the ticket's note taken while the review's findings need action goes to their fix first, whose
      // review reads it
      if record != .null, record["commit"] == candidate["commit"], (record["questions"].int ?? 0) == 0,
        ticket == .null || needsAction.isEmpty == false
      {
        return blocking.isEmpty && ticket == .null ? step("S7", "complete") : fix("S7")
      }
      var result = review("S7", "code")
      // The coverage the session gave flow.sh, on this run or on one that stopped before the review
      if json["givenCoverage"] != .null {
        result["coverage"] = json["givenCoverage"]
      } else if ticket != .null, reviewed.last == candidate["id"], coverageGiven == false {
        result["coverage"] = [
          "scope": "targeted",
          "reason": .string(
            "The ticket's note changed after candidate \(candidate["id"].int ?? 0)'s review, taken at \(ticket["stage"].string ?? "") by \(ticket["by"].string ?? ""): \(ticket["reason"].string ?? "")"
          ),
        ]
      } else if reviewed.isEmpty == false, reviewed.last != candidate["id"], coverageGiven == false, saved == .null {
        let last = json["candidates"].elements.first { $0["id"] == reviewed.last } ?? .null
        // What the size leaves out, such as a test a fix adds, never makes it full
        let counted = changed.filter { uncounted.contains($0) == false }
        if last["commit"] == candidate["commit"] {
          let reason = "Candidate \(candidate["id"].int ?? 0) is candidate \(last["id"].int ?? 0)'s commit"
          result["coverage"] = ["scope": "targeted", "reason": .string("\(reason), so its code didn't change")]
        } else if counted.isEmpty, changed.isEmpty == false {
          let paths = changed.joined(separator: ", ")
          result["coverage"] = [
            "scope": "targeted", "reason": .string("The fix changes only what the size leaves out: \(paths)"),
          ]
        } else {
          result["coverage"] = defaultCoverage(changed: counted)
        }
      } else {
        result["coverage"] = saved
      }
      return result

    case "S8":
      return needsAction.isEmpty ? step("S8", "complete") : fix("S8")

    case "PR":
      // A push git refused published nothing, and another run of publish.sh is refused the same way until its cause
      // is taken care of
      let pushed = json["events"].elements.last { $0["event"].isIn("published", "push-refused") }
      if pushed?["event"] == "push-refused", pushed?["candidate"] == candidate["id"] {
        return turn(
          "session", "PR",
          "git refused publish.sh's push of candidate \(candidate["id"].int ?? 0), so nothing was published. A push refused as stale means origin's \(json["branch"].string ?? "branch") has commits this worktree doesn't, such as one the developer added on GitHub: ask the developer, then take them in, git pull --rebase origin \(json["branch"].string ?? "<branch>"), and go through the flow again. Otherwise, once git can push, \(pr == .null ? "open the PR: \(open)" : "run publish.sh again")",
        )
      }
      if pr == .null {
        return opening
      }
      return turn(
        "session", "PR",
        "PR #\(pr["number"].int ?? 0) is published, but not all of it. Run publish.sh again to update it",
      )

    case "S9":
      return turn(
        "developer", "S9",
        "The developer reviews PR #\(pr["number"].int ?? 0), \(pr["url"].string ?? ""); only they merge. A change they ask for, exactly as asked: task.sh back S4 --by developer --reason <what they asked>, whose candidate passes S7 without a review. One that goes further: task.sh back S4 --reason <why>",
      )

    case let id:
      return turn("developer", id, "Only the developer works \(id)")
    }
  }

  /// What a recheck covers unless the session says: targeted when the fix changes only files the findings
  /// name, each file of a location that names several, which gets the earlier findings and the changes since the
  /// last candidate reviewed, and full otherwise
  public func defaultCoverage(changed: [String]) -> JSON {
    let locations: [Substring] = json["findings"].elements.flatMap { finding in
      (finding["location"].string ?? "").split { $0 == ";" || $0 == "," }
    }
    let named = locations.compactMap { location -> String? in
      location.trimmingCharacters(in: .whitespaces).split(separator: ":", maxSplits: 1).first.map(String.init)
    }
    .filter { $0.isEmpty == false }
    let beyond = changed.filter { path in named.contains { path == $0 || path.hasSuffix("/" + $0) } == false }
    if changed.isEmpty == false, beyond.isEmpty {
      return [
        "scope": "targeted",
        "reason": .string("The fix changes only files the findings name: \(changed.joined(separator: ", "))"),
      ]
    }
    if changed.isEmpty {
      return ["scope": "full", "reason": "The changes since the last candidate reviewed are unknown"]
    }
    return [
      "scope": "full",
      "reason": .string("The fix changes files the findings do not name: \(beyond.joined(separator: ", "))"),
    ]
  }
}
