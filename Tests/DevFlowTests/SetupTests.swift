@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// S5's comparison of a checkout with what install writes, Setup.drift, in the framework's own checkout: there,
/// what install writes from its sources, so a shim a command's changed summary left behind is named in seconds
struct SetupTests {
  @Test func `the framework's own checkout is compared with what install writes from its sources`() throws {
    let fixture = Fixture()
    fixture.write("Sources/DevFlow/Tool.swift", "")
    fixture.write("CHANGELOG.md", "# Changelog\n\n## 9.9.9\n")
    fixture.write("Skills/process/opening-pr/SKILL.md", "")
    fixture.write("Skills/apple/run-tests/SKILL.md", "")
    // The templates install reads there, as this repository has them, the Apple set's for the sample app's config
    let repository = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    for template in [
      "Templates/codex-config.toml", "Templates/AGENTS.md", "Templates/AGENTS-apple.md", "Templates/mcp-apple.json",
      "Templates/codex-apple.toml", "Templates/pull_request_template.md",
    ] {
      fixture.write(template, try String(contentsOf: repository.appendingPathComponent(template), encoding: .utf8))
    }
    // The commands install writes a shim for, which the tool registers as it starts. No other test reads them
    let registered = Tool.registered
    Tool.registered = Tool.commands
    defer { Tool.registered = registered }
    let ctx = fixture.context
    #expect(ctx.isFramework)
    #expect(try Setup.drift(ctx).contains("Scripts/flow.sh is missing"))

    let setup = try Setup(ctx, framework: ctx.root)
    for item in setup.items {
      _ = try setup.write(item)
    }
    let written = try Setup.drift(ctx)
    #expect(
      written.contains { $0.hasPrefix("Scripts/") || $0.hasPrefix(".agents/") || $0.hasPrefix(".claude/skills/") }
        == false
    )
    // The block of AGENTS.md is install's here too, read from these templates whatever DEV_FLOW_PATH names
    #expect(written.contains("AGENTS.md has no dev-flow-work block (<!-- dev-flow 9.9.9 --> … <!-- /dev-flow -->)"))
    let overridden = ctx.with(["DEV_FLOW_PATH": "/elsewhere"])
    #expect(overridden.frameworkOverride == nil && overridden.framework == ctx.root)
    #expect(try Setup.drift(overridden) == written)

    // A command's summary changed without install leaves its shim's comment behind
    let shim = try String(contentsOfFile: "\(ctx.root)/Scripts/flow.sh", encoding: .utf8)
    fixture.write(
      "Scripts/flow.sh", shim.replacing(/\n# [^\n]*: `dev flow`/, with: "\n# An earlier summary: `dev flow`"),
    )
    #expect(try Setup.drift(ctx).contains("Scripts/flow.sh differs from version 9.9.9's"))
  }

  @Test func `a stand-in that's the framework's by its tool alone has nothing to compare`() throws {
    let fixture = Fixture()
    fixture.write("Sources/DevFlow/Tool.swift", "")
    #expect(fixture.context.isFramework)
    #expect(try Setup.drift(fixture.context).isEmpty)
  }

  /// install.private, and the hook's pr.noTrace, are the main checkout's: a worktree whose own options are right is
  /// still refused one of the wrong type there, by the check install runs before it writes anything
  @Test func `a worktree is refused an option of the wrong type in its main checkout's config`() throws {
    let fixture = Fixture()
    fixture.repository()
    let folder = "\(fixture.root)/.worktrees/race"
    fixture.git(["worktree", "add", "-q", folder, "-b", "feat/race"])
    let worktree = Context(
      root: folder, scripts: "\(folder)/Scripts", callerDirectory: folder, environment: fixture.context.environment,
    )
    #expect(Setup.unreadableConfig(worktree) == nil)

    var config = try JSON.read(file: URL(fileURLWithPath: "\(fixture.root)/\(Project.configFile)"))
    config["install"] = ["private": "true"]
    fixture.write(Project.configFile, try config.text())
    let main = try WorktreeCommand.mainCheckout(worktree)
    #expect(
      Setup.unreadableConfig(worktree)
        == "In the main checkout, \(main): install.private in .dev/config.json is \"true\": give true or false, and this worktree's install and the agents' hook read its options. Fix it there: nothing was changed"
    )
    #expect(
      Setup.unreadableConfig(fixture.context)
        == "install.private in .dev/config.json is \"true\": give true or false. Fix it: nothing was changed"
    )
  }

  /// Two prefixes can start a model: doctor takes its family as the engine does, the first by name, not by the order a
  /// Dictionary happens to give
  @Test func `doctor resolves a reviewer's family as the start does`() throws {
    let fixture = Fixture()
    var config = try JSON.read(file: URL(fileURLWithPath: "\(fixture.root)/\(Project.configFile)"))
    config["families"]["gpt6"] = [
      "modelPrefix": "gpt-6", "efforts": ["xhigh"], "reviewer": ["model": "claude-opus-5-5", "effort": "xhigh"],
    ]
    fixture.write(Project.configFile, try config.text())
    #expect(TaskState.family(of: "gpt-6.1-sol", in: config) == "gpt")
    #expect(DoctorCommand.configProblems(fixture.context).contains { $0.contains("models have no") } == false)
  }
}
