import Foundation

extension TaskState {
  // MARK: start

  /// The stages the gates name, for each kind of task, in the order they run
  public static let stageIDs = [
    "ticket": ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8", "PR", "S9", "S10"], "release": ["S11", "S12"],
  ]

  /// A new task: the session's settings, the reviewer's, the configuration as it is, and the checklist
  public static func start(
    task: String, kind: String, branch: String?, model: String?, effort: String?, config: JSON, now: String,
  ) throws -> TaskState {
    let (session, reviewer) = try resolve(model: model, effort: effort, in: config)
    var stages = try validate(config: config, kind: kind).elements.map { stage -> JSON in
      var stage = stage
      stage.merge(["status": "pending", "history": []])
      return stage
    }
    var state = TaskState(
      json: [
        "task": .string(task), "kind": .string(kind), "branch": branch.map { .string($0) } ?? .null,
        "created": .string(now),
        "session": session.json, "reviewer": reviewer.json, "config": config, "stages": .array(stages),
        "events": [["at": .string(now), "event": "start", "session": session.json, "reviewer": reviewer.json]],
      ], now: now,
    )
    stages[0].merge(["status": "active", "by": state.by(stage: stages[0]), "at": .string(now)])
    state.json["stages"] = .array(stages)
    return state
  }

  /// The checklist a task of the kind starts with, once the configuration holds what its gates read, or the first
  /// thing that refuses the start. Doctor, S4 and S5 check a config with it too, so none that refuses every later
  /// start merges
  public static func validate(config: JSON, kind: String) throws -> JSON {
    let checklist = config["checklists"][kind]
    guard checklist != .null else {
      throw TaskError(".dev/config.json has no \(kind) checklist")
    }

    if checklist.elements.contains(where: {
      ["session", "reviewer", "developer"].contains($0["owner"].string ?? "") == false
    }) {
      throw TaskError("Every stage in .dev/config.json is owned by the session, the reviewer, or the developer")
    }
    // The gates read the checks, each step's entry, and the stages by the ids they name, from the config the task
    // keeps: one they can't read refuses the start, rather than the stage that reads it later
    _ = try Steps.checks(config)
    for name in Steps.names where name != "check" {
      if case .malformed(let what) = Steps.entry(name, in: config) {
        throw TaskError("steps.\(name) in .dev/config.json is \(what). Give its command, or {\"skip\": \"<why>\"}")
      }
    }
    let ids = checklist.elements.map { $0["id"].string ?? "" }
    if let expected = stageIDs[kind], ids != expected {
      throw TaskError(
        "checklists.\(kind) in .dev/config.json has the stages \(ids.joined(separator: ", ")), and the gates work \(expected.joined(separator: ", ")), in that order"
      )
    }
    // A pattern that doesn't compile would never match, and the candidate's UI gate would never refuse
    let detect = config["ui"]["detect"]
    if detect != .null, detect.string.flatMap({ try? NSRegularExpression(pattern: $0) }) == nil {
      throw TaskError(
        "ui.detect in .dev/config.json isn't a pattern the gate can match: \(detect.string ?? "not a string")"
      )
    }
    // Nor would the tests pattern, so the tests gate would take none of the helpers it names for tests
    let tests = config["tests"]
    if tests != .null, tests.string.flatMap({ try? NSRegularExpression(pattern: $0) }) == nil {
      throw TaskError(
        "tests in .dev/config.json isn't a pattern the tests gate can match: \(tests.string ?? "not a string")"
      )
    }
    // A ticket is classified by the risks, so without them none could leave S1
    guard case .object = config["risks"] else {
      throw TaskError(
        ".dev/config.json needs risks, the risks a ticket is classified by, as an object: {} when the project has none"
      )
    }

    // So would a risk's detect, which would let a task skip the design its risk needs
    for (risk, settings) in config["risks"].fields {
      let readable =
        switch settings["detect"] {
        case .null:
          true

        case .string(let pattern):
          (try? NSRegularExpression(pattern: pattern)) != nil

        case .object(let detectors):
          detectors.isEmpty == false
            && detectors.allSatisfy { key, value in
              switch key {
              case "kits":
                (value.int ?? 0) >= 1 && detectors["lines"] != nil
              case "lines":
                (value.int ?? -1) >= 0 && detectors["kits"] != nil
              case "publicAPI",
                "publicProtocols":
                value.bool == true
              case "pattern":
                value.string.flatMap { try? NSRegularExpression(pattern: $0) } != nil
              default:
                false
              }
            }

        default:
          false
        }
      if readable == false {
        throw TaskError(
          "risks.\(risk).detect in .dev/config.json is neither a pattern nor detectors the flow knows: {\"kits\": <count>, \"lines\": <count>}, {\"publicProtocols\": true}, {\"publicAPI\": true}, and a \"pattern\" beside them"
        )
      }
    }
    return checklist
  }

  // MARK: stage

