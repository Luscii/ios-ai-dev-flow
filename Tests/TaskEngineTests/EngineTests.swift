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
    ],
    "after-merge": ["skip": "Nothing to clean"], "validate-release": ["skip": "Nothing to validate"],
    "deploy": ["skip": "Nothing ships"],
  ],
  "risks": [
    "schema": [
      "title": "a SwiftData schema or migration change", "detect": "^ModelKit/",
      "approval": "The developer approves the model design",
    ],
    "sync": ["title": "a change to sync behavior", "detect": "^SyncKit/"],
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
    task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5", effort: effort,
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
      task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5", effort: "max",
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
}

// MARK: - ReviewCommandTests

/// A review continues its reviewer's session only through the command the task keeps
struct ReviewCommandTests {
  static func resumed(cli: String, command: JSON) throws -> JSON {
    var state = try GateTests.atS7()
    state.json["reviewCommand"] = command
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: cli, session: "thread-7")
    return try state.next(designSha: "missing", head: "abc1234def", tree: "tree", changed: [])
  }

  @Test func `a review continues through the task's command, and a switch to another starts a new one`() throws {
    #expect(try Self.resumed(cli: "codex", command: "codex")["resume"] == 1)
    #expect(try Self.resumed(cli: "codex", command: "./Scripts/review-gpt.sh")["resume"] == .null)
  }

  @Test func `a task that keeps no command starts its review anew`() throws {
    #expect(try Self.resumed(cli: "codex", command: .null)["resume"] == .null)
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
    state.finishRun(reviewID: 1, status: "answered", reason: "", reached: true, session: "thread-7")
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
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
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

  @Test func `a candidate records why its branch adds no changelog entry, and the call without one records none`()
    throws
  {
    var state = try Self.atS6()
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
      noUI: true, reason: "Only the store changed", changelog: "Only a suite changed",
    )
    #expect(state.json["candidates"][0]["changelog"] == ["reason": .string("Only a suite changed")])
    #expect(state.stageStatus("S6") == "completed")
    for changelog in [nil, ""] {
      var plain = try Self.atS6()
      if let changelog {
        try plain.recordCandidate(
          id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
          noUI: true, reason: "Only the store changed", changelog: changelog,
        )
      } else {
        try plain.recordCandidate(
          id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
          noUI: true, reason: "Only the store changed",
        )
      }
      #expect(plain.json["candidates"][0]["changelog"] == .null)
      #expect(plain.stageStatus("S6") == "completed")
    }
  }

  @Test func `a candidate records why its branch changes neither page, and an empty reason records none`() throws {
    for (reason, recorded) in [("The README says nothing of the splits", true), ("", false)] {
      var state = try Self.atS6()
      try state.recordCandidate(
        id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
        noUI: true, reason: "Only the store changed",
      )
      state.recordPagesReason(reason)
      #expect(state.json["candidates"][0]["pages"] == (recorded ? ["reason": .string(reason)] : .null))
      #expect(state.json["candidates"][0]["changelog"] == .null)
    }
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
        "The changes show a SwiftData schema or migration change, so classify with: task.sh classify design --risk schema --reason <why>, or --logic-unchanged <kind> for one whose logic they keep"
      )
    ) {
      try state.classify(as: "routine", risks: [], reason: "One line", detected: ["schema"])
    }
  }

  @Test func `a risk given as both a risk and one whose logic is kept is refused`() throws {
    var state = try started()
    #expect(
      throws: TaskError(
        "schema is given as both --risk and --logic-unchanged: a risk whose logic the changes change takes --risk, and one whose paths they touch with its logic kept takes --logic-unchanged"
      )
    ) {
      try state.classify(as: "design", risks: ["schema"], unchanged: ["schema"], reason: "Both", detected: ["schema"])
    }
    #expect(state.stageStatus("S1") == "active")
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

  static func record(
    _ state: inout TaskState, noUI: Bool, captures: [JSON] = [], detected: [String] = [], override: String = "",
    previewed: [String] = [], noPreview: String = "",
  ) throws {
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: captures,
      noUI: noUI, reason: noUI ? "Only the store changed" : "", detected: detected, override: override,
      previewed: previewed, noPreview: noPreview,
    )
  }

  static func preview(_ sources: [String], kind: String = "preview") -> JSON {
    ["id": 1, "kind": .string(kind), "file": "1.png", "sources": .array(sources.map { .string($0) })]
  }

  @Test func `a ui detect that is not a pattern refuses the start`() {
    var invalid = config
    invalid["ui"] = ["detect": "Text("]
    #expect(throws: TaskError("ui.detect in .dev/config.json isn't a pattern the gate can match: Text(")) {
      try TaskState.start(
        task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5",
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
        "The changes touch Swift outside tests (RaceKit/Sources/RaceKit/Race.swift) and no test. Add the tests the change needs, or say why it needs none: task.sh stage S4 completed --no-tests --reason <why>"
      )
    ) {
      try state.setStage(
        "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def",
        material: [], untested: ["RaceKit/Sources/RaceKit/Race.swift"],
      )
    }
    try state.setStage(
      "S4", "completed", reason: "Dead code removed", designSha: "missing", detected: [],
      head: "abc1234def", material: [], untested: ["RaceKit/Sources/RaceKit/Race.swift"], noTests: "Dead code removed",
    )
    #expect(
      try state.stage("S4")["tests"] == [
        "none": "Dead code removed", "sources": ["RaceKit/Sources/RaceKit/Race.swift"],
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
        "The changes match ui.detect, so a screen may show them: +    Text(race.name). Take this commit's captures, or say what keeps every screen the same: task.sh candidate --no-ui --reason <why> --no-ui-reason <what>"
      )
    ) {
      try Self.record(&state, noUI: true, detected: ["+    Text(race.name)"])
    }
    try Self.record(&state, noUI: true, detected: ["+    Text(race.name)"], override: "The view is only renamed")
    let ui = state.lastCandidate["ui"]
    #expect(ui["detected"] == ["+    Text(race.name)"])
    #expect(ui["override"].string == "The view is only renamed")
    #expect(state.stageStatus("S6") == "completed")
  }

  @Test func `a visual candidate has a preview capture naming each changed file with previews`() throws {
    var state = try Self.atS6()
    let file = "RaceKit/Sources/RaceKit/Views/RaceView.swift"
    for captures in [
      [Self.preview([])], [Self.preview([file], kind: "simulator")], [Self.preview(["RaceKit/Sources/RaceKit/Vie"])],
      // A folder further up than the file's own, the root's included
      [Self.preview(["RaceKit/Sources"])], [Self.preview(["."])],
    ] {
      #expect(
        throws: TaskError(
          "\(file) changed and have previews, and no preview capture of this candidate names them as its source. Render each and keep it: evidence.sh add preview <image> --caption <what it shows> --sources <file>. If its previews can't show the change: task.sh candidate --no-preview --reason <why>"
        )
      ) {
        try Self.record(&state, noUI: false, captures: captures, previewed: [file])
      }
    }
    try Self.record(
      &state, noUI: false, captures: [Self.preview(["RaceKit/Sources/RaceKit/Views/"])], previewed: [file],
    )
    #expect(state.lastCandidate["ui"]["previews"] == ["files": [.string(file)], "uncovered": [], "reason": .null])
  }

  @Test func `a source covers its files however it was written, from the root`() throws {
    let file = "RaceKit/Sources/RaceKit/Views/RaceView.swift"
    for source in ["./RaceKit/Sources/RaceKit/Views", "RaceKit/Sources/RaceKit/Kit/../Views/", "./\(file)"] {
      var state = try Self.atS6()
      try Self.record(&state, noUI: false, captures: [Self.preview([source])], previewed: [file])
      #expect(state.lastCandidate["ui"]["previews"]["uncovered"] == [], "\(source)")
    }
    #expect(TaskState.fromRoot("../Views") == "../Views")
  }

  @Test func `a preview capture of the file itself covers it, and the escape records why none does`() throws {
    var covered = try Self.atS6()
    try Self.record(&covered, noUI: false, captures: [Self.preview(["RaceView.swift"])], previewed: ["RaceView.swift"])
    #expect(covered.lastCandidate["ui"]["previews"]["uncovered"] == [])
    var escaped = try Self.atS6()
    try Self.record(
      &escaped, noUI: false, captures: [Self.preview([], kind: "simulator")], previewed: ["RaceView.swift"],
      noPreview: "Its previews have no store to show the race",
    )
    #expect(
      escaped.lastCandidate["ui"]["previews"]
        == [
          "files": ["RaceView.swift"], "uncovered": ["RaceView.swift"],
          "reason": "Its previews have no store to show the race",
        ]
    )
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
    #expect(throws: TaskError("S4 is still active. Complete or skip it first: flow.sh names its step")) {
      try Self.set(&state, "S5", "active")
    }
    // A design outside S2 names the way there, which each step below follows to a design recorded at S2: a routine
    // task's return to S1 to classify it again
    var task = state
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active: a routine task has none, so to design it, task.sh back S1 --reason <why>, then task.sh classify design --reason <why>"
      )
    ) {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    }
    try task.back(to: "S1", reason: "It needs a design", fixes: [], by: "")
    try task.classify(as: "design", risks: [], reason: "It needs a design", detected: [])
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1") == 1)
    // A design task's S2 set active again while no later stage has started
    try task.setStage("S2", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(throws: TaskError("A design is recorded while S2 is active: task.sh stage S2 active returns to it")) {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    }
    try Self.set(&task, "S2", "active")
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2") == 2)
    // And its return to S2 once S3 has
    try task.setStage("S2", "completed", reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    try Self.set(&task, "S3", "active")
    #expect(throws: TaskError("A design is recorded while S2 is active: task.sh back S2 --reason <why> returns to it"))
    {
      _ = try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3")
    }
    try task.back(to: "S2", reason: "The design changes", fixes: [], by: "")
    #expect(try task.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3") == 3)
    // An unclassified one is classified first
    var unclassified = try started()
    #expect(
      throws: TaskError(
        "A design is recorded while S2 is active: classify the task first, task.sh classify design --reason <why>"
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
    try state.next(designSha: "missing", head: "abc1234def", tree: tree, changed: [])
  }

  @Test func `s 4's completion records its changelog and pages reasons, and the next one decides them again`()
    throws
  {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.setStage(
      "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
      tree: "tree", changelog: "Only a suite changed", pages: "Nothing they describe",
    )
    #expect(try state.stage("S4")["changelog"] == ["reason": "Only a suite changed"])
    #expect(try state.stage("S4")["pages"] == ["reason": "Nothing they describe"])
    try state.setStage(
      "S5", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.back(to: "S4", reason: "A fix", fixes: [], by: "")
    try state.setStage(
      "S4", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [], tree: "tree",
    )
    #expect(try state.stage("S4")["changelog"] == .null)
    #expect(try state.stage("S4")["pages"] == .null)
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
        id: 1, commit: "abc1234def", base: "base", tree: "other", diff: "/tmp/diff", diffSha: "d1", captures: [],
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

  @Test func `the flow takes another tree, or none, back through s 4 at s 5 and s 6`() throws {
    var atS6 = try CandidateGateTests.atS6()
    #expect(try Self.next(atS6, tree: "other") == Self.back)
    #expect(try Self.next(atS6, tree: "tree")["actor"] == "session")
    var atS5 = atS6
    try atS5.back(to: "S5", reason: "A later commit", fixes: [], by: "")
    #expect(try Self.next(atS5, tree: "other") == Self.back)
    #expect(try Self.next(atS5, tree: "tree")["step"] == "complete")
    // A task 2.2.0 took past S4 recorded no tree
    atS6.json["stages"][3]["tree"] = .null
    #expect(try Self.next(atS6, tree: "tree") == Self.back)
  }

  @Test func `a return within a fix already routed isn't routed again, and a first one is`() throws {
    var state = try GateTests.atS7()
    state.json["findings"] = [["id": "F1", "status": "open", "severity": "High", "route": "design", "inScope": true]]
    #expect(
      throws: TaskError(
        "F1 change the design, so the fix starts from S1: task.sh back S1 --reason <why>, then task.sh classify design"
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
    #expect(
      try TreeTests.next(state, tree: "tree")["say"].string?.hasSuffix(
        "Otherwise, once git can push, open the PR: publish.sh --title <title> --body <the filled-in PR template> [--screenshot <capture id>]..."
      ) == true
    )
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    let say = try TreeTests.next(state, tree: "tree")["say"].string ?? ""
    #expect(say.hasPrefix("git refused publish.sh's push of candidate 1, so nothing was published."))
    #expect(say.hasSuffix("Otherwise, once git can push, run publish.sh again"))
    #expect(say.contains("take them in, git pull --rebase origin chore/race-screen, and go through the flow again"))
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
    state.json["findings"] = [["id": "F1", "location": "RaceScreen.swift:1", "status": "open", "severity": "High"]]
    let coverage = state.defaultCoverage(changed: ["RaceKit/Sources/RaceKit/RaceScreen.swift"])
    #expect(coverage["scope"].string == "targeted")
    #expect(
      coverage["reason"].string
        == "The fix changes only files the findings name: RaceKit/Sources/RaceKit/RaceScreen.swift"
    )
  }

  @Test func `a fix beyond them is full`() throws {
    var state = try started()
    state.json["findings"] = [["id": "F1", "location": "RaceScreen.swift:1", "status": "open", "severity": "High"]]
    let coverage = state.defaultCoverage(changed: ["RaceScreen.swift", "Store.swift"])
    #expect(coverage["scope"].string == "full")
    #expect(coverage["reason"].string == "The fix changes files the findings do not name: Store.swift")
  }

  @Test func `a finding fixed earlier names no file`() throws {
    var state = try started()
    state.json["findings"] = [
      ["id": "F1", "location": "RaceScreen.swift:1", "status": "open", "severity": "High"],
      ["id": "F2", "location": "Store.swift:9", "status": "fixed", "severity": "High"],
    ]
    let coverage = state.defaultCoverage(changed: ["RaceScreen.swift", "Store.swift"])
    #expect(coverage["scope"].string == "full")
    #expect(coverage["reason"].string == "The fix changes files the findings do not name: Store.swift")
  }

  @Test func `each file of a location that names several counts`() throws {
    var state = try started()
    state.json["findings"] = [
      [
        "id": "F1", "location": "RaceScreen.swift:67; Store.swift:124, Sync.swift", "status": "open",
        "severity": "High",
      ]
    ]
    let changed = ["RaceKit/Sources/RaceKit/Store.swift", "Sync.swift"]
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
  @Test func `a task records its ticket, a chore's none, and one started before 1_2_0 neither`() throws {
    var state = try started()
    #expect(state.ticket == nil)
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
    state.recordTicket("/vault/issues/race-01.md")
    state.addContext(["/vault/issues/race-01.md", "/vault/specs/race.md"])
    state.recordTicketScope("a", change: nil)
    state.moveTicket(to: "/vault/done/race-01.md", reason: "The developer filed it under done")
    #expect(state.ticket == "/vault/done/race-01.md")
    #expect(state.json["context"].elements.compactMap(\.string) == ["/vault/done/race-01.md", "/vault/specs/race.md"])
    #expect(state.json["ticketSha"] == "a")
    let move = state.json["events"].elements.last ?? .null
    #expect(move["event"] == "ticket-move" && move["from"] == "/vault/issues/race-01.md")
    #expect(move["to"] == "/vault/done/race-01.md" && move["reason"] == "The developer filed it under done")
  }

  @Test func `a stop on the note is recorded once per change, from the version the task took`() throws {
    var state = try started()
    let stops = { (state: TaskState) in state.json["events"].elements.count(where: { $0["event"] == "ticket-stop" }) }
    state.recordTicketScope("a", change: nil)
    state.recordTicketStop(sha: "b", diff: "1.diff")
    state.recordTicketStop(sha: "b", diff: "1.diff")
    #expect(stops(state) == 1)
    // Taken, changed and taken again, then back to the version b: a change from c, the version the task took
    state.recordTicketScope("b", change: ("task.sh ticket", "A typo", "1.diff"))
    state.recordTicketStop(sha: "c", diff: "2.diff")
    state.recordTicketScope("c", change: ("task.sh ticket", "Another typo", "2.diff"))
    state.recordTicketStop(sha: "b", diff: "3.diff")
    #expect(stops(state) == 3)
    #expect(
      state.json["events"].elements.last?["from"] == "c" && state.json["events"].elements.last?["diff"] == "3.diff"
    )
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
    try set(&state, "S11", "completed")
    try set(&state, "S12", "completed")
    #expect(state.stageStatus("S12") == "completed")
  }

  @Test func `S11 records the commit it validated, never a checkout with changes, and S12 completes on words`() throws {
    var state = try Self.release()
    let set = { (state: inout TaskState, id: String, status: String, reason: String, head: String) in
      try state.setStage(id, status, reason: reason, designSha: "", detected: [], head: head, material: [])
    }
    #expect(throws: TaskError.self) { try set(&state, "S11", "completed", "", "dirty") }
    try set(&state, "S11", "completed", "", "abc1234567")
    #expect(try state.stage("S11")["commit"] == "abc1234567")
    #expect(throws: TaskError.self) { try set(&state, "S12", "completed", "", "") }
    try set(&state, "S12", "completed", "It's out and fine", "")
    #expect(state.stageStatus("S12") == "completed")
  }

  @Test func `a deploy ships only the commit S11 validated, recorded, and starts S12`() throws {
    var state = try Self.release()
    #expect { try state.deploy(command: "./Scripts/deploy.sh", commit: "abc1234567") } throws: {
      "\($0)".contains("release-1.0.0's S11 is active: a deploy ships the commit S11 validated")
    }
    try state.setStage("S11", "completed", reason: "", designSha: "", detected: [], head: "abc1234567", material: [])
    #expect { try state.deploy(command: "./Scripts/deploy.sh", commit: "def7654321") } throws: {
      "\($0)".contains("release-1.0.0's S11 validated abc1234, and HEAD is def7654, origin/main's head")
    }
    #expect(state.json["events"].elements.contains { $0["event"] == "deploy" } == false)
    try state.deploy(command: "./Scripts/deploy.sh", commit: "abc1234567")
    #expect(state.stageStatus("S12") == "active")
    let deploys = state.json["events"].elements.filter { $0["event"] == "deploy" }
    #expect(deploys.map { $0["commit"] } == ["abc1234567"] && deploys[0]["command"] == "./Scripts/deploy.sh")
    // A second deploy of the commit, after a failed one, keeps S12 as it is
    try state.deploy(command: "./Scripts/deploy.sh", commit: "abc1234567")
    #expect(state.json["events"].elements.count(where: { $0["event"] == "deploy" }) == 2)
  }

  @Test func `a release validated before S11 recorded its commit deploys nothing`() throws {
    var state = try Self.release()
    try state.setStage("S11", "completed", reason: "", designSha: "", detected: [], head: "abc1234567", material: [])
    state.json["stages"][0]["commit"] = .null
    #expect { try state.deploy(command: "./Scripts/deploy.sh", commit: "abc1234567") } throws: {
      "\($0)".contains("S11 recorded no commit, as it completed before dev-flow-work recorded one")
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
  @Test func `a state 2.2.0 saved has no approval, and its checklist no size line`() throws {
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
        "Size: past the 500-line limit, approved by the developer up to 1562 counted lines: One ticket of seven parts, the developer's choice"
      )
    )
  }

  @Test func `each approved step keeps its id, its stage, and its own status, whichever run ends first`() throws {
    var state = try started()
    let first = state.approve(reason: "Yes, remove it", command: ["git", "push", "origin", "--delete", "feat/old"])
    let second = state.approve(reason: "Yes, squash only", command: ["gh", "repo", "edit", "--enable-squash-merge"])
    state.approved(id: second, status: 0)
    state.approved(id: first, status: 1)
    #expect(first == "A1" && second == "A2")
    #expect(
      state.approvedSteps == [
        [
          "id": "A1", "reason": "Yes, remove it", "command": ["git", "push", "origin", "--delete", "feat/old"],
          "stage": "S1", "at": "2026-10-26T10:00:00Z", "status": 1,
        ],
        [
          "id": "A2", "reason": "Yes, squash only", "command": ["gh", "repo", "edit", "--enable-squash-merge"],
          "stage": "S1", "at": "2026-10-26T10:00:00Z", "status": 0,
        ],
      ]
    )
    #expect(
      state.json["events"].elements.last == [
        "event": "approved", "id": "A2", "reason": "Yes, squash only", "at": "2026-10-26T10:00:00Z",
      ]
    )
    #expect(
      state.show().contains(
        "Ran on the developer's yes at S1: `git push origin --delete feat/old`, exit 1: Yes, remove it"
      )
    )
    #expect(
      TaskState.approvedLine(["stage": "S4", "command": ["gh", "repo", "edit"], "reason": "Yes", "status": .null])
        == "Ran on the developer's yes at S4: `gh repo edit`, no exit status recorded: Yes"
    )
  }
}

