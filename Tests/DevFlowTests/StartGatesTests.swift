@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What task start refuses before a task is saved: the rules it applies without git, the branch's name, the
/// session's family against the shell, and Xcode's permission for a folder. The checks on a real worktree are
/// in Scripts/tests/test-task.sh.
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

  @Test func `a Claude model needs Claude Code's shell, and another model any other shell`() {
    let claude = StartGates.familyProblem(model: "claude-opus-5-5", claudeCode: false, prefix: "claude-")
    #expect(claude?.contains("CLAUDECODE isn't set") == true)
    let other = StartGates.familyProblem(model: "gpt-6.1-sol", claudeCode: true, prefix: "claude-")
    #expect(other?.contains("gpt-6.1-sol isn't a Claude model") == true)
    #expect(StartGates.familyProblem(model: "claude-opus-5-5", claudeCode: true, prefix: "claude-") == nil)
    #expect(StartGates.familyProblem(model: "gpt-6.1-sol", claudeCode: false, prefix: "claude-") == nil)
  }

  @Test func `the Claude family is the config's prefix`() {
    #expect(StartGates.familyProblem(model: "anthropic-opus", claudeCode: true, prefix: "anthropic-") == nil)
    #expect(StartGates.familyProblem(model: "claude-opus-5-5", claudeCode: true, prefix: "anthropic-") != nil)
    let config = JSON.object(["families": .object(["claude": .object(["modelPrefix": .string("anthropic-")])])])
    let ctx = Fixture().context.with(["CLAUDECODE": "1"])
    #expect(StartGates.problems(model: "anthropic-opus", branch: nil, config: config, ctx: ctx).problems.isEmpty)
  }

  @Test func `an empty CLAUDECODE is no Claude Code, and a release's start checks only the family`() {
    let ctx = Fixture().context.with(["CLAUDECODE": ""])
    #expect(StartGates.problems(model: "gpt-6.1-sol", branch: nil, config: .null, ctx: ctx).problems.isEmpty)
    let refused = StartGates.problems(model: "claude-opus-5-5", branch: nil, config: .null, ctx: ctx)
    #expect(refused.problems.count == 1)
    #expect(refused.developer == false)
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
