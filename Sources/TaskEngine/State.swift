import Foundation

// MARK: - TaskError

/// What a command refuses, printed to the session as the reason
public struct TaskError: Error, CustomStringConvertible, Equatable {
  // MARK: Lifecycle

  public init(_ message: String) {
    self.message = message
  }

  // MARK: Public

  public let message: String

  public var description: String {
    message
  }
}

extension JSON {
  /// Reads or sets a key, as jq's `.key` and `.key = value`; setting on anything but an object makes one
  public subscript(key: String) -> JSON {
    get { object?[key] ?? .null }
    set {
      var fields = object ?? [:]
      fields[key] = newValue
      self = .object(fields)
    }
  }

  /// Reads or sets an element, as jq's `.[i]`; setting past the end is refused
  public subscript(index: Int) -> JSON {
    get {
      guard let array, array.indices.contains(index) else {
        return .null
      }

      return array[index]
    }
    set {
      var elements = array ?? []
      precondition(elements.indices.contains(index), "No element \(index)")
      elements[index] = newValue
      self = .array(elements)
    }
  }

  /// The elements, or none for anything but an array, as jq's `(. // [])[]`
  public var elements: [JSON] {
    array ?? []
  }

  /// Adds an element, to an array or in place of null, as jq's `.x = (.x // []) + [value]`
  public mutating func append(_ value: JSON) {
    self = .array(elements + [value])
  }

  /// Merges fields into an object, as jq's `. + {...}`
  public mutating func merge(_ fields: [String: JSON]) {
    var merged = object ?? [:]
    for (key, value) in fields {
      merged[key] = value
    }
    self = .object(merged)
  }

  /// The object's fields, or none
  public var fields: [String: JSON] {
    object ?? [:]
  }

  /// Whether the value is one of these strings, as jq's `IN`
  public func isIn(_ values: String...) -> Bool {
    guard let string else {
      return false
    }

    return values.contains(string)
  }
}

// MARK: - Settings

/// The settings a session or reviewer works at
public struct Settings: Equatable {
  // MARK: Lifecycle

  public init?(_ json: JSON) {
    guard let family = json["family"].string, let model = json["model"].string else {
      return nil
    }

    self.family = family
    self.model = model
    effort = json["effort"].string
    reason = json["reason"].string
  }

  public init(family: String, model: String, effort: String?) {
    self.family = family
    self.model = model
    self.effort = effort
  }

  // MARK: Public

  public var family: String
  public var model: String
  public var effort: String?
  /// Why a reviewer is of the session's own family, which the config gives; nil for a reviewer of another family
  public var reason: String?

  public var json: JSON {
    var json: JSON = [
      "family": .string(family), "model": .string(model), "effort": effort.map { .string($0) } ?? .null,
    ]
    if let reason {
      json["reason"] = .string(reason)
    }
    return json
  }

  /// The model with its effort, as the checklist shows them
  public var at: String {
    if let effort {
      return "\(model) at \(effort)"
    }
    return "\(model), effort unknown"
  }
}

// MARK: - TaskState

/// The task's saved state, as task.sh keeps it in .task/<task>.json, with the reading the commands share
public struct TaskState {
  // MARK: Lifecycle

  public init(json: JSON, now: String) {
    self.json = json
    self.now = now
  }

  // MARK: Public

  /// The round cap's stop, and back's refusal at it: another round, which a fix takes, with an extend for a finding
  /// beyond the ticket, or the developer's decision on each finding
  public static let roundCap =
    "another round, which a fix takes, task.sh decide round --reason <what the developer decided>, with task.sh decide <id> extend --reason <what the developer decided> for a finding beyond the ticket, or their decision on each finding, task.sh decide <id> <accept|reject> --reason <what the developer decided>"

  public var json: JSON
  /// When this command runs, as every record it writes is stamped
  public let now: String

  public var kind: String {
    json["kind"].string ?? "ticket"
  }

  public var isTicket: Bool {
    kind == "ticket"
  }

  public var config: JSON {
    json["config"]
  }

  public var stages: [JSON] {
    json["stages"].elements
  }

