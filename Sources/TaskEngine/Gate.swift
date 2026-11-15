import Foundation

extension TaskState {
  /// What a ticket's stage needs before it takes a status: S1 completes by classifying, only a routine
  /// classification skips S2–S3, and S4 needs the design that S3 accepted, with the approvals its risks need, and
  /// completes with a test for a change to Swift outside tests, or the session's reason for none, and with
  /// changes only on the paths a detected risk's own PR may touch, or the session's reason for the others.
  /// S5 needs every check passed on the commit the worktree holds (`head`, or "dirty" when it has changes), S6
  /// completes by recording the candidate, and S7 by a review of that candidate with nothing blocking, or
  /// the change the developer asked for. S8, the final gate, needs that review, checks, and material to still cover
  /// the worktree, and no finding to need action. The PR opens or updates only while S8 still passes, and
  /// completes by publishing the candidate. S5 needs the tree S4 completed on (`tree`), as the candidate does. A
  /// ticket's stages go in order: each takes a status once every stage before it is completed, or skipped as the
  /// flow skips them, S2–S3 by a routine classification and S7 by the developer's decision, the only skip a stage
  /// takes. S10's completion, the merge merged.sh checks, is exempt. A release's stages go in order too, and its
  /// validation, S11, is never skipped.
  public func gate(
    _ id: String, _ status: String, reason: String, designSha: String, detected: [String], head: String,
    material: [String], tree: String = "", untested: [String] = [], noTests: String = "", changed: [String] = [],
    sharedPR: String = "",
  ) throws {
    guard isTicket else {
      if id == "S11", status == "skipped" {
        throw TaskError(
          "S11 validates what the release ships, so it isn't skipped: complete it, task.sh stage S11 completed --release <version>, which runs validate-release first"
        )
      }
      if let open = try stages[..<position(id)].first(where: { $0["status"] != "completed" }) {
        throw TaskError(
          "\(open["id"].string ?? "") is \(open["status"].string ?? "pending"), before \(id): a release's stages go in order, so complete \(open["id"].string ?? "") first: task.sh stage \(open["id"].string ?? "") completed --release <version>"
        )
      }
      return
    }

    switch (id, status) {
    case ("S1", "completed"),
      ("S1", "skipped"):
      throw TaskError("Complete S1 by classifying the task: task.sh classify <routine|design> --reason <why>")

    case ("S2", "skipped"),
      ("S3", "skipped"):
      throw TaskError(
        "Only a routine classification skips \(id): task.sh back S1 --reason <why>, then task.sh classify routine"
      )

    case (_, "skipped") where id != "S7":
      throw TaskError(
        "\(id) isn't skipped: a ticket skips only S2 and S3, by a routine classification, and S7, by the developer's decision. Complete \(id) through its gate: flow.sh names its step"
      )

    case ("S2", "completed"):
      try currentDesign(sha: designSha)
      let sentBack = try stage("S3")["history"].elements.contains {
        $0["review"]["sha"] == design["sha"] && $0["review"]["outcome"].string == "changes-required"
      }
      // A design sent back goes on as it is only on the developer's decision on each finding that blocked it
      if sentBack, resolvedSendBack == false {
        let sent = json["designSentBack"]
        let decidable = sent["design"] == design["version"] && sent["sha"] == design["sha"]
        throw TaskError(
          "Review sent design v\(design["version"].int ?? 0) back. Revise it, and record it again: task.sh design <file>\(decidable ? ". Or the developer rejects each finding that blocked it: task.sh decide <id> reject --reason <what the developer decided>" : "")"
        )
      }

    case ("S3", "active"),
      ("S3", "completed"):
      if stageStatus("S2") != "completed" {
        throw TaskError("S3 reviews the design S2 completed. Complete S2 first: task.sh stage S2 completed")
      }
      if status == "completed" {
        try currentDesign(sha: designSha)
        let verdict = designVerdict
        let review = verdict.review
        let decided = review["findings"].bool == true
        if review == .null || verdict.blocked || review["outcome"] == "needs-input"
          || decided == false && review["outcome"] != "accepted"
        {
          throw TaskError(
            "No architecture review accepted design v\(design["version"].int ?? 0). Have it reviewed: review.sh architecture"
          )
        }
        if decided, verdict.medium > 0 {
          throw TaskError(
            "Review \(review["id"].int ?? 0) has Medium findings, \(Self.ids(designNeedsAction)). Revise the design (task.sh back S2 --reason <why>), or give the developer's decision on each: task.sh decide <id> accept --reason <what the developer decided>"
          )
        }
        // A review an earlier version recorded has no findings to decide, so its Medium ones take the reason
        if decided == false, verdict.medium > 0, reason.isEmpty {
          throw TaskError(
            "Review \(review["id"].int ?? 0) has Medium findings. Revise the design (task.sh back S2 --reason <why>), or give the developer's decision: task.sh stage S3 completed --reason <what the developer decided>"
          )
        }
      }

    case ("S4", "active"),
      ("S4", "completed"):
      if stageStatus("S1") != "completed" {
        throw TaskError("Classify the task before S4: task.sh classify <routine|design> --reason <why>")
      } else if isDesignTask == false {
        if stageStatus("S2") != "skipped" || stageStatus("S3") != "skipped" {
          throw TaskError("A routine task skips S2 and S3")
        }
      } else if stageStatus("S3") != "completed" {
        throw TaskError("S4 waits for S3 to accept the design: flow.sh has the reviewer review it")
      } else {
        try currentDesign(sha: designSha)
        let version = design["version"]
        let approved = json["approvals"].elements.filter { $0["design"] == version }.compactMap { $0["risk"].string }
        let missing = classifiedRisks.filter {
          config["risks"][$0]["approval"] != .null && approved.contains($0) == false
        }
        if let first = missing.first {
          let approvals = missing.compactMap { config["risks"][$0]["approval"].string }.joined(separator: "; ")
          throw TaskError(
            "An architecture review doesn't replace the developer's approval: \(approvals), for design v\(version.int ?? 0). Ask the developer, then: task.sh approve \(first) --reason <what the developer approved, and where>"
          )
        }
      }
      if status == "completed" {
        let unchanged = json["classification"]["unchanged"].elements.compactMap(\.string)
        let leftOut = detected.filter { classifiedRisks.contains($0) == false && unchanged.contains($0) == false }
        if leftOut.isEmpty == false {
          throw TaskError(
            "The changes show \(titles(of: leftOut)), which the classification left out. Classify again: task.sh back S1 --reason <why>"
          )
        }
        if untested.isEmpty == false, noTests.isEmpty {
          throw TaskError(
            "The changes touch Swift outside tests (\(untested.prefix(5).joined(separator: ", "))) and no test. Add the tests the change needs, or say why it needs none: task.sh stage S4 completed --no-tests --reason <why>"
          )
        }
        let shared = strays(detected: detected, changed: changed)
        if shared.paths.isEmpty == false, sharedPR.isEmpty {
          throw TaskError(
            "A PR with \(titles(of: shared.risks)) touches only its own paths, and these changes also touch \(shared.paths.prefix(5).joined(separator: ", ")). Move them to another ticket, or say why they land together: task.sh stage S4 completed --shared-pr <why>"
          )
        }
      }

    case ("S5", "completed"):
      if head == "dirty" {
        throw TaskError("Commit the changes, then check that commit: task.sh check")
      }
      try seenByS4(tree: tree, commit: head)
      let missing = try unchecked(head)
      if missing.isEmpty == false {
        throw TaskError("\(missing.joined(separator: ", ")) didn't pass on \(head.prefix(7)). Run: task.sh check")
      }

    case ("S6", "completed"):
      throw TaskError("Complete S6 by recording the candidate: task.sh candidate")

    case ("S7", "active"):
      if stageStatus("S6") != "completed" {
        throw TaskError("S7 reviews the candidate S6 recorded. Record it first: task.sh candidate")
      }

    case ("S7", "completed"):
      let review = try stage("S7")["review"]
      let candidate = lastCandidate
      let recorded = try stage("S6")["candidate"]
      // A change of the ticket's note no review has read yet keeps S7 for its review; the developer's skip stays theirs
      let ticket = json["ticketPending"]
      if ticket != .null {
        throw TaskError(
          "The ticket's note changed at \(ticket["stage"].string ?? "") (\(ticket["by"].string ?? ""): \(ticket["reason"].string ?? "")), and no review has read it. Run flow.sh: its S7 review reads the change"
        )
      }
      // The change the developer asked for, exactly as asked, passes without a review: they review it again at S9
      if candidate["directed"] != .null, candidate["commit"] == recorded,
        review == .null || review["commit"] != candidate["commit"]
      {
        if head != candidate["commit"].string {
          throw TaskError(
            "The worktree isn't candidate \(candidate["id"].int ?? 0) anymore. Go back to S5 to check the change: task.sh back S5 --reason <why>\(Self.directedBack("S5"))"
          )
        }
        if blocking.isEmpty == false {
          throw TaskError(
            "\(Self.ids(blocking)) block the candidate. Fix them (task.sh back S4 --reason <why>), unless the developer rejects them: task.sh decide <id> reject --reason <what the developer decided>"
          )
        }
      } else if review == .null || review["commit"] != recorded {
        throw TaskError("No review covers the candidate. Have it reviewed: review.sh code")
      } else if head != review["commit"].string {
        throw TaskError(
          "The worktree isn't candidate \(review["candidate"].int ?? 0) anymore. Go back to S5 to check the change: task.sh back S5 --reason <why>"
        )
      } else if (review["questions"].int ?? 0) > 0 {
        throw TaskError(
          "Review \(review["id"].int ?? 0) asks the developer questions. Once answered, record their answer, and flow.sh has it rechecked: task.sh answer \(review["id"].int ?? 0) --reason <what the developer answered>"
        )
      } else if blocking.isEmpty == false {
        throw TaskError(
          "\(Self.ids(blocking)) block the candidate. Fix them (task.sh back S4 --reason <why>), unless the developer rejects them: task.sh decide <id> reject --reason <what the developer decided>"
        )
      }

    case ("S8", "completed"):
      try finalGate(designSha: designSha, head: head, material: material)

    case ("PR", "active"):
      if stageStatus("S8") != "completed" {
        throw TaskError(
          "The PR opens or updates after the final local gate. Complete S8 first: task.sh stage S8 completed"
        )
      }
      try finalGate(designSha: designSha, head: head, material: material)

    case ("PR", "completed"):
      throw TaskError("Complete the PR stage by publishing the candidate: publish.sh")

    default:
      break
    }
    // The merge is GitHub's fact, which merged.sh checks before it records S10, completing S9 itself
    if id == "S10", status == "completed" {
      return
    }
    let open = try stages[..<position(id)].first {
      $0["status"] != "completed" && ($0["status"] != "skipped" || $0["id"].isIn("S2", "S3", "S7") == false)
    }
    if let open, let earlier = open["id"].string {
      throw TaskError(
        "\(earlier) is \(open["status"].string ?? "pending"), before \(id): a ticket's stages go in order, so complete \(earlier) first: flow.sh names its step"
      )
    }
  }

