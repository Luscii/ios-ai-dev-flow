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

/// The task's saved state, as task.sh keeps it in .dev/tasks/<task>.json, with the reading the commands share
public struct TaskState {
  // MARK: Lifecycle

  public init(json: JSON, now: String) {
    self.json = json
    self.now = now
  }

  // MARK: Public

  /// What S7's round cap names before the developer's decision on each finding, which fixCapWays adds: another
  /// round, which a fix takes
  public static let roundCap = "another round, which a fix takes, task.sh decide round --reason <what they said>"

  public var json: JSON
  /// When this command runs, as every record it writes is stamped
  public let now: String
  /// What each detector found in the changes, by its risk, for a refusal to name with the risk's title: the tool
  /// sets it for the command it runs, and it's never saved with the task
  public var found: [String: String] = [:]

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

  /// The open findings that need a fix or the developer: a Low one waits, unfixed, and one the developer rejected
  /// or accepted gets no fix here
  public var needsAction: [JSON] {
    openFindings.filter { $0["severity"].string != "Low" && Self.settled($0) == false }
  }

  /// The findings that block the candidate, of those that need action now
  public var blocking: [JSON] {
    needsActionNow.filter { $0["severity"].isIn("Critical", "High") }
  }

  /// Whether the last candidate changes a screen whose captures no review has judged yet: they aren't recorded, or
  /// the review S7 holds of it is its code's, on the diff before them
  public var uiWaits: Bool {
    let candidate = lastCandidate
    guard candidate["ui"]["applies"].bool == true else {
      return false
    }

    let review = (try? stage("S7"))?["review"] ?? .null
    return Self.awaitsCaptures(candidate)
      || review["commit"] == candidate["commit"] && review["ui"]["outcome"] == "pending"
  }

  /// The findings that need action now: a UI/UX one waits while the candidate's UI waits for its review
  public var needsActionNow: [JSON] {
    if uiWaits {
      needsAction.filter { $0["part"] != "ui" }
    } else {
      needsAction
    }
  }

  /// The design review's open findings, kept apart from the code review's, so no stage after S3 reads them
  public var openDesignFindings: [JSON] {
    json["designFindings"].elements.filter { $0["status"].string == "open" }
  }

  /// The open design findings the session revises the design by, which block nothing: a Low one waits, and one the
  /// developer rejected or accepted gets no revision
  public var designNeedsAction: [JSON] {
    openDesignFindings.filter { $0["severity"].string != "Low" && Self.settled($0) == false }
  }

  /// Each candidate reviewed after the first is a round of fixes, but one recorded again on the commit the review
  /// before it covered
  public var rounds: Int {
    let candidates = json["candidates"].elements
    let commits = json["reviewed"].elements.compactMap { id in candidates.first { $0["id"] == id }?["commit"].string }
    return zip(commits, commits.dropFirst()).count { $0 != $1 }
  }

  /// S7's rounds: two, or once the developer grants one, one past the count they granted it at, whatever the rechecks
  /// that left nothing to fix had raised it to. A grant never resets the count
  public var allowedRounds: Int {
    json["grants"].elements.last?["rounds"].int.map { $0 + 1 } ?? 2
  }

  /// The ways on from S7's round cap, for its stop, back's refusal and review.sh's: roundCap's, or the developer's
  /// decision on each finding
  public var fixCapWays: String {
    "\(Self.roundCap), or their decision on each finding, task.sh decide <id> \(Self.decisions) --reason <what they said>"
  }

  /// Why the findings S7's reviews left wait on the developer, or nil: those that need action now, past the rounds
  /// they allow
  public var fixCap: String? {
    let todo = needsActionNow
    guard todo.isEmpty == false, rounds >= allowedRounds else {
      return nil
    }

    // The developer granted the last round only while the count is the one their grant allows: a round past it, as
    // one after a recheck with nothing to fix, ran without them
    let granted = rounds == allowedRounds ? json["grants"].elements.count : 0
    return "\(Self.need(todo)) after \(rounds) rounds of fixes, \(Self.most(granted))"
  }

  public var capped: Bool {
    fixCap != nil
  }

  /// The last candidate, or null
  public var lastCandidate: JSON {
    json["candidates"].elements.last ?? .null
  }

  /// The developer's current approval of a size past the limit, the last one recorded, or null when there's none
  public var sizeApproval: JSON {
    json["sizeApprovals"].elements.last ?? .null
  }