  public var isDesignTask: Bool {
    json["classification"]["design"].bool == true
  }

  public var classifiedRisks: [String] {
    json["classification"]["risks"].elements.compactMap(\.string)
  }

  // MARK: Designs

  /// The design S2 recorded last
  public var design: JSON {
    json["designs"].elements.last ?? .null
  }

  // MARK: Findings

  public var openFindings: [JSON] {
    json["findings"].elements.filter { $0["status"].string == "open" }
  }

  /// The open findings that need a fix or the developer: a Low one waits as deferred, they accept the risk of a
  /// Medium one, and the developer rejects any one as wrong
  public var needsAction: [JSON] {
    openFindings.filter { $0["severity"].string != "Low" && $0["decision"]["kind"].isIn("accept", "reject") == false }
  }

  /// The findings that block the candidate
  public var blocking: [JSON] {
    needsAction.filter { $0["severity"].isIn("Critical", "High") }
  }

  /// The design review's open findings, kept apart from the code review's, so no stage after S3 reads them
  public var openDesignFindings: [JSON] {
    json["designFindings"].elements.filter { $0["status"].string == "open" }
  }

  /// The open design findings that need a revision or the developer, as needsAction says of the code's
  public var designNeedsAction: [JSON] {
    openDesignFindings.filter {
      $0["severity"].string != "Low" && $0["decision"]["kind"].isIn("accept", "reject") == false
    }
  }

  /// Each candidate reviewed after the first is a round of fixes, but one recorded again on the commit the review
  /// before it covered
  public var rounds: Int {
    let candidates = json["candidates"].elements
    let commits = json["reviewed"].elements.compactMap { id in candidates.first { $0["id"] == id }?["commit"].string }
    return zip(commits, commits.dropFirst()).count { $0 != $1 }
  }

  /// S7's rounds: two, and one for each the developer grants there
  public var allowedRounds: Int {
    2 + json["grants"].elements.count(where: { $0["stage"] != "S3" })
  }

  /// Each design S3 reviewed after the first is a round of revisions, as each commit reviewed after the first is S7's
  public var designRounds: Int {
    let results = (try? stage("S3")).map { $0["history"].elements + [$0] } ?? []
    return max(Set(results.compactMap { $0["review"]["design"].int }).count - 1, 0)
  }

  /// Why the design S3 reviewed last waits on the developer, or nil: it needs a revision, sent back or for its
  /// Medium findings, past the rounds they allow, two and one for each they grant at S3
  public var designCap: String? {
    guard isDesignTask, ["S2", "S3"].contains(currentStage), let s3 = try? stage("S3") else {
      return nil
    }

    let last = s3["review"] != .null ? s3 : s3["history"].elements.last ?? .null
    let todo = designNeedsAction
    let revise =
      last["review"]["findings"].bool == true
      ? todo.contains { $0["severity"].isIn("Critical", "High") }
        || todo.contains { $0["severity"].string == "Medium" } && last["status"] != "completed"
      : last["review"]["outcome"] == "changes-required"
        || (last["review"]["medium"].int ?? 0) > 0 && last["status"] != "completed"
    guard revise, designRounds >= 2 + json["grants"].elements.count(where: { $0["stage"] == "S3" }) else {
      return nil
    }

    return
      "Design v\(last["review"]["design"].int ?? 0) still needs a revision after \(designRounds) rounds, the most without the developer"
  }

  public var capped: Bool {
    needsAction.isEmpty == false && rounds >= allowedRounds
  }

  /// The last candidate, or null
  public var lastCandidate: JSON {
    json["candidates"].elements.last ?? .null
  }

  /// The developer's current approval of a size past the limit, the last one recorded, or null: a task saved before
  /// 3.0.0 has none
  public var sizeApproval: JSON {
    json["sizeApprovals"].elements.last ?? .null
  }

  /// The steps approved.sh ran on the developer's yes, each with their words, the command, its stage and its status
  public var approvedSteps: [JSON] {
    json["approved"].elements
  }

  // MARK: Settings

