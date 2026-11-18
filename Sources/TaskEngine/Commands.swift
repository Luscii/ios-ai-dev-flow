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
    try validateOptions(config)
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
    // keeps: one they can't read refuses the start, rather than the stage that reads it later. Each step a stage
    // needs is the config's, a command or a skip, so none is found missing once the merge it follows can't be undone
    _ = try Steps.checks(config)
    for name in Steps.names where name != "check" {
      switch Steps.entry(name, in: config) {
      case .malformed(let what):
        throw TaskError("steps.\(name) in .dev/config.json is \(what). Give its command, or {\"skip\": \"<why>\"}")
      case .absent where name != "idle":
        throw TaskError(".dev/config.json needs steps.\(name): its command, or {\"skip\": \"<why>\"}")
      default:
        break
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
    // Nor would a size pattern, which would leave out of the count, or count, none of the files it names
    for key in ["tests", "counted", "snapshots"] {
      let pattern = config["size"][key]
      if pattern != .null, pattern.string.flatMap({ try? NSRegularExpression(pattern: $0) }) == nil {
        throw TaskError(
          "size.\(key) in .dev/config.json isn't a pattern the size count can match: \(pattern.string ?? "not a string")"
        )
      }
    }
    // Nor would an entry of size.uncounted that's neither a path prefix nor such a pattern, as {"pattern": …}, in a
    // list, which validateOptions checks
    for (index, entry) in config["size"]["uncounted"].elements.enumerated() where entry.string == nil {
      let pattern = Array(entry.fields.keys) == ["pattern"] ? entry["pattern"].string : nil
      if pattern.flatMap({ try? NSRegularExpression(pattern: $0) }) == nil {
        throw TaskError(
          "size.uncounted[\(index)] in .dev/config.json is neither a path prefix nor {\"pattern\": <a pattern the size count can match>}"
        )
      }
    }
    // Nor would publish's Flags rule, with a flags that lacks its enum or the call a gate reads one with
    let flags = config["flags"]
    if flags != .null, ["type", "gate"].contains(where: { flags[$0].string?.isEmpty != false }) {
      throw TaskError(
        "flags in .dev/config.json names both the enum that declares the development flags and the call a gate reads one with: {\"type\": <enum>, \"gate\": <call>}"
      )
    }
    // A ticket is classified by the risks, so without them none could leave S1
    guard case .object = config["risks"] else {
      throw TaskError(
        ".dev/config.json needs risks, the risks a ticket is classified by, as an object: {} when the project has none"
      )
    }

    // So would a risk's detect, which would let a task skip the design its risk needs. An ownPR that isn't a list
    // of paths would refuse every change.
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
      if settings["ownPR"] != .null, settings["ownPR"].array?.allSatisfy({ $0.string != nil }) != true {
        throw TaskError("risks.\(risk).ownPR in .dev/config.json isn't a list of the paths its own PR may touch")
      }
    }
    return checklist
  }

  /// Refuses an option under pr, install, worktree or size that its reader would take for left out: a value of
  /// another type, such as "noTrace": "true", which turned the hook's denials off without a word, or a key no reader
  /// knows. A null is left out. Install, doctor, S4 and S5 run it too, on every config a checkout reads its options from
  public static func validateOptions(_ config: JSON) throws {
    let flag = ("true or false", { (value: JSON) in value.bool != nil })
    let text = ("a string", { (value: JSON) in value.string != nil })
    let pattern = { (value: JSON, options: NSRegularExpression.Options) in
      value.string.flatMap { try? NSRegularExpression(pattern: $0, options: options) } != nil
    }
    // The size patterns and uncounted's entries are checked by validate, each with what it's for
    let options: [String: [String: (takes: String, valid: (JSON) -> Bool)]] = [
      "pr": [
        "draft": flag, "viewed": flag, "noTrace": flag, "report": ("\"local\"", { $0 == "local" }),
        "title": ("a regular expression", { pattern($0, []) }),
        "attribution": (
          "a list of regular expressions", { $0.array?.allSatisfy { pattern($0, .caseInsensitive) } == true },
        ),
      ],
      "install": [
        "private": flag, "hooks": text,
        "skipSkills": ("a list of skill names", { $0.array?.allSatisfy { $0.string != nil } == true }),
      ],
      "worktree": ["generate": text],
      "size": [
        "target": ("a whole number", { $0.int != nil }), "limit": ("a whole number", { $0.int != nil }),
        "command": text, "uncounted": ("a list", { $0.array != nil }), "tests": text, "counted": text,
        "snapshots": text,
      ],
    ]
    for (section, keys) in options.sorted(by: { $0.key < $1.key }) where config[section] != .null {
      guard let values = config[section].object else {
        throw TaskError("\(section) in .dev/config.json isn't an object of its options")
      }

      for (key, value) in values.sorted(by: { $0.key < $1.key }) where value != .null {
        guard let option = keys[key] else {
          throw TaskError(
            "\(section).\(key) in .dev/config.json is no option the flow has: \(section) takes \(keys.keys.sorted().joined(separator: ", "))"
          )
        }
        guard option.valid(value) else {
          let written = (try? value.text())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          throw TaskError("\(section).\(key) in .dev/config.json is \(written): give \(option.takes)")
        }
      }
    }
  }

  // MARK: stage

  /// Sets a stage's status, one active at a time, through its gate. S4's completion takes the Swift files outside
  /// tests that changed with no test (`untested`), and the session's reason for no test (`noTests`), recorded on S4,
  /// and the paths changed (`changed`), with the session's reason for those a risk's own PR may not touch
  /// (`sharedPR`), and in the framework's checkout its reasons for no changelog entry (`changelog`) and no page
  /// changed (`pages`), which the candidate's gates read. S7 skipped on the developer's decision ends the wait on
  /// them, as their answer's lift does.
  /// S4's completion records the worktree's tree (`tree`), which S5's completion and the candidate compare with theirs.
  public mutating func setStage(
    _ id: String, _ status: String, reason: String, designSha: String, detected: [String], head: String,
    material: [String], tree: String = "", untested: [String] = [], noTests: String = "", changed: [String] = [],
    sharedPR: String = "", changelog: String = "", pages: String = "",
  ) throws {
    let stamp = JSON.string(now)
    let i = try position(id)
    let other = stages.first { $0["status"].string == "active" && $0["id"].string != id }?["id"].string
    if stages[(i + 1)...].contains(where: { $0["status"].string != "pending" }) {
      throw TaskError("Later stages have results. Return to \(id) with: task.sh back \(id) --reason <why>")
    }
    if status == "active", let other {
      throw TaskError(
        "\(other) is still active. Complete or skip it first: \(isTicket ? "flow.sh names its step" : "task.sh stage \(other) completed --release <version>")"
      )
    }
    // A review's questions keep their stage blocked until the developer's answer is recorded, which lifts it: no other
    // status is set over them
    if status != "blocked", let review = stages[i]["asks"]["review"].int {
      throw TaskError(
        "\(id) is blocked: \(stages[i]["reason"].string ?? ""). Record the developer's answer, which sets \(id) active again: task.sh answer \(review) --reason <the developer's words>"
      )
    }
    try gate(
      id, status, reason: reason, designSha: designSha, detected: detected, head: head, material: material,
      tree: tree, untested: untested, noTests: noTests, changed: changed, sharedPR: sharedPR,
    )
    let shared =
      id == "S4" && status == "completed" ? strays(detected: detected, changed: changed) : (risks: [], paths: [])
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
    let reviewed = designVerdict.review
    let validated = isTicket == false && id == "S11" && status == "completed"
    update(stage: i) { stage in
      stage.merge(["status": .string(status), "reason": reason.isEmpty ? .null : .string(reason), "at": stamp])
      // The commit a release's S11 validated, the only one its deploy ships
      if validated {
        stage["commit"] = .string(head)
      }
      // S3 completed after a return, on the review the developer decided, keeps that review as S8 reads it
      if id == "S3", status == "completed", stage["review"] == .null {
        stage["review"] = reviewed
      }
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
        stage["sharedPR"] = .null
        stage["changelog"] = changelog.isEmpty ? .null : ["reason": .string(changelog)]
        stage["pages"] = pages.isEmpty ? .null : ["reason": .string(pages)]
      }
      if id == "S4", status == "completed", untested.isEmpty == false {
        stage["tests"] = ["none": .string(noTests), "sources": .array(untested.map { .string($0) })]
      }
      if shared.paths.isEmpty == false {
        stage["sharedPR"] = [
          "reason": .string(sharedPR), "risks": .array(shared.risks.map { .string($0) }),
          "paths": .array(shared.paths.map { .string($0) }),
        ]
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

  /// Starts or ends a wait on the developer's answer in the chat, which the timings count as waiting on them
  public mutating func wait(_ status: String, reason: String) throws {
    let waiting = json["waiting"] != .null
    switch status {
    case "start":
      if waiting {
        throw TaskError(
          "Already waiting on the developer: \(json["waiting"]["reason"].string ?? ""). End it first: task.sh wait end"
        )
      }
      if reason.isEmpty {
        throw TaskError("Say what the developer is asked: task.sh wait start --reason <what's asked>")
      }
      json["waiting"] = ["reason": .string(reason), "at": .string(now)]

    case "end":
      if waiting == false {
        // The command that recorded the developer's answer ended it already: nothing is left to end
        if json["events"].elements.last(where: { $0["event"] == "wait" })?["answered"] == true {
          return
        }
        throw TaskError(
          "Nothing is waiting on the developer. Start a wait when you ask them: task.sh wait start --reason <what's asked>"
        )
      }
      json["waiting"] = .null

    default:
      throw TaskError("A wait starts or ends: task.sh wait <start|end>")
    }
    record(event: ["event": "wait", "status": .string(status), "reason": reason.isEmpty ? .null : .string(reason)])
  }

  /// Ends the wait on the developer open now, as each command that records their answer does, task.sh switch too, and
  /// a return to an earlier stage, so the session's work after it isn't counted as waiting on them. Its event says the
  /// answer ended the wait, so the session's own wait end after it passes
  public mutating func answered() {
    if json["waiting"] != .null {
      json["waiting"] = .null
      record(event: ["event": "wait", "status": "end", "reason": .null, "answered": true])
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
    // A kind in both would drop the gates its risk keeps, as its own PR's paths, with no --shared-pr
    let both = risks.filter(unchanged.contains)
    if both.isEmpty == false {
      throw TaskError(
        "\(both.joined(separator: ", ")) is given as both --risk and --logic-unchanged: a risk whose logic the changes change takes --risk, and one whose paths they touch with its logic kept takes --logic-unchanged"
      )
    }
    if kind == "routine", risks.isEmpty == false {
      throw TaskError("A task with a risk needs a design: task.sh classify design")
    }
    if kind == "routine" {
      let fixing = json["fixing"].elements.compactMap(\.string)
      let designFixes = try addressed(named: fixing).filter { $0["route"].string == "design" }
      if designFixes.isEmpty == false {
        throw TaskError(
          "\(Self.ids(designFixes)) change the design, so its fix needs a design and its review: task.sh classify design"
        )
      }
    }
    let leftOut = detected.filter { risks.contains($0) == false && unchanged.contains($0) == false }
    if leftOut.isEmpty == false {
      throw TaskError(
        "The changes show \(titles(of: leftOut)), so classify with: task.sh classify design \(leftOut.lazy.map { "--risk \($0)" }.joined(separator: " ")) --reason <why>, or --logic-unchanged <kind> for one whose logic they keep"
      )
    }
    json["classification"] = [
      "design": .bool(kind == "design"), "risks": .array(risks.map { .string($0) }),
      "unchanged": .array(unchanged.map { .string($0) }),
      "detected": .array(detected.map { .string($0) }), "reason": .string(reason), "at": stamp,
    ]
    json["designSentBack"] = .null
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

  /// Records the next version of the design, while S2 is active
  public mutating func recordDesign(file: String, copy: String, sha: String) throws -> Int {
    let stamp = JSON.string(now)
    guard isTicket, stageStatus("S2") == "active" else {
      // The way to S2 from where the task is: its classification, which makes S2 active, a routine task's new one, or a
      // design task's return, which needs a later stage's result, or else its stage set active again
      let next =
        if stageStatus("S1") != "completed" {
          "classify the task first, task.sh classify design --reason <why>"
        } else if isDesignTask == false {
          "a routine task has none, so to design it, task.sh back S1 --reason <why>, then task.sh classify design --reason <why>"
        } else if try stages[(position("S2") + 1)...].contains(where: { $0["status"].string != "pending" }) {
          "task.sh back S2 --reason <why> returns to it"
        } else {
          "task.sh stage S2 active returns to it"
        }
      throw TaskError("A design is recorded while S2 is active\(isTicket ? ": \(next)" : "")")
    }

    if let cap = designCap {
      throw TaskError(
        "\(cap). Ask the developer for another round: task.sh decide round --reason <the developer's words>"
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

  /// Records the developer's approval of a size past the limit, from a size check they ran: their reason, the count
  /// and the limit, and the commit counted with its base. The task's later size checks pass up to that count
  public mutating func approveSize(reason: String, count: Int, limit: Int, commit: String, base: String) {
    json["sizeApprovals"].append([
      "reason": .string(reason), "count": .int(count), "limit": .int(limit), "commit": .string(commit),
      "base": .string(base), "at": .string(now),
    ])
    record(event: ["event": "size", "count": .int(count), "reason": .string(reason)])
    answered()
  }

  // MARK: approved

  /// Records a step the developer said yes to in the chat, before approved.sh runs it: their words, the command, and
  /// the stage active at the start, under an id that the run's status completes, so two runs never trade theirs
  public mutating func approve(reason: String, command: [String]) -> String {
    let id = "A\(json["approved"].elements.count + 1)"
    json["approved"].append([
      "id": .string(id), "reason": .string(reason), "command": .array(command.map(JSON.string)),
      "stage": stages.first { $0["status"].string == "active" }?["id"] ?? .null, "at": .string(now), "status": .null,
    ])
    record(event: ["event": "approved", "id": .string(id), "reason": .string(reason)])
    answered()
    return id
  }

  /// Completes an approved step with its command's exit status
  public mutating func approved(id: String, status: Int) {
    json["approved"] = .array(
      json["approved"].elements.map { step in
        guard step["id"].string == id else {
          return step
        }

        var step = step
        step["status"] = .int(status)
        return step
      }
    )
  }

  // MARK: deploy

  /// Records a release's deploy, which ships only the commit its S11 validated, as the developer decided on
  /// 2026-11-18, and sets S12, the developer's stage of deploying and watching the release, active when it's pending
  public mutating func deploy(command: String, commit: String) throws {
    let validation = try stage("S11")
    let name = json["task"].string ?? ""
    guard validation["status"] == "completed" else {
      throw TaskError(
        "\(name)'s S11 is \(validation["status"].string ?? "pending"): a deploy ships the commit S11 validated, so complete it first: task.sh stage S11 completed --release <version>"
      )
    }
    guard validation["commit"].string == commit else {
      let validated =
        validation["commit"].string.map { "validated \($0.prefix(7))" }
        ?? "recorded no commit, as it completed before dev-flow-work recorded one"
      throw TaskError(
        "\(name)'s S11 \(validated), and HEAD is \(commit.prefix(7)), origin/main's head: a deploy ships only the commit its release validated, so the commits since go in the next release's task"
      )
    }

    record(event: ["event": "deploy", "commit": .string(commit), "command": .string(command)])
    if stageStatus("S12") == "pending" {
      try setStage("S12", "active", reason: "", designSha: "", detected: [], head: "", material: [])
    }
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
    if stages[(i + 1)...].contains(where: { $0["status"].string != "pending" }) == false {
      throw TaskError("No later stage has a result. Use: task.sh stage \(id) active")
    }
    if let active = stages[..<i].first(where: { $0["status"].string == "active" })?["id"].string {
      throw TaskError(
        "\(active) is active, before \(id), so the task hasn't reached \(id) to return to it: flow.sh names \(active)'s step"
      )
    }
    // A return would drop a review's questions with the stage they block, so their answer comes first
    if let asked = stages[i...].first(where: { $0["asks"]["review"].int != nil }) {
      let review = asked["asks"]["review"].int ?? 0
      throw TaskError(
        "\(asked["id"].string ?? "") is blocked: \(asked["reason"].string ?? ""). Record the developer's answer before returning: task.sh answer \(review) --reason <the developer's words>"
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
    // wait the session opened, and any other return clears it: the change is the session's too. A return past S6
    // keeps the candidate, whose mark goes with it, so the reviewer reads it
    let own = json["events"].elements.reversed().prefix { $0["event"] != "published" }.first {
      $0["event"] == "back" && $0["by"] == .null
    }
    let last = json["candidates"].elements.count - 1
    if by.isEmpty {
      json["directed"] = .null
      if last >= 0, try i > position("S6") {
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
        "\(Self.ids(needsAction)) still need action, so the next candidate gets the independent review: task.sh back \(id) --reason <why>"
      )
    } else if let own {
      throw TaskError(
        "The session's own return to \(own["stage"].string ?? "") since the PR's last publish (\(own["reason"].string ?? "")) puts its change in the next candidate too, which gets the independent review: task.sh back \(id) --reason <why>"
      )
    } else {
      json["directed"] = ["reason": .string(reason), "at": stamp]
    }
    // Only the design review's own send-back lets S2 complete on the same design, so any other return ends it
    json["designSentBack"] = .null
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

  /// Completes S6: records this commit as the review candidate, with its diff, its checks, and the captures. A
  /// candidate without UI whose changes ui.detect matched (`detected`) needs what keeps the screen the same
  /// (`override`); a visual one, a preview capture naming each changed file with previews (`previewed`) as its
  /// source, or why none can (`noPreview`), and it keeps the captures of its source the session dropped
  /// (`dropped`), for the reviewer
  public mutating func recordCandidate(
    id: Int, commit: String, base: String, tree: String, diff: String, diffSha: String, captures: [JSON], noUI: Bool,
    reason: String, detected: [String] = [], override: String = "", previewed: [String] = [],
    noPreview: String = "", dropped: [JSON] = [],
  ) throws {
    let stamp = JSON.string(now)
    try requireCandidate(commit: commit, tree: tree)
    if noUI, detected.isEmpty == false, override.isEmpty {
      throw TaskError(
        "The changes match ui.detect, so a screen may show them: \(detected.prefix(5).joined(separator: "; ")). Take this commit's captures, or say what keeps every screen the same: task.sh candidate --no-ui --reason <why> --no-ui-reason <what>"
      )
    }
    let uncovered = previewed.filter { file in
      captures.contains { capture in
        capture["kind"].string == "preview"
          && capture["sources"].elements.compactMap(\.string).contains { source in
            // The file, or the folder it's in: one further up, the root's included, names no file's previews
            let named = Self.fromRoot(source)
            return file == named || file.split(separator: "/").dropLast().joined(separator: "/") == named
          }
      } == false
    }
    if noUI == false, uncovered.isEmpty == false, noPreview.isEmpty {
      throw TaskError(
        "\(uncovered.joined(separator: ", ")) changed and have previews, and no preview capture of this candidate names them as its source. Render each and keep it: evidence.sh add preview <image> --caption <what it shows> --sources <file>. If its previews can't show the change: task.sh candidate --no-preview --reason <why>"
      )
    }
    let i = try position("S6")
    var ui: JSON =
      noUI
      ? ["applies": false, "reason": .string(reason)] : ["applies": true, "captures": .array(captures)]
    if noUI, detected.isEmpty == false {
      ui["detected"] = .array(detected.map { .string($0) })
      ui["override"] = .string(override)
    }
    if noUI == false, previewed.isEmpty == false {
      ui["previews"] = [
        "files": .array(previewed.map { .string($0) }), "uncovered": .array(uncovered.map { .string($0) }),
        "reason": uncovered.isEmpty ? .null : .string(noPreview),
      ]
    }
    if noUI == false, dropped.isEmpty == false {
      ui["dropped"] = .array(dropped)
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

  /// Completes S6 as recordCandidate does, and records on the candidate why its branch adds no changelog entry
  /// (`changelog`), the reason a framework checkout's gate passed it with, for the reviewer
  public mutating func recordCandidate(
    id: Int, commit: String, base: String, tree: String, diff: String, diffSha: String, captures: [JSON], noUI: Bool,
    reason: String, detected: [String] = [], override: String = "", previewed: [String] = [],
    noPreview: String = "", dropped: [JSON] = [], changelog: String,
  ) throws {
    try recordCandidate(
      id: id, commit: commit, base: base, tree: tree, diff: diff, diffSha: diffSha, captures: captures, noUI: noUI,
      reason: reason, detected: detected, override: override, previewed: previewed, noPreview: noPreview,
      dropped: dropped,
    )
    if changelog.isEmpty == false {
      json["candidates"][json["candidates"].elements.count - 1]["changelog"] = ["reason": .string(changelog)]
    }
  }

  /// Records on the latest candidate why its branch, which adds its changelog entry, changes neither page that
  /// describes the flow (`pages`), the reason a framework checkout's gate passed it with, for the reviewer
  public mutating func recordPagesReason(_ reason: String) {
    if reason.isEmpty == false, json["candidates"].elements.isEmpty == false {
      json["candidates"][json["candidates"].elements.count - 1]["pages"] = ["reason": .string(reason)]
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
  /// whether it's fixed or remains.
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
    try merge(
      answer, into: "findings", parts: ["code", "ui"], reviewID: reviewID, run: run, unit: candidateID,
      fixing: json["fixing"].elements.compactMap(\.string),
    )
    let reviewedIDs = Set(json["reviewed"].elements.compactMap(\.int) + [candidateID.int ?? 0]).sorted()
    json["reviewed"] = .array(reviewedIDs.map { .int($0) })
    json["fixing"] = []
    var review: JSON = [
      "id": .int(reviewID), "run": .int(run), "candidate": candidateID, "commit": candidate["commit"],
      "coverage": current["coverage"], "questions": .int(answer["questions"].elements.count),
    ]
    for part in ["code", "ui"] {
      let findings = answer[part]["findings"].elements
      let outcome =
        if part == "ui", candidate["ui"]["applies"].bool != true {
          "not-applicable"
        } else if findings.contains(where: { $0["severity"].isIn("Critical", "High") }) {
          "changes-required"
        } else {
          "accepted"
        }
      review[part] = [
        "outcome": .string(outcome),
        "medium": .int(findings.count(where: { $0["severity"].string == "Medium" })),
        "low": .int(findings.count(where: { $0["severity"].string == "Low" })),
      ]
    }
    let s7 = try position("S7")
    update(stage: s7) { $0["review"] = review }
    // The ticket's change this run handed off is reviewed; one taken while it ran waits for the next
    let handedOff = self.review(reviewID)["runs"].elements.first { $0["run"].int == run }?["ticket"] ?? .null
    if handedOff != .null, handedOff == json["ticketPending"]["revision"] {
      json["ticketPending"] = .null
    }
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
    let open = json[key].elements.filter { $0["status"].string == "open" }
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
    // One the developer decided needn't be listed again when it remains: it stays as they decided it
    let decided = Set(open.filter { $0["decision"]["kind"].isIn("accept", "reject") }.compactMap { $0["id"].string })
    let listed = found.compactMap { $0["id"].string }
      .filter { $0.isEmpty == false && decided.contains($0) == false }
      .sorted()
    let remaining = earlier.filter { $0["status"].string == "remains" }
      .compactMap { $0["id"].string }
      .filter { decided.contains($0) == false }
      .sorted()
    if listed != remaining {
      throw TaskError("Its findings list each earlier one that remains once, with its id, and no other earlier one")
    }
    let said = Dictionary(
      earlier.compactMap { entry in entry["id"].string.map { ($0, entry) } }, uniquingKeysWith: { _, last in last },
    )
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
      var merged = fresh.fields
      merged.removeValue(forKey: "id")
      finding.merge(merged)
      finding["seen"] = unit
      return finding
    }
    for (offset, finding) in found.filter({ ($0["id"].string ?? "").isEmpty }).enumerated() {
      var finding = finding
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

  // MARK: decide

  /// Records what the developer decided: a finding's risk accepted, rejected as wrong, or the ticket extended to fix
  /// it, or a round past the two allowed, of fixes at S7 or of the design's revisions at S3
  public mutating func decide(_ id: String, kind: String, reason: String) throws {
    let stamp = JSON.string(now)
    if kind == "round" {
      guard capped || designCap != nil else {
        throw TaskError("No finding waits on a round of fixes past those allowed")
      }

      json["grants"].append(["reason": .string(reason), "stage": designCap == nil ? "S7" : "S3", "at": stamp])
    } else if kind == "extend", id.isEmpty {
      // With no finding's id, a fix beyond the ticket that no out-of-scope finding names, or beyond an in-scope
      // finding's own fix, which the reviewer's handoff and the PR's report show
      json["extended"].append(["reason": .string(reason), "stage": .string(currentStage), "at": stamp])
    } else {
      // An id names one finding of either review, since both take ids from one count
      let key = openFindings.contains { $0["id"].string == id } ? "findings" : "designFindings"
      guard let finding = (openFindings + openDesignFindings).first(where: { $0["id"].string == id }) else {
        throw TaskError("No finding \(id) is open: task.sh status lists the findings")
      }

      let fix = key == "findings" ? "it gets fixed, task.sh back S4 --reason <why>" : "the design is revised"
      if kind == "accept", finding["severity"].string != "Medium" {
        throw TaskError(
          "The developer accepts the risk of a Medium finding only. \(id) is \(finding["severity"].string ?? ""): \(fix), unless the developer rejects it as wrong, task.sh decide \(id) reject --reason <the developer's words>"
        )
      }
      // A design finding has no scope: a change of the ticket's scope found at S2 or S3 is the review's question
      if kind == "extend", key == "designFindings" {
        throw TaskError(
          "\(id) is the design review's, which goes beyond the ticket only as its question to the developer. Record their decision on it: task.sh decide \(id) <accept|reject> --reason <the developer's words>"
        )
      }
      if kind == "extend", finding["inScope"].bool == true {
        throw TaskError(
          "Fixing \(id) is within the ticket. A fix beyond it, or one no finding names, is recorded with task.sh decide extend --reason <the developer's words>"
        )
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
