@testable import DevFlow
import Foundation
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
    #expect(try Setup.drift(ctx).fixable.contains("Scripts/flow.sh is missing"))

    let setup = try Setup(ctx, framework: ctx.root)
    for item in setup.items {
      _ = try setup.write(item)
    }
    let written = try Setup.drift(ctx).fixable
    #expect(
      written.contains { $0.hasPrefix("Scripts/") || $0.hasPrefix(".agents/") || $0.hasPrefix(".claude/skills/") }
        == false
    )

    // A command's summary changed without install leaves its shim's comment behind
    let shim = try String(contentsOfFile: "\(ctx.root)/Scripts/flow.sh", encoding: .utf8)
    fixture.write(
      "Scripts/flow.sh", shim.replacing(/\n# [^\n]*: `dev flow`/, with: "\n# An earlier summary: `dev flow`"),
    )
    #expect(try Setup.drift(ctx).fixable.contains("Scripts/flow.sh differs from version 9.9.9's"))
  }

  @Test func `the framework's own checkout takes no override, as its bootstrap reads none`() {
    let fixture = Fixture()
    #expect(fixture.context.with(["DEV_FLOW_PATH": "/elsewhere"]).frameworkOverride == "/elsewhere")
    fixture.write("Sources/DevFlow/Tool.swift", "")
    let ctx = fixture.context.with(["DEV_FLOW_PATH": "/elsewhere"])
    #expect(ctx.frameworkOverride == nil)
    #expect(ctx.framework == ctx.root)
  }

  @Test func `a stand-in that's the framework's by its tool alone has nothing to compare`() throws {
    let fixture = Fixture()
    fixture.write("Sources/DevFlow/Tool.swift", "")
    #expect(fixture.context.isFramework)
    #expect(try Setup.drift(fixture.context) == ([], []))
  }
}