  /// The family a model belongs to, by its prefix
  public static func family(of model: String, in config: JSON) -> String? {
    config["families"]
      .fields
      .sorted { $0.key < $1.key }
      .first { model.hasPrefix($0.value["modelPrefix"].string ?? "\u{0}") }?
      .key
  }

  /// A model with its effort, checked against the families. The effort is null for a session with no way to
  /// read it; the reviewer always has one, from the configuration.
  public static func settings(model: String?, effort: String?, who: String, in config: JSON) throws -> Settings {
    guard let model, model.isEmpty == false else {
      throw TaskError("\(who) model is missing in .dev/config.json")
    }
    guard let family = family(of: model, in: config) else {
      throw TaskError("\(who) model \(model) is in no family of .dev/config.json")
    }

    let efforts = config["families"][family]["efforts"].elements.compactMap(\.string)
    if let effort, efforts.contains(effort) == false {
      throw TaskError("\(family) models have no \(effort) effort. Use one of: \(efforts.joined(separator: ", "))")
    }
    return Settings(family: family, model: model, effort: effort)
  }

  /// The session's settings and its reviewer's: of another family, or of the session's own with the config's reason
  public static func resolve(model: String?, effort: String?, in config: JSON) throws -> (
    session: Settings, reviewer: Settings,
  ) {
    let session = try settings(
      model: model, effort: (effort ?? "").isEmpty ? nil : effort, who: "The session's", in: config,
    )
    let configured = config["families"][session.family]["reviewer"]
    guard configured != .null else {
      throw TaskError(".dev/config.json has no reviewer for \(session.family) sessions")
    }
    guard let reviewerModel = configured["model"].string, reviewerModel.isEmpty == false,
      let reviewerEffort = configured["effort"].string, reviewerEffort.isEmpty == false
    else {
      throw TaskError("The reviewer's model or effort is missing in .dev/config.json")
    }

    var reviewer = try settings(model: reviewerModel, effort: reviewerEffort, who: "The reviewer's", in: config)
    if reviewer.family == session.family {
      guard let reason = configured["reason"].string, reason.isEmpty == false else {
        throw TaskError(
          "A \(session.family) session's reviewer, \(reviewerModel), is of its own family: give its reason in .dev/config.json, or a reviewer of another family"
        )
      }

      reviewer.reason = reason
    }
    return (session, reviewer)
  }

  public static func ids(_ findings: [JSON]) -> String {
    findings.compactMap { $0["id"].string }.joined(separator: ", ")
  }

  /// Who works a stage: the session or the reviewer, with the settings the task saved, or the developer
  public func by(stage: JSON) -> JSON {
    switch stage["owner"].string {
    case "session":
      json["session"]
    case "reviewer":
      json["reviewer"]
    default:
      ["who": "developer"]
    }
  }

  // MARK: Stages

  public func position(_ id: String) throws -> Int {
    guard let index = stages.firstIndex(where: { $0["id"].string == id }) else {
      throw TaskError("This checklist has no stage \(id)")
    }

    return index
  }

  public func stage(_ id: String) throws -> JSON {
    try stages[position(id)]
  }

  public func stageStatus(_ id: String) -> String {
    (try? stage(id))?["status"].string ?? ""
  }

  /// The stages' titles as a checklist gives them, by id: display text, so a task started before a rename shows the
  /// config's current names. Everything a gate, step or reviewer reads stays on the saved config.
  public mutating func retitle(from checklist: JSON) {
    for (index, stage) in stages.enumerated() {
      if let title = checklist.elements.first(where: { $0["id"] == stage["id"] })?["title"].string {
        json["stages"][index]["title"] = .string(title)
      }
    }
  }

  /// Moves a stage's result into its history, marked invalidated, and leaves the stage pending
  public func invalidated(_ stage: JSON, why: String) -> JSON {
    if stage["status"].string == "pending" {
      return stage
    }
    var result: [String: JSON] = [:]
    for key in ["status", "reason", "by", "candidate", "review", "directed", "tests", "sharedPR", "tree", "at"] {
      result[key] = stage[key]
    }
    result["invalidated"] = .string(why)
    result["invalidatedAt"] = .string(now)
    var history = stage["history"]
    history.append(.object(result))
    return [
      "id": stage["id"], "title": stage["title"], "owner": stage["owner"], "status": "pending", "history": history,
    ]
  }