  /// Sets a stage's status, one active at a time, through its gate. S4's completion takes the Swift files outside
  /// tests that changed with no test (`untested`), and the session's reason for no test (`noTests`), recorded on S4.
  /// S7 skipped on the developer's decision ends the wait on them, as their answer's lift does.
  /// S4's completion records the worktree's tree (`tree`), which S5's completion and the candidate compare with theirs.
  public mutating func setStage(
    _ id: String, _ status: String, reason: String, designSha: String, detected: [String], head: String,
    material: [String], tree: String = "", untested: [String] = [], noTests: String = "",
  ) throws {
    let stamp = JSON.string(now)
    let i = try position(id)
    let other = stages.first { $0["status"].string == "active" && $0["id"].string != id }?["id"].string
    if stages[(i + 1)...].contains(where: { $0["status"].string != "pending" }) {
      throw TaskError(
        "Later stages have results. Return to \(id) with: task.sh back \(id) --reason <why>\(isTicket ? "" : " --release <version>")"
      )
    }
    if status == "active", let other {
      throw TaskError(
        "\(other) is still active. Complete it first: \(isTicket ? "flow.sh names its step" : "task.sh stage \(other) completed --release <version>")"
      )
    }
    // A review's questions keep their stage blocked until the developer's answer is recorded, which lifts it: no other
    // status is set over them
    if status != "blocked", let review = stages[i]["asks"]["review"].int {
      throw TaskError(
        "\(id) is blocked: \(Self.sentence(stages[i]["reason"].string ?? "")) Record the developer's answer, which sets \(id) active again: task.sh answer \(review) --reason <what they said>"
      )
    }
    try gate(
      id, status, reason: reason, designSha: designSha, detected: detected, head: head, material: material,
      tree: tree, untested: untested, noTests: noTests,
    )
    // Only the developer merges, so the merge completes their review if nothing recorded it
    if id == "S10", status == "completed",
      let review = stages.firstIndex(where: {
        $0["id"].string == "S9" && $0["status"].isIn("pending", "active", "blocked")
      })
    {
      let reviewer = by(stage: stages[review])
      update(stage: review) { $0.merge(["status": "completed", "reason": "Merged", "by": reviewer, "at": stamp]) }
      record(event: ["event": "stage", "stage": "S9", "status": "completed", "reason": "Merged"])
    }
    let last = lastCandidate
    update(stage: i) { stage in
      stage.merge(["status": .string(status), "reason": reason.isEmpty ? .null : .string(reason), "at": stamp])
      // The questions a block waited on go with it, and stay through another block: a review's block records its
      // own after this
      if status != "blocked", stage["asks"] != .null {
        stage["asks"] = .null
      }
      // The tree S4's rules read, which S5 and the candidate hold every later commit to
      if id == "S4", status == "completed" {
        stage["tree"] = .string(tree)
        // Each completion decides its own escapes: an earlier one's reasons don't outlive it
        stage["tests"] = .null
      }
      if id == "S4", status == "completed", untested.isEmpty == false {
        stage["tests"] = ["none": .string(noTests), "sources": .array(untested.map { .string($0) })]
      }
      // S7 completed on the change the developer asked for records that, with the candidate, in place of a review
      if id == "S7", status == "completed", last["directed"] != .null,
        stage["review"] == .null || stage["review"]["commit"] != last["commit"]
      {
        stage["directed"] = ["candidate": last["id"], "commit": last["commit"], "reason": last["directed"]["reason"]]
      }
    }
    if status == "active" || status == "completed" {
      let worker = by(stage: stages[i])
      update(stage: i) { $0["by"] = worker }
    }
    record(event: ["event": "stage", "stage": .string(id), "status": .string(status), "reason": stages[i]["reason"]])
    if id == "S7", status == "skipped" {
      answered()
    }
  }

  // MARK: amend

  /// Corrects the classification's reason while S4 is active, as an amendment that keeps the reason it replaces.
  /// The kind and the risks stay: changing them goes back to S1.
  public mutating func amendClassification(reason: String) throws {
    let stamp = JSON.string(now)
    guard json["classification"] != .null else {
      throw TaskError("This task isn't classified yet: task.sh classify <routine|design> --reason <why>")
    }
    guard try stage("S4")["status"].string == "active" else {
      throw TaskError(
        "A classification is amended while S4 is active. To classify again: task.sh back S1 --reason <why>"
      )
    }

    let replaced = json["classification"]["reason"]
    json["classification"]["amendments"] = .array(
      json["classification"]["amendments"].elements + [["reason": replaced, "at": stamp]]
    )
    json["classification"]["reason"] = .string(reason)
    for (index, stage) in stages.enumerated() where stage["id"].isIn("S2", "S3") && stage["status"] == "skipped" {
      update(stage: index) { $0["reason"] = .string("Routine: \(reason)") }
    }
    record(event: ["event": "amend", "reason": .string(reason), "replaced": replaced])
  }

  // MARK: wait

  /// Starts a wait on the developer's answer, as flow.sh records one at its stops, which the timings count as waiting
  /// on them until a command that records their answer ends it: the package's to call, and no part of the public API
  package mutating func startWait(reason: String) {
    json["waiting"] = ["reason": .string(reason), "at": .string(now)]
    record(event: ["event": "wait", "status": "start", "reason": .string(reason)])
  }

  /// Ends the wait on the developer open now, as each command that records their answer does, task.sh switch too, and
  /// a return to an earlier stage, so the session's work after it isn't counted as waiting on them
  public mutating func answered() {
    if json["waiting"] != .null {
      json["waiting"] = .null
      record(event: ["event": "wait", "status": "end", "reason": .null])
    }
  }

  // MARK: classify

