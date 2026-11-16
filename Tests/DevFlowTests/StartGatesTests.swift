@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What task start refuses before a task is saved: the rules it applies without git, the branch's name, the
/// session's family against the shell, the reviewer's command, and Xcode's permission for a folder. The checks on
/// a real worktree are in Scripts/tests/test-task.sh.
struct StartGatesTests {
  // MARK: Internal

  @Test func `a branch is a type of the list and a kebab-case slug`() {
    for type in StartGates.types {
      #expect(StartGates.branchParts("\(type)/race-splits")?.slug == "race-splits")
    }
    #expect(StartGates.branchParts("fix/ios-26-crash")?.type == "fix")
    #expect(StartGates.branchParts("chore/dev-flow-1-3-0")?.slug == "dev-flow-1-3-0")
  }

  @Test(arguments: [
    "feat/Race-splits", "feat/race_splits", "feat/race-splits-", "feat/-race", "feat/race--splits", "race-splits",
    "feat/race/splits", "feat/", "/race-splits", "feature/race-splits", "Feat/race", "main", "",
  ])
  func `any other name isn't a branch`(name: String) {
    #expect(StartGates.branchParts(name) == nil)
  }

  @Test func `a model needs its own family's CLI running the shell, and no other's`() {
    let (_, ctx) = AgentsTests.context(env: "DEV_FLOW_SHELL_OTHER=OTHER_CLI")
    let families = AgentsTests.families
    let claude = StartGates.familyProblem(model: "claude-opus-5-5", config: families, ctx: ctx)
    #expect(
      claude
        == "CLAUDECODE isn't set, so the claude family's CLI doesn't run this session, but claude-opus-5-5 is a claude model: start with the session's own model"
    )
    let codex = ctx.with(["CODEX_THREAD_ID": "thread-7"])
    #expect(
      StartGates.familyProblem(model: "claude-opus-5-5", config: families, ctx: codex)
        == "CODEX_THREAD_ID is set, so the gpt family's CLI runs this session, but claude-opus-5-5 is a claude model: start with the session's own model"
    )
    #expect(StartGates.familyProblem(model: "gpt-6.1-sol", config: families, ctx: codex) == nil)
    #expect(StartGates.familyProblem(model: "other-2", config: families, ctx: ctx.with(["OTHER_CLI": "1"])) == nil)
    #expect(
      StartGates.familyProblem(model: "claude-opus-5-5", config: families, ctx: ctx.with(["CLAUDECODE": "1"])) == nil
    )
    // An empty variable is no CLI, as an empty CLAUDECODE is no Claude Code
    #expect(
      StartGates.familyProblem(model: "gpt-6.1-sol", config: families, ctx: ctx.with(["CODEX_THREAD_ID": ""])) != nil
    )
    // A model of no family is the engine's to name
    #expect(StartGates.familyProblem(model: "gemini-3", config: families, ctx: ctx) == nil)
  }

  @Test func `a family this computer names no variable for can't start, naming the line that sets it`() {
    let (_, ctx) = AgentsTests.context()
    let problem = StartGates.familyProblem(model: "other-2", config: AgentsTests.families, ctx: ctx)
    #expect(
      problem
        == "This computer names no variable the other family's CLI sets in its shell, so nothing shows it runs this session: set DEV_FLOW_SHELL_OTHER=<variable> in \(ctx.root)/.dev/.env"
    )
  }

  @Test func `a release's start checks the family, by the config's prefix, and its main checkout at origin/main`() {
    let (fixture, ctx) = AgentsTests.context(["CLAUDECODE": "1"])
    // The main checkout at origin/main's head, as a fetch finds it
    fixture.repository()
    fixture.git(["checkout", "-q", "main"])
    let origin = "\(fixture.root)/home/origin.git"
    fixture.git(["init", "-q", "--bare", origin])
    fixture.git(["--git-dir=\(origin)", "fetch", "-q", fixture.root, "main:main"])
    fixture.git(["remote", "add", "origin", origin])
    let config = JSON.object(["families": .object(["claude": .object(["modelPrefix": .string("anthropic-")])])])
    #expect(StartGates.problems(model: "anthropic-opus", branch: nil, config: config, ctx: ctx).problems.isEmpty)
    let refused = StartGates.problems(
      model: "anthropic-opus", branch: nil, config: config, ctx: ctx.with(["CLAUDECODE": ""]),
    )
    #expect(refused.problems.count == 1)
    #expect(refused.developer == false)
    // A commit origin/main doesn't hold is no release's
    fixture.git(["commit", "-q", "--allow-empty", "-m", "Local"])
    let ahead = StartGates.problems(model: "anthropic-opus", branch: nil, config: config, ctx: ctx).problems
    #expect(ahead.count == 1 && ahead[0].contains("not origin/main's head") && ahead[0].contains("git merge --ff-only"))
  }

  @Test func `a ticket's reviewer needs a review command this computer can run`() throws {
    let (fixture, ctx) = AgentsTests.context(["CLAUDECODE": "1", "PATH": "/usr/bin:/bin"])
    let config = try JSON.read(file: URL(fileURLWithPath: "\(fixture.root)/\(Project.configFile)"))
    #expect(
      StartGates.reviewProblem(model: "claude-opus-5-5", config: config, ctx: ctx)
        == "codex isn't installed or can't run here, so no gpt-6.1-sol review can run at S3 or S7"
    )
    fixture.write(".dev/.env", "DEV_FLOW_REVIEW_GPT=")
    var other = config
    other["families"]["claude"]["reviewer"] = ["model": "other-2", "effort": "high"]
    other["families"]["other"] = [
      "modelPrefix": "other-", "efforts": ["high"], "reviewer": ["model": "claude-opus-5-5", "effort": "high"],
    ]
    #expect(
      StartGates.reviewProblem(model: "claude-opus-5-5", config: other, ctx: ctx)
        == "No command reviews as other-2 on this computer: set DEV_FLOW_REVIEW_OTHER=<command> in \(ctx.root)/.dev/.env"
    )
    fixture.write(".dev/.env", "DEV_FLOW_REVIEW_OTHER=/bin/echo")
    #expect(StartGates.reviewProblem(model: "claude-opus-5-5", config: other, ctx: ctx) == nil)
    // A config the engine can't resolve is the engine's to name
    #expect(StartGates.reviewProblem(model: "gemini-3", config: config, ctx: ctx) == nil)
  }

  @Test func `Xcode permits a folder it lists, or one under it by whole components`() {
    let folders = ["/Users/summit/Code/summit-ios", "/Volumes/Work/"]
    #expect(StartGates.permits(folders, "/Users/summit/Code/summit-ios"))
    #expect(StartGates.permits(folders, "/Users/summit/Code/summit-ios/.worktrees/race-splits"))
    #expect(StartGates.permits(folders, "/Volumes/Work"))
    #expect(StartGates.permits(folders, "/Volumes/Work/summit"))
    #expect(StartGates.permits(folders, "/Users/summit/Code/summit-ios-2") == false)
    #expect(StartGates.permits(folders, "/Users/summit/Code") == false)
    #expect(StartGates.permits(["/"], "/Users/summit/Code/summit-ios"))
    #expect(StartGates.permits([], "/Users/summit/Code/summit-ios") == false)
  }

  @Test func `Xcode's permission compares folders with their symlinks resolved`() {
    let fixture = Fixture()
    fixture.write("real/summit-ios/README.md", "")
    try? FileManager.default.createSymbolicLink(
      atPath: "\(fixture.root)/link", withDestinationPath: "\(fixture.root)/real",
    )
    #expect(StartGates.permits(["\(fixture.root)/real/summit-ios"], "\(fixture.root)/link/summit-ios"))
    #expect(StartGates.permits(["\(fixture.root)/link"], "\(fixture.root)/real/summit-ios"))
  }

  @Test func `the permitted folders are the status's, and a status of another shape isn't read as none`() {
    #expect(
      StartGates.permittedFolders(Self.status("/Users/summit/Code/summit-ios")) == ["/Users/summit/Code/summit-ios"]
    )
    #expect(StartGates.permittedFolders(Self.status()) == [])
    #expect(StartGates.permittedFolders(.null) == nil)
    #expect(StartGates.permittedFolders(.object(["permission": .object([:])])) == nil)
    let renamed = JSON.object([
      "permission": .object(["permittedFolders": .array([.object(["path": .string("/Users/summit/Code/summit-ios")])])])
    ])
    #expect(StartGates.permittedFolders(renamed) == nil)
  }

  // MARK: Private

  /// Xcode's `mcp-server status --format json`, as it answered on 2026-11-04, permitting the folders given
  private static func status(_ folders: String...) -> JSON {
    let permitted = folders.enumerated().map { index, folder in
      JSON.object(["id": .string("FOLDER-\(index)"), "subtreeRoot": .string(folder)])
    }
    return .object([
      "openWorkspaces": .array([]),
      "permission": .object(["enabled": .bool(true), "permittedFolders": .array(permitted)]),
      "running": .bool(true),
    ])
  }
}