  /// The changed paths outside those a detected risk's own PR may touch (its ownPR), with the risks that land
  /// alone: none for a risk whose logic the changes keep. With two such risks, a path has to be under both lists.
  public func strays(detected: [String], changed: [String]) -> (risks: [String], paths: [String]) {
    let unchanged = json["classification"]["unchanged"].elements.compactMap(\.string)
    let alone = detected.filter { config["risks"][$0]["ownPR"] != .null && unchanged.contains($0) == false }
    let paths = changed.filter { path in
      alone.contains { risk in
        config["risks"][risk]["ownPR"].elements.compactMap(\.string).contains { path.hasPrefix($0) } == false
      }
    }
    return (paths.isEmpty ? [] : alone, paths)
  }

  public func titles(of risks: [String]) -> String {
    risks.lazy.map { config["risks"][$0]["title"].string ?? $0 }.joined(separator: ", ")
  }

  /// The design, as long as its file still says what was recorded
  public func currentDesign(sha: String) throws {
    if design == .null {
      throw TaskError("No design is recorded. Write it, then: task.sh design <file>")
    }
    if design["sha"].string != sha {
      throw TaskError(
        "\(design["file"].string ?? "") changed after design v\(design["version"].int ?? 0) was recorded, so no review covers it. Record it again from S2: task.sh back S2 --reason <why>, then task.sh design <file>"
      )
    }
  }

  // MARK: Checks

  /// The last run of each check on a commit, by name
  public func checks(on commit: String) -> [JSON] {
    let runs = json["checks"].elements.filter { $0["commit"].string == commit }
    let names = Set(runs.compactMap { $0["name"].string }).sorted()
    return names.compactMap { name in runs.last { $0["name"].string == name } }
  }

  /// The checks of the configuration that didn't pass on a commit
  public func unchecked(_ commit: String) throws -> [String] {
    let configured = try Steps.checks(config)
    let passed = checks(on: commit).filter { $0["status"].string == "passed" }.compactMap { $0["name"].string }
    return configured.compactMap { $0["name"].string }.filter { passed.contains($0) == false }
  }

  // MARK: Steps

  /// Records a step a stage resolved: run, with its outcome and log, or skipped with its reason
  public mutating func recordStep(
    name: String, stage: String, source: String, command: String?, reason: String?, status: String, exit: Int32?,
    log: String?, started: String?,
  ) {
    json["steps"].append([
      "name": .string(name), "stage": .string(stage), "source": .string(source),
      "command": command.map { .string($0) } ?? .null, "reason": reason.map { .string($0) } ?? .null,
      "status": .string(status), "exit": exit.map { .int(Int($0)) } ?? .null, "log": log.map { .string($0) } ?? .null,
      "started": started.map { .string($0) } ?? .null, "at": .string(now),
    ])
    record(event: ["event": "step", "name": .string(name), "stage": .string(stage), "status": .string(status)])
  }

  /// The findings a fix addresses: each one that needs action, and the open ones the session names
  public func addressed(named: [String]) throws -> [JSON] {
    let open = openFindings
    let unknown = named.filter { name in open.contains { $0["id"].string == name } == false }
    if unknown.isEmpty == false {
      throw TaskError("No finding \(unknown.joined(separator: ", ")) is open: task.sh status lists the findings")
    }
    let chosen = needsAction + open.filter { named.contains($0["id"].string ?? "") }
    var seen = Set<String>()
    return chosen.sorted { ($0["id"].string ?? "") < ($1["id"].string ?? "") }.filter {
      seen.insert($0["id"].string ?? "").inserted
    }
  }

