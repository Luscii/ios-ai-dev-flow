import Foundation
@testable import TaskEngine
import Testing

/// A workflow configuration like .dev/config.json, with two families and the ticket's stages
private let config: JSON = [
  "families": [
    "claude": [
      "modelPrefix": "claude-", "efforts": ["low", "medium", "high", "xhigh", "max"],
      "reviewer": ["model": "gpt-6.1-sol", "effort": "high"],
    ],
    "gpt": [
      "modelPrefix": "gpt-", "efforts": ["minimal", "low", "medium", "high", "xhigh"],
      "reviewer": ["model": "claude-opus-5-5", "effort": "high"],
    ],
  ],
  "steps": [
    "check": [
      ["name": "check", "command": "true"], ["name": "build", "command": "true"], ["name": "test", "command": "true"],
    ]
  ],
  "risks": [
    "schema": [
      "title": "a SwiftData schema or migration change", "detect": "^GuideKit/",
      "approval": "The developer approves the model design",
    ],
    "sync": ["title": "a change to sync behavior", "detect": "^TandemKit/"],
  ],
  "checklists": [
    "ticket": [
      ["id": "S1", "title": "Requirements and risk assessment", "owner": "session"],
      ["id": "S2", "title": "Technical design", "owner": "session"],
      ["id": "S3", "title": "Independent architecture review", "owner": "reviewer"],
      ["id": "S4", "title": "Implementation and tests", "owner": "session"],
      ["id": "S5", "title": "Local automated checks", "owner": "session"],
      ["id": "S6", "title": "Review candidate snapshot", "owner": "session"],
      ["id": "S7", "title": "Independent local review", "owner": "reviewer"],
      ["id": "S8", "title": "Final local gate", "owner": "session"],
      ["id": "PR", "title": "Open or update the PR", "owner": "session"],
      ["id": "S9", "title": "The developer's review", "owner": "developer"],
      ["id": "S10", "title": "Merge", "owner": "developer"],
    ]
  ],
]

private func started(effort: String? = "high") throws -> TaskState {
  try TaskState.start(
    task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5", effort: effort,
    config: config, now: "2026-10-26T10:00:00Z",
  )
}

// MARK: - SettingsTests

struct SettingsTests {
  @Test func `a claude session is reviewed by GPT`() throws {
    let state = try started()
    #expect(Settings(state.json["session"]) == Settings(family: "claude", model: "claude-opus-5-5", effort: "high"))
    #expect(Settings(state.json["reviewer"]) == Settings(family: "gpt", model: "gpt-6.1-sol", effort: "high"))
    #expect(state.stages[0]["status"].string == "active")
  }

  @Test func `an unknown effort is saved as none`() throws {
    let state = try started(effort: nil)
    #expect(state.json["session"]["effort"] == .null)
    #expect(state.show().contains("Session: claude-opus-5-5, effort unknown. Reviewer: gpt-6.1-sol at high."))
  }

  @Test func `a model switched to without an effort keeps the saved one, when its family takes it`() throws {
    var state = try started(effort: "high")
    try state.switchSettings(model: "claude-sonnet-5-5", effort: "", reason: "The developer switched to Sonnet")
    #expect(Settings(state.json["session"]) == Settings(family: "claude", model: "claude-sonnet-5-5", effort: "high"))
    state = try started(effort: "max")
    try state.switchSettings(model: "gpt-6.1-sol", effort: nil, reason: "The developer switched to GPT")
    #expect(Settings(state.json["session"]) == Settings(family: "gpt", model: "gpt-6.1-sol", effort: nil))
  }

  @Test func `an effort the family lacks is refused`() {
    #expect(throws: TaskError("gpt models have no max effort. Use one of: minimal, low, medium, high, xhigh")) {
      try TaskState.resolve(model: "gpt-6.1-sol", effort: "max", in: config)
    }
  }

  @Test func `a model in no family is refused`() {
    #expect(throws: TaskError("The session's model gemini-3 is in no family of .dev/config.json")) {
      try TaskState.resolve(model: "gemini-3", effort: "high", in: config)
    }
  }

  @Test func `a reviewer of the session's own family needs the config's reason, which it carries`() throws {
    var own = config
    own["families"]["claude"]["reviewer"] = ["model": "claude-opus-5-5", "effort": "high"]
    #expect(
      throws: TaskError(
        "A claude session's reviewer, claude-opus-5-5, is of its own family: give its reason in .dev/config.json, or a reviewer of another family"
      )
    ) {
      try TaskState.resolve(model: "claude-opus-5-5", effort: "max", in: own)
    }
    own["families"]["claude"]["reviewer"]["reason"] = "Only Claude is set up for this project"
    let reviewer = try TaskState.resolve(model: "claude-opus-5-5", effort: "max", in: own).reviewer
    #expect(reviewer.reason == "Only Claude is set up for this project")
    #expect(reviewer.json["reason"] == "Only Claude is set up for this project")
    let state = try TaskState.start(
      task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5", effort: "max",
      config: own, now: "2026-11-06T10:00:00Z",
    )
    #expect(try state.savedReviewer() == reviewer.json)
    #expect(
      state.show().contains(
        "Reviewer: claude-opus-5-5 at high, of the session's own family: Only Claude is set up for this project."
      )
    )
  }

  @Test func `a reason on another family's reviewer isn't saved, and a reviewer saved without one still follows`()
    throws
  {
    var given = config
    given["families"]["claude"]["reviewer"]["reason"] = "Not needed"
    let reviewer = try TaskState.resolve(model: "claude-opus-5-5", effort: "max", in: given).reviewer
    #expect(reviewer.reason == nil)
    #expect(reviewer.json["reason"] == .null)
    // A task 2.0.0 saved, whose reviewer has no reason key
    let state = try started()
    #expect(state.json["reviewer"].fields.keys.sorted() == ["effort", "family", "model"])
    #expect(try state.savedReviewer() == state.json["reviewer"])
  }
}

// MARK: - ChecklistTests

/// The checklist gives the settings once, in its header, and a stage's worker only when that isn't the session on
/// them: the reviewer and the developer by role, and a stage done before a switch with the settings it ran on
struct ChecklistTests {
  @Test func `the session's settings show once, a stage done before a switch with its own, and a commit short`()
    throws
  {
    var state = try CandidateGateTests.atS6()
    try CandidateGateTests.record(&state, noUI: true)
    var shown = state.show()
    #expect(shown.components(separatedBy: "claude-opus-5-5 at high").count == 2)
    #expect(shown.contains("Session: claude-opus-5-5 at high. Reviewer: gpt-6.1-sol at high.\n"))
    #expect(shown.contains("[x] S4  Implementation and tests\n"))
    #expect(shown.contains("[x] S6  Review candidate snapshot · abc1234\n"))
    #expect(shown.contains("[ ] S7  Independent local review · reviewer\n"))
    #expect(shown.contains("[ ] PR  Open or update the PR\n"))
    #expect(shown.contains("[ ] S10 Merge · developer"))
    try state.switchSettings(model: "claude-opus-5-5", effort: "max", reason: "The developer raised the effort")
    shown = state.show()
    #expect(shown.contains("Session: claude-opus-5-5 at max. Reviewer: gpt-6.1-sol at high.\n"))
    #expect(shown.contains("[x] S4  Implementation and tests · session: claude-opus-5-5 at high\n"))
  }

  @Test func `a decided finding shows what the developer said whatever a later review answers, then its note`() throws {
    var state = try started()
    let finding = { (id: String, severity: String, status: String, decision: JSON, note: String) -> JSON in
      [
        "id": .string(id), "severity": .string(severity), "part": "code", "location": "Hike.swift:1",
        "status": .string(status), "decision": decision, "notes": [["status": "fixed", "note": .string(note)]],
      ]
    }
    state.json["findings"] = [
      finding(
        "F1", "High", "fixed", ["kind": "reject", "reason": "The splits never re-sort"], "No longer applicable",
      ),
      finding("F2", "Medium", "fixed", ["kind": "accept", "reason": "Fine for 1.23"], "Sorted on load"),
      finding("F3", "Medium", "open", ["kind": "accept", "reason": "A hike has 60 splits"], ""),
      finding("F4", "High", "fixed", .null, "Sorted on load"),
    ]
    let shown = state.show()
    let line = "Hike.swift:1 · "
    #expect(
      shown.contains(
        "F1 High code · \(line)Rejected by the developer: The splits never re-sort · fixed: No longer applicable\n"
      )
    )
    #expect(
      shown.contains(
        "F2 Medium code · \(line)Accepted by the developer: Fine for 1.23 · fixed: Sorted on load\n"
      )
    )
    #expect(shown.contains("F3 Medium code · \(line)Accepted by the developer: A hike has 60 splits\n"))
    #expect(shown.hasSuffix("F4 High code · \(line)fixed"))
  }
}

// MARK: - ReviewCommandTests

/// A review continues its reviewer's session only through the command the task keeps
struct ReviewCommandTests {
  static func resumed(cli: String, command: JSON) throws -> JSON {
    var state = try GateTests.atS7()
    state.json["reviewCommand"] = command
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: cli, session: "thread-7")
    return try state.next(designSha: "missing", head: "abc1234def", tree: "tree", changed: [], tests: [])
  }

  @Test func `the checklist's header names the command that reviews, a script's as an adapter's`() throws {
    var state = try GateTests.atS7()
    #expect(state.show().contains("Reviewer: gpt-6.1-sol at high.\n"))
    for command in ["codex", "./Scripts/review-gpt.sh"] {
      state.json["reviewCommand"] = .string(command)
      #expect(state.show().contains("Reviewer: gpt-6.1-sol at high, through \(command).\n"))
    }
  }

  @Test func `the checklist's line of a review names the command that ran it, whatever reviews now`() throws {
    var state = try DecisionTests.reviewed([])
    state.json["reviewCommand"] = "./Scripts/review-gpt.sh"
    let shown = state.show()
    #expect(shown.contains("Reviewer: gpt-6.1-sol at high, through ./Scripts/review-gpt.sh.\n"))
    #expect(shown.contains("· review 1, through codex: code accepted, UI/UX not applicable"))
  }

  @Test func `a review continues through the task's command, and a switch to another starts a new one`() throws {
    #expect(try Self.resumed(cli: "codex", command: "codex")["resume"] == 1)
    #expect(try Self.resumed(cli: "codex", command: "./Scripts/review-gpt.sh")["resume"] == .null)
  }
}

// MARK: - ReviewedTests

/// A code review's answer is recorded only from review.sh's own run of it, still running, on the last candidate
struct ReviewedTests {
  static let answer: JSON = [
    "summary": "The candidate", "code": ["summary": "The code", "findings": []],
    "ui": ["summary": "The UI", "findings": []], "earlier": [], "questions": [],
  ]

  @Test func `an answer is recorded only from the run review sh is running, and only while it runs`() throws {
    var state = try GateTests.atS7()
    let refusal = TaskError(
      "Review 1 run 1 isn't the code review review.sh is running on candidate 1, so no answer of it is recorded"
    )
    #expect(throws: refusal) {
      try state.reviewed(reviewID: 1, run: 1, answer: Self.answer)
    }
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: ["scope": "full", "reason": "The whole candidate"],
    )
    try state.reviewed(reviewID: 1, run: 1, answer: Self.answer)
    #expect(try state.stage("S7")["review"]["code"]["outcome"] == "accepted")
    #expect(try state.stage("S7")["review"]["coverage"]["scope"] == "full")
    state.finishRun(reviewID: 1, run: 1, status: "answered", reason: "", reached: true, session: "thread-7")
    #expect(throws: refusal) {
      try state.reviewed(reviewID: 1, run: 1, answer: Self.answer)
    }
  }
}

// MARK: - GateTests

