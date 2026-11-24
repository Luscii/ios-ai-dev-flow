import Foundation

extension TaskState {
  /// What the task needs next, and who does it, for flow.sh: a flow step is one flow.sh takes itself, through
  /// task.sh and review.sh, and the session's turn and the developer's stop it, with what to do. `tests` are the
  /// paths changed since the last candidate reviewed that are tests, such as a test a fix adds, which never make its
  /// recheck full
  public func next(designSha: String, head: String, tree: String, changed: [String], tests: [String]) throws
    -> JSON
  {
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
        last["cli"] == json["reviewCommand"]
      {
        result["resume"] = last["id"]
      } else {
        result["resume"] = .null
      }
      return result
    }

    // What the findings that need action wait on: the developer past the rounds they allow, and the session otherwise
    func fix(_ stage: String) -> JSON {
      if let cap = fixCap {
        return turn("developer", stage, "\(cap). Ask the developer, and record what they decide: \(fixCapWays)")
      }
      let todo = needsActionNow
      let designStage = isDesignTask ? "S2" : "S1"
      let designFindings = todo.filter(Self.changesDesign)
      if designFindings.isEmpty == false {
        return turn(
          "session", stage,
          "\(Self.ids(designFindings)) change the design, so the fix starts from \(designStage): task.sh back \(designStage) --reason <why>. \(Self.reroute)",
        )
      }
      // The developer's decisions the findings listed take, as every stop and refusal names them
      return turn(
        "session", stage,
        "Fix \(Self.ids(todo)): task.sh back S4 --reason <why>, then fix \(todo.count == 1 ? "it" : "them"), commit, and complete S4. \(todo.count == 1 ? "It" : "Any") can go to the developer instead: task.sh decide <id> \(Self.decisions) --reason <what they said>",
      )
    }

    // A tree S4's rules didn't see, as a commit after S4 gives, goes back through them: the flow returns to S4 and
    // completes it on this commit, keeping the reasons that still cover it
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