// MARK: - Design route

/// A design task for the risk, with design v1 recorded and accepted by review 1, which leaves `medium` Medium design
/// findings open, F1 and on, and S3 active
private func reviewed(_ risk: String, config: JSON = config, medium: Int = 0) throws -> TaskState {
  var state = try TaskState.start(
    task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5", effort: "high",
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
  /// A routine task at S4, waiting on the developer's answer in the chat
  static func waiting() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    try state.setStage(
      "S4", "active", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.wait("start", reason: "Which name the Splits section takes")
    return state
  }

  static func ended(_ state: TaskState) -> Bool {
    state.json["waiting"] == .null
      && state.json["events"].elements.last { $0["event"] == "wait" }?["status"] == "end"
  }

  @Test func `a decision, a skip of s 7, and a return end the wait`() throws {
    var state = try Self.waiting()
    state.json["findings"] = [["id": "F1", "status": "open", "severity": "Medium", "inScope": true]]
    try state.decide("F1", kind: "accept", reason: "The developer accepts the risk")
    #expect(Self.ended(state))

    // A fix beyond the ticket that no finding names is their word with no finding's id, kept with its stage
    state = try Self.waiting()
    try state.decide("", kind: "extend", reason: "Deny gh release create too")
    #expect(Self.ended(state))
    #expect(
      state.json["extended"].elements.map { "\($0["stage"].string ?? "") \($0["reason"].string ?? "")" } == [
        "S4 Deny gh release create too"
      ]
    )
    state.json["findings"] = [["id": "F1", "status": "open", "severity": "Medium", "inScope": true]]
    #expect(throws: TaskError.self) { try state.decide("F1", kind: "extend", reason: "Yes") }

    // The developer's skip of S7 is their answer too
    var skipped = try GateTests.atS7()
    try skipped.wait("start", reason: "Skip the review?")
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
    try state.wait("start", reason: "Review 1 has Medium findings")
    try state.decide("F1", kind: "accept", reason: "The developer accepts the Medium finding")
    #expect(Self.ended(state))
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    try state.wait("start", reason: "The developer approves the model design, for design v1")
    try state.approve(risk: "schema", reason: "The developer approved the RaceGoal model in the chat", designSha: "d1")
    #expect(Self.ended(state))
  }

  @Test func `a size approval, and a step approved sh runs on the developer's yes, end the wait`() throws {
    var state = try Self.waiting()
    state.approveSize(reason: "Up to 600", count: 600, limit: 500, commit: "abc1234def", base: "base")
    #expect(Self.ended(state))
    state = try Self.waiting()
    _ = state.approve(reason: "Yes, delete it", command: ["git", "push", "origin", "--delete", "feat/old"])
    #expect(Self.ended(state))
  }

  @Test func `a stage set active that wasn't blocked, s 3 completed without a reason, and a switch alone keep it`()
    throws
  {
    var state = try reviewed("sync")
    try state.wait("start", reason: "Which name the Splits section takes")
    for (stage, status) in [("S3", "completed"), ("S4", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    try state.switchSettings(model: "claude-opus-5-5", effort: "max", reason: "The session read its effort")
    #expect(state.json["waiting"]["reason"] == "Which name the Splits section takes")
    #expect(
      throws: TaskError(
        "Already waiting on the developer: Which name the Splits section takes. End it first: task.sh wait end"
      )
    ) {
      try state.wait("start", reason: "Another question")
    }
    state.answered()
    #expect(Self.ended(state))
    state.answered()
    #expect(state.json["events"].elements.count { $0["event"] == "wait" } == 2)
  }

  @Test func `an end once the developer's answer ended the wait passes, and one with nothing to end refuses`() throws {
    var state = try Self.waiting()
    try state.decide("", kind: "extend", reason: "Deny gh release create too")
    let events = state.json["events"]
    try state.wait("end", reason: "")
    #expect(Self.ended(state) && state.json["events"] == events)

    let nothing = TaskError(
      "Nothing is waiting on the developer. Start a wait when you ask them: task.sh wait start --reason <what's asked>"
    )
    try state.wait("start", reason: "Another question")
    try state.wait("end", reason: "")
    #expect(throws: nothing) { try state.wait("end", reason: "") }
    state = try started()
    #expect(throws: nothing) { try state.wait("end", reason: "") }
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
          "S4 is blocked: Review 1 asks the developer: Should the splits show the stations?. Record the developer's answer, which sets S4 active again: task.sh answer 1 --reason <the developer's words>"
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
        "S4 is blocked: Review 1 asks the developer: Should the splits show the stations?. Record the developer's answer before returning: task.sh answer 1 --reason <the developer's words>"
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
      designSha: "missing", head: "abc1234def", tree: "tree", changed: [],
    )
    #expect(next["actor"] == "developer")
    #expect(
      next["say"]
        == "S4 is blocked: Review 1 asks the developer: Should the splits show the stations?. Once the developer answers, record their answer, which sets S4 active again: task.sh answer 1 --reason <the developer's words>. Then run flow.sh"
    )
  }
}