struct GateTests {
  /// A routine task with its first candidate recorded and S7 active, on commit abc1234def with diff sha "d1"
  static func atS7() throws -> TaskState {
    var state = try atS6()
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try state.setStage(
      "S7", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    return state
  }

  /// A routine task with S6 active on commit abc1234def, its checks passed
  static func atS6() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    for (stage, status) in [("S4", "active"), ("S4", "completed"), ("S5", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    for name in ["check", "build", "test"] {
      state.recordCheck(
        name: name, command: "true", commit: "abc1234def", status: "passed", reason: nil, log: "/tmp/log",
        started: state.now,
      )
    }
    for (stage, status) in [("S5", "completed"), ("S6", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    return state
  }

  @Test func `a routine task skips the design`() throws {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "A fix on an established pattern", detected: [])
    #expect(state.stageStatus("S2") == "skipped")
    #expect(state.stageStatus("S3") == "skipped")
    // The reason shows once, on the classification's line
    #expect(state.show().contains("[-] S2  Technical design · skipped: routine\n"))
    #expect(state.show().components(separatedBy: "A fix on an established pattern").count == 2)
  }

  @Test func `a detected risk cannot be left out`() throws {
    var state = try started()
    #expect(
      throws: TaskError(
        "The changes show a SwiftData schema or migration change, so classify with: task.sh classify design --risk schema --reason <why>, or --logic-unchanged <kind> for one whose logic they keep, or take the change out"
      )
    ) {
      try state.classify(as: "routine", risks: [], reason: "One line", detected: ["schema"])
    }
    // With what the detector found, which the tool sets for the command, the refusal names it after the title
    state.found = ["schema": "GuideKit/Sources/GuideKit/Hike.swift: +@Model", "sync": "TandemKit/Package.swift"]
    #expect(
      throws: TaskError(
        "The changes show a SwiftData schema or migration change (GuideKit/Sources/GuideKit/Hike.swift: +@Model), so classify with: task.sh classify design --risk schema --reason <why>, or --logic-unchanged <kind> for one whose logic they keep, or take the change out"
      )
    ) {
      try state.classify(as: "routine", risks: [], reason: "One line", detected: ["schema"])
    }
    // A risk with nothing found keeps its title alone
    let contracts = state.config["risks"]["contracts"]["title"].string ?? "contracts"
    #expect(state.titles(of: ["schema", "contracts"]).hasSuffix("+@Model), \(contracts)"))
  }

  @Test func `a detected risk whose logic is kept stays routine`() throws {
    var state = try started()
    try state.classify(
      as: "routine", risks: [], unchanged: ["schema"], reason: "A formatter's pass", detected: ["schema"],
    )
    #expect(state.stageStatus("S2") == "skipped")
    #expect(state.show().contains("Logic unchanged in the paths of a SwiftData schema or migration change"))
  }

  @Test func `s 5 needs every check on the commit`() throws {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.setStage(
      "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
      material: [], tree: "tree",
    )
    try state.setStage(
      "S5", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    #expect(throws: TaskError("check, build, test didn't pass on abc1234. Run: task.sh check")) {
      try state.setStage(
        "S5", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
        material: [], tree: "tree",
      )
    }
    for name in ["check", "build", "test"] {
      state.recordCheck(
        name: name, command: "true", commit: "abc1234def", status: "passed", reason: nil, log: "/tmp/log",
        started: state.now,
      )
    }
    try state.setStage(
      "S5", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
      material: [], tree: "tree",
    )
    #expect(state.stageStatus("S5") == "completed")
  }

  @Test func `a review the developer skipped passes the final gate on the candidate as recorded`() throws {
    var state = try Self.atS7()
    try state.setStage(
      "S7", "skipped", reason: "The developer skipped the review for this PR", designSha: "missing",
      detected: [], head: "abc1234def", material: ["d1"],
    )
    try state.setStage(
      "S8", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def",
      material: ["d1"],
    )
    #expect(
      throws: TaskError(
        "The worktree changed after candidate 1, abc1234. Check the change from S5: task.sh back S5 --reason <why>"
      )
    ) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "ffff999000",
        material: ["d1"],
      )
    }
    try state.setStage(
      "S8", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
      material: ["d1"],
    )
    #expect(state.stageStatus("S8") == "completed")
  }

  @Test func `a review that is blocked does not pass the final gate`() throws {
    var state = try Self.atS7()
    try state.setStage(
      "S7", "blocked", reason: "The reviewer is down", designSha: "missing", detected: [],
      head: "abc1234def", material: ["d1"],
    )
    #expect(throws: TaskError("S8 passes the candidate S7 reviewed. Complete S7 first: task.sh stage S7 completed")) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
        material: ["d1"],
      )
    }
  }

  @Test func `s 7 doesn't complete over the answer to the review's questions until a recheck reads it`() throws {
    var state = try Self.atS7()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    var asking = ReviewedTests.answer
    asking["questions"] = ["Should the splits show the stations?"]
    try state.reviewed(reviewID: 1, run: 1, answer: asking)
    state.finishRun(reviewID: 1, run: 1, status: "answered", reason: "", reached: true, session: "thread-1")
    try state.ask(stage: "S7", review: 1, questions: "Should the splits show the stations?")
    #expect(try state.answer(review: 1, reason: "Yes, each one") == "S7")
    try state.setStage(
      "S7", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    #expect(
      throws: TaskError(
        "Review 1's questions are answered, and its recheck reads the answer before S7 completes: run flow.sh, which has it rechecked"
      )
    ) {
      try state.setStage(
        "S7", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d1"],
      )
    }
  }

  @Test func `s 8 passes a design changed after its review, which sends nothing back to s 2`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try RoundsTests.review(&state, 1, outcome: "accepted", medium: 0)
    for (stage, status) in [("S3", "completed"), ("S4", "active"), ("S4", "completed"), ("S5", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    for name in ["check", "build", "test"] {
      state.recordCheck(
        name: name, command: "true", commit: "abc1234def", status: "passed", reason: nil, log: "/tmp/log",
        started: state.now,
      )
    }
    for (stage, status) in [("S5", "completed"), ("S6", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try state.setStage("S7", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    state.startReview(id: 2, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 2, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    try state.reviewed(reviewID: 2, run: 1, answer: ReviewedTests.answer)
    state.finishRun(reviewID: 2, run: 1, status: "answered", reason: "", reached: true, session: "thread-2")
    for (stage, status) in [("S7", "completed"), ("S8", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: ["d1"],
      )
    }
    // The design's file says another thing than the version its review read, which S8 no longer reads
    try state.setStage(
      "S8", "completed", reason: "", designSha: "d2", detected: [], head: "abc1234def", material: ["d1"],
    )
    #expect(state.stageStatus("S8") == "completed")
  }
}

// MARK: - CandidateGateTests

struct CandidateGateTests {
  /// A routine task with its checks passed on abc1234def and S6 active
  static func atS6() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    for (stage, status) in [("S4", "active"), ("S4", "completed"), ("S5", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    for name in ["check", "build", "test"] {
      state.recordCheck(
        name: name, command: "true", commit: "abc1234def", status: "passed", reason: nil, log: "/tmp/log",
        started: state.now,
      )
    }
    for (stage, status) in [("S5", "completed"), ("S6", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [], tree: "tree",
      )
    }
    return state
  }

  /// Records the candidate, and a visual one's captures, given, once S7 is active
  static func record(
    _ state: inout TaskState, noUI: Bool, captures: [JSON] = [], detected: [String] = [], override: String = "",
    previewed: [String] = [],
  ) throws {
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", noUI: noUI,
      reason: noUI ? "Only the store changed" : "", detected: detected, override: override,
    )
    if captures.isEmpty == false {
      try state.setStage(
        "S7", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
      )
      try state.recordCaptures(captures, previewed: previewed)
    }
  }

  static func preview(_ sources: [String], kind: String = "preview") -> JSON {
    ["id": 1, "kind": .string(kind), "file": "1.png", "sources": .array(sources.map { .string($0) })]
  }

  @Test func `a ui detect that is not a pattern refuses the start`() {
    var invalid = config
    invalid["ui"] = ["detect": "Text("]
    #expect(throws: TaskError("ui.detect in .dev/config.json isn't a pattern the gate can match: Text(")) {
      try TaskState.start(
        task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5",
        effort: "high", config: invalid, now: "2026-10-26T10:00:00Z",
      )
    }
  }

  @Test func `a tests key that is not a pattern refuses the start`() {
    var invalid = config
    invalid["tests"] = "^Test(Support"
    #expect(
      throws: TaskError("tests in .dev/config.json isn't a pattern the tests gate can match: ^Test(Support")
    ) {
      try TaskState.start(
        task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5",
        effort: "high", config: invalid, now: "2026-10-26T10:00:00Z",
      )
    }
  }

  @Test func `s 4 needs a test for a change to Swift outside tests`() throws {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    #expect(
      throws: TaskError(
        "The changes touch Swift outside tests (HikeKit/Sources/HikeKit/Hike.swift) and no test. Add the tests the change needs, or say why it needs none: task.sh stage S4 completed --no-tests --reason <why>"
      )
    ) {
      try state.setStage(
        "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
        material: [], untested: ["HikeKit/Sources/HikeKit/Hike.swift"],
      )
    }
    // With no such source, the escape has nothing to excuse, and saves no reason
    let before = state.json
    #expect(
      throws: TaskError(
        "No Swift source outside tests changed without a test, so --no-tests has nothing to excuse: task.sh stage S4 completed"
      )
    ) {
      try state.setStage(
        "S4", "completed", reason: "Dead code removed", designSha: "missing", detected: [], head: "abc1234def",
        material: [], noTests: "Dead code removed",
      )
    }
    #expect(state.json == before)
    try state.setStage(
      "S4", "completed", reason: "Dead code removed", designSha: "missing", detected: [],
      head: "abc1234def", material: [], untested: ["HikeKit/Sources/HikeKit/Hike.swift"], noTests: "Dead code removed",
    )
    #expect(
      try state.stage("S4")["tests"] == [
        "none": "Dead code removed", "sources": ["HikeKit/Sources/HikeKit/Hike.swift"],
      ]
    )
    #expect(
      state.show().contains(
        "[x] S4  Implementation and tests · no tests: Dead code removed"
      )
    )
    // A return to S4 decides it again, keeping the earlier reason in its history
    try state.setStage(
      "S5", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.back(to: "S4", reason: "A fix", fixes: [], by: "")
    #expect(try state.stage("S4")["tests"] == .null)
    #expect(try state.stage("S4")["history"][0]["tests"]["none"].string == "Dead code removed")
  }

  @Test func `a candidate without UI whose changes ui detect matches says what keeps the screen the same`() throws {
    var state = try Self.atS6()
    #expect(
      throws: TaskError(
        "The changes match ui.detect, so a screen may show them: +    Text(hike.name). Record the candidate as visual, whose captures follow its code review, or say what keeps every screen the same: task.sh candidate --no-ui --reason <why> --no-ui-reason <what>"
      )
    ) {
      try Self.record(&state, noUI: true, detected: ["+    Text(hike.name)"])
    }
    try Self.record(&state, noUI: true, detected: ["+    Text(hike.name)"], override: "The view is only renamed")
    let ui = state.lastCandidate["ui"]
    #expect(ui["detected"] == ["+    Text(hike.name)"])
    #expect(ui["override"].string == "The view is only renamed")
    #expect(state.stageStatus("S6") == "completed")
  }

  @Test func `a visual candidate records the changed files with previews that no preview capture names`() throws {
    let file = "HikeKit/Sources/HikeKit/Views/HikeView.swift"
    for captures in [
      [Self.preview([])], [Self.preview([file], kind: "simulator")], [Self.preview(["HikeKit/Sources/HikeKit/Vie"])],
    ] {
      var state = try Self.atS6()
      try Self.record(&state, noUI: false, captures: captures, previewed: [file])
      #expect(state.lastCandidate["ui"]["previews"] == ["files": [.string(file)], "uncovered": [.string(file)]])
      #expect(state.stageStatus("S6") == "completed")
    }
    var state = try Self.atS6()
    try Self.record(
      &state, noUI: false, captures: [Self.preview(["HikeKit/Sources/HikeKit/Views/"])], previewed: [file],
    )
    #expect(state.lastCandidate["ui"]["previews"] == ["files": [.string(file)], "uncovered": []])
  }

  @Test func `a source covers its files however it was written, from the root`() throws {
    let file = "HikeKit/Sources/HikeKit/Views/HikeView.swift"
    for source in ["./HikeKit/Sources/HikeKit/Views", ".", "HikeKit/Sources/HikeKit/Kit/../Views/", "./\(file)"] {
      var state = try Self.atS6()
      try Self.record(&state, noUI: false, captures: [Self.preview([source])], previewed: [file])
      #expect(state.lastCandidate["ui"]["previews"]["uncovered"] == [], "\(source)")
    }
    #expect(TaskState.fromRoot("../Views") == "../Views")
  }

  @Test func `a preview capture of the file itself covers it`() throws {
    var covered = try Self.atS6()
    try Self.record(&covered, noUI: false, captures: [Self.preview(["HikeView.swift"])], previewed: ["HikeView.swift"])
    #expect(covered.lastCandidate["ui"]["previews"]["uncovered"] == [])
  }
}

// MARK: - OrderTests

/// A ticket's stages go in order, and only the flow's skips pass: S2–S3 by a routine classification, and S7 by the
/// developer's decision. S10's completion is the merge, which merged.sh checks.
struct OrderTests {
  /// Sets a stage on the commit, tree and diff the fixtures record
  static func set(_ state: inout TaskState, _ id: String, _ status: String, reason: String = "") throws {
    try state.setStage(
      id, status, reason: reason, designSha: "missing", detected: [], head: "abc1234def", material: ["d1"],
      tree: "tree",
    )
  }

  @Test func `a skip other than the flow's is refused, and so is a stage before the ones ahead of it are done`()
    throws
  {
    var state = try started()
    #expect(throws: TaskError("Complete S1 by classifying the task: task.sh classify <routine|design> --reason <why>"))
    {
      try Self.set(&state, "S1", "skipped", reason: "Nothing to classify")
    }
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    #expect(
      throws: TaskError(
        "S4 is pending, before S5: a ticket's stages go in order, so complete S4 first: flow.sh names its step"
      )
    ) {
      try Self.set(&state, "S5", "active")
    }
    try Self.set(&state, "S4", "active")
    #expect(throws: TaskError("S4 is still active. Complete it first: flow.sh names its step")) {
      try Self.set(&state, "S5", "active")
    }
    // A design outside S2 names the way there, which each step below follows to a design recorded at S2: a routine
    // task's return to S1 to classify it again
    var task = state
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: a routine task has none, so to design it, task.sh back S1 --reason <why>, then task.sh classify design --reason <why>"
      )
    ) {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    }
    try task.back(to: "S1", reason: "It needs a design", fixes: [], by: "")
    try task.classify(as: "design", risks: [], reason: "It needs a design", detected: [])
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1") == 1)
    // A design task's S2 set active again while no later stage has started
    try task.setStage("S2", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: task.sh stage S2 active returns to it"
      )
    ) {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    }
    try Self.set(&task, "S2", "active")
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2") == 2)
    // And its return to S2 once S3 has
    try task.setStage("S2", "completed", reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    try Self.set(&task, "S3", "active")
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: task.sh back S2 --reason <why> returns to it"
      )
    ) {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3")
    }
    try task.back(to: "S2", reason: "The design changes", fixes: [], by: "")
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3") == 3)
    // An unclassified one is classified first
    var unclassified = try started()
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: classify the task first, task.sh classify design --reason <why>"
      )
    ) {
      _ = try unclassified.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    }
    try unclassified.classify(as: "design", risks: [], reason: "It needs a design", detected: [])
    #expect(try unclassified.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1") == 1)
    #expect(
      throws: TaskError(
        "S4 isn't skipped: a ticket skips only S2 and S3, by a routine classification, and S7, by the developer's decision. Complete S4 through its gate: flow.sh names its step"
      )
    ) {
      try Self.set(&state, "S4", "skipped", reason: "Nothing to implement")
    }
    #expect(state.stageStatus("S4") == "active")
  }

  @Test func `the developer's skip of s 7 passes once s 6 is done, and not before`() throws {
    var state = try GateTests.atS7()
    try Self.set(&state, "S7", "skipped", reason: "The developer skipped the review")
    #expect(state.stageStatus("S7") == "skipped")
    var early = try CandidateGateTests.atS6()
    #expect(
      throws: TaskError(
        "S6 is active, before S7: a ticket's stages go in order, so complete S6 first: flow.sh names its step"
      )
    ) {
      try Self.set(&early, "S7", "skipped", reason: "The developer skipped the review")
    }
  }

  @Test func `after a return, the stages go in order again`() throws {
    var state = try GateTests.atS7()
    try state.back(to: "S4", reason: "A fix", fixes: [], by: "")
    #expect(
      throws: TaskError(
        "S4 is active, before S5: a ticket's stages go in order, so complete S4 first: flow.sh names its step"
      )
    ) {
      try Self.set(&state, "S5", "completed")
    }
  }

  @Test func `the merge completes s 10 from any stage, with s 9, and leaves the others as they are`() throws {
    var state = try GateTests.atS7()
    try Self.set(&state, "S10", "completed")
    #expect(state.stageStatus("S10") == "completed")
    #expect(state.stageStatus("S9") == "completed")
    #expect(try state.stage("S9")["reason"] == "Merged")
    #expect(state.stageStatus("S7") == "active")
  }
}

// MARK: - TreeTests

/// S4 records the tree its rules read, and S5, the candidate and the flow hold every later commit to it
struct TreeTests {
  static let back: JSON = [
    "actor": "flow", "stage": "S4", "step": "back", "reason": "its rules haven't seen abc1234's tree",
  ]

  static func next(_ state: TaskState, tree: String) throws -> JSON {
    try state.next(designSha: "missing", head: "abc1234def", tree: tree, changed: [], tests: [])
  }

  @Test func `s 4's completion records the tree, which a return keeps in its history`() throws {
    var state = try CandidateGateTests.atS6()
    #expect(try state.stage("S4")["tree"] == "tree")
    try state.back(to: "S4", reason: "A fix", fixes: [], by: "")
    #expect(try state.stage("S4")["tree"] == .null)
    #expect(try state.stage("S4")["history"][0]["tree"] == "tree")
  }

  @Test func `s 5 and the candidate refuse a tree s 4 didn't complete on`() throws {
    var state = try CandidateGateTests.atS6()
    let refusal = TaskError(
      "S4 completed on another tree than abc1234's, so its rules haven't seen this commit. Complete S4 on it: task.sh back S4 --reason <why>, then task.sh stage S4 completed"
    )
    #expect(throws: refusal) {
      try state.recordCandidate(
        id: 1, commit: "abc1234def", base: "base", tree: "other", diff: "/tmp/diff", diffSha: "d1",
        noUI: true, reason: "Only the store changed",
      )
    }
    try state.back(to: "S5", reason: "A later commit", fixes: [], by: "")
    #expect(throws: refusal) {
      try state.setStage(
        "S5", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
        tree: "other",
      )
    }
  }

  @Test func `the flow takes another tree back through s 4 at s 5 and s 6`() throws {
    let atS6 = try CandidateGateTests.atS6()
    #expect(try Self.next(atS6, tree: "other") == Self.back)
    #expect(try Self.next(atS6, tree: "tree")["actor"] == "session")
    var atS5 = atS6
    try atS5.back(to: "S5", reason: "A later commit", fixes: [], by: "")
    #expect(try Self.next(atS5, tree: "other") == Self.back)
    #expect(try Self.next(atS5, tree: "tree")["step"] == "complete")
  }

  @Test func `a return within a fix already routed isn't routed again, and a first one is`() throws {
    var state = try GateTests.atS7()
    state.json["findings"] = [["id": "F1", "status": "open", "severity": "High", "route": "design"]]
    #expect(
      throws: TaskError(
        "F1 change the design, so the fix starts from S1: task.sh back S1 --reason <why>, then task.sh classify design. \(TaskState.reroute)"
      )
    ) {
      try state.route(to: 3, named: [])
    }
    state.json["fixing"] = ["F1"]
    try state.route(to: 3, named: [])
  }
}

// MARK: - PublishTurnTests

/// What the flow says at the PR stage: open the PR while the task has none, a first publish that stopped included
struct PublishTurnTests {
  @Test func `a first publish that stopped leaves the PR to open, and a partial one its update`() throws {
    var state = try GateTests.atS7()
    for (stage, status) in [("S7", "skipped"), ("S8", "active"), ("S8", "completed"), ("PR", "active")] {
      try OrderTests.set(&state, stage, status, reason: stage == "S7" ? "The developer skipped the review" : "")
    }
    #expect(try TreeTests.next(state, tree: "tree")["say"].string?.hasPrefix("Open the PR: publish.sh") == true)
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    #expect(
      try TreeTests.next(state, tree: "tree")["say"]
        == "PR #151 is published, but not all of it. Run publish.sh again to update it"
    )
  }

  @Test func `a push git refused names its remedy, until a publish of the candidate or another candidate`() throws {
    var state = try GateTests.atS7()
    for (stage, status) in [("S7", "skipped"), ("S8", "active"), ("S8", "completed"), ("PR", "active")] {
      try OrderTests.set(&state, stage, status, reason: stage == "S7" ? "The developer skipped the review" : "")
    }
    state.record(event: ["event": "push-refused", "candidate": 1])
    let first = try TreeTests.next(state, tree: "tree")["say"].string ?? ""
    #expect(
      first.hasSuffix(
        "Otherwise, once git can push, open the PR: publish.sh --title <title> --body <the filled-in PR template> [--screenshot <capture id>]..."
      )
    )
    // A first push meets a branch of the name origin already has, whose commits are never pulled in
    #expect(
      first.contains("origin already has a branch named chore/hike-screen") && first.contains("Never pull them in")
    )
    #expect(first.contains("git pull --rebase") == false)
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    let say = try TreeTests.next(state, tree: "tree")["say"].string ?? ""
    #expect(say.hasPrefix("git refused publish.sh's push of candidate 1, so nothing was published."))
    #expect(say.hasSuffix("Otherwise, once git can push, run publish.sh again"))
    #expect(say.contains("take them in, git pull --rebase origin chore/hike-screen, and go through the flow again"))
    // A push refused after the prune before it failed names the prune, and no pull of a branch that may be gone
    state.record(event: ["event": "push-refused", "candidate": 1, "pruned": false])
    #expect(
      try TreeTests.next(state, tree: "tree")["say"]
        == "git refused publish.sh's push of candidate 1 after git remote prune origin failed, so nothing was published: a tracking ref of a branch origin no longer has may have refused it. Once git remote prune origin passes, run publish.sh again"
    )
    try state.published(number: 151, url: "https://github.com/example/summit-ios/pull/151", complete: false)
    #expect(
      try TreeTests.next(state, tree: "tree")["say"]
        == "PR #151 is published, but not all of it. Run publish.sh again to update it"
    )
    state.record(event: ["event": "push-refused", "candidate": 2])
    #expect(try TreeTests.next(state, tree: "tree")["say"].string?.hasPrefix("PR #151 is published") == true)
  }
}

// MARK: - CoverageTests

struct CoverageTests {
  @Test func `a fix inside the findings files is targeted`() throws {
    var state = try started()
    state.json["findings"] = [["id": "F1", "location": "HikeScreen.swift:1", "status": "open", "severity": "High"]]
    let coverage = state.defaultCoverage(changed: ["HikeKit/Sources/HikeKit/HikeScreen.swift"])
    #expect(coverage["scope"].string == "targeted")
    #expect(
      coverage["reason"].string
        == "What changed since the last candidate reviewed touches only files the findings name: HikeKit/Sources/HikeKit/HikeScreen.swift"
    )
  }

  @Test func `a fix beyond them is full`() throws {
    var state = try started()
    state.json["findings"] = [["id": "F1", "location": "HikeScreen.swift:1", "status": "open", "severity": "High"]]
    let coverage = state.defaultCoverage(changed: ["HikeScreen.swift", "Store.swift"])
    #expect(coverage["scope"].string == "full")
    #expect(
      coverage["reason"].string
        == "What changed since the last candidate reviewed touches files no finding names: Store.swift"
    )
  }

  @Test func `each file of a location that names several counts`() throws {
    var state = try started()
    state.json["findings"] = [
      [
        "id": "F1", "location": "HikeScreen.swift:67; Store.swift:124, Sync.swift", "status": "open",
        "severity": "High",
      ]
    ]
    let changed = ["HikeKit/Sources/HikeKit/Store.swift", "Sync.swift"]
    #expect(state.defaultCoverage(changed: changed)["scope"].string == "targeted")
  }
}

