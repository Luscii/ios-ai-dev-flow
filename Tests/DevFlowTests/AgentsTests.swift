@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// How a computer runs each family's models: Claude Code's and Codex's built in, and any other CLI's variable and
/// review command in the main checkout's .dev/.env. Scripts/tests/test-review.sh runs a review through a script
struct AgentsTests {
  static let families: JSON = [
    "families": [
      "claude": ["modelPrefix": "claude-"], "gpt": ["modelPrefix": "gpt-"], "other": ["modelPrefix": "other-"],
    ]
  ]

  /// A checkout outside any repository, whose .dev/.env is the file given, in a shell with no agent's variable, its
  /// session's id included, so no test reads the session that runs the tests
  static func context(env file: String? = nil, _ variables: [String: String?] = [:]) -> (Fixture, Context) {
    let fixture = Fixture()
    if let file {
      fixture.write(".dev/.env", file)
    }
    let shell: [String: String?] = [
      "CLAUDECODE": nil, "CODEX_THREAD_ID": nil, "OTHER_CLI": nil, "CLAUDE_CODE_SESSION_ID": nil,
      "CODEX_SESSION_ID": nil,
    ]
    return (fixture, fixture.context.with(shell.merging(variables) { $1 }))
  }

  @Test func `Claude Code and Codex are built in, and another family has nothing`() {
    let (_, ctx) = Self.context()
    #expect(Agents.shell(of: "claude", ctx: ctx) == "CLAUDECODE")
    #expect(Agents.review(of: "claude", ctx: ctx) == "claude")
    #expect(Agents.shell(of: "gpt", ctx: ctx) == "CODEX_THREAD_ID")
    #expect(Agents.review(of: "gpt", ctx: ctx) == "codex")
    #expect(Agents.shell(of: "other", ctx: ctx) == nil)
    #expect(Agents.review(of: "other", ctx: ctx) == nil)
  }

  @Test func `the file names a family's variable and command, over a built-in, and an empty line is unset`() {
    let file = [
      "DEV_FLOW_SHELL_OTHER=OTHER_CLI", "DEV_FLOW_REVIEW_OTHER=./Scripts/review-other.sh", "DEV_FLOW_REVIEW_GPT=other",
    ]
    let (_, ctx) = Self.context(env: (file + ["DEV_FLOW_SHELL_GPT="]).joined(separator: "\n"))
    #expect(Agents.shell(of: "other", ctx: ctx) == "OTHER_CLI")
    #expect(Agents.review(of: "other", ctx: ctx) == "./Scripts/review-other.sh")
    #expect(Agents.review(of: "gpt", ctx: ctx) == "other")
    #expect(Agents.shell(of: "gpt", ctx: ctx) == "CODEX_THREAD_ID")
  }

  @Test func `a family's line is its name in capitals, anything but a letter or digit as _`() {
    #expect(Agents.key("REVIEW", "gpt") == "DEV_FLOW_REVIEW_GPT")
    #expect(Agents.key("SHELL", "my-cli.2") == "DEV_FLOW_SHELL_MY_CLI_2")
  }

  @Test func `one matching pair of outer quotes is the file's, and a command keeps its own`() {
    let file = [
      #"DEV_FLOW_REVIEW_OTHER='./Scripts/review.sh --profile "work account"'"#,
      #"DEV_FLOW_REVIEW_GPT = "./Scripts/review.sh" "#, #"DEV_FLOW_SHELL_OTHER='OTHER_CLI""#,
    ]
    let (_, ctx) = Self.context(env: file.joined(separator: "\n"))
    #expect(Agents.review(of: "other", ctx: ctx) == #"./Scripts/review.sh --profile "work account""#)
    #expect(Agents.review(of: "gpt", ctx: ctx) == "./Scripts/review.sh")
    #expect(Agents.shell(of: "other", ctx: ctx) == #"'OTHER_CLI""#)
  }

  @Test func `the families running the shell are those whose variable it sets`() {
    let (_, ctx) = Self.context(
      env: "DEV_FLOW_SHELL_OTHER=OTHER_CLI", ["CODEX_THREAD_ID": "thread-7", "OTHER_CLI": "1"],
    )
    #expect(Agents.running(Self.families, ctx: ctx).map(\.family) == ["gpt", "other"])
    #expect(Agents.running(Self.families, ctx: ctx.with(["CODEX_THREAD_ID": "", "OTHER_CLI": nil])).isEmpty)
  }