// MARK: - OwnPRTests

struct OwnPRTests {
  /// The configuration with a schema change that lands alone, with ModelKit, and a sync change with SyncKit
  static let alone: JSON = {
    var alone = config
    alone["risks"]["schema"]["ownPR"] = ["ModelKit/Sources/", "ModelKit/Tests/"]
    alone["risks"]["sync"]["ownPR"] = ["SyncKit/"]
    return alone
  }()

  @Test func `the paths outside a detected risk's own PR are strays, unless its logic is kept`() throws {
    var state = try reviewed("schema", config: Self.alone)
    let changed = ["ModelKit/Sources/ModelKit/RaceGoal.swift", "ModelKit/Tests/RaceGoalTests.swift", "RaceKit/A.swift"]
    #expect(state.strays(detected: ["schema"], changed: changed) == (["schema"], ["RaceKit/A.swift"]))
    #expect(state.strays(detected: ["schema"], changed: Array(changed.prefix(2))) == ([], []))
    #expect(state.strays(detected: [], changed: changed) == ([], []))
    // Each risk lands alone, so a path has to be under both lists
    #expect(
      state.strays(detected: ["schema", "sync"], changed: ["ModelKit/Sources/A.swift", "SyncKit/B.swift"])
        == (["schema", "sync"], ["ModelKit/Sources/A.swift", "SyncKit/B.swift"])
    )
    state.json["classification"]["unchanged"] = ["schema"]
    #expect(state.strays(detected: ["schema"], changed: changed) == ([], []))
    // A risk without ownPR shares its PR
    #expect(try reviewed("schema").strays(detected: ["schema"], changed: changed) == ([], []))
  }

  @Test func `s 4 refuses a stray without the session's reason, and records it with one`() throws {
    var state = try reviewed("schema", config: Self.alone)
    try state.setStage(
      "S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
    try state.approve(risk: "schema", reason: "The developer approved the RaceGoal model", designSha: "d1")
    try state.setStage(
      "S4", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
    let changed = ["ModelKit/Sources/ModelKit/RaceGoal.swift", "RaceKit/Sources/RaceKit/RaceView.swift"]
    #expect(
      throws: TaskError(
        "A PR with a SwiftData schema or migration change touches only its own paths, and these changes also touch RaceKit/Sources/RaceKit/RaceView.swift. Move them to another ticket, or say why they land together: task.sh stage S4 completed --shared-pr <why>"
      )
    ) {
      try state.setStage(
        "S4", "completed", reason: "", designSha: "d1", detected: ["schema"], head: "abc1234def",
        material: [], changed: changed,
      )
    }
    try state.setStage(
      "S4", "completed", reason: "", designSha: "d1", detected: ["schema"], head: "abc1234def",
      material: [], changed: changed, sharedPR: "The view reads the new field",
    )
    #expect(
      try state.stage("S4")["sharedPR"] == [
        "reason": "The view reads the new field", "risks": ["schema"],
        "paths": ["RaceKit/Sources/RaceKit/RaceView.swift"],
      ]
    )
    #expect(
      state.show().contains(
        "[x] S4  Implementation and tests · shared PR: The view reads the new field"
      )
    )
    // A return keeps it in S4's history
    try state.setStage(
      "S5", "active", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
    try state.back(to: "S4", reason: "A fix", fixes: [], by: "")
    #expect(try state.stage("S4")["sharedPR"] == .null)
    #expect(try state.stage("S4")["history"][0]["sharedPR"]["reason"].string == "The view reads the new field")
  }

  @Test func `no stray records nothing, whatever the session says`() throws {
    var state = try reviewed("schema", config: Self.alone)
    try state.setStage(
      "S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
    )
    try state.approve(risk: "schema", reason: "The developer approved the RaceGoal model", designSha: "d1")
    for (stage, status) in [("S4", "active"), ("S4", "completed")] {
      try state.setStage(
        stage, status, reason: "", designSha: "d1", detected: ["schema"], head: "abc1234def",
        material: [], changed: ["ModelKit/Sources/ModelKit/RaceGoal.swift"], sharedPR: "Nothing to share",
      )
    }
    #expect(try state.stage("S4")["sharedPR"] == .null)
  }
}