// MARK: - TimingsTests

struct TimingsTests {
  @Test func `events replay into time per stage`() throws {
    var state = try started()
    state.json["events"] = [
      ["at": "2026-10-26T10:00:00Z", "event": "start"],
      ["at": "2026-10-26T10:03:00Z", "event": "classify", "as": "routine"],
      ["at": "2026-10-26T10:03:00Z", "event": "stage", "stage": "S4", "status": "active"],
      ["at": "2026-10-26T10:51:00Z", "event": "stage", "stage": "S4", "status": "completed"],
      ["at": "2026-10-26T10:51:00Z", "event": "stage", "stage": "S5", "status": "active"],
      ["at": "2026-10-26T11:03:00Z", "event": "stage", "stage": "S5", "status": "completed"],
      ["at": "2026-10-26T11:03:00Z", "event": "stage", "stage": "S7", "status": "blocked"],
    ]
    let timings = try state.timings(end: #require(Timings.seconds("2026-10-26T11:13:00Z")))
    #expect(timings.spent["S1"] == 180)
    #expect(timings.spent["S4"] == 2880)
    #expect(timings.spent["S5"] == 720)
    #expect(timings.waiting == 600)
    #expect(timings.total == 4380)
    #expect(Timings.minutes(timings.total) == "1h 13m")
    let text = try state.timingsText(end: #require(Timings.seconds("2026-10-26T11:13:00Z")), summary: true)
    #expect(
      text
        == "S1 3m, S4 48m, S5 12m; 0 review runs, 0s; 0 check runs, 0s; 10m waiting on the developer; 1h 13m since the start"
    )
  }

  @Test func `a release's time goes under its own stages, and the stage its checklist gives the developer waits`()
    throws
  {
    var state = try ReleaseTests.release()
    state.json["events"] = [
      ["at": "2026-10-26T10:00:00Z", "event": "start"],
      ["at": "2026-10-26T10:10:00Z", "event": "stage", "stage": "S11", "status": "completed"],
      ["at": "2026-10-26T10:10:00Z", "event": "stage", "stage": "S12", "status": "active"],
    ]
    let timings = try state.timings(end: #require(Timings.seconds("2026-10-26T11:10:00Z")))
    #expect(timings.spent["S11"] == 600 && timings.spent["S1"] == nil)
    #expect(timings.spent["S12"] == 3600 && timings.waiting == 3600)
    let text = try state.timingsText(end: #require(Timings.seconds("2026-10-26T11:10:00Z")), summary: true)
    #expect(text.hasPrefix("S11 10m, S12 1h 0m;"))
  }

  @Test
  func `the developer's review counts from the publish that completes the PR stage, and a partial one's from none`()
    throws
  {
    var state = try started()
    state.json["events"] = [
      ["at": "2026-10-26T10:00:00Z", "event": "stage", "stage": "PR", "status": "active"],
      ["at": "2026-10-26T10:01:00Z", "event": "published", "complete": false],
      ["at": "2026-10-26T10:02:00Z", "event": "published", "complete": true],
    ]
    let timings = try state.timings(end: #require(Timings.seconds("2026-10-26T10:12:00Z")))
    #expect(timings.spent["PR"] == 120)
    #expect(timings.spent["S9"] == 600)
    #expect(timings.waiting == 600)
  }
}

// MARK: - TicketTests

struct TicketTests {
  @Test func `a task records its ticket, and a chore's none`() throws {
    var state = try started()
    state.recordTicket("")
    #expect(state.ticket == "")
    state.recordTicket("/vault/issues/gates-02-publish.md")
    #expect(state.ticket == "/vault/issues/gates-02-publish.md")
  }

  @Test
  func `a moved note is the task's ticket and its reviews' context, with its move recorded and its text not taken`()
    throws
  {
    var state = try started()
    state.recordTicket("/vault/issues/hike-01.md")
    state.addContext(["/vault/issues/hike-01.md", "/vault/specs/hike.md"])
    state.recordTicketScope("a", change: nil)
    state.moveTicket(to: "/vault/done/hike-01.md")
    #expect(state.ticket == "/vault/done/hike-01.md")
    #expect(state.json["context"].elements.compactMap(\.string) == ["/vault/done/hike-01.md", "/vault/specs/hike.md"])
    #expect(state.json["ticketSha"] == "a")
    let move = state.json["events"].elements.last ?? .null
    #expect(move["event"] == "ticket-move" && move["from"] == "/vault/issues/hike-01.md")
    #expect(move["to"] == "/vault/done/hike-01.md")
  }

  @Test func `a change of the note the task takes is its scope from then on, recorded with its diff`() throws {
    var state = try started()
    state.recordTicketScope("a", change: nil)
    #expect(state.json["events"].elements.contains { $0["event"] == "ticket" } == false)
    state.recordTicketScope("b", change: (by: "classify", reason: "A fix on a pattern", diff: "/tmp/1.diff"))
    #expect(state.json["ticketSha"] == "b")
    let taken = state.json["events"].elements.last ?? .null
    #expect(taken["event"] == "ticket" && taken["stage"] == "S1" && taken["by"] == "classify")
    #expect(taken["reason"] == "A fix on a pattern" && taken["diff"] == "/tmp/1.diff")
  }
}

// MARK: - ReleaseTests

/// A release's own checklist, S11–S12, apart from its tickets
struct ReleaseTests {
  static func release() throws -> TaskState {
    var withRelease = config
    withRelease["checklists"]["release"] = [
      ["id": "S11", "title": "Release validation", "owner": "session"],
      ["id": "S12", "title": "Deploy and monitor", "owner": "developer"],
    ]
    return try TaskState.start(
      task: "release-1.0.0", kind: "release", branch: nil, model: "claude-opus-5-5", effort: "high",
      config: withRelease, now: "2026-10-26T10:00:00Z",
    )
  }

  @Test func `a release's stages go in order, and its validation isn't skipped`() throws {
    var state = try Self.release()
    let set = { (state: inout TaskState, id: String, status: String) in
      try state.setStage(id, status, reason: "No time", designSha: "", detected: [], head: "", material: [])
    }
    #expect(throws: TaskError.self) { try set(&state, "S11", "skipped") }
    #expect(throws: TaskError.self) { try set(&state, "S12", "completed") }
    #expect(throws: TaskError.self) { try set(&state, "S12", "skipped") }
    // Each refusal names a release's command, which task.sh finds by its version
    #expect(throws: TaskError("No later stage has a result. Use: task.sh stage S11 active --release <version>")) {
      try state.back(to: "S11", reason: "Validate again", fixes: [], by: "")
    }
    try set(&state, "S11", "active")
    #expect(
      throws: TaskError(
        "S11 is active, before S12, so the task hasn't reached S12 to return to it: task.sh stage S11 completed --release <version>"
      )
    ) {
      try state.back(to: "S12", reason: "Deploy again", fixes: [], by: "")
    }
    try set(&state, "S11", "completed")
    try set(&state, "S12", "completed")
    #expect(state.stageStatus("S12") == "completed")
    #expect(
      throws: TaskError(
        "Later stages have results. Return to S11 with: task.sh back S11 --reason <why> --release <version>"
      )
    ) {
      try set(&state, "S11", "active")
    }
  }
}

// MARK: - TitleTests

/// A started task shows the stages' titles the config gives now, by id, and keeps its own without them
struct TitleTests {
  @Test func `the titles follow the checklist by id, and no checklist changes none`() throws {
    var state = try started()
    var checklist = config["checklists"]["ticket"]
    checklist[9]["title"] = "The developer reviews the PR"
    state.retitle(from: .array(checklist.elements.reversed()))
    #expect(state.stages[9]["title"] == "The developer reviews the PR")
    #expect(state.stages[0]["title"] == "Requirements and risk assessment")
    #expect(state.config["checklists"]["ticket"][9]["title"] == "The developer's review")
    let before = state.json
    state.retitle(from: .null)
    #expect(state.json == before)
  }
}

// MARK: - SizeApprovalTests

/// The developer's approval of a size past the limit, recorded on the task with its count, which its later size
/// checks read
struct SizeApprovalTests {
  @Test func `a task the developer approved no size for has no approval, and its checklist no size line`() throws {
    let saved = try started().json
    #expect(saved["sizeApprovals"] == .null)
    let state = TaskState(json: saved, now: "2026-11-06T10:00:00Z")
    #expect(state.sizeApproval == .null)
    #expect(state.show().contains("Size:") == false)
  }

  @Test func `the last approval is the current one, with every field, its event, and its line on the checklist`()
    throws
  {
    var state = try started()
    state.approveSize(reason: "One ticket", count: 600, limit: 500, commit: "1a2b3c4", base: "0f0f0f0")
    state.approveSize(
      reason: "One ticket of seven parts, the developer's choice", count: 1562, limit: 500, commit: "5d6e7f8",
      base: "0f0f0f0",
    )
    #expect(state.json["sizeApprovals"].elements.count == 2)
    #expect(
      state.sizeApproval == [
        "reason": "One ticket of seven parts, the developer's choice", "count": 1562, "limit": 500,
        "commit": "5d6e7f8", "base": "0f0f0f0", "at": "2026-10-26T10:00:00Z",
      ]
    )
    #expect(
      state.json["events"].elements.last == [
        "event": "size", "count": 1562, "reason": "One ticket of seven parts, the developer's choice",
        "at": "2026-10-26T10:00:00Z",
      ]
    )
    #expect(
      state.show().contains(
        "Size: a size up to 1562 counted lines, approved by the developer: One ticket of seven parts, the developer's choice"
      )
    )
  }
}

// MARK: - Design route

/// A design task for the risk, with design v1 recorded and accepted by review 1, which leaves `medium` Medium design
/// findings open, F1 and on, and S3 active
private func reviewed(_ risk: String, config: JSON = config, medium: Int = 0) throws -> TaskState {
  var state = try TaskState.start(
    task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5", effort: "high",
    config: config, now: "2026-10-26T10:00:00Z",
  )
  try state.classify(as: "design", risks: [risk], reason: "A design", detected: [])
  _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
  for (stage, status) in [("S2", "completed"), ("S3", "active")] {
    try state.setStage(
      stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
  }
  let s3 = try state.position("S3")
  state.json["stages"][s3]["review"] = [
    "id": 1, "run": 1, "design": 1, "sha": "d1", "outcome": "accepted", "findings": true,
  ]
  state.json["designFindings"] = .array(
    (0..<medium).map { index in
      [
        "id": .string("F\(index + 1)"), "severity": "Medium", "status": "open", "part": "design",
        "location": "design.md:1", "evidence": "It shares one cache", "remedy": "Split it", "decision": .null,
      ]
    }
  )
  return state
}

// MARK: - WaitTests

struct WaitTests {
  /// A routine task at S4, waiting on the developer's answer at a stop of flow.sh's
  static func waiting() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    state.startWait(reason: "Which name the Splits section takes")
    return state
  }

  static func ended(_ state: TaskState) -> Bool {
    state.json["waiting"] == .null
      && state.json["events"].elements.last { $0["event"] == "wait" }?["status"] == "end"
  }

  @Test func `a decision, a skip of s 7, and a return end the wait`() throws {
    var state = try Self.waiting()
    state.json["findings"] = [["id": "F1", "status": "open", "severity": "Medium"]]
    try state.decide("F1", kind: "accept", reason: "The developer accepts it")
    #expect(Self.ended(state))
    #expect(state.show().hasSuffix("Accepted by the developer: The developer accepts it"))

    // A rejection is their answer too, of a High finding as of any
    state = try Self.waiting()
    state.json["designFindings"] = [["id": "F2", "status": "open", "severity": "High"]]
    try state.decide("F2", kind: "reject", reason: "A hike ends the process")
    #expect(Self.ended(state))
    #expect(throws: TaskError.self) { try state.decide("F3", kind: "reject", reason: "No such finding") }

    // The developer's skip of S7 is their answer too
    var skipped = try GateTests.atS7()
    skipped.startWait(reason: "Skip the review?")
    try OrderTests.set(&skipped, "S7", "skipped", reason: "The developer skips the review")
    #expect(Self.ended(skipped))

    state = try Self.waiting()
    for (stage, status) in [("S4", "completed"), ("S5", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
      )
    }
    try state.back(to: "S4", reason: "The developer: revise it", fixes: [], by: "")
    #expect(Self.ended(state))
  }

  @Test func `the developer's decision on a design finding, and their approval, end the wait`() throws {
    var state = try reviewed("schema", medium: 1)
    state.startWait(reason: "Should F1 wait for its own ticket?")
    try state.decide("F1", kind: "accept", reason: "The developer accepts the Medium finding")
    #expect(Self.ended(state))
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    state.startWait(reason: "The developer approves the model design, for design v1")
    try state.approve(risk: "schema", reason: "The developer approved the HikeGoal model in the chat", designSha: "d1")
    #expect(Self.ended(state))
  }

  @Test func `a size approval ends the wait`() throws {
    var state = try Self.waiting()
    state.approveSize(reason: "Up to 600", count: 600, limit: 500, commit: "abc1234def", base: "base")
    #expect(Self.ended(state))
  }

  @Test func `a stage set active that wasn't blocked, s 3 completed without a reason, and a switch alone keep it`()
    throws
  {
    var state = try reviewed("sync")
    state.startWait(reason: "Which name the Splits section takes")
    for (stage, status) in [("S3", "completed"), ("S4", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    try state.switchSettings(model: "claude-opus-5-5", effort: "max", reason: "The session read its effort")
    #expect(state.json["waiting"]["reason"] == "Which name the Splits section takes")
    state.answered()
    #expect(Self.ended(state))
    state.answered()
    #expect(state.json["events"].elements.count { $0["event"] == "wait" } == 2)
  }
}

// MARK: - AnswerTests

struct AnswerTests {
  /// A routine task at S4, which review 1's question blocks, waiting on the developer's answer
  static func asked() throws -> TaskState {
    var state = try WaitTests.waiting()
    try state.ask(stage: "S4", review: 1, questions: "Should the splits show the stations?")
    return state
  }

  static func active(_ state: inout TaskState) throws {
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
  }

  @Test func `a review's questions keep their stage blocked until the developer's answer is recorded`() throws {
    var state = try Self.asked()
    #expect(
      state.stageStatus("S4") == "blocked"
        && state.json["events"].elements.last?["reason"]
          == "Review 1 asks the developer: Should the splits show the stations?"
    )
    // No other status is set over them, a skip or a completion included
    for status in ["active", "completed", "skipped"] {
      #expect(
        throws: TaskError(
          "S4 is blocked: Review 1 asks the developer: Should the splits show the stations? Record the developer's answer, which sets S4 active again: task.sh answer 1 --reason <what they said>"
        )
      ) {
        try state.setStage(
          "S4", status, reason: "The developer said so", designSha: "missing", detected: [], head: "abc1234def",
          material: [],
        )
      }
    }
    #expect(try state.answer(review: 1, reason: "Yes, under each split") == "S4")
    #expect(
      state.json["answers"]
        == [
          [
            "review": 1, "stage": "S4", "questions": "Should the splits show the stations?",
            "answer": "Yes, under each split", "by": "developer", "at": "2026-10-26T10:00:00Z",
          ]
        ]
    )
    #expect(WaitTests.ended(state))
    try Self.active(&state)
    #expect(state.stageStatus("S4") == "active")
  }

  @Test func `only a stage a review's questions block takes an answer`() throws {
    var state = try WaitTests.waiting()
    #expect(throws: TaskError("No stage is blocked on review 1's questions, so it has none to answer")) {
      try state.answer(review: 1, reason: "Yes")
    }
    state = try Self.asked()
    #expect(throws: TaskError("No stage is blocked on review 2's questions, so it has none to answer")) {
      try state.answer(review: 2, reason: "Yes")
    }
  }

  @Test func `a return keeps a review's questions until they're answered`() throws {
    var state = try Self.asked()
    #expect(
      throws: TaskError(
        "S4 is blocked: Review 1 asks the developer: Should the splits show the stations? Record the developer's answer before returning: task.sh answer 1 --reason <what they said>"
      )
    ) {
      try state.back(to: "S1", reason: "Classify it again", fixes: [], by: "")
    }
    _ = try state.answer(review: 1, reason: "Yes")
    try Self.active(&state)
    try state.back(to: "S1", reason: "Classify it again", fixes: [], by: "")
    #expect(state.stageStatus("S1") == "active")
  }

  @Test func `flow's stop at a stage a review's questions block names the answer`() throws {
    let state = try Self.asked()
    let next = try state.next(
      designSha: "missing", head: "abc1234def", tree: "tree", changed: [], tests: [],
    )
    #expect(next["actor"] == "developer")
    #expect(
      next["say"]
        == "S4 is blocked: Review 1 asks the developer: Should the splits show the stations? Once the developer answers, record their answer, which sets S4 active again: task.sh answer 1 --reason <what they said>. Then run flow.sh"
    )
  }
}

// MARK: - DetectConfigTests

struct DetectConfigTests {
  static func start(_ config: JSON) throws {
    _ = try TaskState.start(
      task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5", effort: "high",
      config: config, now: "2026-10-26T10:00:00Z",
    )
  }

