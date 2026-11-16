@testable import DevFlow
import Foundation
import Testing

/// The fork's private layer: the package's two names, a pin by commit, the chain hooks' text and their folder's
/// rules, and the tracked paths. Scripts/tests/test-install.sh runs install, doctor and the hooks themselves on a
/// stand-in team's repository, and test-wt.sh a worktree of one
struct PrivateLayerTests {
  static let old: String = .init(repeating: "a", count: 40)
  static let new: String = .init(repeating: "b", count: 40)

  /// A checkout whose last resolve pinned the package under a name, by version or by commit alone
  static func resolved(_ identity: String, revision: String = old, version: String? = nil) -> Fixture {
    let fixture = Fixture()
    let state = version.map { #", "version": "\#($0)""# } ?? ""
    fixture.write(
      "Scripts/Tool/Package.resolved",
      #"{"pins": [{"identity": "swift-argument-parser", "state": {"revision": "c", "version": "1.5.0"}}, "#
        + #"{"identity": "\#(identity)", "state": {"revision": "\#(revision)"\#(state)}}], "version": 3}"#,
    )
    return fixture
  }

  /// The same checkout with a manifest that pins a package by a requirement, as SwiftPM evaluates it
  static func stale(_ fixture: Fixture, package: String, requirement: String) -> String? {
    fixture.write(
      "Scripts/Tool/Package.swift",
      """
      // swift-tools-version: 6.0
      import PackageDescription

      let package = Package(
        name: "Tool",
        dependencies: [.package(url: "https://github.com/example/\(package).git", \(requirement))],
        targets: []
      )
      """,
    )
    return Framework.staleCheckout(fixture.context)
  }

  @Test func `the pin and its checkout go by either name, and by dev-flow's before any resolve`() {
    let fork = Self.resolved("dev-flow-work").context
    #expect(Framework.pin(fork)?["state"]["revision"].string == Self.old)
    #expect(fork.frameworkCheckout == "\(fork.root)/Scripts/Tool/.build/checkouts/dev-flow-work")
    let upstream = Self.resolved("dev-flow", version: "3.6.0").context
    #expect(Framework.pin(upstream)?["state"]["version"].string == "3.6.0")
    #expect(upstream.frameworkCheckout == "\(upstream.root)/Scripts/Tool/.build/checkouts/dev-flow")
    let other = Self.resolved("dev-flow-fork").context
    #expect(Framework.pin(other) == nil)
    #expect(Fixture().context.frameworkCheckout.hasSuffix("/Scripts/Tool/.build/checkouts/dev-flow"))
    #expect(other.frameworkCheckout.hasSuffix("/Scripts/Tool/.build/checkouts/dev-flow"))
  }

  @Test func `a pin by commit the last resolve wasn't of is stale, and one it was of isn't`() {
    let fixture = Self.resolved("dev-flow-work")
    #expect(
      Self.stale(fixture, package: "dev-flow-work", requirement: #"revision: "\#(Self.new)""#)
        == "Scripts/Tool/Package.swift pins dev-flow-work at bbbbbbb, but the last resolve was of aaaaaaa: run ./Scripts/dev install"
    )
    // No checkout to compare here, which the install suite does
    #expect(Self.stale(fixture, package: "dev-flow-work", requirement: #"revision: "\#(Self.old)""#) == nil)
  }

  @Test func `a manifest moved to the other name is stale until a resolve`() {
    let fixture = Self.resolved("dev-flow", version: "3.6.0")
    #expect(
      Self.stale(fixture, package: "dev-flow-work", requirement: #"revision: "\#(Self.old)""#)
        == "Scripts/Tool/Package.swift pins dev-flow-work, but the last resolve was of dev-flow: run ./Scripts/dev install"
    )
  }

  @Test func `pre-push's chain hook gives its input to dev-flow's hook, then to the project's`() {
    #expect(
      Setup.chainHook("pre-push", folder: "hooks", flow: true) == """
        #!/bin/bash
        \(Setup.chainMarker)
        # pre-push: dev-flow's hook, then the project's own, hooks/pre-push
        root="$(git rev-parse --show-toplevel)"
        input="$(cat)"
        "$root/.dev/framework/Scripts/hooks/pre-push" "$@" <<< "$input" || exit $?
        [ -x "$root/hooks/pre-push" ] || exit 0
        exec "$root/hooks/pre-push" "$@" <<< "$input"

        """
    )
  }

  @Test func `another of dev-flow's hooks leaves stdin alone, and a hook of the project's alone only passes through`() {
    let commit = Setup.chainHook("pre-commit", folder: "team/git-hooks", flow: true)
    #expect(commit.contains("\"$root/.dev/framework/Scripts/hooks/pre-commit\" \"$@\" || exit $?\n"))
    #expect(commit.hasSuffix("exec \"$root/team/git-hooks/pre-commit\" \"$@\"\n"))
    #expect(commit.contains("input") == false)
    let merge = Setup.chainHook("post-merge", folder: "hooks", flow: false)
    #expect(merge.contains(".dev/framework") == false)
    #expect(merge.contains(Setup.chainMarker))
    #expect(merge.hasSuffix("[ -x \"$root/hooks/post-merge\" ] || exit 0\nexec \"$root/hooks/post-merge\" \"$@\"\n"))
  }