// MARK: - DetectConfigTests

struct DetectConfigTests {
  static func start(_ config: JSON) throws {
    _ = try TaskState.start(
      task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5", effort: "high",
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

  @Test func `an own PR that isn't a list of paths refuses the start`() {
    for paths: JSON in ["ModelKit/", ["ModelKit/", 3]] {
      var invalid = config
      invalid["risks"]["schema"]["ownPR"] = paths
      #expect(
        throws: TaskError("risks.schema.ownPR in .dev/config.json isn't a list of the paths its own PR may touch")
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

  @Test(arguments: ["after-merge", "validate-release", "deploy"])
  func `a config without a step a stage needs refuses the start, naming its key`(step: String) {
    var missing = config
    missing["steps"][step] = .null
    #expect(throws: TaskError(".dev/config.json needs steps.\(step): its command, or {\"skip\": \"<why>\"}")) {
      try Self.start(missing)
    }
  }

  /// Each would read as left out, and turn its option off without a word
  @Test(arguments: [
    ("pr", "noTrace", "\"true\"", "true or false"), ("install", "private", "\"true\"", "true or false"),
    ("pr", "report", "\"Local\"", "\"local\""), ("pr", "title", "\"(feat\"", "a regular expression"),
    ("pr", "attribution", "[\"generated with\", \"[\"]", "a list of regular expressions"),
    ("pr", "draft", "1", "true or false"), ("install", "skipSkills", "\"roadmap\"", "a list of skill names"),
    ("worktree", "generate", "true", "a string"), ("size", "target", "\"300\"", "a whole number"),
    ("size", "uncounted", "\"Fixtures/\"", "a list"), ("size", "uncounted", "{\"pattern\": \"x\"}", "a list"),
    ("size", "uncounted", "false", "a list"), ("size", "command", "[\"./count.sh\"]", "a string"),
  ])
  func `an option of the wrong type refuses the start, naming it`(
    section: String, key: String, value: String, takes: String,
  ) throws {
    var invalid = config
    invalid[section][key] = try JSONDecoder().decode(JSON.self, from: Data(value.utf8))
    let written = try invalid[section][key].text().trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(throws: TaskError("\(section).\(key) in .dev/config.json is \(written): give \(takes)")) {
      try Self.start(invalid)
    }
  }

  @Test func `a key no option has, and a section that isn't an object, refuse the start`() {
    var unknown = config
    unknown["pr"] = ["drafts": true]
    #expect(
      throws: TaskError(
        "pr.drafts in .dev/config.json is no option the flow has: pr takes attribution, draft, noTrace, report, title, viewed"
      )
    ) {
      try Self.start(unknown)
    }
    var section = config
    section["worktree"] = "./Scripts/generate.sh"
    #expect(throws: TaskError("worktree in .dev/config.json isn't an object of its options")) {
      try Self.start(section)
    }
  }

  @Test func `every option of its type starts, and a null is left out`() throws {
    var valid = config
    valid["pr"] = [
      "draft": true, "title": "^(feat|fix)\\(.+\\): .+$", "viewed": false, "report": "local",
      "attribution": ["co-authored-by:", "generated with"], "noTrace": true,
    ]
    valid["install"] = ["private": false, "hooks": "hooks", "skipSkills": ["roadmap"]]
    valid["worktree"] = ["generate": "./Scripts/generate.sh"]
    valid["size"] = [
      "target": 300, "limit": 500, "command": "./count.sh", "uncounted": ["Fixtures/", ["pattern": "^Mocks/"]],
      "tests": "^TestSupport/", "counted": .null, "snapshots": .null,
    ]
    try Self.start(valid)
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
      "title": "a protocol or a path", "detect": ["publicProtocols": true, "pattern": "^ModelKit/"],
    ]
    valid["risks"]["schema"]["ownPR"] = ["ModelKit/Sources/", "ModelKit/Tests/"]
    valid["risks"]["empty"] = ["title": "nothing yet", "ownPR": []]
    try Self.start(valid)
  }