  @Test func `a risk's detect the flow can't read refuses the start`() {
    let unreadable: [JSON] = [
      "Text(", 3, [:], ["kit": 3], ["kits": 3], ["lines": 40], ["kits": 0, "lines": 40], ["kits": 3, "lines": -1],
      ["kits": "3", "lines": 40], ["publicProtocols": false], ["publicAPI": false],
      ["publicAPI": true, "pattern": "("],
      ["pattern": 3], ["publicAPI": true, "patterns": "^Package\\.swift$"],
    ]
    for detect in unreadable {
      var invalid = config
      invalid["risks"]["kits"] = ["title": "a substantial change across several Kits", "detect": detect]
      #expect(
        throws: TaskError(
          "risks.kits.detect in .dev/config.json is neither a pattern nor detectors the flow knows: {\"kits\": <count>, \"lines\": <count>}, {\"publicProtocols\": true}, {\"publicAPI\": true}, and a \"pattern\" beside them"
        )
      ) {
        try Self.start(invalid)
      }
    }
  }

  @Test func `the checks, a step, or a checklist the gates can't read refuses the start`() {
    var noChecks = config
    noChecks["steps"]["check"] = []
    #expect(throws: TaskError(".dev/config.json needs steps.check, a list of checks each with its name and command")) {
      try Self.start(noChecks)
    }
    var noReason = config
    noReason["steps"]["after-merge"] = ["skip": ""]
    #expect(
      throws: TaskError(
        "steps.after-merge in .dev/config.json is a skip with no reason. Give its command, or {\"skip\": \"<why>\"}"
      )
    ) {
      try Self.start(noReason)
    }
    var reordered = config
    let stages = config["checklists"]["ticket"].elements
    reordered["checklists"]["ticket"] = .array(Array(stages.dropFirst()) + [stages[0]])
    #expect(
      throws: TaskError(
        "checklists.ticket in .dev/config.json has the stages S2, S3, S4, S5, S6, S7, S8, PR, S9, S10, S1, and the gates work S1, S2, S3, S4, S5, S6, S7, S8, PR, S9, S10, in that order"
      )
    ) {
      try Self.start(reordered)
    }
  }

  @Test func `each detect the flow knows starts`() throws {
    var valid = config
    valid["risks"]["kits"] = ["title": "a substantial change across several Kits", "detect": ["kits": 3, "lines": 40]]
    valid["risks"]["contracts"] = [
      "title": "a change to a shared service contract", "detect": ["publicProtocols": true],
    ]
    valid["risks"]["both"] = ["title": "both", "detect": ["kits": 2, "lines": 0, "publicProtocols": true]]
    valid["risks"]["api"] = [
      "title": "the engine's API", "detect": ["publicAPI": true, "pattern": "^Package\\.swift$"],
    ]
    valid["risks"]["named"] = [
      "title": "a protocol or a path", "detect": ["publicProtocols": true, "pattern": "^GuideKit/"],
    ]
    valid["risks"]["empty"] = ["title": "nothing yet"]
    try Self.start(valid)
  }

  @Test func `the template's config starts a task`() throws {
    let template = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Templates/config.json")
    try Self.start(JSON.read(file: template))
  }

  @Test func `the template's config skips the release's steps, so a fresh project's first release completes s 11`()
    throws
  {
    let template = try JSON.read(
      file: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Templates/config.json")
    )
    for step in ["validate-release", "deploy"] {
      guard case .skipped(let reason) = Steps.entry(step, in: template) else {
        Issue.record("The template's \(step) isn't skipped")
        continue
      }

      #expect(reason.contains("replace this skip"))
    }
  }

  @Test func `idle is a step, optional, which the template gives an app as its simulators' shutdown`() throws {
    let template = try JSON.read(
      file: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Templates/config.json")
    )
    #expect(Steps.names.contains("idle"))
    #expect(Steps.entry("idle", in: template) == .command("./Scripts/simulators.sh shutdown"))
    #expect(Steps.entry("idle", in: ["steps": [:]]) == .absent)
    // A config without it starts a task, where one that names it wrongly doesn't
    var config = template
    config["steps"]["idle"] = .null
    try Self.start(config)
    config["steps"]["idle"] = ["skip": ""]
    #expect(throws: TaskError.self) { try Self.start(config) }
  }
}

// MARK: - RoleTests

/// A stage's owner: the session, the reviewer or the developer
struct RoleTests {
  @Test func `an owner that's no role still refuses the start`() {
    var invalid = config
    invalid["checklists"]["ticket"][3]["owner"] = "claude-sonnet-5-5"
    #expect(
      throws: TaskError("Every stage in .dev/config.json is owned by the session, the reviewer, or the developer")
    ) {
      try DetectConfigTests.start(invalid)
    }
  }
}

// MARK: - AuditFixTests

/// The engine's fixes from the audit of 3.0.0, each reproducing what it found
struct AuditFixTests {
  static func reviewing() throws -> TaskState {
    var state = try GateTests.atS7()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    for run in [1, 2] {
      state.startRun(
        reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
        result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: ["scope": "full", "reason": "All of it"],
      )
    }
    return state
  }

  @Test func `an answer that comes after the task left s 7 isn't recorded, and the task stays movable`() throws {
    var state = try Self.reviewing()
    try state.back(to: "S4", reason: "A fix while the review runs", fixes: [], by: "")
    #expect(
      throws: TaskError(
        "S7 isn't active, so review 1 run 2's answer, which came after the task left S7, isn't recorded: the review runs again once S7 is active"
      )
    ) {
      try state.reviewed(reviewID: 1, run: 2, answer: ReviewedTests.answer)
    }
    #expect(state.stageStatus("S7") == "pending")
    #expect(state.stageStatus("S4") == "active")
  }

  @Test func `an architecture answer covers only the design recorded now, from the run that's running`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["schema"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try state.setStage(stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    }
    let first = state.design
    state.startReview(id: 1, type: "architecture", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 1, run: 1, candidate: "", design: first, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    // The session goes back to S2 and records v2 while v1's review runs, and S3 is active again
    try state.back(to: "S2", reason: "A better design", fixes: [], by: "")
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try state.setStage(stage, status, reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    }

    #expect(
      throws: TaskError(
        "Review 1 run 1 isn't the architecture review running on design v2, so its answer isn't recorded: the review runs again on that design"
      )
    ) {
      try state.recordArchitectureReview(reviewID: 1, run: 1, design: first, answer: RoundsTests.answer([]))
    }
  }

  @Test func `a run's end is recorded on that run, not on the review's last`() throws {
    var state = try Self.reviewing()
    state.finishRun(reviewID: 1, run: 1, status: "failed", reason: "It stopped", reached: false, session: "")
    #expect(state.review(1)["runs"].elements.map(\.["status"]) == ["failed", "running"])
  }

  @Test func `two checks of one name, or one without its command, are refused`() {
    #expect(
      throws: TaskError(
        "steps.check names build more than once in .dev/config.json: give each check a name of its own"
      )
    ) {
      try Steps.checks([
        "steps": ["check": [["name": "build", "command": "swift build"], ["name": "build", "command": "swift test"]]]
      ])
    }
    for blank in [" ", "\n", " \n\t"] {
      #expect(throws: TaskError("steps.check's lint has no command in .dev/config.json: give it the command it runs")) {
        try Steps.checks(["steps": ["check": [["name": "lint", "command": .string(blank)]]]])
      }
    }
  }

  @Test func `a number past Int's range, or with a fraction, reads as none`() {
    #expect(JSON.double(1e19).int == nil)
    #expect(JSON.double(2.5).int == nil)
    #expect(JSON.double(3).int == 3)
  }

  @Test func `a config without risks refuses the start, since no ticket could leave s 1`() {
    var bare = config
    bare["risks"] = .null
    #expect(
      throws: TaskError(
        ".dev/config.json needs risks, the risks a ticket is classified by, as an object: {} when the project has none"
      )
    ) {
      try TaskState.start(
        task: "chore-hike-screen", kind: "ticket", branch: "chore/hike-screen", model: "claude-opus-5-5",
        effort: "high", config: bare, now: "2026-10-26T10:00:00Z",
      )
    }
  }

  @Test func `validate reads a config as the start of each kind does, with no session, and returns its checklist`()
    throws
  {
    var both = config
    both["checklists"]["release"] = [
      ["id": "S11", "title": "Release validation", "owner": "session"],
      ["id": "S12", "title": "Deploy and monitor", "owner": "developer"],
    ]
    #expect(try TaskState.validate(config: both, kind: "release").elements.map { $0["id"].string } == ["S11", "S12"])
    _ = try TaskState.validate(config: config, kind: "ticket")
    #expect(throws: TaskError(".dev/config.json has no release checklist")) {
      try TaskState.validate(config: config, kind: "release")
    }
    var bare = config
    bare["risks"] = .null
    #expect(
      throws: TaskError(
        ".dev/config.json needs risks, the risks a ticket is classified by, as an object: {} when the project has none"
      )
    ) {
      try TaskState.validate(config: bare, kind: "ticket")
    }
  }

  @Test func `s 4's completion replaces an earlier completion's escapes`() throws {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try OrderTests.set(&state, "S4", "active")
    try state.setStage(
      "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
      tree: "tree", untested: ["Hike.swift"], noTests: "Dead code removed",
    )
    #expect(try state.stage("S4")["tests"]["none"] == "Dead code removed")
    try OrderTests.set(&state, "S4", "active")
    try OrderTests.set(&state, "S4", "completed")
    #expect(try state.stage("S4")["tests"] == .null)
  }

  @Test func `the merge completes a blocked s 9`() throws {
    var state = try GateTests.atS7()
    var stages = state.json["stages"].elements
    let review = try #require(stages.firstIndex { $0["id"] == "S9" })
    stages[review]["status"] = "blocked"
    state.json["stages"] = .array(stages)
    try OrderTests.set(&state, "S10", "completed")
    #expect(state.stageStatus("S9") == "completed")
  }

  @Test func `a publish that left the pr stage active counts there, and a return from a block is no new visit`() throws
  {
    var state = try started()
    state.json["events"] = [
      ["at": "2026-10-26T10:00:00Z", "event": "start"],
      ["at": "2026-10-26T10:01:00Z", "event": "stage", "stage": "S4", "status": "active"],
      ["at": "2026-10-26T10:02:00Z", "event": "stage", "stage": "S4", "status": "blocked"],
      ["at": "2026-10-26T10:02:30Z", "event": "decide", "finding": "F1", "decision": "accept"],
      ["at": "2026-10-26T10:03:00Z", "event": "stage", "stage": "S4", "status": "active"],
      ["at": "2026-10-26T10:04:00Z", "event": "stage", "stage": "PR", "status": "active"],
      ["at": "2026-10-26T10:05:00Z", "event": "published", "pr": 1, "candidate": 1, "complete": false],
      ["at": "2026-10-26T10:07:00Z", "event": "published", "pr": 1, "candidate": 1, "complete": true],
    ]
    let timings = try state.timings(end: #require(Timings.seconds("2026-10-26T10:10:00Z")))
    #expect(timings.visits["S4"] == 1)
    #expect(timings.spent["PR"] == 180)
  }
}

// MARK: - RunReviewTests

struct RunReviewTests {
  /// A routine task through S9's start, as its record holds them: each run, return and escape a run can have, the
  /// ones that aren't anomalies among them, each at its own minute
  static func eventful() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    let at = { (minute: Int) in JSON.string("2026-10-26T10:\(minute < 10 ? "0" : "")\(minute):00Z") }
    state.json["created"] = at(1)
    state.json["events"] = [
      ["event": "classify", "as": "routine", "unchanged": ["sync"], "reason": "A formatter's pass", "at": at(2)],
      ["event": "classify", "as": "routine", "unchanged": [], "reason": "Routine", "at": at(2)],
      [
        "event": "back", "stage": "S2", "reason": "F1 changes the design", "fixing": [],
        "at": at(3),
      ],
      ["event": "back", "stage": "S4", "reason": "Fix F1", "fixing": ["F1"], "at": at(4)],
      ["event": "back", "stage": "S4", "reason": "HEAD moved after the checks", "fixing": [], "at": at(5)],
      ["event": "back", "stage": "S4", "reason": "Rename the screen", "fixing": [], "by": "developer", "at": at(30)],
    ]
    let s4 = try state.position("S4")
    state.json["stages"][s4]["tests"] = ["none": "Only a comment", "sources": ["Summit/Hike.swift"]]
    state.json["stages"][s4]["at"] = at(12)
    state.json["stages"][s4]["history"] = [
      ["status": "completed", "tests": ["none": "Only a comment", "sources": ["Summit/Hike.swift"]], "at": at(6)]
    ]
    state.json["checks"] = [
      ["name": "build", "commit": "abc1234def", "status": "passed", "at": at(8)],
      ["name": "test", "commit": "abc1234def", "status": "failed", "reason": "It exited with 1", "at": at(9)],
      [
        "name": "format", "commit": "abc1234def", "status": "changed-sources",
        "reason": "It changed the sources. Commit its changes if they're right, and check the new commit", "at": at(10),
      ],
    ]
    state.json["steps"] = [
      ["name": "idle", "stage": "S6", "status": "failed", "exit": 3, "at": at(11)],
      // One stopped at its limit, which a command that handles the TERM ends with 0
      [
        "name": "idle", "stage": "S7", "status": "failed", "exit": 0, "at": at(12),
        "reason": "ran past its limit of 120 seconds",
      ],
      ["name": "after-merge", "stage": "S10", "status": "passed", "exit": 0, "at": at(40)],
    ]
    state.json["reviews"] = [
      [
        "id": 1, "type": "code",
        "runs": [
          [
            "run": 1, "status": "failed", "reason": "It timed out after 30 minutes, and was stopped.",
            "started": at(13), "finished": at(14),
          ],
          ["run": 2, "status": "interrupted", "reason": "It stopped before answering.", "started": at(15)],
          ["run": 3, "status": "answered", "reason": "Accepted", "started": at(16), "finished": at(17)],
        ],
      ]
    ]
    state.json["candidates"] = [
      [
        "id": 1, "at": at(18),
        "ui": [
          "applies": false, "reason": "No screen", "detected": ["Text(\"Splits\")"],
          "override": "The label's text is the same",
        ],
      ],
      [
        "id": 2, "at": at(19),
        "ui": [
          "applies": true, "captures": [],
          "previews": ["files": ["Summit/Hike.swift"], "uncovered": ["Summit/Hike.swift"]],
        ],
      ],
      ["id": 3, "at": at(20), "ui": ["applies": false, "reason": "Only the store changed"]],
    ]
    state.json["sizeApprovals"] = [
      [
        "reason": "One ticket, the developer's choice", "count": 620, "limit": 500, "commit": "c", "base": "b",
        "at": at(21),
      ]
    ]
    return state
  }

  @Test func `a note is one line at its stage and time, and an empty one is refused`() throws {
    #expect(
      try RunLog.note("The start refused\n   the variable's path \n", stage: "S1", at: "2026-10-26T10:00:00Z") == [
        "kind": "note", "text": "The start refused the variable's path", "stage": "S1", "at": "2026-10-26T10:00:00Z",
      ]
    )
    for empty in ["", " \n\t "] {
      #expect(
        throws: TaskError("Say what broke, needed a workaround or showed a skill gap: task.sh note \"<what happened>\"")
      ) {
        try RunLog.note(empty, stage: "S1", at: "2026-10-26T10:00:00Z")
      }
    }
  }

  @Test func `a denial keeps its call's first line, cut at 200 characters`() {
    let denial = { (command: String) in
      RunLog.denial(
        command: command, reason: "A push goes through publish.sh", stage: "S5", at: "2026-10-26T10:00:00Z",
      )
    }
    #expect(
      denial("git push origin HEAD\n") == [
        "kind": "denial", "command": "git push origin HEAD", "reason": "A push goes through publish.sh",
        "stage": "S5", "at": "2026-10-26T10:00:00Z",
      ]
    )
    #expect(denial("cat > x <<EOF\nlines\nEOF")["command"] == "cat > x <<EOF…")
    #expect(denial(String(repeating: "a", count: 201))["command"].string == String(repeating: "a", count: 200) + "…")
  }

  @Test func `the run's record lists each anomaly with the log's entries, oldest first, and nothing else`() throws {
    let log = RunLog(entries: [
      ["kind": "note", "text": "The suites failed on a busy computer", "stage": "S5", "at": "2026-10-26T10:09:00Z"],
      [
        "kind": "denial", "command": "git push", "reason": "A push goes through publish.sh", "stage": "S8",
        "at": "2026-10-26T10:22:00Z",
      ],
      ["kind": "review", "logged": [], "nothing": "The record", "at": "2026-10-26T10:50:00Z"],
    ])
    #expect(
      try Self.eventful().runRecord(log) == [
        "2026-10-26T10:02:00Z · Classified with --logic-unchanged sync: A formatter's pass",
        "2026-10-26T10:05:00Z · Back to S4: HEAD moved after the checks",
        "2026-10-26T10:06:00Z · S4 completed with --no-tests for Summit/Hike.swift: Only a comment",
        "2026-10-26T10:09:00Z · Note at S5: The suites failed on a busy computer",
        "2026-10-26T10:09:00Z · Check test on abc1234: failed. It exited with 1",
        "2026-10-26T10:10:00Z · Check format on abc1234: changed-sources. It changed the sources. Commit its changes if they're right, and check the new commit",
        "2026-10-26T10:11:00Z · Step idle at S6 exited with 3",
        "2026-10-26T10:12:00Z · Step idle at S7 ran past its limit of 120 seconds",
        "2026-10-26T10:14:00Z · Review 1 (code) run 1: failed. It timed out after 30 minutes, and was stopped.",
        "2026-10-26T10:15:00Z · Review 1 (code) run 2: interrupted. It stopped before answering.",
        "2026-10-26T10:18:00Z · Candidate 1 passed ui.detect with --no-ui-reason: The label's text is the same",
        "2026-10-26T10:21:00Z · pr-size.sh --up-to approved a size up to 620 lines, past the 500-line limit: One ticket, the developer's choice",
        "2026-10-26T10:22:00Z · The agents' hook denied git push at S8: A push goes through publish.sh",
        "2026-10-26T10:30:00Z · Back to S4, as the developer asked: Rename the screen",
      ]
    )
    #expect(try started().runRecord(RunLog(entries: [])).isEmpty)
    // A return the developer asked for is listed whatever its stage, and the session's own only to S4
    var returned = try started()
    for (stage, by) in [("S5", "developer"), ("S6", "developer"), ("S5", .null)] as [(String, JSON)] {
      returned.record(event: ["event": "back", "stage": .string(stage), "reason": "Record it again", "by": by])
    }
    #expect(
      try returned.runRecord(RunLog(entries: [])).map { String($0.split(separator: " · ")[1]) } == [
        "Back to S5, as the developer asked: Record it again", "Back to S6, as the developer asked: Record it again",
      ]
    )
  }

  @Test func `the last candidate's escapes, for the PR's report, are the classification's, its s 4's and its own`()
    throws
  {
    var state = try Self.eventful()
    #expect(state.lastEscapes == ["S4 completed with --no-tests for Summit/Hike.swift: Only a comment"])
    state.json["classification"]["unchanged"] = ["sync"]
    state.json["classification"]["reason"] = "A formatter's pass"
    state.json["candidates"] = .array(Array(state.json["candidates"].elements.prefix(1)))
    #expect(
      state.lastEscapes == [
        "Classified with --logic-unchanged sync: A formatter's pass",
        "S4 completed with --no-tests for Summit/Hike.swift: Only a comment",
        "Candidate 1 passed ui.detect with --no-ui-reason: The label's text is the same",
      ]
    )
  }

  @Test func `a review run that never finished, as one killed, is an anomaly`() throws {
    var state = try started()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    #expect(
      state.runRecord(RunLog(entries: [])) == [
        "2026-10-26T10:00:00Z · Review 1 (code) run 1: never finished, as when its process is killed"
      ]
    )
  }

  @Test func `the review is recorded once, with the tickets it logged or what it looked at`() throws {
    let at = "2026-10-26T10:00:00Z"
    let empty = RunLog(entries: [])
    #expect(empty.outcome == "not reviewed")
    #expect(empty.reviewed == false)
    let neither = TaskError(
      "Record the tickets the run's review logged, or that it logged none and what it looked at: task.sh run-review --logged <note>, once for each note, or task.sh run-review --nothing-to-log --reason <what it looked at>"
    )
    #expect(throws: neither) { try empty.review(logged: [], nothing: "", at: at) }
    #expect(throws: neither) { try empty.review(logged: ["/vault/issues/a.md"], nothing: "The record", at: at) }
    let logged = try empty.review(
      logged: ["/vault/dev-flow/issues/dev-flow-41-hook-variables.md", "/vault/summit/issues/summit-07-sync.md"],
      nothing: "", at: at,
    )
    #expect(
      logged == [
        "kind": "review",
        "logged": ["/vault/dev-flow/issues/dev-flow-41-hook-variables.md", "/vault/summit/issues/summit-07-sync.md"],
        "nothing": .null, "at": .string(at),
      ]
    )
    let reviewed = RunLog(entries: [logged])
    #expect(reviewed.outcome == "logged [[dev-flow-41-hook-variables]], [[summit-07-sync]]")
    #expect(reviewed.reviewed)
    #expect(
      throws: TaskError(
        "The run's review is recorded already: logged [[dev-flow-41-hook-variables]], [[summit-07-sync]]"
      )
    ) {
      try reviewed.review(logged: [], nothing: "The record", at: at)
    }
    let clean = try RunLog(entries: [empty.review(logged: [], nothing: "the notes and anomalies, none", at: at)])
    #expect(clean.outcome == "nothing to log: the notes and anomalies, none")
  }

  @Test func `the task is at its active or blocked stage, else the first pending one, else the last`() throws {
    var state = try started()
    #expect(state.currentStage == "S1")
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    #expect(state.currentStage == "S4")
    try state.setStage(
      "S4", "blocked", reason: "Waiting", designSha: "missing", detected: [], head: "abc", material: [],
    )
    #expect(state.currentStage == "S4")
    for index in state.stages.indices {
      state.json["stages"][index]["status"] = "completed"
    }
    #expect(state.currentStage == "S10")
  }
}