  @Test func `the session's effort is the one its built-in CLI gives, while that CLI runs the shell`() {
    let (_, claude) = Self.context(["CLAUDECODE": "1", "CLAUDE_EFFORT": "xhigh"])
    #expect(Agents.effort(ctx: claude) == "xhigh")
    let (_, codex) = Self.context(["CODEX_THREAD_ID": "thread-7", "CLAUDE_EFFORT": "xhigh"])
    #expect(Agents.effort(ctx: codex) == nil)
    // A computer that runs the claude family through another CLI reads none of Claude Code's variables for it
    let (_, other) = Self.context(
      env: "DEV_FLOW_SHELL_CLAUDE=OTHER_CLI", ["OTHER_CLI": "1", "CLAUDECODE": "1", "CLAUDE_EFFORT": "xhigh"],
    )
    #expect(Agents.effort(ctx: other) == nil)
  }

  @Test func `a command runs when its program does: an adapter on PATH, or a script from the worktree's root`() {
    let (fixture, ctx) = Self.context()
    fixture.write("bin/codex", "#!/bin/bash\n")
    fixture.write("Scripts/review-other.sh", "#!/bin/bash\n")
    fixture.write("Scripts/my review.sh", "#!/bin/bash\n")
    for file in ["bin/codex", "Scripts/review-other.sh", "Scripts/my review.sh"] {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(fixture.root)/\(file)")
    }
    let path = ctx.with(["PATH": "\(fixture.root)/bin"])
    #expect(Agents.unavailable("codex", ctx: path) == nil)
    #expect(Agents.unavailable("claude", ctx: path) == "claude isn't installed or can't run here")
    #expect(Agents.unavailable("./Scripts/review-other.sh --profile work", ctx: path) == nil)
    // Its first word as bash reads it: quoted, or a path with an escaped or quoted space
    #expect(Agents.unavailable(#""./Scripts/review-other.sh" --profile work"#, ctx: path) == nil)
    #expect(Agents.unavailable(#"./Scripts/my\ review.sh --profile work"#, ctx: path) == nil)
    #expect(Agents.unavailable(#"'./Scripts/my review.sh'"#, ctx: path) == nil)
    #expect(
      Agents.unavailable(#""./Scripts/no review.sh""#, ctx: path)
        == "./Scripts/no review.sh isn't installed or can't run here"
    )
    #expect(
      Agents.unavailable("./Scripts/missing.sh", ctx: path) == "./Scripts/missing.sh isn't installed or can't run here"
    )
    // A substitution in an argument is no program, and a path from ~/ reads from HOME
    #expect(
      Agents.unavailable(#"./Scripts/missing.sh --profile "$(printf work)""#, ctx: path)
        == "./Scripts/missing.sh isn't installed or can't run here"
    )
    #expect(Agents.unavailable("~/Scripts/review-other.sh", ctx: path.with(["HOME": fixture.root])) == nil)
  }

  @Test func `a command's program is its first word as bash reads it`() {
    #expect(
      Agents.program(of: #"  "./my \"review\".sh" --profile work"#, home: "/Users/someone") == #"./my "review".sh"#
    )
    #expect(Agents.program(of: #"./a\ b.sh"#, home: "/Users/someone") == "./a b.sh")
    #expect(Agents.program(of: #"'./it'"'"'s.sh' x"#, home: "/Users/someone") == "./it's.sh")
    #expect(Agents.program(of: #""a\b" x"#, home: "/Users/someone") == #"a\b"#)
    #expect(
      Agents.program(of: "~/bin/review.sh --profile work", home: "/Users/someone") == "/Users/someone/bin/review.sh"
    )
    #expect(Agents.program(of: "codex", home: "/Users/someone") == "codex")
  }

  /// One reading for the review commands and doctor's check of the steps
  @Test func `the program is past leading assignments, quoted values included, and up to an operator`() {
    let home = "/Users/someone"
    #expect(
      Agents.program(of: #"DEV_MODE=1 NAME="a b" ./Scripts/clean.sh --flag"#, home: home) == "./Scripts/clean.sh"
    )
    #expect(Agents.program(of: "A='x y' B=2 codex exec", home: home) == "codex")
    #expect(Agents.program(of: "export X=1; ./Scripts/test.sh", home: home) == "export")
    #expect(Agents.program(of: "./Scripts/test.sh;echo done", home: home) == "./Scripts/test.sh")
    #expect(Agents.program(of: "swift test|tee log", home: home) == "swift")
    #expect(Agents.program(of: #""a;b" x"#, home: home) == "a;b")
    #expect(Agents.program(of: "( cd x && ./Scripts/test.sh )", home: home) == "")
    #expect(Agents.program(of: "X=1", home: home) == "")
  }
}