  @Test func `a flags without both its type and its gate refuses the start`() {
    for flags: JSON in [["type": "X"], ["gate": "x("], ["type": "", "gate": "x("], "X"] {
      var invalid = config
      invalid["flags"] = flags
      #expect(
        throws: TaskError(
          "flags in .dev/config.json names both the enum that declares the development flags and the call a gate reads one with: {\"type\": <enum>, \"gate\": <call>}"
        )
      ) {
        try Self.start(invalid)
      }
    }
  }

  @Test func `flags with both start`() throws {
    var valid = config
    valid["flags"] = ["type": "DevelopmentFlag", "gate": "isEnabled("]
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

/// The developer's role by its value before 1.6.0, which reads as the developer's from a config and a saved task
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
        task: "chore-race-screen", kind: "ticket", branch: "chore/race-screen", model: "claude-opus-5-5",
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
      tree: "tree", untested: ["Race.swift"], noTests: "Dead code removed",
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
    state.json["hook"] = ["none": "The developer started it from their own shell"]
    state.json["events"] = [
      ["event": "classify", "as": "routine", "unchanged": ["sync"], "reason": "A formatter's pass", "at": at(2)],
      ["event": "classify", "as": "routine", "unchanged": [], "reason": "Routine", "at": at(2)],
      [
        "event": "back", "stage": "S2", "reason": "Architecture review 1 sent design v1 back", "fixing": [],
        "at": at(3),
      ],
      ["event": "back", "stage": "S4", "reason": "Fix F1", "fixing": ["F1"], "at": at(4)],
      ["event": "back", "stage": "S4", "reason": "HEAD moved after the checks", "fixing": [], "at": at(5)],
      ["event": "back", "stage": "S4", "reason": "Rename the screen", "fixing": [], "by": "developer", "at": at(30)],
    ]
    let s4 = try state.position("S4")
    state.json["stages"][s4]["tests"] = ["none": "Only a comment", "sources": ["Summit/Race.swift"]]
    state.json["stages"][s4]["at"] = at(12)
    state.json["stages"][s4]["history"] = [
      ["status": "completed", "tests": ["none": "Only a comment", "sources": ["Summit/Race.swift"]], "at": at(6)],
      [
        "status": "completed", "sharedPR": ["reason": "The model and its migration", "paths": ["SyncKit/Store.swift"]],
        "at": at(7),
      ],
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
        "id": 1, "at": at(18), "changelog": ["reason": "Only a suite changed"],
        "ui": [
          "applies": false, "reason": "No screen", "detected": ["Text(\"Splits\")"],
          "override": "The label's text is the same",
        ],
      ],
      [
        "id": 2, "at": at(19), "pages": ["reason": "The README says nothing of the splits"],
        "ui": [
          "applies": true, "captures": [],
          "previews": ["files": ["Summit/Race.swift"], "uncovered": ["Summit/Race.swift"], "reason": "It has none"],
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
        throws: TaskError(
          "Say what broke or needed a workaround, or what a skill should have told you: task.sh note \"<what happened>\""
        )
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
        "2026-10-26T10:01:00Z · Started with --no-hook: The developer started it from their own shell",
        "2026-10-26T10:02:00Z · Classified with --logic-unchanged sync: A formatter's pass",
        "2026-10-26T10:05:00Z · Back to S4: HEAD moved after the checks",
        "2026-10-26T10:06:00Z · S4 completed with --no-tests for Summit/Race.swift: Only a comment",
        "2026-10-26T10:07:00Z · S4 completed with --shared-pr for SyncKit/Store.swift: The model and its migration",
        "2026-10-26T10:09:00Z · Note at S5: The suites failed on a busy computer",
        "2026-10-26T10:09:00Z · Check test on abc1234: failed. It exited with 1",
        "2026-10-26T10:10:00Z · Check format on abc1234: changed-sources. It changed the sources. Commit its changes if they're right, and check the new commit",
        "2026-10-26T10:11:00Z · Step idle at S6 exited with 3",
        "2026-10-26T10:14:00Z · Review 1 (code) run 1: failed. It timed out after 30 minutes, and was stopped.",
        "2026-10-26T10:15:00Z · Review 1 (code) run 2: interrupted. It stopped before answering.",
        "2026-10-26T10:18:00Z · Candidate 1 passed ui.detect with --no-ui-reason: The label's text is the same",
        "2026-10-26T10:18:00Z · Candidate 1 passed with --no-changelog-reason: Only a suite changed",
        "2026-10-26T10:19:00Z · Candidate 2 passed with --no-preview for Summit/Race.swift: It has none",
        "2026-10-26T10:19:00Z · Candidate 2 passed with --no-pages-reason: The README says nothing of the splits",
        "2026-10-26T10:21:00Z · PR_SIZE_OVERRIDE approved 620 counted lines past the 500-line limit: One ticket, the developer's choice",
        "2026-10-26T10:22:00Z · The agents' hook denied git push at S8: A push goes through publish.sh",
        "2026-10-26T10:30:00Z · Back to S4, as the developer asked: Rename the screen",
      ]
    )
    #expect(try started().runRecord(RunLog(entries: [])).isEmpty)
  }

  @Test func `a task started with no ticket is an escape of the run, with its context`() throws {
    var state = try started()
    state.recordTicket("")
    state.addContext(["/tmp/chore.md"])
    #expect(
      state.runRecord(RunLog(entries: [])) == [
        "2026-10-26T10:00:00Z · Started with --no-ticket, as a chore with no ticket's gates: /tmp/chore.md"
      ]
    )
  }

  @Test func `the last candidate's escapes, for the PR's report, are the classification's, its s 4's and its own`()
    throws
  {
    var state = try Self.eventful()
    #expect(state.lastEscapes == ["S4 completed with --no-tests for Summit/Race.swift: Only a comment"])
    state.json["classification"]["unchanged"] = ["sync"]
    state.json["classification"]["reason"] = "A formatter's pass"
    state.json["candidates"] = .array(Array(state.json["candidates"].elements.prefix(1)))
    #expect(
      state.lastEscapes == [
        "Classified with --logic-unchanged sync: A formatter's pass",
        "S4 completed with --no-tests for Summit/Race.swift: Only a comment",
        "Candidate 1 passed ui.detect with --no-ui-reason: The label's text is the same",
        "Candidate 1 passed with --no-changelog-reason: Only a suite changed",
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
    // A reason that ends its sentence reads once, before merged.sh's period
    let ended = try RunLog(entries: [empty.review(logged: [], nothing: "Looked at the record.", at: at)])
    #expect(ended.outcome == "nothing to log: Looked at the record")
    let path = try RunLog(entries: [empty.review(logged: [], nothing: ".dev/tasks/race.json.", at: at)])
    #expect(path.outcome == "nothing to log: .dev/tasks/race.json")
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

// MARK: - TicketChangeTests

/// A change of the ticket's note a task takes waits for a code review that hands it off: S7 completes from no
/// earlier review or direction, and the final gate refuses, until then
struct TicketChangeTests {
  static func next(_ state: TaskState) throws -> JSON {
    try state.next(designSha: "missing", head: "abc1234def", tree: "tree", changed: [])
  }

  static func change(_ state: inout TaskState, _ sha: String, _ reason: String) {
    state.recordTicketScope(sha, change: (by: "task.sh ticket", reason: reason, diff: "/tmp/\(sha).diff"))
  }

  /// A run of review 1, whose handoff listed the change of that revision, the one pending now by default
  static func run(_ state: inout TaskState, _ run: Int, handedOff: JSON? = nil) {
    let revision = handedOff ?? state.json["ticketPending"]["revision"]
    state.startRun(
      reviewID: 1, run: run, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md",
      result: "/tmp/run-\(run).md", log: "/tmp/run-\(run).log", coverage: .null,
    )
    state.recordRunTicket(reviewID: 1, run: run, revision: revision)
  }

  /// A routine task whose candidate 1 the code review accepted, with S7 still active
  static func reviewed() throws -> TaskState {
    var state = try GateTests.atS7()
    state.recordTicketScope("s1", change: nil)
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    Self.run(&state, 1)
    try state.reviewed(reviewID: 1, run: 1, answer: ReviewedTests.answer)
    state.finishRun(reviewID: 1, status: "answered", reason: "", reached: true, session: "thread-1")
    return state
  }

  @Test func `a change after the candidate's review has it reviewed again, targeted on the change`() throws {
    var state = try Self.reviewed()
    #expect(try Self.next(state)["step"] == "complete")
    Self.change(&state, "s2", "A typo")
    let next = try Self.next(state)
    #expect(next["step"] == "review")
    #expect(next["coverage"]["scope"] == "targeted")
    #expect(
      next["coverage"]["reason"]
        == "The ticket's note changed after candidate 1's review, taken at S7 by task.sh ticket: A typo"
    )
  }

  @Test func `a change's recheck that failed keeps the coverage it took for its retry, and takes none an answer took`()
    throws
  {
    var state = try Self.reviewed()
    // The answered review's coverage is no retry's: the change's recheck is targeted on it
    state.json["reviews"][0]["runs"][0]["coverage"] = ["scope": "full", "reason": "The fix touched the whole screen"]
    Self.change(&state, "s2", "A typo")
    #expect(
      try Self.next(state)["coverage"]["reason"]
        == "The ticket's note changed after candidate 1's review, taken at S7 by task.sh ticket: A typo"
    )
    // The session gave a full recheck, whose run failed: its retry takes that coverage again, not the change's
    let full: JSON = ["scope": "full", "reason": "It reaches the store too (the session's, given to flow.sh at S7)"]
    state.startRun(
      reviewID: 1, run: 2, candidate: "abc1234def", design: .null, handoff: "/tmp/handoff.md", result: "/tmp/run-2.md",
      log: "/tmp/run-2.log", coverage: full,
    )
    state.finishRun(reviewID: 1, run: 2, status: "failed", reason: "It timed out", reached: false, session: "thread-1")
    #expect(try Self.next(state)["coverage"] == full)
  }

  @Test func `a candidate the developer directed is reviewed after a change`() throws {
    var state = try GateTests.atS7()
    state.recordTicketScope("s1", change: nil)
    var candidates = state.json["candidates"].elements
    candidates[candidates.count - 1]["directed"] = ["reason": "As the developer asked", "at": "2026-11-12T00:00:00Z"]
    state.json["candidates"] = .array(candidates)
    #expect(try Self.next(state)["step"] == "complete")
    Self.change(&state, "s2", "A typo")
    #expect(try Self.next(state)["step"] == "review")
  }

  @Test func `s 7 doesn't complete from an earlier review while a change waits for its review`() throws {
    var state = try Self.reviewed()
    Self.change(&state, "s2", "A typo")
    #expect(
      throws: TaskError(
        "The ticket's note changed at S7 (task.sh ticket: A typo), and no review has read it. Run flow.sh: its S7 review reads the change"
      )
    ) {
      try state.setStage(
        "S7", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d1"],
      )
    }
  }

  @Test func `the final gate refuses while a change waits for its review`() throws {
    var state = try Self.reviewed()
    for (stage, status) in [("S7", "completed"), ("S8", "active")] {
      try state.setStage(
        stage, status, reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d1"],
      )
    }
    Self.change(&state, "s2", "A typo")
    #expect(
      throws: TaskError(
        "The ticket's note changed at S8 (task.sh ticket: A typo), after S7's review. Run flow.sh: its S7 review reads the change"
      )
    ) {
      try state.setStage(
        "S8", "completed", reason: "", designSha: "missing", detected: [], head: "abc1234def", material: ["d1"],
      )
    }
  }

  @Test func `only the review run that handed a change off clears it, though another came in the same second`() throws {
    var state = try GateTests.atS7()
    state.recordTicketScope("s1", change: nil)
    Self.change(&state, "s2", "First")
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: nil)
    // The second change comes after the handoff was written and before the run started
    let handedOff = state.json["ticketPending"]["revision"]
    Self.change(&state, "s3", "Second")
    Self.run(&state, 1, handedOff: handedOff)
    #expect(state.json["ticketPending"]["at"] == state.json["events"].elements.last?["at"])
    try state.reviewed(reviewID: 1, run: 1, answer: ReviewedTests.answer)
    #expect(state.json["ticketPending"]["revision"] == 2)
    state.finishRun(reviewID: 1, status: "answered", reason: "", reached: true, session: "thread-1")
    Self.run(&state, 2)
    try state.reviewed(reviewID: 1, run: 2, answer: ReviewedTests.answer)
    #expect(state.json["ticketPending"] == .null)
    #expect(state.json["ticketSha"] == "s3")
  }
}

