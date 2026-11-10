@testable import DevFlow
import Testing

/// The variables a reviewer gets beyond the defaults, from DEV_FLOW_REVIEWER_ENV in the clone's .dev/.env: by name,
/// with the session's value, or with a value of its own. Scripts/tests/test-review.sh runs a reviewer in it
struct ReviewEnvironmentTests {
  static func environment(_ line: String, session: [String: String?] = [:]) -> [String: String] {
    let fixture = Fixture()
    fixture.write(".dev/.env", "DEV_FLOW_REVIEWER_ENV=\(line)\n")
    return Review.environment(fixture.context.with(session.merging(["HOME": "/Users/someone"]) { $1 }))
  }

  @Test func `a name copies the session's value, and one the session doesn't set adds nothing`() {
    let environment = Self.environment("CODEX_HOME OTHER", session: ["CODEX_HOME": "/work/codex", "OTHER": nil])
    #expect(environment["CODEX_HOME"] == "/work/codex")
    #expect(environment["OTHER"] == nil)
  }

  @Test func `a value is the reviewer's whatever the session has, with a leading ~ from HOME`() {
    let environment = Self.environment(
      #""CODEX_HOME=~/.codex-work,CLAUDE_CONFIG_DIR=/work/claude LANG""#,
      session: ["CODEX_HOME": "/personal/codex", "CLAUDE_CONFIG_DIR": nil, "LANG": "nl_NL.UTF-8"],
    )
    #expect(environment["CODEX_HOME"] == "/Users/someone/.codex-work")
    #expect(environment["CLAUDE_CONFIG_DIR"] == "/work/claude")
    #expect(environment["LANG"] == "nl_NL.UTF-8")
  }

  @Test func `a value keeps what follows its first =`() {
    #expect(Self.environment("OPTIONS=a=b")["OPTIONS"] == "a=b")
  }
}