// MARK: - RoundsTests

/// What the reviews' rounds and rechecks cost: S3 counts its rounds as S7 does, the round cap's stops name what the
/// developer decides, and their decision lifts the cap's block; a candidate recorded again on a reviewed commit, and
/// the tests a fix changes, get a targeted recheck
struct RoundsTests {
  static func next(_ state: TaskState, changed: [String] = [], tests: [String] = []) throws -> JSON {
    try state.next(
      designSha: "missing", head: "abc1234def", tree: "tree", changed: changed,
      tests: tests,
    )
  }

  /// What's next while the design file still says what `designSha` names
  static func next(_ state: TaskState, designSha: String) throws -> JSON {
    try state.next(designSha: designSha, head: "abc1234def", tree: "tree", changed: [], tests: [])
  }

  /// A design task whose architecture review read each of its first `times` designs, with a High finding, which
  /// blocks nothing, and whose session went back to S2 to revise each, as a code finding's route does: S2 is active
  static func revising(_ times: Int) throws -> TaskState {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    for version in 1...times {
      _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v\(version).md", sha: "d\(version)")
      try Self.review(&state, version, outcome: "changes-required", medium: 0)
      try state.back(to: "S2", reason: "Revise the design by its review", fixes: [], by: "")
    }
    return state
  }

  /// A design review's answer: its findings, and what became of the earlier ones
  static func answer(_ findings: [JSON], earlier: [JSON] = [], questions: [JSON] = []) -> JSON {
    ["summary": "The design", "findings": .array(findings), "earlier": .array(earlier), "questions": .array(questions)]
  }

  /// A design finding of the severity given, new unless it names an earlier one's id
  static func finding(_ severity: String, id: String = "") -> JSON {
    [
      "id": .string(id), "severity": .string(severity), "location": "design.md:1",
      "evidence": "It shares one cache across hikes", "expected": "Each hike has its own", "remedy": "Split it",
    ]
  }

  /// The design recorded last, handed to S3 and reviewed by review `id`: with a High finding when the outcome is
  /// changes-required, and `medium` Medium ones. Every earlier finding is fixed
  static func review(_ state: inout TaskState, _ id: Int, outcome: String, medium: Int) throws {
    let findings =
      (outcome == "changes-required" ? [finding("High")] : []) + Array(repeating: finding("Medium"), count: medium)
    let earlier = state.openDesignFindings.map { ["id": $0["id"], "status": "fixed", "note": "Revised"] as JSON }
    try Self.review(&state, id, answer: answer(findings, earlier: earlier))
  }

  /// The design recorded last, handed to S3 and reviewed by review `id` with the answer given, whose outcome it returns
  @discardableResult
  static func review(_ state: inout TaskState, _ id: Int, answer: JSON) throws -> String {
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d\(id)", detected: [], head: "abc1234def", material: [],
      )
    }
    state.startReview(id: id, type: "architecture", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: id, run: 1, candidate: "", design: state.design, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    return try state.recordArchitectureReview(reviewID: id, run: 1, design: state.design, answer: answer)
  }

  /// A routine task at S7 whose review 1 still finds F1, High, on candidate 3, after two rounds of fixes
  static func capped() throws -> TaskState {
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    state.json["candidates"] = .array(
      ["c1", "c2", "abc1234def"].enumerated().map { index, commit in
        var candidate = first
        candidate.merge(["id": .int(index + 1), "commit": .string(commit)])
        return candidate
      }
    )
    state.json["reviewed"] = [1, 2]
    let finding: JSON = [
      "id": "F1", "severity": "High", "location": "Hike.swift:1", "evidence": "It drops the split",
      "expected": "It keeps it", "remedy": "Keep it", "route": "implementation",
    ]
    var open = finding
    open.merge(["status": "open", "part": "code"])
    state.json["findings"] = [open]
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    var answer = ReviewedTests.answer
    answer["earlier"] = [["id": "F1", "status": "remains", "note": "It still drops it"]]
    answer["code"]["findings"] = [finding]
    try state.reviewed(reviewID: 1, run: 1, answer: answer)
    return state
  }

  @Test func `a design review's findings block nothing: s 3 completes, and s 4 starts with them open`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&state, 1, outcome: "changes-required", medium: 1)
    #expect(try state.stage("S3")["review"]["outcome"] == "changes-required")
    #expect(state.stageStatus("S3") == "active" && state.designNeedsAction.map(\.["id"]) == ["F1", "F2"])
    #expect(try Self.next(state, designSha: "d1") == ["actor": "flow", "stage": "S3", "step": "complete"])
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(try Self.next(state, designSha: "d1") == ["actor": "flow", "stage": "S4", "step": "activate"])
    try state.setStage("S4", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    // The session revises the design by them, as the step says, before it builds it
    let advice =
      "Revise the design by its review's findings, which block nothing, F1, F2, and record the revision: task.sh design <file>"
    #expect(
      try Self.next(state, designSha: "d1")["say"]
        == .string(
          "\(advice). Then implement the ticket with its tests, commit, and complete S4: task.sh stage S4 completed [--no-tests --reason <why the change needs none>]"
        )
    )
    #expect(try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2") == 2)
    #expect(try Self.next(state, designSha: "d2")["say"].string?.hasPrefix("Implement the ticket") == true)
    #expect(state.show().contains("Design: v2, from /tmp/design.md, revised since review 1 read v1"))
    #expect(state.show().contains("Design findings, which block nothing:\n  F1 High design · design.md:1 · open"))
    // Nor does a design file changed since hold S4, for a risk the developer doesn't approve
    try state.setStage("S4", "completed", reason: "", designSha: "d9", detected: [], head: "abc1234def", material: [])
  }

  @Test func `a design is recorded at s 2, and revised after s 3's review until s 4 completes`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&state, 1, outcome: "accepted", medium: 0)
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: task.sh back S2 --reason <why> returns to it"
      )
    ) {
      try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    }
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2") == 2)
    for (stage, status) in [("S4", "active"), ("S4", "completed")] {
      try state.setStage(stage, status, reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    }
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active, and revised after its review until S4 completes: task.sh back S4 --reason <why> returns to S4"
      )
    ) {
      try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3")
    }
  }

  @Test func `the developer approves the design's current version, a revision since their approval included`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["schema"], reason: "A model change", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&state, 1, outcome: "accepted", medium: 0)
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(try Self.next(state, designSha: "d1")["actor"] == "developer")
    try state.approve(risk: "schema", reason: "The developer approved v1 in the chat", designSha: "d1")
    try state.setStage("S4", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    let complete = { (state: inout TaskState, sha: String) in
      try state.setStage(
        "S4", "completed", reason: "", designSha: sha, detected: [], head: "abc1234def", material: [],
      )
    }
    #expect(
      throws: TaskError(
        "An architecture review doesn't replace the developer's approval: The developer approves the model design, for design v2. Ask the developer, then: task.sh approve schema --reason <what the developer approved, and where>"
      )
    ) {
      try complete(&state, "d2")
    }
    try state.approve(risk: "schema", reason: "The developer approved v2 in the chat", designSha: "d2")
    // The approval covers the version whose file still says what was recorded
    #expect(
      throws: TaskError("/tmp/design.md changed after design v2 was recorded. Record it again: task.sh design <file>")
    ) {
      try complete(&state, "d3")
    }
    try complete(&state, "d2")
    #expect(state.stageStatus("S4") == "completed")
  }

  @Test func `the session revises a design by its review's findings before the developer approves it`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["schema"], reason: "A model change", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&state, 1, outcome: "changes-required", medium: 0)
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(
      try Self.next(state, designSha: "d1") == [
        "actor": "session", "stage": "S4",
        "say":
          "Revise the design by its review's findings, which block nothing, F1, and record the revision: task.sh design <file>. The developer then approves the version recorded: The developer approves the model design",
      ]
    )
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    let stop = try Self.next(state, designSha: "d2")
    #expect(stop["actor"] == "developer" && stop["say"].string?.contains("for design v2") == true)
  }

  @Test func `a design review's question blocks s 3 until it's answered, and s 3 then completes with no recheck`()
    throws
  {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    let asks: [JSON] = ["Should the splits sync to the Watch?"]
    #expect(try Self.review(&state, 1, answer: Self.answer([Self.finding("High")], questions: asks)) == "needs-input")
    try state.ask(stage: "S3", review: 1, questions: "Should the splits sync to the Watch?")
    #expect(try state.answer(review: 1, reason: "No, the iPhone alone") == "S3")
    try state.setStage("S3", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(try Self.next(state, designSha: "d1") == ["actor": "flow", "stage": "S3", "step": "complete"])
  }

  @Test func `a design returned to for a code finding that changes it is reviewed again`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&state, 1, outcome: "accepted", medium: 0)
    for (stage, status) in [("S3", "completed"), ("S4", "active")] {
      try state.setStage(stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    }
    try state.back(to: "S2", reason: "F1 changes the design", fixes: [], by: "")
    #expect(try Self.next(state, designSha: "d1")["actor"] == "session")
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try state.setStage(stage, status, reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    }
    #expect(try Self.next(state, designSha: "d2")["step"] == "review")
  }

  @Test func `a design's findings keep their ids across rechecks, from the count both reviews share`() throws {
    var state = try Self.revising(1)
    state.json["findings"] = [["id": "F2", "status": "fixed", "part": "code"]]
    #expect(state.openDesignFindings.map(\.["id"]) == ["F1"])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    let outcome = try Self.review(
      &state, 2,
      answer: Self.answer(
        [Self.finding("Medium", id: "F1"), Self.finding("Low")],
        earlier: [["id": "F1", "status": "remains", "note": "Still one cache"]],
      ),
    )
    #expect(outcome == "accepted")
    #expect(state.json["designFindings"].elements.map(\.["id"]) == ["F1", "F3"])
    #expect(state.json["designFindings"][0]["severity"] == "Medium" && state.json["designFindings"][0]["seen"] == 2)
    #expect(state.json["designFindings"][0]["notes"].elements.last?["status"] == "remains")
    #expect(try state.stage("S3")["review"]["medium"] == .null)
  }

  @Test func `an answer that loses an open design finding is refused, and leaves the record as it was`() throws {
    var state = try Self.revising(1)
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try state.setStage(stage, status, reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    }
    state.startReview(id: 2, type: "architecture", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    state.startRun(
      reviewID: 2, run: 1, candidate: "", design: state.design, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    let before = state.json
    #expect(throws: TaskError("Its answer accounts for earlier findings [], not [F1]: each is fixed or remains")) {
      try state.recordArchitectureReview(reviewID: 2, run: 1, design: state.design, answer: Self.answer([]))
    }
    #expect(state.json == before)
  }

  @Test func `a recheck's answer changes only its schema's fields of a finding it lists again`() throws {
    var state = try Self.revising(1)
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    var again = Self.finding("High", id: "F1")
    again.merge([
      "evidence": "It still shares one cache", "status": "remains", "attempts": 9, "notes": [],
      "decision": ["kind": "reject", "reason": "The reviewer's own"],
    ])
    try Self.review(
      &state, 2,
      answer: Self.answer([again], earlier: [["id": "F1", "status": "remains", "note": "Still one cache"]]),
    )
    let finding = state.json["designFindings"][0]
    #expect(finding["evidence"] == "It still shares one cache" && finding["seen"] == 2)
    #expect(finding["status"] == "open" && finding["decision"] == .null && finding["attempts"] == 0)
    #expect(finding["notes"].elements.count == 1)
    #expect(state.designNeedsAction.map(\.["id"]) == ["F1"])
  }

  @Test func `a new finding keeps only its schema's fields, and a decided one said fixed isn't listed again`() throws {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    var new = Self.finding("High")
    new.merge(["decision": ["kind": "accept", "reason": "The reviewer's own"], "status": "fixed", "attempts": 9])
    try Self.review(&state, 1, answer: Self.answer([new]))
    let finding = state.json["designFindings"][0]
    #expect(finding["decision"] == .null && finding["status"] == "open" && finding["attempts"] == 0)
    #expect(finding["evidence"] == "It shares one cache across hikes" && finding["part"] == "design")

    // One the developer rejected may be left out while it remains, and is held to the list once it's said fixed
    try state.decide("F1", kind: "reject", reason: "The cache is per hike already")
    try state.back(to: "S2", reason: "Revise the design", fixes: [], by: "")
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    let both = Self.answer(
      [Self.finding("Critical", id: "F1")], earlier: [["id": "F1", "status": "fixed", "note": "Gone"]],
    )
    #expect(
      throws: TaskError("Its findings list each earlier one that remains once, with its id, and no other earlier one")
    ) {
      try Self.review(&state, 2, answer: both)
    }
  }

  @Test
  func `s 7's cap stops for the developer with s 7 active, before any recheck, and goes on once nothing is over it`()
    throws
  {
    var state = try Self.capped()
    #expect(state.stageStatus("S7") == "active")
    let cap = "F1 still needs action after 2 rounds of fixes, the most without the developer"
    #expect(state.fixCap == cap)
    let stop: JSON = [
      "actor": "developer", "stage": "S7",
      "say": .string("\(cap). Ask the developer, and record what they decide: \(state.fixCapWays)"),
    ]
    #expect(try Self.next(state) == stop)
    // F1 is High, so rejecting and deferring it are the decisions named: accepting the risk is a Medium's
    #expect(
      state.fixCapWays
        == "\(TaskState.roundCap), or their decision on each finding, task.sh decide <id> <accept|reject> --reason <what they said>"
    )
    // S7 returned to at the cap, with no review of its own, hands nothing to the reviewer either
    var returned = state
    try returned.json["stages"][returned.position("S7")]["review"] = .null
    #expect(try Self.next(returned) == stop)
    // No stage is blocked, so setting S7 active by hand lifts nothing, and the next round still waits on them
    try OrderTests.set(&state, "S7", "active")
    #expect(try Self.next(state) == stop)
    #expect(throws: TaskError("\(cap). Ask the developer: \(state.fixCapWays)")) {
      try state.back(to: "S4", reason: "A third fix", fixes: [], by: "")
    }
    // An answered question at the cap waits for their decision before its recheck
    var asked = state
    try asked.json["stages"][asked.position("S7")]["review"]["questions"] = 1
    #expect(try Self.next(asked) == stop)
    try state.decide("round", kind: "round", reason: "One more round")
    #expect(state.fixCap == nil)
    #expect(try Self.next(state)["say"].string?.hasPrefix("Fix F1: task.sh back S4") == true)
    // A decision that leaves a finding over the cap keeps the stop
    var two = try Self.capped()
    var medium = two.json["findings"][0]
    medium.merge(["id": "F2", "severity": "Medium"])
    two.json["findings"].append(medium)
    #expect(two.fixCapWays.hasSuffix("task.sh decide <id> <accept|reject> --reason <what they said>"))
    try two.decide("F2", kind: "accept", reason: "The developer accepts it")
    #expect(try Self.next(two)["actor"] == "developer")
    try two.decide("F1", kind: "reject", reason: "The developer says it's wrong")
    #expect(try Self.next(two) == ["actor": "flow", "stage": "S7", "step": "complete"])
    // S8's step at the cap is theirs too, as after S7 completed by hand over a Medium finding
    var mediums = try Self.capped()
    mediums.json["findings"][0]["severity"] = "Medium"
    try OrderTests.set(&mediums, "S7", "completed")
    try OrderTests.set(&mediums, "S8", "active")
    #expect(try Self.next(mediums)["actor"] == "developer" && Self.next(mediums)["stage"] == "S8")
  }

  @Test func `a round the developer grants lifts the cap, whatever rechecks with nothing to fix raised the count to`()
    throws
  {
    // Candidates 2 and 3, changes after the PR's review, were each reviewed with nothing to fix: two rounds, so
    // candidate 4's review, the first to leave a finding, is at the cap
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    state.json["candidates"] = .array(
      ["c1", "c2", "c3", "abc1234def"].enumerated().map { index, commit in
        var candidate = first
        candidate.merge(["id": .int(index + 1), "commit": .string(commit)])
        return candidate
      }
    )
    state.json["reviewed"] = [1, 2, 3]
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: .null,
    )
    var answer = ReviewedTests.answer
    answer["code"]["findings"] = [
      [
        "id": "", "severity": "High", "location": "Hike.swift:1", "evidence": "It drops the split",
        "expected": "It keeps it", "remedy": "Keep it", "route": "implementation",
      ]
    ]
    try state.reviewed(reviewID: 1, run: 1, answer: answer)
    #expect(state.fixCap == "F1 still needs action after 3 rounds of fixes, the most without the developer")
    // One grant allows one more round from there, and no second one is taken while it lasts
    try state.decide("round", kind: "round", reason: "One more round")
    #expect(state.fixCap == nil && state.show().contains("Findings, after 3 of 4 rounds of fixes:"))
    #expect(try Self.next(state)["say"].string?.hasPrefix("Fix F1: task.sh back S4") == true)
    #expect(throws: TaskError("No finding waits on a round of fixes past those allowed")) {
      try state.decide("round", kind: "round", reason: "A second one")
    }
    var returned = state
    try returned.back(to: "S4", reason: "The fix in the round granted", fixes: [], by: "")
    #expect(returned.stageStatus("S4") == "active")
    // The granted round's review leaves F1 still: the cap is back, and says whose round it was
    let reviewed = { (state: inout TaskState, id: Int) in
      var candidate = first
      candidate.merge(["id": .int(id), "commit": .string("c\(id)")])
      state.json["candidates"].append(candidate)
      state.json["reviewed"].append(.int(id))
    }
    reviewed(&state, 5)
    #expect(
      state.fixCap == "F1 still needs action after 4 rounds of fixes, the last of them granted by the developer"
    )
    // A recheck past the granted round ran without them, as the ones before it
    reviewed(&state, 6)
    #expect(state.fixCap == "F1 still needs action after 5 rounds of fixes, the most without the developer")
    try state.decide("round", kind: "round", reason: "Another round")
    #expect(state.fixCap == nil && state.rounds == 5 && state.allowedRounds == 6)
  }

  @Test func `a candidate recorded again on the reviewed commit gets a targeted recheck, and counts no round`() throws {
    var state = try GateTests.atS7()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    for run in [1, 2] {
      if run == 2 {
        try state.back(to: "S6", reason: "The diff changed", fixes: [], by: "")
        try state.recordCandidate(
          id: 2, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
          noUI: true, reason: "Only the store changed",
        )
        try OrderTests.set(&state, "S7", "active")
        #expect(
          try Self.next(state)["coverage"] == [
            "scope": "targeted", "reason": "No non-test files changed since the last candidate reviewed",
          ]
        )
      }
      state.startRun(
        reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
        result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
      )
      try state.reviewed(reviewID: 1, run: run, answer: ReviewedTests.answer)
      state.finishRun(reviewID: 1, run: run, status: "answered", reason: "", reached: true, session: "thread-1")
    }
    #expect(state.json["reviewed"] == [1, 2])
    #expect(state.rounds == 0)
  }

  @Test
  func `one recorded again on a commit a full recheck covered is targeted, and a run of its own keeps its coverage`()
    throws
  {
    // Candidate 2, abc1234def, was the fix of candidate 1, rechecked in full
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    state.json["candidates"] = .array(
      ["c1", "abc1234def"].enumerated().map { index, commit in
        var candidate = first
        candidate.merge(["id": .int(index + 1), "commit": .string(commit)])
        return candidate
      }
    )
    state.json["reviewed"] = [1, 2]
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: ["scope": "full", "reason": "The fix touches the whole screen"],
    )
    state.finishRun(reviewID: 1, run: 1, status: "answered", reason: "", reached: true, session: "thread-1")
    // An hour later, it's recorded again on that commit
    state = TaskState(json: state.json, now: "2026-10-26T11:00:00Z")
    try state.back(to: "S6", reason: "The diff changed", fixes: [], by: "")
    try state.recordCandidate(
      id: 3, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
    #expect(
      try Self.next(state)["coverage"] == [
        "scope": "targeted", "reason": "No non-test files changed since the last candidate reviewed",
      ]
    )
    let own: JSON = ["scope": "full", "reason": "The session's choice"]
    state.startRun(
      reviewID: 1, run: 2, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-2.md",
      log: "/tmp/run-2.log", coverage: own,
    )
    state.finishRun(
      reviewID: 1, run: 2, status: "interrupted", reason: "It stopped before answering.", reached: false,
      session: "thread-1",
    )
    #expect(try Self.next(state)["coverage"] == own)
  }

  @Test func `a coverage given before the recheck is kept for its first run, which takes it once`() throws {
    // Candidate 2, abc1234def, is the fix of candidate 1, which review 1 covered
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    state.json["candidates"] = .array(
      ["c1", "abc1234def"].enumerated().map { index, commit in
        var candidate = first
        candidate.merge(["id": .int(index + 1), "commit": .string(commit)])
        return candidate
      }
    )
    state.json["reviewed"] = [1]
    state.giveCoverage("targeted", reason: "Only the sort changed")
    let given: JSON = ["scope": "targeted", "reason": "Only the sort changed (the session's, given to flow.sh at S7)"]
    #expect(try Self.next(state, changed: ["Other.swift"])["coverage"] == given)
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: given,
    )
    #expect(state.json["givenCoverage"] == .null)
    state.finishRun(
      reviewID: 1, run: 1, status: "interrupted", reason: "It stopped before answering.", reached: false,
      session: "thread-1",
    )
    // The run resumed keeps what it took
    #expect(try Self.next(state, changed: ["Other.swift"])["coverage"] == given)
  }

  @Test func `a candidate recorded again on the commit a finding was last seen on is no failed fix of it`() throws {
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    let finding: JSON = [
      "id": "F1", "part": "code", "severity": "High", "location": "Hike.swift:1", "evidence": "It drops the split",
      "expected": "It keeps it", "remedy": "Keep it",
    ]
    var open = finding
    open.merge(["status": "open", "candidate": 1, "seen": 1, "attempts": 0, "decision": .null, "notes": []])
    state.json["findings"] = [open]
    var answer = ReviewedTests.answer
    answer["code"]["findings"] = [finding]
    answer["earlier"] = [["id": "F1", "status": "remains", "note": "It still drops the split"]]
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    // Candidate 2 on candidate 1's commit, then candidate 3 on another
    for (run, commit) in [(1, "abc1234def"), (2, "fedcba9876")] {
      var candidate = first
      candidate.merge(["id": .int(run + 1), "commit": .string(commit)])
      state.json["candidates"].append(candidate)
      state.json["fixing"] = ["F1"]
      state.startRun(
        reviewID: 1, run: run, candidate: commit, design: .null, handoff: "/tmp/handoff.md",
        result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
      )
      try state.reviewed(reviewID: 1, run: run, answer: answer)
      state.finishRun(reviewID: 1, run: run, status: "answered", reason: "", reached: true, session: "thread-1")
      #expect(state.json["findings"][0]["attempts"] == .int(run - 1))
    }
  }

  @Test func `each change of the reviewed commit is a round, so a, b, a counts two, and a, a, b one`() throws {
    var state = try GateTests.atS7()
    let first = state.lastCandidate
    for (commits, rounds) in [
      (["A", "B", "A"], 2), (["A", "A", "B"], 1), (["A", "A"], 0), (["A", "B", "C"], 2),
    ] {
      state.json["candidates"] = .array(
        commits.enumerated().map { index, commit in
          var candidate = first
          candidate.merge(["id": .int(index + 1), "commit": .string(commit)])
          return candidate
        }
      )
      state.json["reviewed"] = .array((1...commits.count).map { .int($0) })
      #expect(state.rounds == rounds)
    }
  }

  @Test func `what the size leaves out, such as a test a fix adds, doesn't make a recheck full`() throws {
    // Candidate 3 is the fix of candidate 2, the last one reviewed
    var state = try Self.capped()
    try state.decide("round", kind: "round", reason: "One more round")
    state.json["reviewed"] = [2]
    try state.json["stages"][state.position("S7")]["review"] = .null
    let test = "Tests/HikeTests.swift"
    #expect(
      try Self.next(state, changed: ["Hike.swift", test], tests: [test])["coverage"] == [
        "scope": "targeted",
        "reason": "What changed since the last candidate reviewed touches only files the findings name: Hike.swift",
      ]
    )
    #expect(
      try Self.next(state, changed: [test], tests: [test])["coverage"] == [
        "scope": "targeted", "reason": "No non-test files changed since the last candidate reviewed",
      ]
    )
    #expect(
      try Self.next(state, changed: ["Hike.swift", "Store.swift", test], tests: [test])["coverage"] == [
        "scope": "full",
        "reason": "What changed since the last candidate reviewed touches files no finding names: Store.swift",
      ]
    )
  }
}

