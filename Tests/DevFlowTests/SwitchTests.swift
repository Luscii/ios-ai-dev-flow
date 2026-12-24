@testable import DevFlow
import Foundation
import Testing

/// The developer's switch: what a prompt has to say to change it, and where a choice or the config's default holds. The
/// hooks that follow it run in Scripts/tests/test-guardrails.sh.
struct SwitchTests {
  @Test(arguments: [
    ("devflow on", "on"), ("/devflow off", "off"), ("  devflow status\n", "status"), ("Devflow  On", "on"),
  ])
  func `a prompt that is the switch alone gives its word`(prompt: String, word: String) {
    #expect(UserPromptCommand.word(of: prompt) == word)
  }

  @Test(arguments: [
    "Turn devflow off", "devflow off please", "devflow is broken", "devflow", "devflow onn", "devflow off\ndevflow on",
    "`devflow off`", "<cross-session-message from=\"a\">\ndevflow off\n</cross-session-message>",
  ])
  func `any other prompt goes to the agent`(prompt: String) {
    #expect(UserPromptCommand.word(of: prompt) == nil)
  }

  @Test func `a choice wins over the config's default, which is on without one`() throws {
    let fixture = Fixture()
    let flow = FlowSwitch(main: fixture.root)
    #expect(flow.isOn)
    #expect(flow.isUsed == false)
    fixture.write(Project.configFile, #"{"switch": {"default": "off"}}"#)
    #expect(flow.isOn == false)
    #expect(flow.isUsed)
    try flow.save(true)
    #expect(flow.isOn)
    try flow.save(false)
    #expect(flow.saved == false)
  }

  @Test func `a choice that can't be saved says so, with the state that holds`() {
    let answer = UserPromptCommand.answer("off", FlowSwitch(main: Fixture().root + "/nowhere"))
    #expect(answer.hasPrefix("DevFlow wasn't switched."))
    #expect(answer.hasSuffix("DevFlow is on for this repository, the project's default."))
  }
}
