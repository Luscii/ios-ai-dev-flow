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
      "title": "a SwiftData schema or migration change", "detect": "^ModelKit/",
      "approval": "Javier approves the model design",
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
      ["id": "S9", "title": "Javier's review", "owner": "javier"],
      ["id": "S10", "title": "Merge", "owner": "javier"],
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
}

// MARK: - GateTests

struct GateTests {
  /// A routine task with its first candidate recorded and S7 active, on commit abc1234def with diff sha "d1"
  static func atS7() throws -> TaskState {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "Routine", detected: [])
    for (stage, status) in [("S4", "active"), ("S4", "completed"), ("S5", "active")] {
      try state.setStage(
        stage, status, reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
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
        stage, status, reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
      )
    }
    try state.recordCandidate(
      id: 1, commit: "abc1234def", base: "base", tree: "tree", diff: "/tmp/diff", diffSha: "d1", captures: [],
      noUI: true, reason: "Only the store changed",
    )
    try state.setStage(
      "S7", "active", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    return state
  }

  @Test func `a routine task skips the design`() throws {
    var state = try started()
    try state.classify(as: "routine", risks: [], reason: "A fix on an established pattern", detected: [])
    #expect(state.stageStatus("S2") == "skipped")
    #expect(state.stageStatus("S3") == "skipped")
    #expect(state.show().contains("[-] S2  Technical design · skipped: Routine: A fix on an established pattern"))
  }

  @Test func `a detected risk cannot be left out`() throws {
    var state = try started()
    #expect(
      throws: TaskError(
        "The changes show a SwiftData schema or migration change, so classify with: --risk schema, or --logic-unchanged <kind> for one whose logic they keep"
      )
    ) {
      try state.classify(as: "routine", risks: [], reason: "One line", detected: ["schema"])
    }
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
      "S4", "active", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    try state.setStage(
      "S4", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
      material: [],
    )
    try state.setStage(
      "S5", "active", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def", material: [],
    )
    #expect(throws: TaskError("check, build, test didn't pass on abc1234. Run: check")) {
      try state.setStage(
        "S5", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
        material: [],
      )
    }
    for name in ["check", "build", "test"] {
      state.recordCheck(
        name: name, command: "true", commit: "abc1234def", status: "passed", reason: nil, log: "/tmp/log",
        started: state.now,
      )
    }
    try state.setStage(
      "S5", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
      material: [],
    )
    #expect(state.stageStatus("S5") == "completed")
  }

  @Test func `a review Javier skipped passes the final gate on the candidate as recorded`() throws {
    var state = try Self.atS7()
    try state.setStage(
      "S7", "skipped", reason: "Javier skipped the review for this PR", candidate: "", designSha: "missing",
      detected: [], head: "abc1234def", material: ["d1"],
    )
    try state.setStage(
      "S8", "active", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
      material: ["d1"],
    )
    #expect(
      throws: TaskError(
        "The worktree changed after candidate 1, abc1234. Check the change from S5: back S5 --reason <why>"
      )
    ) {
      try state.setStage(
        "S8", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "ffff999000",
        material: ["d1"],
      )
    }
    try state.setStage(
      "S8", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
      material: ["d1"],
    )
    #expect(state.stageStatus("S8") == "completed")
  }

  @Test func `a review that is blocked does not pass the final gate`() throws {
    var state = try Self.atS7()
    try state.setStage(
      "S7", "blocked", reason: "The reviewer is down", candidate: "", designSha: "missing", detected: [],
      head: "abc1234def", material: ["d1"],
    )
    #expect(throws: TaskError("S8 passes the candidate S7 reviewed. Complete S7 first: stage S7 completed")) {
      try state.setStage(
        "S8", "completed", reason: "", candidate: "", designSha: "missing", detected: [], head: "abc1234def",
        material: ["d1"],
      )
    }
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
        == "S1 3m, S4 48m, S5 12m; 0 review runs, 0s; 0 check runs, 0s; 10m waiting on Javier; 1h 13m since the start"
    )
  }
}
