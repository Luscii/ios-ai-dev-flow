@testable import DevFlow
import Foundation
import Testing

/// The private layer (Docs/options.md): its options as the config gives them, the chain hooks' text and their
/// folder's rules, the tracked paths, and a worktree's setup. Scripts/tests/test-install.sh runs install, doctor and
/// the hooks themselves on a stand-in team's repository, and test-wt.sh a worktree of one
struct PrivateLayerTests {
  @Test func `a config without the private layer's options installs the default way`() {
    let project = Project(json: [
      "project": ["name": "Lantern"], "install": ["hooks": ""], "worktree": ["generate": ""],
    ])
    #expect(project.installPrivate == false)
    #expect(project.installHooks == nil)
    #expect(project.installSkipSkills == [])
    #expect(project.worktreeGenerate == nil)
  }

  @Test func `the private layer's options are read from install and worktree`() {
    let project = Project(
      json: [
        "install": ["private": true, "hooks": "hooks", "skipSkills": ["writing-spec", "roadmap"]],
        "worktree": ["generate": "./Scripts/generate.sh"],
      ]
    )
    #expect(project.installPrivate)
    #expect(project.installHooks == "hooks")
    #expect(project.installSkipSkills == ["writing-spec", "roadmap"])
    #expect(project.worktreeGenerate == "./Scripts/generate.sh")
  }

  @Test func `pre-push's chain hook gives its input to the flow's hook, then to the project's`() {
    #expect(
      Setup.chainHook("pre-push", folder: "hooks", flow: true) == """
        #!/bin/bash
        \(Setup.chainMarker)
        # pre-push: the flow's hook, then the project's own, hooks/pre-push
        root="$(git rev-parse --show-toplevel)"
        input="$(cat)"
        main="$(git rev-parse --path-format=absolute --git-common-dir)/.."
        "$main/.dev/framework/Scripts/hooks/pre-push" "$@" <<< "$input" || exit $?
        [ -x "$root/hooks/pre-push" ] || exit 0
        exec "$root/hooks/pre-push" "$@" <<< "$input"

        """
    )
  }

  @Test func `another of the flow's hooks leaves stdin alone, and a hook of the project's alone only passes through`() {
    let commit = Setup.chainHook("pre-commit", folder: "team/git-hooks", flow: true)
    #expect(commit.contains("\"$main/.dev/framework/Scripts/hooks/pre-commit\" \"$@\" || exit $?\n"))
    #expect(commit.hasSuffix("exec \"$root/team/git-hooks/pre-commit\" \"$@\"\n"))
    #expect(commit.contains("input") == false)
    let merge = Setup.chainHook("post-merge", folder: "hooks", flow: false)
    #expect(merge.contains(".dev/framework") == false)
    #expect(merge.contains(Setup.chainMarker))
    #expect(merge.hasSuffix("[ -x \"$root/hooks/post-merge\" ] || exit 0\nexec \"$root/hooks/post-merge\" \"$@\"\n"))
  }

  @Test func `the chain covers the flow's hooks and the folder's executable hooks, and no other file`() throws {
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

  @Test func `a path is tracked as a file or as a folder with tracked files`() {
    let fixture = Fixture()
    fixture.write("Scripts/build.sh", "#!/bin/bash\n")
    fixture.write("Scripts/Tool/Package.swift", "// The thin package\n")
    fixture.repository()
    fixture.write("Scripts/dev", "#!/bin/bash\n")
    #expect(
      Setup.tracked(["Scripts/build.sh", "Scripts/dev", "Scripts/Tool", "Scripts/To"], fixture.context)
        == ["Scripts/build.sh", "Scripts/Tool"]
    )
    #expect(Setup.tracked([], fixture.context) == [])
    // Outside a repository, where git can't say, every path counts as tracked
    #expect(
      Setup.tracked(["Scripts/dev", "AGENTS.local.md"], Fixture().context) == ["Scripts/dev", "AGENTS.local.md"]
    )
  }

  @Test func `a path is tracked whatever the case git tracks it in`() {
    let fixture = Fixture()
    fixture.write("scripts/build.sh", "#!/bin/bash\n")
    fixture.write("scripts/tool/Package.swift", "// The thin package\n")
    fixture.repository()
    #expect(
      Setup.tracked(["Scripts/build.sh", "Scripts/Tool", "Scripts/test.sh"], fixture.context)
        == ["Scripts/build.sh", "Scripts/Tool"]
    )
  }

  @Test func `a worktree's setup is its shims', with the project's generate, and the bootstrap's install in a layer`()
    throws
  {
    let fixture = Fixture()
    let root = fixture.root
    for script in ["install", "generate"] {
      fixture.write("Scripts/\(script).sh", "#!/bin/bash\n")
      chmod("\(root)/Scripts/\(script).sh", 0o755)
    }
    let base = try #require(JSONSerialization.jsonObject(with: Data(Fixture.config.utf8)) as? [String: Any])
    let configure = { (keys: [String: Any]) in
      let data = try JSONSerialization.data(withJSONObject: base.merging(keys) { $1 })
      fixture.write(Project.configFile, String(decoding: data, as: UTF8.self))
    }
    // What wt.sh new runs, each by the worktree's path, so the same line runs it again from anywhere
    let steps = { WorktreeCommand.setupSteps(fixture.context).map(\.command) }
    #expect(steps() == [["\(root)/Scripts/install.sh"], ["\(root)/Scripts/generate.sh", "--auto"]])
    let generate = "mise trust --quiet && ./Scripts/generate.sh --no-open"
    let own = ["bash", "-c", "cd \(Shell.quoted(root)) && \(generate)"]
    try configure(["worktree": ["generate": generate]])
    #expect(steps() == [["\(root)/Scripts/install.sh"], own])
    // A private layer installs by the bootstrap, with no shim, and generates only with one or the project's command
    try configure(["worktree": ["generate": generate], "install": ["private": true]])
    for script in ["install", "generate"] {
      fixture.remove("Scripts/\(script).sh")
    }
    #expect(steps() == [["\(root)/Scripts/dev", "install"], own])
    try configure(["install": ["private": true]])
    #expect(steps() == [["\(root)/Scripts/dev", "install"]])
    try configure([:])
    #expect(steps() == [])
  }
}