  /// A directed candidate's way back to the stage given, beside the session's own
  static func directedBack(_ stage: String) -> String {
    ", or for a change the developer asked for, exactly as asked: task.sh back \(stage) --by developer --reason <what the developer asked>"
  }

  /// S4's rules read the worktree's tree it completed on, so S5 and the candidate refuse another, which goes back
  /// through them
  func seenByS4(tree: String, commit: String) throws {
    let s4 = try stage("S4")
    if s4["status"] == "completed", s4["tree"].string != tree {
      throw TaskError(
        "S4 completed on another tree than \(commit.prefix(7))'s, so its rules haven't seen this commit. Complete S4 on it: task.sh back S4 --reason <why>, then task.sh stage S4 completed"
      )
    }
  }

  /// S8: the candidate S7 passed, or whose review the developer skipped with its reason recorded, with its checks, diff
  /// and captures as recorded, the design as accepted, and no finding that needs action
  private func finalGate(designSha: String, head: String, material: [String]) throws {
    let s7 = try stage("S7")
    let review = s7["review"]
    let candidate = lastCandidate
    let commit = candidate["commit"]
    let reviewCovers = review["commit"] == commit
    let recorded = try stage("S6")["candidate"]
    let reviewed = s7["status"].string == "completed" && (reviewCovers || s7["directed"]["commit"] == commit)
    // A skipped review is the developer's decision, recorded with its reason, on the candidate S6 recorded
    let skipped = s7["status"].string == "skipped"
    if (reviewed || skipped) == false || recorded != commit {
      throw TaskError("S8 passes the candidate S7 reviewed. Complete S7 first: task.sh stage S7 completed")
    }
    let ticket = json["ticketPending"]
    if ticket != .null, skipped == false {
      throw TaskError(
        "The ticket's note changed at \(ticket["stage"].string ?? "") (\(ticket["by"].string ?? ""): \(ticket["reason"].string ?? "")), after S7's review. Run flow.sh: its S7 review reads the change"
      )
    }
    let short = (commit.string ?? "").prefix(7)
    if head != commit.string {
      let after = reviewCovers ? "review \(review["id"].int ?? 0) of" : "candidate \(candidate["id"].int ?? 0),"
      let directed = candidate["directed"] != .null ? Self.directedBack("S5") : ""
      throw TaskError(
        "The worktree changed after \(after) \(short). Check the change from S5: task.sh back S5 --reason <why>\(directed)"
      )
    }
    let missing = try unchecked(commit.string ?? "")
    if missing.isEmpty == false {
      throw TaskError("\(missing.joined(separator: ", ")) didn't pass on \(short). Run: task.sh check")
    }
    let recordedMaterial = [candidate["diffSha"]] + candidate["ui"]["captures"].elements.map { $0["sha"] }
    if material.map(JSON.string) != recordedMaterial {
      let directed = candidate["directed"] != .null ? Self.directedBack("S6") : ""
      throw TaskError(
        "Candidate \(candidate["id"].int ?? 0)'s diff or captures aren't what S6 recorded. Record it again: task.sh back S6 --reason <why>\(directed)"
      )
    }
    if isDesignTask {
      try currentDesign(sha: designSha)
      if try stage("S3")["review"]["sha"] != design["sha"] {
        throw TaskError(
          "The design changed after S3 accepted it. Have it reviewed from S2: task.sh back S2 --reason <why>"
        )
      }
    }
    if needsAction.isEmpty == false {
      throw TaskError(
        "\(Self.ids(needsAction)) still need action: a fix (task.sh back S4 --reason <why>), or the developer's decision: task.sh decide <id> <accept|reject> --reason <what the developer decided>"
      )
    }
  }
}