  /// Whether returning to stage i, at S6 or before, to fix findings is allowed: past the rounds the developer
  /// allows, a design finding after the design, a fix beyond the ticket without the developer, or a third fix of a
  /// finding before its root cause is investigated, are refused
  public func route(to i: Int, named: [String]) throws {
    let todo = try addressed(named: named)
    let designStage = isDesignTask ? "S2" : "S1"
    let s6 = try position("S6")
    if todo.isEmpty || i > s6 {
      return
    }
    // A return within a fix already routed, as the flow's own after a late commit, isn't routed again
    if todo.allSatisfy({ json["fixing"].elements.contains($0["id"]) }) {
      return
    }
    if capped {
      throw TaskError(
        "\(Self.ids(todo)) still need action after \(rounds) rounds of fixes, the most without the developer. Ask the developer: \(Self.roundCap)"
      )
    }
    let designFindings = todo.filter { $0["route"].string == "design" }
    let designPosition = try position(designStage)
    if i > designPosition, designFindings.isEmpty == false {
      throw TaskError(
        "\(Self.ids(designFindings)) change the design, so the fix starts from \(designStage): task.sh back \(designStage) --reason <why>\(designStage == "S1" ? ", then task.sh classify design" : "")"
      )
    }
    let beyond = todo.filter { $0["inScope"].bool == false && $0["decision"]["kind"].string != "extend" }
    if beyond.isEmpty == false {
      throw TaskError(
        "Fixing \(Self.ids(beyond)) goes beyond the ticket. Ask the developer: task.sh decide <id> <extend|accept|reject> --reason <what the developer decided>"
      )
    }
    let unexplained = todo.filter { finding in
      let attempts = finding["attempts"].int ?? 0
      return attempts >= 2 && finding["rootCauses"].elements.last?["attempts"].int != attempts
    }
    if unexplained.isEmpty == false {
      throw TaskError(
        "\(Self.ids(unexplained)) survived two fixes. Investigate the root cause before another: task.sh rootcause <id> --reason <what you found>"
      )
    }
  }

  // MARK: Writing

  public mutating func record(event: [String: JSON]) {
    var entry = event
    entry["at"] = .string(now)
    json["events"].append(.object(entry))
  }

  public mutating func update(stage index: Int, _ change: (inout JSON) -> Void) {
    var stage = stages[index]
    change(&stage)
    json["stages"][index] = stage
  }

  // MARK: Internal

  /// What the last review of the current design leaves to act on: the review, whether a Critical or High finding
  /// blocks the design, and how many Medium ones wait on a revision or the developer. A review this version recorded
  /// reads its findings as they stand, so a decision made after it counts; one an earlier version recorded, its
  /// own outcome and count
  var designVerdict: (review: JSON, blocked: Bool, medium: Int) {
    let s3 = (try? stage("S3")) ?? .null
    // S3 goes on from its own review, or from the one that sent this design back, whose findings the developer
    // decides: after any other return, the design is reviewed again
    let sent = json["designSentBack"]
    let review =
      s3["review"] != .null
      ? s3["review"]
      : s3["history"].elements.last {
        sent != .null && $0["review"]["id"] == sent["review"] && $0["review"]["design"] == sent["design"]
      }?["review"] ?? .null
    // An earlier version's record is matched as its gate matched it, by the design's sha alone
    let decided = review["findings"].bool == true
    guard review != .null, review["sha"] == design["sha"], decided == false || review["design"] == design["version"]
    else {
      return (.null, false, 0)
    }

    if decided {
      let todo = designNeedsAction
      return (
        review, todo.contains { $0["severity"].isIn("Critical", "High") },
        todo.count(where: { $0["severity"].string == "Medium" }),
      )
    }
    return (review, review["outcome"].string == "changes-required", review["medium"].int ?? 0)
  }

  /// Whether S2 may complete on the design a review sent back: the send-back is the last return, and the developer
  /// has decided each finding that blocked it
  var resolvedSendBack: Bool {
    let sent = json["designSentBack"]
    return sent != .null && sent["design"] == design["version"] && sent["sha"] == design["sha"]
      && sent["findings"].elements.allSatisfy { id in designNeedsAction.contains { $0["id"] == id } == false }
  }
}