  /// Completes S1: a design task goes through S2–S3, a routine one skips them. A risk in `unchanged` is one whose
  /// paths the changes touch without changing their logic, as a formatter's pass does, so it isn't left out
  public mutating func classify(
    as kind: String, risks: [String], unchanged: [String] = [], reason: String, detected: [String],
  ) throws {
    let stamp = JSON.string(now)
    guard isTicket else {
      throw TaskError("Only a ticket is classified")
    }

    let i = try position("S1")
    let known = config["risks"]
    guard known != .null else {
      throw TaskError("This task's configuration has no risks to classify by")
    }

    let knownRisks = known.fields.keys.sorted()
    if stages[i]["status"].isIn("active", "blocked") == false {
      throw TaskError("S1 isn't active. To classify again: task.sh back S1 --reason <why>")
    }
    let unknown = (risks + unchanged).filter { knownRisks.contains($0) == false }
    if unknown.isEmpty == false {
      throw TaskError("No risk \(unknown.joined(separator: ", ")). Use: \(knownRisks.joined(separator: ", "))")
    }
    if kind == "routine", risks.isEmpty == false {
      throw TaskError("A task with a risk needs a design: task.sh classify design")
    }
    if kind == "routine" {
      let fixing = json["fixing"].elements.compactMap(\.string)
      let designFixes = try addressed(named: fixing).filter(Self.changesDesign)
      if designFixes.isEmpty == false {
        throw TaskError(
          "\(Self.ids(designFixes)) change the design, so its fix needs a design and its review: task.sh classify design. \(Self.reroute)"
        )
      }
    }
    let leftOut = detected.filter { risks.contains($0) == false && unchanged.contains($0) == false }
    if leftOut.isEmpty == false {
      throw TaskError(
        "The changes show \(titles(of: leftOut)), so classify with: task.sh classify design \(leftOut.lazy.map { "--risk \($0)" }.joined(separator: " ")) --reason <why>, or --logic-unchanged <kind> for one whose logic they keep, or take the change out"
      )
    }
    json["classification"] = [
      "design": .bool(kind == "design"), "risks": .array(risks.map { .string($0) }),
      "unchanged": .array(unchanged.map { .string($0) }),
      "detected": .array(detected.map { .string($0) }), "reason": .string(reason), "at": stamp,
    ]
    let worker = by(stage: stages[i])
    update(stage: i) { $0.merge(["status": "completed", "reason": .null, "by": worker, "at": stamp]) }
    if kind == "routine" {
      for (index, stage) in stages.enumerated() where stage["id"].isIn("S2", "S3") {
        update(stage: index) { $0.merge(["status": "skipped", "reason": .string("Routine: \(reason)"), "at": stamp]) }
      }
    } else {
      let nextBy = by(stage: stages[i + 1])
      update(stage: i + 1) { $0.merge(["status": "active", "by": nextBy, "at": stamp]) }
    }
    record(event: [
      "event": "classify", "as": .string(kind), "risks": .array(risks.map { .string($0) }),
      "unchanged": .array(unchanged.map { .string($0) }),
      "detected": .array(detected.map { .string($0) }), "reason": .string(reason),
    ])
  }

  // MARK: design

  /// Records the next version of the design: while S2 is active, the one S3 reviews, and once S3 completed, until S4
  /// completes, the session's revision by that review's findings, which block nothing
  public mutating func recordDesign(file: String, copy: String, sha: String) throws -> Int {
    let stamp = JSON.string(now)
    let revising =
      isDesignTask && stageStatus("S3") == "completed" && ["pending", "active"].contains(stageStatus("S4"))
    guard isTicket, stageStatus("S2") == "active" || revising else {
      // The way to a recording from where the task is: its classification, which makes S2 active, a routine task's new
      // one, a return to S4 once it completed, or before S3's review, to S2, which needs a later stage's result, or
      // else its stage set active again
      let next =
        if stageStatus("S1") != "completed" {
          "classify the task first, task.sh classify design --reason <why>"
        } else if isDesignTask == false {
          "a routine task has none, so to design it, task.sh back S1 --reason <why>, then task.sh classify design --reason <why>"
        } else if stageStatus("S3") == "completed" {
          "task.sh back S4 --reason <why> returns to S4"
        } else if try stages[(position("S2") + 1)...].contains(where: { $0["status"].string != "pending" }) {
          "task.sh back S2 --reason <why> returns to it"
        } else {
          "task.sh stage S2 active returns to it"
        }
      throw TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes\(isTicket ? ": \(next)" : "")"
      )
    }

