@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What task start refuses before a task is saved, and what wt.sh new and the doctor read: the branch's name, the
/// reviewer's command, and Xcode's permission for a folder. The checks on a real worktree are
/// in Scripts/tests/test-task.sh.
struct StartGatesTests {
  // MARK: Internal

  /// The types of a project whose config lists none
  static let types = Project(json: .null).branchTypes

  @Test func `a branch is a type of the list and a kebab-case slug`() {
    for type in Self.types {
      #expect(StartGates.branchParts("\(type)/hike-splits", types: Self.types)?.slug == "hike-splits")
    }
    #expect(StartGates.branchParts("fix/ios-26-crash", types: Self.types)?.type == "fix")
    #expect(StartGates.branchParts("chore/dev-flow-1-3-0", types: Self.types)?.slug == "dev-flow-1-3-0")
  }

  @Test func `the config's branch types replace the default ones`() {
    let types = Project(json: ["branches": ["types": ["feature", "bugfix"]]]).branchTypes
    #expect(types == ["feature", "bugfix"])
    #expect(StartGates.branchParts("feature/hike-splits", types: types)?.type == "feature")
    #expect(StartGates.branchParts("feat/hike-splits", types: types) == nil)
  }

  @Test func `a list with no type, or a value that isn't one, reads as left out`() {
    #expect(Self.types == ["feat", "fix", "chore", "refactor", "docs", "test"])
    #expect(Project(json: ["branches": ["types": []]]).branchTypes == Self.types)
    #expect(Project(json: ["branches": ["types": [""]]]).branchTypes == Self.types)
    #expect(Project(json: ["branches": ["types": "feature"]]).branchTypes == Self.types)
  }

  @Test(arguments: [
    "feat/Hike-splits", "feat/hike_splits", "feat/hike-splits-", "feat/-hike", "feat/hike--splits", "hike-splits",
    "feat/hike/splits", "feat/", "/hike-splits", "feature/hike-splits", "Feat/hike", "main", "",
  ])
  func `any other name isn't a branch`(name: String) {
    #expect(StartGates.branchParts(name, types: Self.types) == nil)
  }

  @Test func `a ticket's reviewer needs a review command this computer can run`() throws {
    let (fixture, ctx) = AgentsTests.context(["CLAUDECODE": "1", "PATH": "/usr/bin:/bin"])
    let config = try JSON.read(file: URL(fileURLWithPath: "\(fixture.root)/\(Project.configFile)"))
    #expect(
      StartGates.reviewProblem(StartGates.reviewer(model: "claude-opus-5-5", config: config, ctx: ctx), ctx: ctx)
        == "codex isn't installed or can't run here, so no gpt-6.1-sol review can run at S3 or S7"
    )
    fixture.write(".dev/.env", "DEV_FLOW_REVIEW_GPT=")
    var other = config
    other["families"]["claude"]["reviewer"] = ["model": "other-2", "effort": "high"]
    other["families"]["other"] = [
      "modelPrefix": "other-", "efforts": ["high"], "reviewer": ["model": "claude-opus-5-5", "effort": "high"],
    ]
    #expect(
      StartGates.reviewProblem(StartGates.reviewer(model: "claude-opus-5-5", config: other, ctx: ctx), ctx: ctx)
        == "No command reviews as other-2 on this computer: set DEV_FLOW_REVIEW_OTHER=<command> in \(ctx.root)/.dev/.env"
    )
    fixture.write(".dev/.env", "DEV_FLOW_REVIEW_OTHER=/bin/echo")
    #expect(
      StartGates.reviewProblem(StartGates.reviewer(model: "claude-opus-5-5", config: other, ctx: ctx), ctx: ctx) == nil
    )
    // A config the engine can't resolve is the engine's to name
    #expect(
      StartGates.reviewProblem(StartGates.reviewer(model: "gemini-3", config: config, ctx: ctx), ctx: ctx) == nil
    )
  }

  @Test func `Xcode permits a folder it lists, or one under it by whole components`() {
    let folders = ["/Users/summit/Code/summit-ios", "/Volumes/Work/"]
    #expect(StartGates.permits(folders, "/Users/summit/Code/summit-ios"))
    #expect(StartGates.permits(folders, "/Users/summit/Code/summit-ios/.worktrees/hike-splits"))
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