// MARK: - RoundsTests

/// What the reviews' rounds and rechecks cost: S3 counts its rounds as S7 does, the round cap's stops name what the
/// developer decides, and their decision lifts the cap's block; a candidate recorded again on a reviewed commit, and
/// what the size leaves out, get a targeted recheck
struct RoundsTests {
  static func next(_ state: TaskState, changed: [String] = [], uncounted: [String] = []) throws -> JSON {
    try state.next(
      designSha: "missing", head: "abc1234def", tree: "tree", changed: changed,
      uncounted: uncounted,
    )
  }

  /// What's next while the design file still says what `designSha` names
  static func next(_ state: TaskState, designSha: String) throws -> JSON {
    try state.next(designSha: designSha, head: "abc1234def", tree: "tree", changed: [])
  }

  /// A design task whose architecture review found a High finding in each of its first `times` designs, each revised
  /// from S2 as the session does, with task.sh back S2, so S2 is active again, or S3 still is for the last unless
  /// `returned`
  static func blocked(_ times: Int, returned: Bool = true) throws -> TaskState {
    var state = try started()
    try state.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    for version in 1...times {
      if version > 1 {
        try state.back(to: "S2", reason: "Revise design v\(version - 1)", fixes: [], by: "")
      }
      _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v\(version).md", sha: "d\(version)")
      try Self.review(&state, version, outcome: "changes-required", medium: 0)
    }
    if returned {
      try state.back(to: "S2", reason: "Revise design v\(times)", fixes: [], by: "")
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
      "evidence": "It shares one cache across races", "expected": "Each race has its own", "remedy": "Split it",
    ]
  }