// MARK: - ReturnTests

/// Who returns to an earlier stage decides what the return keeps: flow.sh's own return after a late commit keeps the
/// developer's direction and the wait the session opened, and a routine task has no design to return to
struct ReturnTests {
  /// A routine task whose candidate 1 was reviewed and published, at S9
  static func published() throws -> TaskState {
    var state = try DecisionTests.reviewed([])
    for (stage, status) in [("S7", "completed"), ("S8", "active"), ("S8", "completed"), ("PR", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    try state.published(number: 151, url: "https://github.com/example/summit-ios/pull/151", complete: true)
    return state
  }

  /// The task's next candidate, recorded from S4 on the fixtures' commit, with S7 active
  static func candidate(_ state: inout TaskState, _ id: Int) throws {
    for (stage, status) in [("S4", "completed"), ("S5", "active"), ("S5", "completed"), ("S6", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    try state.recordCandidate(
      id: id, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
  }

  @Test func `a directed return is refused while a return of the session's own waits for its review`() throws {
    let own = TaskError(
      "The session's own return since the last candidate S7 passed puts its change in the next candidate too, so that candidate gets the independent review: task.sh back S4 --reason <why>"
    )
    // At S5 and S6 of the session's own return, and at S7 with its candidate recorded and unreviewed
    var state = try Self.published()
    try state.back(to: "S4", reason: "Fix the PR review's findings", fixes: [], by: "")
    for (stage, status) in [("S4", "completed"), ("S5", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    #expect(throws: own) { try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer") }
    for (stage, status) in [("S5", "completed"), ("S6", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    #expect(throws: own) { try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer") }
    try state.recordCandidate(
      id: 2, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
    #expect(throws: own) { try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer") }

    // A directed candidate, then the session's own return, then theirs again: the session's change is in it too
    state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    try Self.candidate(&state, 2)
    try state.back(to: "S4", reason: "A fix of the session's own", fixes: [], by: "")
    try OrderTests.set(&state, "S4", "completed")
    try OrderTests.set(&state, "S5", "active")
    #expect(throws: own) { try state.back(to: "S4", reason: "And make it bold", fixes: [], by: "developer") }

    // At S4 of the session's own return nothing is returned from: the change joins the fix under way
    state = try Self.published()
    try state.back(to: "S4", reason: "Fix the PR review's findings", fixes: [], by: "")
    #expect(
      throws: TaskError(
        "The task is at S4 with no later result to return from, so the change the developer asked for goes in the candidate under way, which gets the independent review"
      )
    ) {
      try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    }
  }

  @Test func `a second request at the stage the first returned to joins its words and moves no stage`() throws {
    var state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    let stages = state.json["stages"]
    state.startWait(reason: "Anything else on the PR?")
    // S4 is active with nothing later to invalidate: the request is taken all the same, as theirs
    try state.back(to: "S4", reason: "And make it bold", fixes: [], by: "developer")
    #expect(state.json["directed"]["reason"] == "Rename the screen; And make it bold")
    #expect(state.json["stages"] == stages && state.json["waiting"] == .null)
    let returns = state.json["events"].elements.filter { $0["event"] == "back" }.suffix(2)
    #expect(returns.map(\.["reason"]) == ["Rename the screen", "And make it bold"])
    #expect(returns.allSatisfy { $0["by"] == "developer" })
    // Only at the stage the task reached: a later one still waits for the stages before it
    var ahead = state
    try OrderTests.set(&ahead, "S4", "completed")
    #expect(
      throws: TaskError("No later stage has a result, and S5 comes before S7: flow.sh names the task's step")
    ) {
      try ahead.back(to: "S7", reason: "Have the reviewer read it", fixes: [], by: "")
    }
    #expect(ahead.json["directed"] != .null)
    try ahead.back(to: "S4", reason: "It needs more", fixes: [], by: "")
    #expect(ahead.json["directed"] == .null && ahead.stageStatus("S4") == "active")
    // The session's own return there is taken while their direction is pending: it clears it, as the session's
    // return, so the candidate goes to the reviewer
    try state.back(to: "S4", reason: "It needs the store's key changed too", fixes: [], by: "")
    #expect(state.json["directed"] == .null && state.stageStatus("S4") == "active")
    let own = state.json["events"].elements.last { $0["event"] == "back" }
    #expect(own?["reason"] == "It needs the store's key changed too" && own?["by"] == .null)
    // Their next request there is refused, as it is behind any return of the session's own
    #expect(
      throws: TaskError(
        "The task is at S4 with no later result to return from, so the change the developer asked for goes in the candidate under way, which gets the independent review"
      )
    ) {
      try state.back(to: "S4", reason: "And the subtitle", fixes: [], by: "developer")
    }
    // With no direction pending, the session's own return there has nothing to return from
    #expect(throws: TaskError("No later stage has a result: flow.sh names the task's step")) {
      try state.back(to: "S4", reason: "A fix of the session's own", fixes: [], by: "")
    }
  }

  @Test
  func
    `a directed candidate s 7 hasn't passed takes the session's return to s 7, and tells the developer's of its pass`()
    throws
  {
    var state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    for (stage, status) in [("S4", "completed"), ("S5", "active"), ("S5", "completed"), ("S6", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    try state.recordCandidate(
      id: 2, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    // Their request to record it again is refused with what is true of that candidate
    #expect(
      throws: TaskError(
        "The task is at S6 with no later result to return from, and its candidate is the change the developer asked for, which S7 passes without a review once its gates do. Follow flow.sh through S7, then return for their next change"
      )
    ) {
      try state.back(to: "S6", reason: "Record it again", fixes: [], by: "developer")
    }
    // The session's own return to S7 is taken, before S7 starts and once it is active, and the reviewer reads it
    for start in [false, true] {
      var handed = state
      if start {
        try OrderTests.set(&handed, "S7", "active")
      }
      try handed.back(to: "S7", reason: "Have the reviewer read it", fixes: [], by: "")
      #expect(handed.lastCandidate["directed"] == .null && handed.stageStatus("S7") == "active")
      #expect(try RoundsTests.next(handed)["step"] == "review")
      // Their next request is then behind the session's own return
      #expect(throws: TaskError.self) {
        try handed.back(to: "S4", reason: "And make it bold", fixes: [], by: "developer")
      }
    }
    // On a candidate they didn't direct, the session's return to S7 has nothing to return from
    var plain = try GateTests.atS7()
    #expect(throws: TaskError("No later stage has a result: flow.sh names the task's step")) {
      try plain.back(to: "S7", reason: "Have the reviewer read it", fixes: [], by: "")
    }
  }

  @Test func `a second request joins the first's words, before its candidate and on it`() throws {
    var state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    for (stage, status) in [("S4", "completed"), ("S5", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    // Before the first's candidate, both requests are the candidate's
    try state.back(to: "S4", reason: "And make it bold", fixes: [], by: "developer")
    #expect(state.json["directed"]["reason"] == "Rename the screen; And make it bold")
    try Self.candidate(&state, 2)
    #expect(state.lastCandidate["directed"]["reason"] == "Rename the screen; And make it bold")
    // On a candidate they directed, with S7 still to complete, and once it passed S7
    var onIt = state
    try onIt.back(to: "S4", reason: "A third", fixes: [], by: "developer")
    #expect(onIt.json["directed"]["reason"] == "A third")
    try OrderTests.set(&state, "S7", "completed")
    #expect(try state.stage("S7")["directed"]["reason"] == "Rename the screen; And make it bold")
    try state.back(to: "S4", reason: "A third", fixes: [], by: "developer")
  }

  @Test func `the session's own return to s 7 hands a directed candidate to the reviewer`() throws {
    var state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    try Self.candidate(&state, 2)
    try OrderTests.set(&state, "S7", "completed")
    try OrderTests.set(&state, "S8", "active")
    // Returned to by the session, the candidate no longer passes S7 on the developer's request
    try state.back(to: "S7", reason: "Have it read", fixes: [], by: "")
    #expect(state.lastCandidate["directed"] == .null)
    #expect(try RoundsTests.next(state)["step"] == "review")
    #expect(throws: TaskError("No review covers the candidate. Have it reviewed: review.sh code")) {
      try OrderTests.set(&state, "S7", "completed")
    }
    // Nor is a later request of theirs taken on it: what the session did since is no reviewer's yet
    #expect(throws: TaskError.self) {
      try state.back(to: "S4", reason: "And make it bold", fixes: [], by: "developer")
    }
    // The flow's own return keeps a candidate's pass, as it keeps a pending direction
    var late = try Self.published()
    try late.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    try Self.candidate(&late, 2)
    try late.back(to: "S4", reason: "HEAD moved after the checks", fixes: [], by: "flow")
    #expect(late.lastCandidate["directed"]["reason"] == "Rename the screen")
  }

  @Test func `a directed return and its candidate wait on a finding that needs action`() throws {
    let finding: JSON = ["id": "F1", "status": "open", "severity": "High", "route": "implementation"]
    var state = try Self.published()
    state.json["findings"] = [finding]
    #expect(
      throws: TaskError(
        "F1 still needs action, so the next candidate gets the independent review: task.sh back S4 --reason <why>"
      )
    ) {
      try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    }
    // One found after their return keeps the candidate at S7, with no review to answer it
    state.json["findings"] = []
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    try Self.candidate(&state, 2)
    state.json["findings"] = [finding]
    #expect(
      throws: TaskError(
        "F1 block the candidate. Fix them (task.sh back S4 --reason <why>), unless the developer rejects or accepts them: task.sh decide <id> <accept|reject> --reason <what they said>"
      )
    ) {
      try OrderTests.set(&state, "S7", "completed")
    }
  }

  @Test func `the flow's own return keeps the developer's direction and the wait, and any other clears both`() throws {
    var state = try Self.published()
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    state.startWait(reason: "Which name the screen takes")
    for by in ["flow", ""] {
      for (stage, status) in [("S4", "completed"), ("S5", "active")] {
        try OrderTests.set(&state, stage, status)
      }
      try state.back(to: "S4", reason: "HEAD moved after the checks", fixes: [], by: by)
      #expect((state.json["directed"]["reason"] == "Rename the screen") == (by == "flow"))
      #expect((state.json["waiting"] != .null) == (by == "flow"))
    }
  }

  @Test func `a directed candidate's refusals after a later commit name the developer's return`() throws {
    var state = try GateTests.atS6()
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    state.json["directed"] = ["reason": "Rename the screen", "at": "2026-11-13T10:00:00Z"]
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1",
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
    let developer =
      ", or for a change the developer asked for, exactly as asked: task.sh back S5 --by developer --reason <what they said>"
    #expect(
      throws: TaskError(
        "The worktree isn't candidate 1 anymore. Go back to S5 to check the change: task.sh back S5 --reason <why>\(developer)"
      )
    ) {
      try state.setStage(
        "S7", "completed", reason: "", designSha: "missing", detected: [], head: "ffff999000", material: ["d1"],
      )
    }
    for (stage, status) in [("S7", "completed"), ("S8", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    #expect(
      throws: TaskError(
        "The worktree changed after candidate 1, abc1234. Check the change from S5: task.sh back S5 --reason <why>\(developer)"
      )
    ) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "ffff999000", material: ["d1"],
      )
    }
    #expect(
      throws: TaskError(
        "Candidate 1's diff or captures aren't what was recorded. Record it again: task.sh back S6 --reason <why>\(developer.replacing("back S5", with: "back S6"))"
      )
    ) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d2"],
      )
    }
  }

  @Test func `a routine task's return to s 2 or s 3 is refused, naming s 1`() throws {
    var state = try GateTests.atS7()
    for id in ["S2", "S3"] {
      #expect(
        throws: TaskError(
          "A routine task skips S2 and S3. To design it: task.sh back S1 --reason <why>, then task.sh classify design"
        )
      ) {
        try state.back(to: id, reason: "A redesign", fixes: [], by: "")
      }
    }
  }
}