  @Test func `the chain covers dev-flow's hooks and the folder's executable hooks, and no other file`() throws {
    let fixture = Fixture()
    for name in ["pre-commit", "post-merge", "notes.md", "post-checkout.sample", "commit-msg"] {
      fixture.write("hooks/\(name)", "#!/bin/bash\n")
      chmod("\(fixture.root)/hooks/\(name)", name == "commit-msg" ? 0o644 : 0o755)
    }
    let hooks = try Setup.chained(["pre-commit", "pre-push"], folder: "hooks", fixture.context)
    #expect(hooks.map(\.path) == ["Scripts/hooks/pre-commit", "Scripts/hooks/pre-push", "Scripts/hooks/post-merge"])
  }

  @Test(arguments: [
    "/usr/hooks", "../hooks", "hooks/", "./hooks", "Scripts/hooks", "scripts/Hooks", "my hooks", "h\"x",
  ])
  func `a hooks folder that isn't a plain path from the root, or is the chain's own, is refused`(folder: String) {
    #expect(throws: Failure.self) { try Setup.chained(["pre-commit"], folder: folder, Fixture().context) }
  }

  @Test func `a path is tracked as a file or as a folder with tracked files, whatever its case`() {
    let fixture = Fixture()
    fixture.write("Scripts/Build.sh", "#!/bin/bash\n")
    fixture.write("Scripts/Tool/Package.swift", "// The thin package\n")
    fixture.repository()
    fixture.write("Scripts/dev", "#!/bin/bash\n")
    #expect(
      Setup.tracked(["Scripts/build.sh", "Scripts/dev", "Scripts/Tool", "Scripts/To"], fixture.context)
        == ["Scripts/build.sh", "Scripts/Tool"]
    )
    #expect(Setup.tracked([], fixture.context) == [])
  }

  @Test func `a worktree's setup is upstream's, with the project's generate, and the bootstrap's install in a layer`()
    throws
  {
    let fixture = Fixture()
    for script in ["install", "generate"] {
      fixture.write("Scripts/\(script).sh", "#!/bin/bash\n")
      chmod("\(fixture.root)/Scripts/\(script).sh", 0o755)
    }
    let base = try #require(JSONSerialization.jsonObject(with: Data(Fixture.config.utf8)) as? [String: Any])
    let configure = { (keys: [String: Any]) in
      let data = try JSONSerialization.data(withJSONObject: base.merging(keys) { $1 })
      fixture.write(Project.configFile, String(decoding: data, as: UTF8.self))
    }
    // What wt new runs, and what the start's refusal of a branch with commits names, with what runs each again from
    // anywhere, by the worktree's path, the project's own generate whole in a shell of its own in the worktree
    let steps = { WorktreeCommand.setupSteps(fixture.context).map { "\($0.name): \($0.command) | \($0.again)" } }
    let script = { (step: String) in Shell.quoted("\(fixture.root)/Scripts/\(step)") }
    let install = "install: ./Scripts/install.sh | \(script("install.sh"))"
    #expect(steps() == [install, "generate: ./Scripts/generate.sh --auto | \(script("generate.sh")) --auto"])
    let generate = "mise trust --quiet && ./Scripts/generate.sh --no-open"
    let there = "generate: \(generate) | (cd \(Shell.quoted(fixture.root)) && bash -c \(Shell.quoted(generate)))"
    try configure(["worktree": ["generate": generate]])
    #expect(steps() == [install, there])
    try configure(["worktree": ["generate": generate], "install": ["private": true]])
    #expect(steps() == ["install: ./Scripts/dev install | \(script("dev")) install", there])
  }

  @Test func `outside a repository, where git can't say, every path counts as tracked`() {
    #expect(
      Setup.tracked(["Scripts/dev", "AGENTS.local.md"], Fixture().context) == ["Scripts/dev", "AGENTS.local.md"]
    )
  }

  @Test func `a write lands where the links among its folders lead, inside the checkout`() throws {
    let fixture = Fixture()
    let ctx = fixture.context
    fixture.write("config/codex/config.toml", "# The team's\n")
    fixture.write("config/settings.json", "{}\n")
    let files = FileManager.default
    try files.createSymbolicLink(atPath: "\(fixture.root)/.codex", withDestinationPath: "config/codex")
    try files.createSymbolicLink(atPath: "\(fixture.root)/.mcp.json", withDestinationPath: "config/settings.json")
    try files.createSymbolicLink(atPath: "\(fixture.root)/.claude", withDestinationPath: NSTemporaryDirectory())
    #expect(Setup.landing(".codex/config.toml", leaf: true, ctx) == "config/codex/config.toml")
    #expect(Setup.landing(".codex/prompts/own.md", leaf: false, ctx) == "config/codex/prompts/own.md")
    // A file written through its own link lands on its target, and a link replaced as a link on itself
    #expect(Setup.landing(".mcp.json", leaf: true, ctx) == "config/settings.json")
    #expect(Setup.landing(".mcp.json", leaf: false, ctx) == nil)
    #expect(Setup.landing("config/codex/config.toml", leaf: true, ctx) == nil)
    #expect(Setup.landing("Scripts/hooks/pre-commit", leaf: true, ctx) == nil)
    #expect(Setup.landing(".claude/settings.json", leaf: true, ctx) == nil)
    // A dangling link's target too, which the write makes, past a .. its spelling has
    try files.createSymbolicLink(
      atPath: "\(fixture.root)/AGENTS.local.md", withDestinationPath: "config/gone/../agents.md",
    )
    #expect(Setup.landing("AGENTS.local.md", leaf: true, ctx) == "config/agents.md")
    #expect(Setup.landing("AGENTS.local.md", leaf: false, ctx) == nil)
  }
}