    // A stage is blocked only on a review's questions, which the developer's recorded answer lifts
    if let blocked, let review = blocked["asks"]["review"].int {
      let id = blocked["id"].string ?? ""
      return turn(
        "developer", id,
        "\(id) is blocked: \(Self.sentence(blocked["reason"].string ?? "")) Once the developer answers, record their answer, which sets \(id) active again: task.sh answer \(review) --reason <what they said>. Then run flow.sh",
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
          "Update PR #\(pr["number"].int ?? 0) with the candidate, which marks it ready for review again: publish.sh [--screenshot <capture id>]...",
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
        // The developer approves the version the session revised by its review's findings, once it's recorded
        if let advice = designAdvice {
          return turn("session", "S4", "\(advice). The developer then approves the version recorded: \(approvals)")
        }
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
      // S2 hands its design to review once one is recorded after S2 last became active, so one a fix returns to
      // waits for its revision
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
      // One review of the version S2 recorded, whose findings block nothing: the session revises the design by them
      let record = try stage("S3")["review"]
      if record == .null || record["design"] != design["version"] {
        return review("S3", "architecture")
      }
      return step("S3", "complete")

    case "S4":
      let first = designAdvice.map { "\($0). Then implement" } ?? "Implement"
      return turn(
        "session", "S4",
        "\(first) the ticket with its tests, commit, and complete S4: task.sh stage S4 completed [--no-tests --reason <why the change needs none>]",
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
        "Record the candidate: task.sh candidate, whose captures follow its code review, so a code finding's fix never takes them again. When nothing a screen shows changed: task.sh candidate --no-ui --reason <why>, plus --no-ui-reason <what keeps every screen the same> if the changes match ui.detect",
      )

    case "S7":
      let record = try stage("S7")["review"]
      // The coverage the last run of this candidate took, when it never answered, so a recheck that failed or stopped
      // resumes without asking again: a run started since it was recorded, as one of an earlier candidate on its
      // commit is that candidate's
      let last = json["reviews"]
        .elements
        .filter { $0["type"].string == "code" }
        .flatMap { $0["runs"].elements }
        .last {
          $0["candidate"] == candidate["commit"] && ($0["started"].string ?? "") >= (candidate["at"].string ?? "")
        }
      let saved = last?["status"].isIn("failed", "interrupted", "running") == true ? last?["coverage"] ?? .null : .null
      let reviewed = json["reviewed"].elements
      // A visual candidate's captures follow its code's review, once no finding of it needs action, so a code fix
      // never takes them again
      let id = candidate["id"].int ?? 0
      let captures =
        "take its captures now, keep each right after taking it, evidence.sh add <preview|simulator> <image>... --caption <what it shows> --sources <path>..., then record them: task.sh captures"
      // The change the developer asked for, exactly as asked, passes without the reviewer, once its captures are in
      if candidate["directed"] != .null, record == .null || record["commit"] != candidate["commit"] {
        if blocking.isEmpty == false {
          return fix("S7")
        }
        return Self.awaitsCaptures(candidate)
          ? turn(
            "session", "S7", "Candidate \(id) is the change the developer asked for and changes a screen: \(captures)",
          )
          : step("S7", "complete")
      }
      // Past the rounds the developer allows, what the reviews left to act on waits on them before any recheck, an
      // answered question's included, and one of a candidate S7 was returned to, which review.sh refuses there
      if fixCap != nil {
        return fix("S7")
      }
      // A visual candidate's code review is answered before its captures, which its UI review reads
      if record != .null, record["commit"] == candidate["commit"], (record["questions"].int ?? 0) == 0 {
        if Self.awaitsCaptures(candidate) {
          return needsActionNow.isEmpty
            ? turn("session", "S7", "Candidate \(id)'s code review is answered: \(captures), whose UI review follows")
            : fix("S7")
        }
        if record["ui"]["outcome"] != "pending" {
          return blocking.isEmpty ? step("S7", "complete") : fix("S7")
        }
      }
      var result = review("S7", "code")
      // The coverage the session gave flow.sh, kept until a recheck's run takes it, then the one a run that never
      // answered took, then the flow's own
      if json["givenCoverage"] != .null {
        result["coverage"] = json["givenCoverage"]
      } else if saved != .null {
        result["coverage"] = saved
      } else if reviewed.isEmpty == false, reviewed.last != candidate["id"] {
        // What the size leaves out, such as a test a fix adds, never makes it full
        result["coverage"] = defaultCoverage(changed: changed.filter { tests.contains($0) == false })
      }
      return result

    case "S8":
      return needsAction.isEmpty ? step("S8", "complete") : fix("S8")

    case "PR":
      // A push git refused published nothing, and another run of publish.sh is refused the same way until its cause
      // is taken care of
      let pushed = json["events"].elements.last { $0["event"].isIn("published", "push-refused") }
      if pushed?["event"] == "push-refused", pushed?["candidate"] == candidate["id"] {
        let again = pr == .null ? "open the PR: \(open)" : "run publish.sh again"
        let branch = json["branch"].string ?? "<branch>"
        return turn(
          "session", "PR",
          pushed?["pruned"] == false
            ? "git refused publish.sh's push of candidate \(candidate["id"].int ?? 0) after git remote prune origin failed, so nothing was published: a tracking ref of a branch origin no longer has may have refused it. Once git remote prune origin passes, \(again)"
            : "git refused publish.sh's push of candidate \(candidate["id"].int ?? 0), so nothing was published. \(pr == .null ? "A first push refused as stale means origin already has a branch named \(branch), with commits this worktree never had, as an earlier PR's branch left there. Never pull them in: ask the developer, whose step removing origin's branch is" : "A push refused as stale means origin's \(branch) has commits this worktree doesn't, such as one the developer added on GitHub: ask the developer, then take them in, git pull --rebase origin \(branch), and go through the flow again"). Otherwise, once git can push, \(again)",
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
        "The developer reviews PR #\(pr["number"].int ?? 0), \(pr["url"].string ?? ""); only they merge. A change they ask for, exactly as asked: task.sh back S4 --by developer --reason <what they said>, whose candidate passes S7 without a review. One that goes further: task.sh back S4 --reason <why>, with flow.sh --coverage targeted --reason <why> for a fix of a PR review's findings, whose recheck is full otherwise. Either marks the PR a draft until publish.sh marks it ready with the next candidate, and is refused when GitHub doesn't take the draft",
      )

    case let id:
      return turn("developer", id, "Only the developer works \(id)")
    }
  }

  /// What a recheck covers unless the session says, from the counted files changed since the last candidate reviewed:
  /// targeted when none changed, or only files the findings name, each file of a location that names several, which
  /// gets the earlier findings and the changes since that candidate, and full otherwise
  public func defaultCoverage(changed: [String]) -> JSON {
    let locations: [Substring] = json["findings"].elements.flatMap { finding in
      (finding["location"].string ?? "").split { $0 == ";" || $0 == "," }
    }
    let named = locations.compactMap { location -> String? in
      location.trimmingCharacters(in: .whitespaces).split(separator: ":", maxSplits: 1).first.map(String.init)
    }
    .filter { $0.isEmpty == false }
    let beyond = changed.filter { path in named.contains { path == $0 || path.hasSuffix("/" + $0) } == false }
    if changed.isEmpty {
      return ["scope": "targeted", "reason": "No non-test files changed since the last candidate reviewed"]
    }
    if beyond.isEmpty {
      return [
        "scope": "targeted",
        "reason": .string(
          "What changed since the last candidate reviewed touches only files the findings name: \(changed.joined(separator: ", "))"
        ),
      ]
    }
    return [
      "scope": "full",
      "reason": .string(
        "What changed since the last candidate reviewed touches files no finding names: \(beyond.joined(separator: ", "))"
      ),
    ]
  }
}
