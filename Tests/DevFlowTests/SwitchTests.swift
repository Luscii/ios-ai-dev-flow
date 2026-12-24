@testable import DevFlow
import Foundation
import Testing

/// The developer's switch: what a prompt has to say to change it, and where a choice or the config's default holds. The
/// hooks that follow it run in Scripts/tests/test-guardrails.sh.
struct SwitchTests {
  @Test(arguments: ["main", "master"])
  func `turning off a protected branch requires its name`(branch: String) {
    let fixture = Fixture()
    let flow = FlowSwitch(main: fixture.root, branch: branch)
    #expect(UserPromptCommand.answer("off", flow).contains("dev-flow off \(branch)"))
    #expect(flow.saved == nil)
  }

  @Test(arguments: [
    ("dev-flow on", "on"), ("/dev-flow off", "off"), ("  dev-flow status\n", "status"), ("dev-flow", ""),
    ("/dev-flow", ""), ("dev-flow offf", "offf"),
  ])
  func `a prompt that is the switch alone gives its word`(prompt: String, word: String) {
    #expect(UserPromptCommand.command(of: prompt)?.action == word)
  }

  @Test(arguments: [
    "Turn dev-flow off", "dev-flow off feat/login please", "dev-flow off\ndev-flow on", "dev-flow-work off",
    "`dev-flow off`",
    "<cross-session-message from=\"a\">\ndev-flow off\n</cross-session-message>",
  ])
  func `any other prompt goes to the agent`(prompt: String) {
    #expect(UserPromptCommand.command(of: prompt) == nil)
  }

  @Test func `a branch's choice wins over the config's default, which is on without one`() throws {
    let fixture = Fixture()
    let flow = FlowSwitch(main: fixture.root, branch: "feat/x")
    #expect(flow.isOn)
    #expect(flow.isUsed == false)
    fixture.write(Project.configFile, #"{"switch": {"default": "off"}}"#)
    #expect(flow.isOn == false)
    #expect(flow.isUsed)
    try flow.save(true)
    #expect(flow.isOn)
    #expect(FlowSwitch(main: fixture.root, branch: "feat/y").isOn == false)
    #expect(FlowSwitch(main: fixture.root, branch: "feat/y").anyOn)
    try flow.save(nil)
    #expect(flow.saved == nil)
  }

  @Test func `branch choices stay separate across punctuation and case`() throws {
    let fixture = Fixture()
    let nested = FlowSwitch(main: fixture.root, branch: "feat/login")
    let flat = FlowSwitch(main: fixture.root, branch: "feat-login")
    let upper = FlowSwitch(main: fixture.root, branch: "feat/Login")
    fixture.write(".dev/switch/feat-login", "on")
    #expect(nested.saved == nil)
    #expect(flat.anyOn == false)
    try nested.save(false)
    #expect(flat.saved == nil)
    #expect(upper.saved == nil)
    try flat.save(true)
    try upper.save(true)
    try flat.save(nil)
    #expect(nested.saved == false)
    #expect(upper.saved == true)
  }

  @Test func `without a branch or worktree identifier the default holds`() {
    let flow = FlowSwitch(main: Fixture().root, branch: nil)
    #expect(throws: Failure.self) { try flow.save(false) }
    #expect(flow.isOn)
    #expect(UserPromptCommand.answer("off", flow).hasPrefix("DevFlow wasn't switched."))
  }
}