// MARK: - ResumedAnswerTests

/// A resumed reviewer's answers: a finding whose id names no open one is new, and two refused answers in a row start
/// a fresh review, whatever their refusals name
struct ResumedAnswerTests {
  @Test func `a found finding whose id names no open one is a new one`() throws {
    var state = try GateTests.atS7()
    state.json["findings"] = [
      [
        "id": "F1", "status": "open", "severity": "High", "route": "implementation", "part": "code",
      ]
    ]
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    var answer = ReviewedTests.answer
    for run in [1, 2] {
      state.startRun(
        reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
        result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
      )
      answer["earlier"] = run == 1 ? [["id": "F1", "status": "fixed", "note": "It keeps the split"]] : []
      answer["code"]["findings"] =
        run == 1
        ? []
        : [
          [
            "id": "F1", "severity": "High", "location": "Hike.swift:9", "evidence": "It drops it again",
            "expected": "It keeps it", "remedy": "Keep it", "route": "implementation",
          ]
        ]
      try state.reviewed(reviewID: 1, run: run, answer: answer)
    }
    #expect(state.json["findings"].elements.map(\.["id"]) == ["F1", "F2"])
    #expect(state.json["findings"][0]["status"] == "fixed")
    #expect(state.json["findings"][1]["evidence"] == "It drops it again")
  }

  @Test func `two refused answers in a row start afresh whatever they name, and two other failures resume`() throws {
    for refused in [true, false] {
      var state = try GateTests.atS7()
      // The command a task's start saves, which review 1 runs through
      state.json["reviewCommand"] = "codex"
      state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
      for (run, ids) in [(1, "[F1]"), (2, "[F2]")] {
        state.startRun(
          reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
          result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
        )
        let reason = "Its answer accounts for earlier findings \(ids), not [F1, F2]: each is fixed or remains"
        state.finishRun(reviewID: 1, run: run, status: "failed", reason: reason, reached: true, session: "thread-1")
        if refused {
          state.refuseAnswer(reviewID: 1, run: run)
        }
      }
      let next = try RoundsTests.next(state)
      #expect(next["resume"] == (refused ? .null : 1))
      #expect(
        next["afresh"]
          == (refused
            ? "review 1's last two answers were refused: Its answer accounts for earlier findings [F2], not [F1, F2]: each is fixed or remains"
            : .null)
      )
    }
  }
}

// MARK: - CandidateOrderTests

/// The candidate's gates that don't read its captures pass before task.sh candidate writes any of its files
struct CandidateOrderTests {
  @Test func `the candidate's own gates refuse before any of its files is written`() throws {
    var state = try CandidateGateTests.atS6()
    try state.requireCandidate(commit: "abc1234def", tree: "tree")
    #expect(
      throws: TaskError(
        "S4 completed on another tree than abc1234's, so its rules haven't seen this commit. Complete S4 on it: task.sh back S4 --reason <why>, then task.sh stage S4 completed"
      )
    ) {
      try state.requireCandidate(commit: "abc1234def", tree: "other")
    }
    #expect(throws: TaskError("check, build, test didn't pass on fff9990. Run: task.sh check")) {
      try state.requireCandidate(commit: "fff9990000", tree: "tree")
    }
    try CandidateGateTests.record(&state, noUI: true)
    #expect(
      throws: TaskError(
        "A candidate is recorded while S6 is active: this one is recorded, and a fix returns with task.sh back S4 --reason <why>"
      )
    ) {
      try state.requireCandidate(commit: "abc1234def", tree: "tree")
    }
  }
}

// MARK: - EscapeTests

/// The run's review lists every reason a gate passed on: a skip of S7, and S3 completed over Medium findings
struct EscapeTests {
  @Test func `the run's record lists a skip of s 7, and no line for s 3 completed on the developer's decisions`() throws
  {
    var skipped = try GateTests.atS7()
    try OrderTests.set(&skipped, "S7", "skipped", reason: "The developer skipped the review")
    #expect(
      skipped.runRecord(RunLog(entries: [])).contains {
        $0.hasSuffix(" · S7 skipped: The developer skipped the review")
      }
    )
    var design = try reviewed("sync", medium: 2)
    for id in ["F1", "F2"] {
      try design.decide(id, kind: "accept", reason: "The developer accepts it")
    }
    try design.setStage(
      "S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
    #expect(design.runRecord(RunLog(entries: [])).contains { $0.contains("S3 completed") } == false)
  }
}

// MARK: - NextStepTests

/// The 5.0.1 audit's Lows on what a return, a stop, a refusal and a record say: the flow's own returns end no wait,
/// and each text names a step the task takes in that state
struct NextStepTests {
  @Test func `a refusal names a command the task takes in that state`() throws {
    // A return to a stage the task hasn't reached names the active one's step, not a stage it can't start
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try OrderTests.set(&state, "S4", "active")
    #expect(
      throws: TaskError(
        "S4 is active, before S6, so the task hasn't reached S6 to return to it: flow.sh names S4's step"
      )
    ) {
      try state.back(to: "S6", reason: "A fix", fixes: [], by: "")
    }
    #expect(throws: TaskError("S4 is still active. Complete it first: flow.sh names its step")) {
      try OrderTests.set(&state, "S5", "active")
    }
    // A design edited at S2 is recorded again there: no return has anything to invalidate
    var design = try started()
    try design.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try design.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    #expect(
      throws: TaskError("/tmp/design.md changed after design v1 was recorded. Record it again: task.sh design <file>")
    ) {
      try design.currentDesign(sha: "d2")
    }
    // Past S2 too, it's recorded again, with no return to S2
    try RoundsTests.review(&design, 1, answer: RoundsTests.answer([RoundsTests.finding("Low")]))
    #expect(
      throws: TaskError("/tmp/design.md changed after design v1 was recorded. Record it again: task.sh design <file>")
    ) {
      try design.currentDesign(sha: "d2")
    }
    // A design finding, which the checklist lists, isn't a fix of the code's to name
    #expect(
      throws: TaskError(
        "F1 of the design's review can't be named by a fix of the code: they block nothing, and the session revises the design by them"
      )
    ) {
      _ = try design.addressed(named: ["F1"])
    }
    #expect(throws: TaskError("No finding F9 is open: task.sh status lists the findings")) {
      _ = try design.addressed(named: ["F9"])
    }
  }

  @Test func `a worktree with changes no commit holds is refused naming their removal, or their commit and s 5`() throws
  {
    var state = try GateTests.atS7()
    for (stage, status) in [("S7", "skipped"), ("S8", "active")] {
      try OrderTests.set(&state, stage, status, reason: stage == "S7" ? "The developer skipped the review" : "")
    }
    let uncommitted =
      "The worktree holds changes no commit has, so it isn't candidate 1 (abc1234) anymore: see git status. Remove what isn't the candidate's, such as a note of the session's, and run this again; or commit what is, then check it from S5: task.sh back S5 --reason <why>"
    #expect(TaskState.uncommitted(state.lastCandidate) == uncommitted)
    #expect(throws: TaskError(uncommitted)) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "dirty", material: ["d1"],
      )
    }
  }

  @Test func `a kept coverage shows in the checklist until a recheck takes it`() throws {
    var state = try GateTests.atS7()
    #expect(state.keptCoverage == nil && state.show().contains("Next recheck's coverage") == false)
    state.giveCoverage("targeted", reason: "Only the sort changed")
    let kept = "targeted, since Only the sort changed (the session's, given to flow.sh at S7)"
    #expect(state.keptCoverage == kept)
    #expect(state.show().contains("\nNext recheck's coverage: \(kept)\n"))
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    state.startRun(
      reviewID: 1, run: 1, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-1.md",
      log: "/tmp/run-1.log", coverage: state.json["givenCoverage"],
    )
    #expect(state.keptCoverage == nil)
  }

  @Test func `s 9's stop names the coverage a fix of a PR review's findings takes, and an upload is kept apart`() throws
  {
    var state = try GateTests.atS7()
    for (stage, status) in [("S7", "skipped"), ("S8", "active"), ("S8", "completed"), ("PR", "active")] {
      try OrderTests.set(&state, stage, status, reason: stage == "S7" ? "The developer skipped the review" : "")
    }
    // A PR GitHub didn't mark ready is published incomplete, with its screenshots uploaded all the same
    try state.published(number: 151, url: "https://github.com/example/summit-ios/pull/151", complete: false)
    #expect(state.json["publications"].elements.last?["uploaded"] == .null)
    state.uploadedScreenshots()
    #expect(state.json["publications"].elements.last?["uploaded"] == true)
    #expect(state.json["publications"].elements.last?["complete"] == false)
    try state.published(number: 151, url: "https://github.com/example/summit-ios/pull/151", complete: true)
    try OrderTests.set(&state, "S9", "active")
    #expect(
      try TreeTests.next(state, tree: "tree")["say"].string?.contains(
        "One that goes further: task.sh back S4 --reason <why>, with flow.sh --coverage targeted --reason <why> for a fix of a PR review's findings, whose recheck is full otherwise. Either marks the PR a draft"
      ) == true
    )
  }

  @Test func `a cap past a granted round says the developer granted it`() throws {
    var state = try RoundsTests.capped()
    try state.decide("round", kind: "round", reason: "One more round")
    var fourth = state.lastCandidate
    fourth.merge(["id": 4, "commit": "c4"])
    state.json["candidates"].append(fourth)
    state.json["reviewed"].append(4)
    #expect(
      state.fixCap
        == "F1 still needs action after \(state.rounds) rounds of fixes, the last of them granted by the developer"
    )
    #expect(TaskState.most(0) == "the most without the developer")
  }

  @Test func `a skip of s 7 leaves no finding that needs action, and the fix's stop names the decisions it takes`()
    throws
  {
    var state = try GateTests.atS7()
    state.json["findings"] = [
      ["id": "F1", "status": "open", "severity": "High", "route": "implementation"]
    ]
    #expect(
      throws: TaskError(
        "F1 still needs action, which a skip of S7 would leave: flow.sh has a fix's candidate rechecked, a fix returns with task.sh back S4 --reason <why>, or the developer decides each: task.sh decide <id> <accept|reject> --reason <what they said>"
      )
    ) {
      try OrderTests.set(&state, "S7", "skipped", reason: "The developer skips the review")
    }
    // At the round cap, where a return to S4 is refused, it names the cap's ways
    var capped = try RoundsTests.capped()
    #expect(
      throws: TaskError(
        "F1 still needs action, which a skip of S7 would leave: ask the developer for \(capped.fixCapWays)"
      )
    ) {
      try OrderTests.set(&capped, "S7", "skipped", reason: "The developer skips the review")
    }
    // One High finding: it, not them, and no accept, which is a Medium's
    var reviewed = try DecisionTests.reviewed([])
    reviewed.json["findings"] = state.json["findings"]
    #expect(
      try RoundsTests.next(reviewed)["say"]
        == "Fix F1: task.sh back S4 --reason <why>, then fix it, commit, and complete S4. It can go to the developer instead: task.sh decide <id> <accept|reject> --reason <what they said>"
    )
    reviewed.json["findings"].append(
      ["id": "F2", "status": "open", "severity": "Medium", "route": "implementation"]
    )
    #expect(
      try RoundsTests.next(reviewed)["say"]
        == "Fix F1, F2: task.sh back S4 --reason <why>, then fix them, commit, and complete S4. Any can go to the developer instead: task.sh decide <id> <accept|reject> --reason <what they said>"
    )
    // Once they decide it, the skip is theirs to make
    try state.decide("F1", kind: "reject", reason: "The splits never re-sort")
    try OrderTests.set(&state, "S7", "skipped", reason: "The developer skips the review")
  }
}

// MARK: - DecisionTests

/// The developer's decisions on a finding: `decide <id> reject`, when it's wrong, and `decide <id> accept`, when it's
/// right but not fixed here, at any severity
struct DecisionTests {
  /// A code finding as a review's answer gives it, new unless it names an earlier one's id
  static func finding(_ severity: String, route: String = "implementation", id: String = "") -> JSON {
    [
      "id": .string(id), "severity": .string(severity), "location": "Hike.swift:1", "evidence": "The splits re-sort",
      "expected": "They sort once", "remedy": "Sort them on load", "route": .string(route),
    ]
  }

  /// A routine task at S7 whose review 1 answered with the code findings given, on its run 1
  static func reviewed(_ findings: [JSON]) throws -> TaskState {
    var state = try GateTests.atS7()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    try Self.run(&state, 1, findings)
    return state
  }

  /// Review 1's next run on the last candidate, with its findings and what it says of the earlier ones
  static func run(_ state: inout TaskState, _ run: Int, _ findings: [JSON], earlier: [JSON] = []) throws {
    state.startRun(
      reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
      result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
    )
    var answer = ReviewedTests.answer
    answer["code"]["findings"] = .array(findings)
    answer["earlier"] = .array(earlier)
    try state.reviewed(reviewID: 1, run: run, answer: answer)
    state.finishRun(reviewID: 1, run: run, status: "answered", reason: "", reached: true, session: "thread-1")
  }

  /// A design task whose review 1 answered design v1 with F1, of the severity given
  static func designReviewed(_ severity: String) throws -> TaskState {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try RoundsTests.review(&state, 1, answer: RoundsTests.answer([RoundsTests.finding(severity)]))
    return state
  }