  /// A decided finding's decision with the developer's answer, as the checklist and the PR's report give it whatever
  /// a later review answers of it, or nil for one they neither rejected nor accepted
  public static func decided(_ finding: JSON) -> String? {
    let labels = ["accept": "Accepted by the developer", "reject": "Rejected by the developer"]
    return labels[finding["decision"]["kind"].string ?? ""].map {
      "\($0): \(finding["decision"]["reason"].string ?? "")"
    }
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

  /// Whether a candidate changes a screen and its captures aren't recorded yet: they follow its code's review
  public static func awaitsCaptures(_ candidate: JSON) -> Bool {
    candidate["ui"]["applies"].bool == true && candidate["ui"]["captures"] == .null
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
    for key in ["status", "reason", "by", "candidate", "review", "directed", "tests", "tree", "at"] {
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

  /// The risks' titles, each with what its detector found in the changes, when the command has it (`found`)
  public func titles(of risks: [String]) -> String {
    risks.lazy
      .map { risk in
        let title = config["risks"][risk]["title"].string ?? risk
        return found[risk].map { "\(title) (\($0))" } ?? title
      }
      .joined(separator: ", ")
  }

  /// The design, as long as its file still says what was recorded
  public func currentDesign(sha: String) throws {
    if design == .null {
      throw TaskError("No design is recorded. Write it, then: task.sh design <file>")
    }
    if design["sha"].string != sha {
      throw TaskError(
        "\(design["file"].string ?? "") changed after design v\(design["version"].int ?? 0) was recorded. Record it again: task.sh design <file>"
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
      // A design review's finding, which the checklist lists too, blocks nothing: the design's revision answers it
      let designs = openDesignFindings.filter { unknown.contains($0["id"].string ?? "") }
      throw TaskError(
        designs.isEmpty
          ? "No finding \(unknown.joined(separator: ", ")) is open: task.sh status lists the findings"
          : "\(Self.ids(designs)) of the design's review can't be named by a fix of the code: they block nothing, and the session revises the design by them"
      )
    }
    let chosen = needsAction + open.filter { named.contains($0["id"].string ?? "") }
    var seen = Set<String>()
    return chosen.sorted { ($0["id"].string ?? "") < ($1["id"].string ?? "") }.filter {
      seen.insert($0["id"].string ?? "").inserted
    }
  }

  /// Whether returning to stage i, at S6 or before, to fix findings is allowed: past the rounds the developer
  /// allows, or a design finding after the design, are refused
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
    if let cap = fixCap {
      throw TaskError("\(cap). Ask the developer: \(fixCapWays)")
    }
    let designFindings = todo.filter(Self.changesDesign)
    let designPosition = try position(designStage)
    if i > designPosition, designFindings.isEmpty == false {
      throw TaskError(
        "\(Self.ids(designFindings)) change the design, so the fix starts from \(designStage): task.sh back \(designStage) --reason <why>\(designStage == "S1" ? ", then task.sh classify design" : ""). \(Self.reroute)"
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

  /// The decisions that settle a finding, so it gets no fix in this task, whatever its severity: rejected as wrong,
  /// or accepted as right but not fixed here
  static let settling = ["accept", "reject"]

  /// The choices task.sh decide takes for a finding, as every stop and refusal names them
  static let decisions = "<accept|reject>"

  /// What a stop or refusal for findings' design route adds: the developer's decisions on a finding
  static let reroute = "Or the developer decides each: task.sh decide <id> \(decisions) --reason <what they said>"

  /// What the session revises the design by before it builds it, while no version is recorded since its review read
  /// one: the review's findings, which block nothing, or nil
  var designAdvice: String? {
    let todo = designNeedsAction
    let read = (try? stage("S3"))?["review"]["design"].int ?? 0
    guard isDesignTask, todo.isEmpty == false, design["version"].int ?? 0 <= read else {
      return nil
    }

    return
      "Revise the design by its review's findings, which block nothing, \(Self.ids(todo)), and record the revision: task.sh design <file>"
  }

  /// A text as a sentence of a message that goes on: its own end kept, a question's too, or a full stop
  static func sentence(_ text: String) -> String {
    text.last.map { ".?!".contains($0) } == true ? text : text + "."
  }

  /// "F1 still needs action", or "F1, F2 still need action"
  static func need(_ findings: [JSON]) -> String {
    "\(ids(findings)) still need\(findings.count == 1 ? "s" : "") action"
  }

  /// What a cap's rounds are: the most that run without the developer, or the last of them the round they granted
  static func most(_ granted: Int) -> String {
    if granted > 0 {
      "the last of them granted by the developer"
    } else {
      "the most without the developer"
    }
  }

  /// Whether the developer settled a finding
  static func settled(_ finding: JSON) -> Bool {
    settling.contains(finding["decision"]["kind"].string ?? "")
  }

  /// Whether a finding's fix changes the design: the reviewer routed it there
  static func changesDesign(_ finding: JSON) -> Bool {
    finding["route"].string == "design"
  }
}