    let version = json["designs"].elements.count + 1
    json["designs"].append([
      "version": .int(version), "file": .string(file), "copy": .string(copy), "sha": .string(sha), "at": stamp,
    ])
    record(event: ["event": "design", "version": .int(version), "sha": .string(sha)])
    return version
  }

  // MARK: approve

  /// Records the developer's approval of the current design, as its risk needs
  public mutating func approve(risk: String, reason: String, designSha: String) throws {
    let stamp = JSON.string(now)
    try currentDesign(sha: designSha)
    guard classifiedRisks.contains(risk), config["risks"][risk]["approval"] != .null else {
      throw TaskError("The classification has no risk \(risk) that needs the developer's approval")
    }

    json["approvals"].append([
      "risk": .string(risk), "design": design["version"], "reason": .string(reason), "at": stamp,
    ])
    record(event: ["event": "approve", "risk": .string(risk), "design": design["version"], "reason": .string(reason)])
    answered()
  }

  /// Records the developer's approval of a size past the limit, from the size check run on their yes: what they said,
  /// the count and the limit, and the commit counted with its base. The task's later size checks pass up to that count
  public mutating func approveSize(reason: String, count: Int, limit: Int, commit: String, base: String) {
    json["sizeApprovals"].append([
      "reason": .string(reason), "count": .int(count), "limit": .int(limit), "commit": .string(commit),
      "base": .string(base), "at": .string(now),
    ])
    record(event: ["event": "size", "count": .int(count), "reason": .string(reason)])
    answered()
  }

  // MARK: back

  /// Returns to an earlier stage, invalidating the later results. `by` is "developer" for the change they asked for
  /// on the PR, "flow" for flow.sh's own return after a late commit, and empty for any other
  public mutating func back(to id: String, reason: String, fixes: [String], by: String) throws {
    let stamp = JSON.string(now)
    let i = try position(id)
    if isTicket, isDesignTask == false, ["S2", "S3"].contains(id) {
      throw TaskError(
        "A routine task skips S2 and S3. To design it: task.sh back S1 --reason <why>, then task.sh classify design"
      )
    }
    if let active = stages[..<i].first(where: { $0["status"].string == "active" })?["id"].string {
      throw TaskError(
        "\(active) is active, before \(id), so the task hasn't reached \(id) to return to it: \(isTicket ? "flow.sh names \(active)'s step" : "task.sh stage \(active) completed --release <version>")"
      )
    }
    // Nothing to return from: a change the developer asks for there joins the work under way, further down. The
    // session's own return there is taken at the stage the task reached while their direction is pending, or at S7
    // on a candidate they directed, since it clears the direction: the candidate gets the review
    let atWork = stages[(i + 1)...].contains(where: { $0["status"].string != "pending" }) == false
    let passes = stageStatus("S6") == "completed" && lastCandidate["directed"] != .null
    let takesOver = json["directed"] != .null && stageStatus(id) != "pending" || id == "S7" && passes
    if atWork, by != "developer", takesOver == false {
      guard isTicket else {
        throw TaskError("No later stage has a result. Use: task.sh stage \(id) active --release <version>")
      }

      // A ticket's next step is flow.sh's to name, with the first stage before this one that isn't done: the stage
      // set active by hand is refused while one before it, or an approval, is missing
      let before = stages[..<i].first { $0["status"].isIn("completed", "skipped") == false }?["id"].string
      throw TaskError(
        "No later stage has a result\(before.map { ", and \($0) comes before \(id)" } ?? ""): flow.sh names the task's step"
      )
    }
    // A return would drop a review's questions with the stage they block, so their answer comes first
    if let asked = stages[i...].first(where: { $0["asks"]["review"].int != nil }) {
      let review = asked["asks"]["review"].int ?? 0
      throw TaskError(
        "\(asked["id"].string ?? "") is blocked: \(Self.sentence(asked["reason"].string ?? "")) Record the developer's answer before returning: task.sh answer \(review) --reason <what they said>"
      )
    }
    // A ticket's fix records the findings it addresses, so a recheck counts an unsuccessful fix only for those
    if isTicket {
      try route(to: i, named: fixes)
      let s6 = try position("S6")
      if i <= s6 {
        let addressed = try addressed(named: fixes).compactMap { $0["id"].string }
        let fixing = Array(Set(json["fixing"].elements.compactMap(\.string) + addressed)).sorted()
        json["fixing"] = .array(fixing.map { .string($0) })
      }
    }
    // The change the developer asked for on the PR, exactly as asked, marks the next candidate to pass S7 without a
    // review, since the developer reviews it again at S9. flow.sh's own return after a late commit keeps it, and the
    // wait open, and any other return clears it: the change is the session's too. So it's taken only
    // while nothing of the session's own waits for a review: S7 passed the candidate, a direction is pending, or S6
    // holds a candidate they directed. A second request before the first's candidate keeps both of their words.
    let covered = ["completed", "skipped"].contains(stageStatus("S7")) || json["directed"] != .null || passes
    if by.isEmpty {
      json["directed"] = .null
      // The session's own return to S7 keeps the candidate S6 recorded, so that candidate's pass goes too: the
      // reviewer reads it, and no later request of the developer's is taken on it
      if id == "S7", let last = json["candidates"].elements.indices.last {
        json["candidates"][last]["directed"] = .null
      }
    } else if by == "flow" {
      // Kept as the developer directed it
    } else if isTicket == false {
      throw TaskError("Only a ticket has a change the developer asked for on its PR")
    } else if json["pr"] == .null {
      throw TaskError(
        "A change the developer asks for comes from their review of the PR (S9), and this task has no PR yet. Its candidate gets the independent review: task.sh back \(id) --reason <why>"
      )
    } else if try i < position("S4") || i > position("S6") {
      throw TaskError(
        "A change the developer asked for returns to S4, S5 or S6. One that changes the design needs its review: task.sh back \(id) --reason <why>"
      )
    } else if needsAction.isEmpty == false {
      throw TaskError(
        "\(Self.need(needsAction)), so the next candidate gets the independent review: task.sh back \(id) --reason <why>"
      )
    } else if atWork, json["directed"] == .null {
      throw TaskError(
        passes
          ? "The task is at S6 with no later result to return from, and its candidate is the change the developer asked for, which S7 passes without a review once its gates do. Follow flow.sh through S7, then return for their next change"
          : "The task is at \(id) with no later result to return from, so the change the developer asked for goes in the candidate under way, which gets the independent review"
      )
    } else if covered == false {
      throw TaskError(
        "The session's own return since the last candidate S7 passed puts its change in the next candidate too, so that candidate gets the independent review: task.sh back \(id) --reason <why>"
      )
    } else {
      let asked = [json["directed"]["reason"].string, reason].compactMap(\.self).joined(separator: "; ")
      json["directed"] = ["reason": .string(asked), "at": stamp]
      // A second request at the stage the first returned to has nothing to invalidate: its words join the first's,
      // on the record as a return they asked for, and their answer ends the wait
      if atWork {
        record(event: [
          "event": "back", "stage": .string(id), "reason": .string(reason), "fixing": json["fixing"], "by": "developer",
        ])
        answered()
        return
      }
    }
    for index in stages.indices where index >= i {
      let invalidated = invalidated(stages[index], why: reason)
      update(stage: index) { $0 = invalidated }
    }
    let nowBy = self.by(stage: stages[i])
    update(stage: i) { $0.merge(["status": "active", "by": nowBy, "at": stamp]) }
    record(event: [
      "event": "back", "stage": .string(id), "reason": .string(reason), "fixing": json["fixing"],
      "by": by.isEmpty ? .null : .string(by),
    ])
    if by != "flow" {
      answered()
    }
  }

  // MARK: check

  /// Records a check's run on a commit
  public mutating func recordCheck(
    name: String, command: String, commit: String, status: String, reason: String?, log: String, started: String,
  ) {
    let stamp = JSON.string(now)
    json["checks"].append([
      "name": .string(name), "command": .string(command), "commit": .string(commit), "status": .string(status),
      "reason": reason.map { .string($0) } ?? .null, "log": .string(log), "started": .string(started), "at": stamp,
    ])
    record(event: ["event": "check", "name": .string(name), "commit": .string(commit), "status": .string(status)])
  }

  // MARK: candidate

  /// Completes S6: records this commit as the review candidate, with its diff and its checks. A visual one takes its
  /// captures once its code's review is answered (recordCaptures). A candidate without UI whose changes ui.detect
  /// matched (`detected`) needs what keeps the screen the same (`override`)
  public mutating func recordCandidate(
    id: Int, commit: String, base: String, tree: String, diff: String, diffSha: String, noUI: Bool, reason: String,
    detected: [String] = [], override: String = "",
  ) throws {
    let stamp = JSON.string(now)
    try requireCandidate(commit: commit, tree: tree)
    if noUI, detected.isEmpty == false, override.isEmpty {
      throw TaskError(
        "The changes match ui.detect, so a screen may show them: \(detected.prefix(5).joined(separator: "; ")). Record the candidate as visual, whose captures follow its code review, or say what keeps every screen the same: task.sh candidate --no-ui --reason <why> --no-ui-reason <what>"
      )
    }
    let i = try position("S6")
    var ui: JSON = noUI ? ["applies": false, "reason": .string(reason)] : ["applies": true]
    if noUI, detected.isEmpty == false {
      ui["detected"] = .array(detected.map { .string($0) })
      ui["override"] = .string(override)
    }
    json["candidates"].append([
      "id": .int(id), "commit": .string(commit), "base": .string(base), "tree": .string(tree), "diff": .string(diff),
      "diffSha": .string(diffSha), "checks": .array(checks(on: commit)), "directed": json["directed"], "ui": ui,
      "at": stamp,
    ])
    let worker = by(stage: stages[i])
    update(stage: i) {
      $0.merge(["status": "completed", "reason": .null, "candidate": .string(commit), "by": worker, "at": stamp])
    }
    record(event: [
      "event": "candidate", "id": .int(id), "commit": .string(commit), "base": .string(base),
      "directed": .bool(json["directed"] != .null),
    ])
    json["directed"] = .null
  }

  /// The gates of a visual candidate's captures, which task.sh captures passes before it writes any of their copies:
  /// S7 active, on a candidate that changes a screen, before a review judged its captures, and with no finding of its
  /// code that needs action, since a code finding's fix would take them again
  public func requireCaptures() throws {
    let candidate = lastCandidate
    let id = candidate["id"].int ?? 0
    guard isTicket, stageStatus("S7") == "active" else {
      throw TaskError(
        "A candidate's captures are recorded while S7 is active, once its code review is answered\(isTicket ? ": flow.sh says when" : "")"
      )
    }
    guard candidate["ui"]["applies"].bool == true else {
      throw TaskError(
        "Candidate \(id) changes no screen, as S6 recorded it: \(candidate["ui"]["reason"].string ?? ""). One that does is recorded again: task.sh back S6 --reason <why>, then task.sh candidate"
      )
    }

    if uiWaits == false {
      throw TaskError(
        "Candidate \(id)'s captures are recorded, and a review judged them. A capture it lacks goes with a new candidate: task.sh back S6 --reason <why>"
      )
    }
    let todo = needsActionNow
    if todo.isEmpty == false {
      throw TaskError(
        "\(Self.need(todo)), so the captures wait for their fix, which would take them again: task.sh back S4 --reason <why>, or the developer's decision on each: task.sh decide <id> \(Self.decisions) --reason <what they said>"
      )
    }
  }

  /// Records the last candidate's captures, kept with evidence.sh add, of its source: each one's copy and hash, the
  /// changed files with previews (`previewed`) no preview capture names as its source, and the captures of its source
  /// the session dropped (`dropped`), for the reviewer
  public mutating func recordCaptures(_ captures: [JSON], previewed: [String] = [], dropped: [JSON] = []) throws {
    try requireCaptures()
    let uncovered = previewed.filter { file in
      captures.contains { capture in
        capture["kind"].string == "preview"
          && capture["sources"].elements.compactMap(\.string).contains { source in
            let folder = Self.fromRoot(source)
            return folder.isEmpty || file == folder || file.hasPrefix(folder + "/")
          }
      } == false
    }
    var ui: JSON = ["applies": true, "captures": .array(captures), "at": .string(now)]
    if previewed.isEmpty == false {
      ui["previews"] = [
        "files": .array(previewed.map { .string($0) }), "uncovered": .array(uncovered.map { .string($0) }),
      ]
    }
    if dropped.isEmpty == false {
      ui["dropped"] = .array(dropped)
    }
    let last = json["candidates"].elements.count - 1
    json["candidates"][last]["ui"] = ui
    record(event: ["event": "captures", "candidate": lastCandidate["id"], "count": .int(captures.count)])
  }

  /// The candidate's gates that don't read its captures, which task.sh candidate passes before it writes any of the
  /// candidate's files: S6 active, the tree S4 completed on, and every check passed on the commit
  public func requireCandidate(commit: String, tree: String) throws {
    guard isTicket, stageStatus("S6") == "active" else {
      let next =
        stageStatus("S6") == "completed"
        ? "this one is recorded, and a fix returns with task.sh back S4 --reason <why>"
        : "flow.sh makes S6 active once S5's checks pass on the commit"
      throw TaskError("A candidate is recorded while S6 is active\(isTicket ? ": \(next)" : "")")
    }

    try seenByS4(tree: tree, commit: commit)
    let missing = try unchecked(commit)
    if missing.isEmpty == false {
      throw TaskError("\(missing.joined(separator: ", ")) didn't pass on \(commit.prefix(7)). Run: task.sh check")
    }
  }

  /// A capture's source as a path from the worktree's root, its . and .. resolved and with no trailing slash, as git
  /// names a changed file: empty for the root itself
  internal static func fromRoot(_ source: String) -> String {
    var parts: [Substring] = []
    for part in source.split(separator: "/") where part != "." {
      if part == "..", parts.isEmpty == false, parts.last != ".." {
        parts.removeLast()
      } else {
        parts.append(part)
      }
    }
    return parts.joined(separator: "/")
  }

  // MARK: reviewed

  /// Records a code review's answer on S7, with its findings. Each keeps its id across rechecks, which say
  /// whether it's fixed or remains. A run on a visual candidate before its captures reviews its code alone, and its
  /// UI/UX findings, an earlier candidate's included, wait for the run on its captures, which keeps its code's outcome
  public mutating func reviewed(reviewID: Int, run: Int, answer: JSON) throws {
    let candidate = lastCandidate
    // An answer is review.sh's own run of this code review, still running, on the last candidate: no other is
    // recorded
    let current = review(reviewID)["runs"].elements.last ?? .null
    guard self.review(reviewID)["type"] == "code", current["run"].int == run, current["status"] == "running",
      current["candidate"] == candidate["commit"]
    else {
      throw TaskError(
        "Review \(reviewID) run \(run) isn't the code review review.sh is running on candidate \(candidate["id"].int ?? 0), so no answer of it is recorded"
      )
    }

    // Only while S7 is active: a return to an earlier stage during the review leaves it, and the answer would land
    // on a stage no review is running for
    guard try stages[position("S7")]["status"] == "active" else {
      throw TaskError(
        "S7 isn't active, so review \(reviewID) run \(run)'s answer, which came after the task left S7, isn't recorded: the review runs again once S7 is active"
      )
    }

    let candidateID = candidate["id"]
    let beforeCaptures = Self.awaitsCaptures(candidate)
    let fixing = json["fixing"].elements.compactMap(\.string)
    try merge(
      answer, into: "findings", parts: beforeCaptures ? ["code"] : ["code", "ui"], reviewID: reviewID, run: run,
      unit: candidateID, fixing: fixing,
    )
    let reviewedIDs = Set(json["reviewed"].elements.compactMap(\.int) + [candidateID.int ?? 0]).sorted()
    json["reviewed"] = .array(reviewedIDs.map { .int($0) })
    // A fix of a UI/UX finding stays under way until the run on the captures says whether it held
    let waiting = openFindings.filter { $0["part"] == "ui" }.compactMap { $0["id"].string }
    json["fixing"] = .array(beforeCaptures ? fixing.filter(waiting.contains).map { .string($0) } : [])
    var review: JSON = [
      "id": .int(reviewID), "run": .int(run), "candidate": candidateID, "commit": candidate["commit"],
      "coverage": current["coverage"], "questions": .int(answer["questions"].elements.count),
    ]
    for part in ["code", "ui"] {
      let findings = answer[part]["findings"].elements
      let outcome =
        if part == "ui", candidate["ui"]["applies"].bool != true {
          "not-applicable"
        } else if part == "ui", beforeCaptures {
          "pending"
        } else if findings.contains(where: { $0["severity"].isIn("Critical", "High") }) {
          "changes-required"
        } else {
          "accepted"
        }
      review[part] = ["outcome": .string(outcome)]
      if ["not-applicable", "pending"].contains(outcome) == false {
        review[part].merge([
          "medium": .int(findings.count(where: { $0["severity"].string == "Medium" })),
          "low": .int(findings.count(where: { $0["severity"].string == "Low" })), "review": .int(reviewID),
          "run": .int(run),
        ])
      }
    }
    let s7 = try position("S7")
    // The run on the captures that follows its code's review keeps that review's outcome for the code
    let earlier = stages[s7]["review"]
    if beforeCaptures == false, earlier["commit"] == candidate["commit"], earlier["ui"]["outcome"] == "pending" {
      review["code"] = earlier["code"]
    }
    update(stage: s7) { $0["review"] = review }
    record(event: [
      "event": "reviewed", "review": .int(reviewID), "run": .int(run), "candidate": candidateID,
      "open": .array(openFindings.map { $0["id"] }),
    ])
  }

  /// Merges a review's findings into the task's, under `key`: an open one keeps its id, fixed or remaining as the
  /// answer says, and a new one takes the next id, counted across both reviews' findings, so an id names one finding
  /// of either. `unit` is what the review covered: a candidate's id for a code review, a design's version for a
  /// design review
  internal mutating func merge(
    _ answer: JSON, into key: String, parts: [String], reviewID: Int, run: Int, unit: JSON, fixing: [String],
  ) throws {
    let stamp = JSON.string(now)
    let unitKey = key == "findings" ? "candidate" : "design"
    // Only the parts the answer judges: a run on a visual candidate before its captures leaves its UI/UX findings open
    let open = json[key].elements.filter { $0["status"].string == "open" && parts.contains($0["part"].string ?? "") }
    let count = json["findings"].elements.count + json["designFindings"].elements.count
    // The answer accounts for every open finding. One it also names from an earlier run, fixed since, is passed
    // over: a resumed reviewer remembers it, and refusing such an answer cost three runs on 2026-10-28
    let openIDs = open.compactMap { $0["id"].string }
    let answered = answer["earlier"].elements
    if openIDs.contains(where: { id in answered.contains { $0["id"].string == id } == false }) {
      let answeredIDs = answered.compactMap { $0["id"].string }
      throw TaskError(
        "Its answer accounts for earlier findings [\(answeredIDs.joined(separator: ", "))], not [\(Self.ids(open))]: each is fixed or remains"
      )
    }
    let earlier = answered.filter { openIDs.contains($0["id"].string ?? "") }
    // One status per finding: two entries for one, fixed and remains, would let the last one decide
    let twice = openIDs.filter { id in earlier.count(where: { $0["id"].string == id }) > 1 }
    if twice.isEmpty == false {
      throw TaskError(
        "Its answer gives \(twice.joined(separator: ", ")) more than one status: each earlier finding is fixed or remains, once"
      )
    }

    // A finding whose id names no open one, as a resumed reviewer gives a fixed one's that came back, is a new one
    let found = parts.flatMap { part in
      (part == "design" ? answer["findings"] : answer[part]["findings"]).elements.map { finding -> JSON in
        var f = finding
        f["part"] = .string(part)
        f["id"] = openIDs.contains(f["id"].string ?? "") ? f["id"] : ""
        return f
      }
    }
    // One the developer decided needn't be listed again when it remains: it stays as they decided it. One the answer
    // says is fixed is held to the list as any other, so it isn't listed again too
    let remains = earlier.filter { $0["status"].string == "remains" }.compactMap { $0["id"].string }
    let decided = Set(open.filter(Self.settled).compactMap { $0["id"].string }).intersection(remains)
    let listed = found.compactMap { $0["id"].string }
      .filter { $0.isEmpty == false && decided.contains($0) == false }
      .sorted()
    let remaining = remains.filter { decided.contains($0) == false }.sorted()
    if listed != remaining {
      throw TaskError("Its findings list each earlier one that remains once, with its id, and no other earlier one")
    }
    let said = Dictionary(
      earlier.compactMap { entry in entry["id"].string.map { ($0, entry) } }, uniquingKeysWith: { _, last in last },
    )
    // Only what the answer's schema names of a finding, and the part the engine read it under, for a new one as for
    // one listed again: any other field, such as a status or a chosen fix, is the engine's own record
    let fields = ["part", "severity", "location", "evidence", "expected", "remedy", "route"]
    let candidates = json["candidates"].elements
    func commit(_ unit: JSON) -> JSON {
      candidates.first { $0["id"] == unit }?["commit"] ?? unit
    }
    var findings = json[key].elements.map { finding -> JSON in
      guard finding["status"].string == "open", let id = finding["id"].string, let entry = said[id] else {
        return finding
      }

      var finding = finding
      finding["notes"].append([
        "review": .int(reviewID), "run": .int(run), unitKey: unit, "status": entry["status"],
        "note": entry["note"], "at": stamp,
      ])
      if entry["status"].string == "fixed" {
        finding["status"] = "fixed"
        return finding
      }
      let fresh = found.first { $0["id"].string == id } ?? .null
      // Remaining on a new candidate after a fix that addressed it is an unsuccessful one, but for the commit it was
      // last seen on recorded again, and a new severity needs a new decision
      if finding["seen"] != unit, fixing.contains(id), commit(finding["seen"]) != commit(unit) {
        finding["attempts"] = .int((finding["attempts"].int ?? 0) + 1)
      }
      // A decided one the answer leaves out stays as it was decided
      guard fresh != .null else {
        finding["seen"] = unit
        return finding
      }

      if fresh["severity"] != finding["severity"] {
        finding["decision"] = .null
      }
      // One the developer decided keeps what they read of it until then: what more a recheck asks is a new finding's
      let read = finding["decision"] == .null ? [] : ["expected", "remedy"]
      for field in fields where fresh[field] != .null && read.contains(field) == false {
        finding[field] = fresh[field]
      }
      finding["seen"] = unit
      return finding
    }
    for (offset, fresh) in found.filter({ ($0["id"].string ?? "").isEmpty }).enumerated() {
      var finding = JSON.object([:])
      for field in fields where fresh[field] != .null {
        finding[field] = fresh[field]
      }
      finding.merge([
        "id": .string("F\(count + offset + 1)"), "status": "open", "review": .int(reviewID), "run": .int(run),
        unitKey: unit, "seen": unit, "attempts": 0, "decision": .null, "notes": [], "at": stamp,
      ])
      findings.append(finding)
    }
    json[key] = .array(findings)
  }

  // MARK: coverage

  /// What the session says the next recheck covers, given to a flow.sh run that may stop before it, kept for the next
  /// code review's run, which takes it once
  public mutating func giveCoverage(_ scope: String, reason: String) {
    json["givenCoverage"] = [
      "scope": .string(scope), "reason": .string("\(reason) (the session's, given to flow.sh at \(currentStage))"),
    ]
  }

  /// The coverage the task holds for its next recheck, as the checklist and a return give it, or nil
  public var keptCoverage: String? {
    json["givenCoverage"]["scope"].string.map { "\($0), since \(json["givenCoverage"]["reason"].string ?? "")" }
  }

  // MARK: published

  /// Records the PR publish.sh opened or updated with the last candidate, and completes the PR stage unless an
  /// attachment failed to upload
  public mutating func published(number: Int, url: String, complete: Bool) throws {
    let stamp = JSON.string(now)
    let candidate = lastCandidate
    let i = try position("PR")
    guard stages[i]["status"].string == "active" else {
      throw TaskError("A PR is published while the PR stage is active")
    }

    if let existing = json["pr"]["number"].int, existing != number {
      throw TaskError("This task's PR is #\(existing), not #\(number)")
    }
    json["pr"] = ["number": .int(number), "url": .string(url)]
    json["publications"].append([
      "pr": .int(number), "candidate": candidate["id"], "commit": candidate["commit"], "complete": .bool(complete),
      "at": stamp,
    ])
    if complete {
      let worker = by(stage: stages[i])
      update(stage: i) {
        $0.merge(["status": "completed", "reason": .null, "candidate": candidate["commit"], "by": worker, "at": stamp])
      }
    }
    record(event: ["event": "published", "pr": .int(number), "candidate": candidate["id"], "complete": .bool(complete)])
  }

  /// Marks the last publication's screenshots uploaded, whatever else left it incomplete, as a PR GitHub didn't mark
  /// ready, so the next run keeps them rather than ask for them again
  public mutating func uploadedScreenshots() {
    var publications = json["publications"].elements
    if publications.isEmpty == false {
      publications[publications.count - 1]["uploaded"] = true
      json["publications"] = .array(publications)
    }
  }

  // MARK: decide

  /// Records what the developer decided: a finding rejected as wrong, or accepted as right but not fixed here, at any
  /// severity, or a round of fixes past the two allowed at S7. None is taken once
  /// the merge is recorded: S10's gate read the decisions as they stood, and what follows it removes the task's record
  public mutating func decide(_ id: String, kind: String, reason: String) throws {
    let stamp = JSON.string(now)
    if stageStatus("S10") == "completed" {
      throw TaskError("The merge is recorded, so the task takes no more decisions")
    }
    if kind == "round" {
      guard capped else {
        throw TaskError("No finding waits on a round of fixes past those allowed")
      }

      // With the count it's granted at: the round it allows is the next one
      json["grants"].append(["reason": .string(reason), "rounds": .int(rounds), "at": stamp])
    } else {
      guard Self.settling.contains(kind) else {
        throw TaskError(
          "A finding is rejected as wrong or accepted as right but not fixed here: task.sh decide <id> \(Self.decisions) --reason <what they said>"
        )
      }

      // An id names one finding of either review, since both take ids from one count
      let key = openFindings.contains { $0["id"].string == id } ? "findings" : "designFindings"
      guard (openFindings + openDesignFindings).contains(where: { $0["id"].string == id }) else {
        throw TaskError("No finding \(id) is open: task.sh status lists the findings")
      }

      json[key] = .array(
        json[key].elements.map { finding in
          guard finding["id"].string == id else {
            return finding
          }

          var finding = finding
          finding["decision"] = ["kind": .string(kind), "reason": .string(reason), "at": stamp]
          return finding
        }
      )
      // Nor is it part of the fix under way, which a return before the decision may have queued it in
      if json["fixing"].elements.contains(.string(id)) {
        json["fixing"] = .array(json["fixing"].elements.filter { $0 != .string(id) })
      }
    }
    record(event: ["event": "decide", "finding": .string(id), "kind": .string(kind), "reason": .string(reason)])
    answered()
  }

  // MARK: answer

  /// Blocks the stage on a review's questions, waiting on the developer's answer to them, which only `answer` lifts:
  /// the block and its questions in one write, so no block is left without them. A stage is blocked only this way
  public mutating func ask(stage id: String, review reviewID: Int, questions: String) throws {
    try setStage(
      id, "blocked", reason: "Review \(reviewID) asks the developer: \(questions)", designSha: "", detected: [],
      head: "", material: [],
    )
    update(stage: try position(id)) { $0["asks"] = ["review": .int(reviewID), "questions": .string(questions)] }
  }

  /// Records the developer's answer to a review's questions as theirs, which every later review's handoff lists,
  /// and ends the wait on them. Returns the stage the questions blocked, for the answer to set active again
  public mutating func answer(review reviewID: Int, reason: String) throws -> String {
    guard let i = stages.firstIndex(where: { $0["status"] == "blocked" && $0["asks"]["review"].int == reviewID }) else {
      throw TaskError("No stage is blocked on review \(reviewID)'s questions, so it has none to answer")
    }

    let id = stages[i]["id"].string ?? ""
    json["answers"].append([
      "review": .int(reviewID), "stage": .string(id), "questions": stages[i]["asks"]["questions"],
      "answer": .string(reason), "by": "developer", "at": .string(now),
    ])
    update(stage: i) { $0["asks"] = .null }
    record(event: ["event": "answer", "review": .int(reviewID), "stage": .string(id), "reason": .string(reason)])
    answered()
    return id
  }

  // MARK: switch

  /// Changes the session's settings, only when the developer asks, or records the effort a task started without. A
  /// model given without an effort keeps the saved one, when its family takes it
  public mutating func switchSettings(model: String?, effort: String?, reason: String) throws {
    let saved = (effort ?? "").isEmpty ? Settings(json["session"])?.effort : nil
    let (session, reviewer) =
      try saved.flatMap { try? Self.resolve(model: model, effort: $0, in: config) }
      ?? Self.resolve(model: model, effort: effort, in: config)
    record(event: [
      "event": "switch", "from": json["session"], "to": session.json, "reviewer": reviewer.json,
      "reason": .string(reason),
    ])
    json["session"] = session.json
    json["reviewer"] = reviewer.json
    for index in stages.indices where stages[index]["status"].string == "active" {
      let worker = self.by(stage: stages[index])
      update(stage: index) { $0["by"] = worker }
    }
  }

  // MARK: reviewer

  /// The reviewer the saved settings choose, resolved again from the saved session and configuration, so a
  /// hand-edited reviewer can't review its own family's work
  public func savedReviewer() throws -> JSON {
    let saved = Settings(json["session"])
    let (session, reviewer) = try Self.resolve(model: saved?.model, effort: saved?.effort, in: config)
    guard session.json == json["session"], reviewer.json == json["reviewer"] else {
      throw TaskError(
        "\(json["task"].string ?? "")'s saved reviewer doesn't follow from its saved session and configuration"
      )
    }

    return json["reviewer"]
  }
}