  /// The design recorded last, handed to S3 and reviewed by review `id`: a High finding, which keeps S3 active, for
  /// changes-required, and `medium` Medium ones go with one it accepts. Every earlier finding is fixed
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
      "id": "F1", "severity": "High", "location": "Race.swift:1", "evidence": "It drops the split",
      "expected": "It keeps it", "remedy": "Keep it", "route": "implementation", "inScope": true,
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

  @Test
  func
    `s 3's cap stops at the stage the task is at, naming another round and the developer's decision on each finding`()
    throws
  {
    #expect(try Self.blocked(2, returned: false).designCap == nil)
    #expect(
      try Self.next(Self.blocked(2, returned: false), designSha: "d2")["say"].string?.hasPrefix("Review 2 has") == true
    )
    var state = try Self.blocked(3, returned: false)
    let cap = "Design v3 still needs a revision after 2 rounds, the most without the developer"
    let stop: JSON = [
      "actor": "developer", "stage": "S3",
      "say": .string(
        "\(cap). Ask the developer: another round, task.sh decide round --reason <the developer's words>, or their decision on each finding, task.sh decide <id> <accept|reject> --reason <the developer's words>"
      ),
    ]
    #expect(state.designCap == cap)
    #expect(try Self.next(state, designSha: "d3") == stop)
    // A session that returns anyway meets the same stop at S2, and its next design waits for the developer
    try state.back(to: "S2", reason: "Revise design v3", fixes: [], by: "")
    var atS2 = stop
    atS2["stage"] = "S2"
    #expect(try Self.next(state, designSha: "d3") == atS2)
    #expect(throws: TaskError("\(cap). Ask the developer: \(TaskState.designRoundCap)")) {
      try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v4.md", sha: "d4")
    }
    try state.decide("round", kind: "round", reason: "One more revision")
    #expect(state.designCap == nil)
    #expect(state.allowedRounds == 2)
    #expect(try Self.next(state)["actor"] == "session")
    #expect(try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v4.md", sha: "d4") == 4)
  }

  @Test func `at s 3's cap with only medium findings, the developer decides before any revision`() throws {
    var state = try Self.blocked(2)
    _ = try state.recordDesign(file: "/tmp/design.md", copy: "/tmp/v3.md", sha: "d3")
    try Self.review(&state, 3, outcome: "accepted", medium: 1)
    let cap = "Design v3 still needs a revision after 2 rounds, the most without the developer"
    #expect(state.designCap == cap)
    let stop = try state.next(designSha: "d3", head: "abc1234def", tree: "tree", changed: [])
    #expect(stop["actor"] == "developer" && stop["stage"] == "S3")
    #expect(
      stop["say"]
        == .string(
          "\(cap). Ask the developer: another round, task.sh decide round --reason <the developer's words>, or their decision on each finding, task.sh decide <id> <accept|reject> --reason <the developer's words>"
        )
    )
    // Its Medium one takes their decision, not a reason on S3's completion
    #expect(
      throws: TaskError(
        "Review 3 has findings that need a revision, F3. Revise the design (task.sh back S2 --reason <why>), or give the developer's decision on each: task.sh decide <id> <accept|reject> --reason <the developer's words>"
      )
    ) {
      try state.setStage(
        "S3", "completed", reason: "The developer accepts the Medium one", designSha: "d3", detected: [],
        head: "abc1234def", material: [],
      )
    }
    try state.decide("F3", kind: "accept", reason: "The developer accepts the Medium one")
    #expect(state.designCap == nil)
    try state.setStage("S3", "completed", reason: "", designSha: "d3", detected: [], head: "abc1234def", material: [])
    #expect(state.stageStatus("S3") == "completed")
  }

  @Test func `a design's findings keep their ids across rechecks, from the count both reviews share`() throws {
    var state = try Self.blocked(1)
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
    #expect(try state.stage("S3")["review"]["findings"] == true)
  }

  @Test func `an answer that loses an open design finding is refused, and leaves the record as it was`() throws {
    var state = try Self.blocked(1)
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

  @Test func `a high keeps s 3 active, and once the developer rejects it s 3 completes on that review`() throws {
    var state = try Self.blocked(1, returned: false)
    #expect(state.stageStatus("S2") == "completed" && state.stageStatus("S3") == "active")
    #expect(try state.stage("S3")["review"]["outcome"] == "changes-required")
    #expect(state.json["designSentBack"] == .null)
    #expect(
      try Self.next(state, designSha: "d1") == [
        "actor": "session", "stage": "S3",
        "say":
          "Review 1 has findings that need a revision, F1. Revise the design: task.sh back S2 --reason <why>. The developer can decide them instead, rejecting one as wrong or accepting a Medium one's risk: task.sh decide <id> <accept|reject> --reason <the developer's words>",
      ]
    )
    #expect(
      throws: TaskError(
        "Review 1 has findings that need a revision, F1. Revise the design (task.sh back S2 --reason <why>), or give the developer's decision on each: task.sh decide <id> <accept|reject> --reason <the developer's words>"
      )
    ) {
      try state.setStage(
        "S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    #expect(
      throws: TaskError(
        "F1 is the design review's, which goes beyond the ticket only as its question to the developer. Record their decision on it: task.sh decide F1 <accept|reject> --reason <the developer's words>"
      )
    ) {
      try state.decide("F1", kind: "extend", reason: "Fix it here")
    }
    try state.decide("F1", kind: "reject", reason: "The cache is per race already")
    #expect(try Self.next(state, designSha: "d1") == ["actor": "flow", "stage": "S3", "step": "complete"])
    try state.setStage("S3", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    #expect(try state.stage("S3")["review"]["id"] == 1 && state.reviews.count == 1)
  }

  @Test func `every return to s 2 leaves a design to be recorded and reviewed again, by task.sh as by flow.sh`() throws
  {
    let refusal = TaskError(
      "S2 completes on a design recorded since it last became active, and design v1 was recorded before: revise it, and record it, task.sh design <file>"
    )
    // The session's return for a design finding, even once the developer rejects it there
    var returned = try Self.blocked(1)
    try returned.decide("F1", kind: "reject", reason: "The cache is per race already")
    #expect(try Self.next(returned, designSha: "d1")["actor"] == "session")
    #expect(throws: refusal) {
      try returned.setStage(
        "S2", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    // A return to S1 that classifies the task again
    var rescoped = try Self.blocked(1, returned: false)
    try rescoped.back(to: "S1", reason: "The ticket's scope changed", fixes: [], by: "")
    try rescoped.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    #expect(try Self.next(rescoped, designSha: "d1")["actor"] == "session")
    #expect(throws: refusal) {
      try rescoped.setStage(
        "S2", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    // A design S3 accepted, returned to for a code finding that changes it, gets a design and its review
    var accepted = try started()
    try accepted.classify(as: "design", risks: ["sync"], reason: "A design", detected: [])
    _ = try accepted.recordDesign(file: "/tmp/design.md", copy: "/tmp/v1.md", sha: "d1")
    try Self.review(&accepted, 1, outcome: "accepted", medium: 0)
    for (stage, status) in [("S3", "completed"), ("S4", "active")] {
      try accepted.setStage(stage, status, reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [])
    }
    try accepted.back(to: "S2", reason: "F1 changes the design", fixes: [], by: "")
    #expect(accepted.s2Activation.map { accepted.json["events"][$0]["reason"] } == "F1 changes the design")
    #expect(try Self.next(accepted, designSha: "d1")["actor"] == "session")
    #expect(throws: refusal) {
      try accepted.setStage(
        "S2", "completed", reason: "", designSha: "d1", detected: [], head: "abc1234def", material: [],
      )
    }
    _ = try accepted.recordDesign(file: "/tmp/design.md", copy: "/tmp/v2.md", sha: "d2")
    #expect(try Self.next(accepted, designSha: "d2") == ["actor": "flow", "stage": "S2", "step": "complete"])
    for (stage, status) in [("S2", "completed"), ("S3", "active")] {
      try accepted.setStage(stage, status, reason: "", designSha: "d2", detected: [], head: "abc1234def", material: [])
    }
    #expect(try Self.next(accepted, designSha: "d2")["step"] == "review")
  }

  @Test
  func `s 7's cap stops for the developer with s 7 active, before any recheck, and goes on once nothing is over it`()
    throws
  {
    var state = try Self.capped()
    #expect(state.stageStatus("S7") == "active")
    let cap = "F1 still need action after 2 rounds of fixes, the most without the developer"
    #expect(state.fixCap == cap)
    let stop: JSON = [
      "actor": "developer", "stage": "S7",
      "say": .string("\(cap). Ask the developer, and record what they decide: \(TaskState.roundCap)"),
    ]
    #expect(try Self.next(state) == stop)
    // No stage is blocked, so setting S7 active by hand lifts nothing, and the next round still waits on them
    try OrderTests.set(&state, "S7", "active")
    #expect(try Self.next(state) == stop)
    #expect(throws: TaskError("\(cap). Ask the developer: \(TaskState.roundCap)")) {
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

  @Test func `a candidate recorded again on the reviewed commit gets a targeted recheck, and counts no round`() throws {
    var state = try GateTests.atS7()
    state.startReview(id: 1, type: "code", reviewer: state.json["reviewer"], cli: "codex", session: "thread-1")
    for run in [1, 2] {
      if run == 2 {
        try state.back(to: "S6", reason: "The diff changed", fixes: [], by: "")
        try state.recordCandidate(
          id: 2, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
          noUI: true, reason: "Only the store changed",
        )
        try OrderTests.set(&state, "S7", "active")
        #expect(
          try Self.next(state)["coverage"] == [
            "scope": "targeted", "reason": "No counted file changed since the last candidate reviewed",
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
      id: 3, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
    #expect(
      try Self.next(state)["coverage"] == [
        "scope": "targeted", "reason": "No counted file changed since the last candidate reviewed",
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
      "id": "F1", "part": "code", "severity": "High", "location": "Race.swift:1", "evidence": "It drops the split",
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
    let test = "Tests/RaceTests.swift"
    #expect(
      try Self.next(state, changed: ["Race.swift", test], uncounted: [test])["coverage"] == [
        "scope": "targeted", "reason": "The fix changes only files the findings name: Race.swift",
      ]
    )
    #expect(
      try Self.next(state, changed: [test], uncounted: [test])["coverage"] == [
        "scope": "targeted", "reason": "No counted file changed since the last candidate reviewed",
      ]
    )
    #expect(
      try Self.next(state, changed: ["Race.swift", "Store.swift", test], uncounted: [test])["coverage"] == [
        "scope": "full", "reason": "The fix changes files the findings do not name: Store.swift",
      ]
    )
  }

  @Test func `a ticket change taken while the review's findings need action goes to their fix first`() throws {
    var state = try TicketChangeTests.reviewed()
    state.json["findings"] = [
      ["id": "F1", "status": "open", "severity": "Medium", "route": "implementation", "inScope": true]
    ]
    TicketChangeTests.change(&state, "s2", "A criterion reworded")
    #expect(try Self.next(state)["say"].string?.hasPrefix("Fix F1: task.sh back S4") == true)
    try state.decide("F1", kind: "accept", reason: "The developer accepts it")
    #expect(try Self.next(state)["step"] == "review")
  }
}

// MARK: - ReturnTests

/// Who returns to an earlier stage decides what the return keeps: flow.sh's own return after a late commit keeps the
/// developer's direction and the wait the session opened, and a routine task has no design to return to
struct ReturnTests {
  @Test func `the flow's own return keeps the developer's direction and the wait, and any other clears both`() throws {
    var state = try GateTests.atS7()
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    try state.wait("start", reason: "Which name the screen takes")
    for by in ["flow", ""] {
      for (stage, status) in [("S4", "completed"), ("S5", "active")] {
        try OrderTests.set(&state, stage, status)
      }
      try state.back(to: "S4", reason: "HEAD moved after the checks", fixes: [], by: by)
      #expect((state.json["directed"]["reason"] == "Rename the screen") == (by == "flow"))
      #expect((state.json["waiting"] != .null) == (by == "flow"))
    }
  }

  @Test func `the developer's return is refused after the session's own since the PR's last publish`() throws {
    var state = try GateTests.atS7()
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    state.record(event: ["event": "published", "pr": 151, "candidate": 1, "complete": true])
    try state.back(to: "S4", reason: "A fix of the session's own", fixes: [], by: "")
    for (stage, status) in [("S4", "completed"), ("S5", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    #expect(
      throws: TaskError(
        "The session's own return to S4 since the PR's last publish (A fix of the session's own) puts its change in the next candidate too, which gets the independent review: task.sh back S4 --reason <why>"
      )
    ) {
      try state.back(to: "S4", reason: "Rename the screen", fixes: [], by: "developer")
    }
    // A publish of the candidate the reviewer read leaves the developer's next change theirs alone, and a second one
    // with no return of the session's own between them too
    state.record(event: ["event": "published", "pr": 151, "candidate": 2, "complete": true])
    for reason in ["Rename the screen", "Shorten the title"] {
      try state.back(to: "S4", reason: reason, fixes: [], by: "developer")
      #expect(state.json["directed"]["reason"] == .string(reason))
      for (stage, status) in [("S4", "completed"), ("S5", "active")] {
        try OrderTests.set(&state, stage, status)
      }
    }
  }

  @Test func `the session's return to s 7 takes the developer's pass from the candidate it keeps`() throws {
    var state = try GateTests.atS6()
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    state.json["directed"] = ["reason": "Rename the screen", "at": "2026-11-13T10:00:00Z"]
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
      noUI: true, reason: "Only the store changed",
    )
    state.recordTicketScope("s1", change: nil)
    try OrderTests.set(&state, "S7", "active")
    #expect(try TicketChangeTests.next(state)["step"] == "complete")
    for (stage, status) in [("S7", "completed"), ("S8", "active")] {
      try OrderTests.set(&state, stage, status)
    }
    try state.back(to: "S7", reason: "Have the reviewer read it", fixes: [], by: "")
    #expect(state.json["candidates"][0]["directed"] == .null)
    #expect(try TicketChangeTests.next(state)["step"] == "review")
    #expect(throws: TaskError("No review covers the candidate. Have it reviewed: review.sh code")) {
      try OrderTests.set(&state, "S7", "completed")
    }
  }

  @Test func `a directed candidate's refusals after a later commit name the developer's return`() throws {
    var state = try GateTests.atS6()
    state.json["pr"] = ["number": 151, "url": "https://github.com/example/summit-ios/pull/151"]
    state.json["directed"] = ["reason": "Rename the screen", "at": "2026-11-13T10:00:00Z"]
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
      noUI: true, reason: "Only the store changed",
    )
    try OrderTests.set(&state, "S7", "active")
    let developer =
      ", or for a change the developer asked for, exactly as asked: task.sh back S5 --by developer --reason <the developer's words>"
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
        "Candidate 1's diff or captures aren't what S6 recorded. Record it again: task.sh back S6 --reason <why>\(developer.replacing("back S5", with: "back S6"))"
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
        "id": "F1", "status": "open", "severity": "High", "route": "implementation", "inScope": true, "part": "code",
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
            "id": "F1", "severity": "High", "location": "Race.swift:9", "evidence": "It drops it again",
            "expected": "It keeps it", "remedy": "Keep it", "route": "implementation", "inScope": true,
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