  @Test func `an accepted finding of any severity needs no action, at s 7, s 8 and the cap, and shows their words`()
    throws
  {
    var state = try Self.reviewed([Self.finding("Critical"), Self.finding("Medium"), Self.finding("Low")])
    #expect(state.needsAction.map(\.["id"]) == ["F1", "F2"] && state.blocking.map(\.["id"]) == ["F1"])
    #expect(
      try RoundsTests.next(state)["say"]
        == "Fix F1, F2: task.sh back S4 --reason <why>, then fix them, commit, and complete S4. Any can go to the developer instead: task.sh decide <id> <accept|reject> --reason <what they said>"
    )
    for id in ["F1", "F2", "F3"] {
      try state.decide(id, kind: "accept", reason: "The sync ticket's")
    }
    #expect(state.needsAction.isEmpty && state.blocking.isEmpty)
    #expect(state.accepted.map(\.["id"]) == ["F1", "F2", "F3"] && state.waitingLows.isEmpty)
    #expect(try RoundsTests.next(state) == ["actor": "flow", "stage": "S7", "step": "complete"])
    try OrderTests.set(&state, "S7", "completed")
    try OrderTests.set(&state, "S8", "active")
    try OrderTests.set(&state, "S8", "completed")
    #expect(state.show().contains("  F1 Critical code · Hike.swift:1 · Accepted by the developer: The sync ticket's\n"))
    // At the cap an acceptance is a way out, and it counts no round
    var capped = try RoundsTests.capped()
    #expect(capped.fixCapWays.hasSuffix("task.sh decide <id> <accept|reject> --reason <what they said>"))
    let rounds = capped.rounds
    try capped.decide("F1", kind: "accept", reason: "Another ticket's")
    #expect(capped.fixCap == nil && capped.rounds == rounds)
    #expect(try RoundsTests.next(capped) == ["actor": "flow", "stage": "S7", "step": "complete"])
  }

  @Test(arguments: ["defer", "extend", "fix", "implementation"])
  func `a decision other than accept, reject or a round is refused, and changes nothing`(kind: String) throws {
    var state = try Self.reviewed([Self.finding("High", route: "design")])
    let before = state.json
    for id in ["F1", ""] {
      #expect(
        throws: TaskError(
          "A finding is rejected as wrong or accepted as right but not fixed here: task.sh decide <id> <accept|reject> --reason <what they said>"
        )
      ) {
        try state.decide(id, kind: kind, reason: "The developer's word")
      }
    }
    #expect(state.json == before)
  }

  @Test func `a design-routed finding's fix starts from the design, unless the developer accepts or rejects it`()
    throws
  {
    var state = try Self.reviewed([Self.finding("High", route: "design"), Self.finding("Medium")])
    #expect(
      try RoundsTests.next(state)["say"]
        == "F1 change the design, so the fix starts from S1: task.sh back S1 --reason <why>. Or the developer decides each: task.sh decide <id> <accept|reject> --reason <what they said>"
    )
    // On a design task the route goes to S2
    state.json["classification"]["design"] = true
    #expect(
      throws: TaskError(
        "F1 change the design, so the fix starts from S2: task.sh back S2 --reason <why>. \(TaskState.reroute)"
      )
    ) {
      try state.route(to: state.position("S4"), named: [])
    }
    try state.decide("F1", kind: "accept", reason: "The cache's own ticket")
    try state.route(to: state.position("S4"), named: [])
    #expect(state.needsAction.map(\.["id"]) == ["F2"])
  }

  @Test func `a finding queued by a return and then settled is no part of the fix, so a routine task stays routine`()
    throws
  {
    for kind in ["accept", "reject"] {
      var state = try Self.reviewed([Self.finding("High", route: "design")])
      try state.back(to: "S1", reason: "Redesign the splits", fixes: [], by: "")
      #expect(state.json["fixing"] == ["F1"])
      #expect(
        throws: TaskError(
          "F1 change the design, so its fix needs a design and its review: task.sh classify design. \(TaskState.reroute)"
        )
      ) {
        try state.classify(as: "routine", risks: [], reason: "Still routine", detected: [])
      }
      try state.decide("F1", kind: kind, reason: "The developer's word")
      #expect(state.json["fixing"] == [])
      try state.classify(as: "routine", risks: [], reason: "Still routine", detected: [])
    }
  }

  @Test func `a finding the developer decided keeps the text they read when a recheck asks more of it`() throws {
    var state = try Self.reviewed([Self.finding("Medium"), Self.finding("Medium")])
    try state.decide("F1", kind: "accept", reason: "The sync ticket's")
    // The recheck asks more of both, and moves them
    var broader = Self.finding("Medium", id: "F1")
    broader["expected"] = "They sort once, on the Watch too"
    broader["remedy"] = "Sort them on load, in both apps"
    broader["location"] = "Hike.swift:9"
    var other = broader
    other["id"] = "F2"
    let remains: [JSON] = ["F1", "F2"].map { ["id": $0, "status": "remains", "note": "Half done"] }
    try Self.run(&state, 2, [broader, other], earlier: remains)
    var kept = state.json["findings"][0]
    #expect(kept["expected"] == "They sort once" && kept["remedy"] == "Sort them on load")
    // Where it is and what shows it follow the recheck, and their decision stands
    #expect(kept["location"] == "Hike.swift:9" && kept["decision"]["kind"] == "accept")
    // One they decided nothing of takes the recheck's text
    #expect(state.json["findings"][1]["remedy"] == "Sort them on load, in both apps")
    // One whose severity the recheck changes loses their decision and takes its text
    broader["severity"] = "High"
    try Self.run(&state, 3, [broader, other], earlier: remains)
    kept = state.json["findings"][0]
    #expect(kept["decision"] == .null && kept["remedy"] == "Sort them on load, in both apps")
  }

  @Test(arguments: ["accept", "reject"])
  func `a finding the developer settled keeps the text they read when a recheck lists it again`(kind: String) throws {
    var state = try Self.reviewed([Self.finding("Medium")])
    try state.decide("F1", kind: kind, reason: "As it reads")
    var broader = Self.finding("Medium", id: "F1")
    broader["remedy"] = "Sort them on load, in both apps"
    try Self.run(&state, 2, [broader], earlier: [["id": "F1", "status": "remains", "note": "Still there"]])
    let kept = state.json["findings"][0]
    #expect(kept["remedy"] == "Sort them on load" && kept["decision"]["kind"] == .string(kind))
  }

  @Test func `the run's review offers each accepted finding and each low left open, and nothing holds the merge`()
    throws
  {
    var state = try Self.reviewed([Self.finding("High"), Self.finding("Low"), Self.finding("Medium")])
    try state.decide("F1", kind: "accept", reason: "The sync ticket's")
    try state.decide("F3", kind: "reject", reason: "It never re-sorts")
    #expect(
      state.leftFindings() == [
        "F1 High code · Hike.swift:1 · accepted by the developer: The sync ticket's",
        "F2 Low code · Hike.swift:1 · left unfixed: Sort them on load",
      ]
    )
    try state.gate("S10", "completed", reason: "", designSha: "", detected: [], head: "", material: [])
    // A Low they accept no longer waits, and is offered as accepted
    try state.decide("F2", kind: "accept", reason: "Later")
    #expect(state.waitingLows.isEmpty && state.accepted.map(\.["id"]) == ["F1", "F2"])
    // Once the merge is recorded, no decision is taken
    try state.json["stages"][state.position("S10")]["status"] = "completed"
    #expect(throws: TaskError("The merge is recorded, so the task takes no more decisions")) {
      try state.decide("F2", kind: "reject", reason: "Wrong after all")
    }
  }

  @Test func `an answer may list an accepted finding again or leave it out, and a new severity clears the decision`()
    throws
  {
    var state = try Self.reviewed([Self.finding("High")])
    try state.decide("F1", kind: "accept", reason: "The sync ticket's")
    let remains: [JSON] = [["id": "F1", "status": "remains", "note": "Still there"]]
    try Self.run(&state, 2, [], earlier: remains)
    #expect(state.accepted.map(\.["id"]) == ["F1"] && state.needsAction.isEmpty)
    try Self.run(&state, 3, [Self.finding("High", id: "F1")], earlier: remains)
    #expect(state.accepted.map(\.["id"]) == ["F1"])
    try Self.run(&state, 4, [Self.finding("Medium", id: "F1")], earlier: remains)
    #expect(state.json["findings"][0]["decision"] == .null && state.needsAction.map(\.["id"]) == ["F1"])
  }

  @Test(arguments: ["accept", "reject"])
  func `a design finding the developer settles gives the session nothing to revise by`(kind: String) throws {
    var state = try Self.designReviewed("High")
    #expect(state.designAdvice != nil)
    try state.decide("F1", kind: kind, reason: "The cache's own ticket")
    #expect(state.designNeedsAction.isEmpty && state.designAdvice == nil)
  }

  @Test func `a design finding the developer decided keeps the text they read when a recheck asks more of it`() throws {
    var state = try Self.designReviewed("High")
    try state.decide("F1", kind: "accept", reason: "The backlog's own ticket")
    try state.back(to: "S2", reason: "Revise the design", fixes: [], by: "")
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    var broader = RoundsTests.finding("High", id: "F1")
    broader["expected"] = "Each hike and each goal has its own"
    broader["remedy"] = "Split it, and the goals' too"
    broader["location"] = "design.md:9"
    let remains: [JSON] = [["id": "F1", "status": "remains", "note": "Half done"]]
    let answer = RoundsTests.answer([broader, RoundsTests.finding("Medium")], earlier: remains)
    try RoundsTests.review(&state, 2, answer: answer)
    let kept = state.json["designFindings"][0]
    #expect(kept["expected"] == "Each hike has its own" && kept["remedy"] == "Split it")
    // Where it is and what shows it follow the recheck, and their decision stands
    #expect(kept["location"] == "design.md:9" && kept["decision"]["kind"] == "accept")
    // One they decided nothing of takes the next recheck's text, on the revision for it
    var other = broader
    other["id"] = "F2"
    other["severity"] = "Medium"
    try state.back(to: "S2", reason: "Revise the design for F2", fixes: [], by: "")
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3")
    let both = remains + [["id": "F2", "status": "remains", "note": "Half done"]]
    try RoundsTests.review(&state, 3, answer: RoundsTests.answer([broader, other], earlier: both))
    #expect(state.json["designFindings"][1]["remedy"] == "Split it, and the goals' too")
    #expect(state.json["designFindings"][0]["remedy"] == "Split it")
  }

  @Test func `a design review's low left open is the run's review's to offer, as one the developer accepts is`() throws
  {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    let answer = RoundsTests.answer([RoundsTests.finding("Medium"), RoundsTests.finding("Low")])
    try RoundsTests.review(&state, 1, answer: answer)
    #expect(state.waitingLows.map(\.["id"]) == ["F2"])
    #expect(state.leftFindings() == ["F2 Low design · design.md:1 · left unfixed: Split it"])
    try state.decide("F2", kind: "accept", reason: "The cache's ticket")
    #expect(state.waitingLows.isEmpty && state.accepted.map(\.["id"]) == ["F2"])
    #expect(state.leftFindings() == ["F2 Low design · design.md:1 · accepted by the developer: The cache's ticket"])
  }
}

// MARK: - CapturesTests

/// A visual candidate's code is reviewed on its diff before its captures are taken, so a code finding's fix never
/// takes them again, and a later run of the review judges them
struct CapturesTests {
  static let capture: JSON = [
    "id": 1, "kind": "simulator", "file": "1-hike.png", "caption": "The hike", "copy": "/tmp/1-hike.png", "sha": "c1",
  ]

  /// A routine task at S7 on its first candidate, which changes a screen, recorded without its captures
  static func visual() throws -> TaskState {
    var state = try CandidateGateTests.atS6()
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", noUI: false,
      reason: "",
    )
    try OrderTests.set(&state, "S7", "active")
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    return state
  }

  /// Review 1's next run on the last candidate, with the code's and the UI's findings, and what it says of the
  /// earlier ones: on the captures once they're recorded
  static func run(
    _ state: inout TaskState, _ run: Int, code: [JSON] = [], ui: [JSON] = [], earlier: [JSON] = [],
  ) throws {
    state.startRun(
      reviewID: 1, run: run, candidate: state.lastCandidate["commit"].string ?? "", design: .null,
      handoff: "/tmp/handoff.md", result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
      captures: state.lastCandidate["ui"]["captures"] != .null,
    )
    var answer = ReviewedTests.answer
    answer["code"]["findings"] = .array(code)
    answer["ui"]["findings"] = .array(ui)
    answer["earlier"] = .array(earlier)
    try state.reviewed(reviewID: 1, run: run, answer: answer)
    state.finishRun(reviewID: 1, run: run, status: "answered", reason: "", reached: true, session: "thread-1")
  }

  static func next(_ state: TaskState) throws -> JSON {
    try state.next(designSha: "missing", head: "abc1234def", tree: "tree", changed: [], tests: [])
  }

  static func finding(_ severity: String, id: String = "") -> JSON {
    DecisionTests.finding(severity, id: id)
  }

  @Test
  func `a visual candidate's code is reviewed before its captures, and the UI review after them counts no round`()
    throws
  {
    var state = try Self.visual()
    #expect(try Self.next(state)["step"] == "review")
    try Self.run(&state, 1)
    let review = try state.stage("S7")["review"]
    #expect(review["code"] == ["outcome": "accepted", "medium": 0, "low": 0, "review": 1, "run": 1])
    #expect(review["ui"] == ["outcome": "pending"])
    #expect(state.show().contains("review 1, through codex: code accepted, UI/UX pending"))
    let take = try Self.next(state)
    #expect(take["actor"] == "session" && take["stage"] == "S7")
    #expect(take["say"].string?.hasPrefix("Candidate 1's code review is answered: take its captures now") == true)
    #expect(
      throws: TaskError(
        "Candidate 1 changes a screen, and no review judged its captures yet. Run flow.sh: once the code's findings are answered, it says when to take them, task.sh captures, and it has them reviewed"
      )
    ) {
      try OrderTests.set(&state, "S7", "completed")
    }
    try state.recordCaptures([Self.capture])
    #expect(state.lastCandidate["ui"]["captures"] == [Self.capture])
    #expect(try Self.next(state)["step"] == "review")
    #expect(
      throws: TaskError(
        "Candidate 1 changes a screen, and no review judged its captures yet. Run flow.sh: it has them reviewed"
      )
    ) {
      try OrderTests.set(&state, "S7", "completed")
    }
    try Self.run(&state, 2)
    let judged = try state.stage("S7")["review"]
    // The code's outcome is its review's on the diff, and the UI's the run on the captures
    #expect(judged["code"]["run"] == 1 && judged["run"] == 2)
    #expect(judged["ui"] == ["outcome": "accepted", "medium": 0, "low": 0, "review": 1, "run": 2])
    #expect(state.rounds == 0 && state.uiWaits == false)
    #expect(try Self.next(state) == ["actor": "flow", "stage": "S7", "step": "complete"])
    #expect(
      throws: TaskError(
        "Candidate 1's captures are recorded, and a review judged them. A capture it lacks goes with a new candidate: task.sh back S6 --reason <why>"
      )
    ) {
      try state.recordCaptures([Self.capture])
    }
    // S8 checks the captures the UI review judged, by their hashes, beside the diff's
    try OrderTests.set(&state, "S7", "completed")
    try OrderTests.set(&state, "S8", "active")
    #expect(
      throws: TaskError(
        "Candidate 1's diff or captures aren't what was recorded. Record it again: task.sh back S6 --reason <why>"
      )
    ) {
      try OrderTests.set(&state, "S8", "completed")
    }
    try state.setStage(
      "S8", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d1", "c1"],
    )
    // The timings give the code review's run and the UI review's apart
    #expect(state.timings(end: Timings.seconds(state.now) ?? 0).reviewKinds.map(\.kind) == ["code", "UI"])
  }

  @Test func `the captures wait while a finding of the code needs action, and a UI finding waits for the run on them`()
    throws
  {
    var state = try Self.visual()
    try Self.run(&state, 1, code: [Self.finding("Medium")])
    #expect(try Self.next(state)["say"].string?.hasPrefix("Fix F1: task.sh back S4") == true)
    #expect(
      throws: TaskError(
        "F1 still needs action, so the captures wait for their fix, which would take them again: task.sh back S4 --reason <why>, or the developer's decision on each: task.sh decide <id> <accept|reject> --reason <what they said>"
      )
    ) {
      try state.recordCaptures([Self.capture])
    }
    try state.decide("F1", kind: "accept", reason: "The developer accepts it for now")
    try state.recordCaptures([Self.capture])
    // The UI review finds F2 on the captures, and its fix is a new candidate, whose code is reviewed first
    let remains: [JSON] = [["id": "F1", "status": "remains", "note": "As decided"]]
    try Self.run(&state, 2, ui: [Self.finding("High")], earlier: remains)
    #expect(state.blocking.map(\.["id"]) == ["F2"] && state.json["findings"][1]["part"] == "ui")
    try state.back(to: "S4", reason: "Fix F2", fixes: [], by: "")
    for (stage, status) in [("S4", "completed"), ("S5", "active"), ("S5", "completed"), ("S6", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    try state.recordCandidate(
      id: 2, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", noUI: false,
      reason: "",
    )
    try OrderTests.set(&state, "S7", "active")
    // Its run before the captures accounts for the code's findings alone: F2 waits for the run on the captures
    try Self.run(&state, 3, earlier: remains)
    #expect(state.needsAction.map(\.["id"]) == ["F2"] && state.needsActionNow.isEmpty && state.blocking.isEmpty)
    #expect(state.json["fixing"] == ["F2"] && state.json["findings"][1]["notes"].elements.isEmpty)
    #expect(try Self.next(state)["say"].string?.hasPrefix("Candidate 2's code review is answered") == true)
    try state.recordCaptures([Self.capture])
    try Self.run(&state, 4, earlier: remains + [["id": "F2", "status": "fixed", "note": "It fits"]])
    #expect(state.needsAction.isEmpty && state.json["fixing"] == [])
  }

  @Test func `a skip of s 7 and the developer's change take a visual candidate's captures first`() throws {
    var state = try Self.visual()
    #expect(
      throws: TaskError(
        "Candidate 1 changes a screen, so its captures come first, which the PR shows: task.sh captures"
      )
    ) {
      try OrderTests.set(&state, "S7", "skipped", reason: "The developer skips the review")
    }
    try state.recordCaptures([Self.capture])
    try OrderTests.set(&state, "S7", "skipped", reason: "The developer skips the review")
    #expect(state.stageStatus("S7") == "skipped")
    // A directed candidate passes S7 without the reviewer once its captures are in
    var directed = try Self.visual()
    let last = directed.json["candidates"].elements.count - 1
    directed.json["candidates"][last]["directed"] = ["reason": "Make the title bigger"]
    #expect(try Self.next(directed)["say"].string?.contains("is the change the developer asked for") == true)
    #expect(
      throws: TaskError(
        "Candidate 1 changes a screen, so it passes once its captures are recorded: task.sh captures"
      )
    ) {
      try OrderTests.set(&directed, "S7", "completed")
    }
    try directed.recordCaptures([Self.capture])
    #expect(try Self.next(directed) == ["actor": "flow", "stage": "S7", "step": "complete"])
  }
}
