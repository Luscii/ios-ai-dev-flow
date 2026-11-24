import Foundation

extension TaskState {
  /// What a ticket's stage needs before it takes a status: S1 completes by classifying, only a routine classification
  /// skips S2–S3, S3 completes on a review of the design S2 recorded, whose findings block nothing, and S4 needs the
  /// approvals its risks need, of the design's current version, and completes with a test for a change to Swift outside
  /// tests, or the session's reason for none. S5 needs every check passed on the commit the worktree holds (`head`, or
  /// "dirty" when it has changes), S6 completes by recording the candidate, and S7 by a review of that candidate with
  /// nothing blocking, a visual one's captures judged too, or the change the developer asked for. S8, the final gate,
  /// needs that review, checks, and material, the captures included, to still cover the worktree, and no finding to
  /// need action. The PR opens or updates only while S8 still passes, and completes by publishing the candidate. S5
  /// needs the tree S4 completed on (`tree`), as the candidate does. A ticket's stages go in order: each takes a status
  /// once every stage before it is completed, or skipped as the flow skips them, S2–S3 by a routine classification and
  /// S7 by the developer's decision, the only skip a stage takes. S10's completion, the merge merged.sh checks, is
  /// exempt. A release's stages go in order too, and its validation, S11, is never skipped.
  public func gate(
    _ id: String, _ status: String, reason _: String, designSha: String, detected: [String], head: String,
    material: [String], tree: String = "", untested: [String] = [], noTests: String = "",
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

    case ("S7", "skipped"):
      // The developer's skip is of the review, not of what an earlier one found: nothing after it answers a finding
      if needsAction.isEmpty == false {
        throw TaskError(
          "\(Self.need(needsAction)), which a skip of S7 would leave: \(capped ? "ask the developer for \(fixCapWays)" : "flow.sh has a fix's candidate rechecked, a fix returns with task.sh back S4 --reason <why>, or the developer decides each: task.sh decide <id> \(Self.decisions) --reason <what they said>")"
        )
      }
      // Nor does it skip a changed screen's captures, which the PR shows
      if Self.awaitsCaptures(lastCandidate) {
        throw TaskError(
          "Candidate \(lastCandidate["id"].int ?? 0) changes a screen, so its captures come first, which the PR shows: task.sh captures"
        )
      }

    case (_, "skipped") where id != "S7":
      throw TaskError(
        "\(id) isn't skipped: a ticket skips only S2 and S3, by a routine classification, and S7, by the developer's decision. Complete \(id) through its gate: flow.sh names its step"
      )

    case ("S2", "completed"):
      try currentDesign(sha: designSha)

    case ("S3", "active"),
      ("S3", "completed"):
      if stageStatus("S2") != "completed" {
        throw TaskError("S3 reviews the design S2 completed. Complete S2 first: task.sh stage S2 completed")
      }
      // Its review reads the version S2 recorded, and its findings block nothing: the session revises the design by
      // them, and the code review checks what's left
      let review = try stage("S3")["review"]
      if status == "completed", review == .null || review["design"] != design["version"] {
        throw TaskError(
          "No architecture review read design v\(design["version"].int ?? 0): flow.sh has the reviewer review it"
        )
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
        throw TaskError("S4 waits for S3's review of the design: flow.sh has the reviewer review it")
      } else {
        // The developer approves the design's current version, whose file still says what was recorded
        if classifiedRisks.contains(where: { config["risks"][$0]["approval"] != .null }) {
          try currentDesign(sha: designSha)
        }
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
            "The changes show \(titles(of: leftOut)), which the classification left out. Classify again: task.sh back S1 --reason <why>, or take the change out and complete S4 again"
          )
        }
        if untested.isEmpty, noTests.isEmpty == false {
          throw TaskError(
            "No Swift source outside tests changed without a test, so --no-tests has nothing to excuse: task.sh stage S4 completed"
          )
        }
        if untested.isEmpty == false, noTests.isEmpty {
          throw TaskError(
            "The changes touch Swift outside tests (\(untested.prefix(5).joined(separator: ", "))) and no test. Add the tests the change needs, or say why it needs none: task.sh stage S4 completed --no-tests --reason <why>"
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
      // Changes no commit holds come first: a return alone would only ask for their commit
      if head == "dirty" {
        throw TaskError(Self.uncommitted(candidate) + (candidate["directed"] != .null ? Self.directedBack("S5") : ""))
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
            "\(Self.ids(blocking)) block the candidate. Fix them (task.sh back S4 --reason <why>), unless the developer rejects or accepts them: task.sh decide <id> \(Self.decisions) --reason <what they said>"
          )
        }
        if Self.awaitsCaptures(candidate) {
          throw TaskError(
            "Candidate \(candidate["id"].int ?? 0) changes a screen, so it passes once its captures are recorded: task.sh captures"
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
          "Review \(review["id"].int ?? 0)'s questions are answered, and its recheck reads the answer before S7 completes: run flow.sh, which has it rechecked"
        )
      } else if blocking.isEmpty == false {
        throw TaskError(
          "\(Self.ids(blocking)) block the candidate. Fix them (task.sh back S4 --reason <why>), unless the developer rejects or accepts them: task.sh decide <id> \(Self.decisions) --reason <what they said>"
        )
      } else if uiWaits {
        throw TaskError(
          "Candidate \(candidate["id"].int ?? 0) changes a screen, and no review judged its captures yet. Run flow.sh: \(Self.awaitsCaptures(candidate) ? "once the code's findings are answered, it says when to take them, task.sh captures, and " : "")it has them reviewed"
        )
      }

    case ("S8", "completed"):
      try finalGate(head: head, material: material)

    case ("PR", "active"):
      if stageStatus("S8") != "completed" {
        throw TaskError(
          "The PR opens or updates after the final local gate. Complete S8 first: task.sh stage S8 completed"
        )
      }
      try finalGate(head: head, material: material)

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
    ", or for a change the developer asked for, exactly as asked: task.sh back \(stage) --by developer --reason <what they said>"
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

  /// S7's and S8's refusal of a worktree that holds changes no commit has, as a note the session wrote in it: the way
  /// on is to remove them, or to commit them before the return, which alone would only ask for the commit
  public static func uncommitted(_ candidate: JSON) -> String {
    "The worktree holds changes no commit has, so it isn't candidate \(candidate["id"].int ?? 0) (\((candidate["commit"].string ?? "").prefix(7))) anymore: see git status. Remove what isn't the candidate's, such as a note of the session's, and run this again; or commit what is, then check it from S5: task.sh back S5 --reason <why>"
  }

  /// S8: the candidate S7 passed, or whose review the developer skipped with its reason recorded, with its checks, diff
  /// and captures as recorded, those its UI review judged included, and no finding that needs action
  private func finalGate(head: String, material: [String]) throws {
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
    let short = (commit.string ?? "").prefix(7)
    if head != commit.string {
      let after = reviewCovers ? "review \(review["id"].int ?? 0) of" : "candidate \(candidate["id"].int ?? 0),"
      let directed = candidate["directed"] != .null ? Self.directedBack("S5") : ""
      throw TaskError(
        head == "dirty"
          ? Self.uncommitted(candidate) + directed
          : "The worktree changed after \(after) \(short). Check the change from S5: task.sh back S5 --reason <why>\(directed)"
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
        "Candidate \(candidate["id"].int ?? 0)'s diff or captures aren't what was recorded. Record it again: task.sh back S6 --reason <why>\(directed)"
      )
    }
    if needsAction.isEmpty == false {
      throw TaskError(
        "\(Self.need(needsAction)): a fix (task.sh back S4 --reason <why>), or the developer's decision: task.sh decide <id> \(Self.decisions) --reason <what they said>"
      )
    }
  }
}
