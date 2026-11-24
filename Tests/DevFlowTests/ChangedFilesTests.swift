@testable import DevFlow
import Foundation
import Testing

// MARK: - ChangedFilesTests

/// check's incremental pass: what it formats and where it runs Sourcery, in throwaway repositories whose
/// origin/main has GuideKit, which has Sourcery, and DisplayKit, which doesn't
struct ChangedFilesTests {
  static func repository() -> Fixture {
    let fixture = Fixture()
    fixture.write("GuideKit/.sourcery.yml", "sources: [Sources]\n")
    fixture.write("GuideKit/SourceryTemplates/AutoMockable.stencil", "{{ mocks }}\n")
    fixture.write("GuideKit/Sources/GuideKit/Store.swift", "// sourcery: AutoMockable\nprotocol Store: Sendable {}\n")
    fixture.write("GuideKit/Sources/GuideKit/Plain.swift", "struct Plain {}\n")
    fixture.write(
      "GuideKit/Sources/GuideKit/Generated/AutoMockable.generated.swift", "final class StoreMock: Store {}\n",
    )
    fixture.write("DisplayKit/Sources/DisplayKit/Look.swift", "// sourcery: AutoMockable\nprotocol Look {}\n")
    fixture.write(".gitignore", "Derived/\n")
    fixture.write("mise.toml", "[tools]\n")
    fixture.write(".swiftformat", "--indent 2\n")
    fixture.write("swift-format.json", "{}\n")
    fixture.write("README.md", "# Summit\n")
    fixture.repository()
    return fixture
  }

  static func changes(_ fixture: Fixture) throws -> ChangedFiles {
    try #require(ChangedFiles(fixture.context))
  }

  @Test func `no change formats nothing, runs no Sourcery, and needs no full pass`() throws {
    let fixture = Self.repository()
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == [])
    #expect(changes.kitsWithChangedMocks() == [])
    #expect(changes.toolsChanged() == false)
    #expect(changes.scriptsChanged() == false)
  }

  @Test func `an unstaged edit is formatted, and a file without a mocked protocol runs no Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write("GuideKit/Sources/GuideKit/Plain.swift", "struct Plain { let a = 1 }\n")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["GuideKit/Sources/GuideKit/Plain.swift"])
    #expect(changes.kitsWithChangedMocks() == [])
  }

  @Test func `a committed edit of a mocked protocol is formatted and runs Sourcery for its Kit`() throws {
    let fixture = Self.repository()
    fixture.write(
      "GuideKit/Sources/GuideKit/Store.swift",
      "// sourcery: AutoMockable\nprotocol Store: Sendable {}\nextension Store { func load() {} }\n",
    )
    fixture.commitAll("edit")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["GuideKit/Sources/GuideKit/Store.swift"])
    #expect(changes.kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `an untracked mocked protocol is formatted and runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write("GuideKit/Sources/GuideKit/Clock.swift", "// sourcery: AutoMockable\nprotocol Clock {}\n")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["GuideKit/Sources/GuideKit/Clock.swift"])
    #expect(changes.kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `a deleted mocked protocol isn't formatted but runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.git(["rm", "-q", "GuideKit/Sources/GuideKit/Store.swift"])
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == [])
    #expect(changes.kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `a protocol no longer mocked runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write("GuideKit/Sources/GuideKit/Store.swift", "protocol Store: Sendable {}\n")
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `a moved mocked protocol is formatted at its new path and runs Sourcery`() throws {
    let fixture = Self.repository()
    try FileManager.default.createDirectory(
      atPath: "\(fixture.root)/GuideKit/Sources/GuideKit/Stores", withIntermediateDirectories: true,
    )
    fixture.git(["mv", "GuideKit/Sources/GuideKit/Store.swift", "GuideKit/Sources/GuideKit/Stores/Store.swift"])
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["GuideKit/Sources/GuideKit/Stores/Store.swift"])
    #expect(changes.kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `a changed template or Sourcery config runs Sourcery for its Kit`() throws {
    let fixture = Self.repository()
    fixture.write("GuideKit/SourceryTemplates/AutoMockable.stencil", "{{ mocks }} {{ imports }}\n")
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == ["GuideKit"])
    let other = Self.repository()
    other.write("GuideKit/.sourcery.yml", "sources: [Sources, Tests]\n")
    #expect(try Self.changes(other).kitsWithChangedMocks() == ["GuideKit"])
  }

  @Test func `a changed root .sourcery.yml runs Sourcery for the root package`() throws {
    let fixture = Fixture()
    fixture.write(".sourcery.yml", "sources: [Sources]\n")
    fixture.write("Sources/Pkg/Store.swift", "// sourcery: AutoMockable\nprotocol Store {}\n")
    fixture.repository()
    fixture.write(".sourcery.yml", "sources: [Sources, Tests]\n")
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == ["."])
  }

  @Test func `a changed generated mock, or a Kit without a Sourcery config, runs no Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write(
      "GuideKit/Sources/GuideKit/Generated/AutoMockable.generated.swift",
      "final class StoreMock: Store { var calls = 0 }\n",
    )
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == [])
    let other = Self.repository()
    other.write(
      "DisplayKit/Sources/DisplayKit/Look.swift",
      "// sourcery: AutoMockable\nprotocol Look {}\nprotocol Look: Sendable {}\n",
    )
    #expect(try Self.changes(other).kitsWithChangedMocks() == [])
  }

  @Test func `an ignored file isn't formatted`() throws {
    let fixture = Self.repository()
    fixture.write("Derived/Bundle.swift", "struct Derived {}\n")
    #expect(try Self.changes(fixture).changedSwiftFiles() == [])
  }

  @Test(arguments: ["mise.toml", ".swiftformat", "swift-format.json"])
  func `a changed tool config needs a full pass`(config: String) throws {
    let fixture = Self.repository()
    fixture.write(config, "# changed\n")
    #expect(try Self.changes(fixture).toolsChanged() == true)
    let other = Self.repository()
    other.write("README.md", "# Summit app\n")
    #expect(try Self.changes(other).toolsChanged() == false)
  }

  @Test func `a change under Scripts runs the script tests`() throws {
    let fixture = Self.repository()
    fixture.write("README.md", "# changed\n")
    #expect(try Self.changes(fixture).scriptsChanged() == false)
    fixture.write("Scripts/tests/test-task.sh", "#!/bin/bash\n")
    #expect(try Self.changes(fixture).scriptsChanged() == true)
    let other = Self.repository()
    other.write("Scripts/workflow.json", "{}\n")
    other.commitAll("workflow")
    #expect(try Self.changes(other).scriptsChanged() == true)
  }

  @Test func `without origin main there's no base`() {
    let fixture = Self.repository()
    fixture.git(["update-ref", "-d", "refs/remotes/origin/main"])
    #expect(ChangedFiles(fixture.context) == nil)
  }
}

// MARK: - GitOutputTests

/// The gates read git the same whatever the developer's git config says, and text the same whatever its line endings
struct GitOutputTests {
  @Test(arguments: ["color.ui", "color.diff"])
  func `a diff keeps its shape under colors always and diff noprefix`(color: String) {
    let fixture = ChangedFilesTests.repository()
    fixture.git(["config", color, "always"])
    fixture.git(["config", "diff.noprefix", "true"])
    fixture.write("GuideKit/Sources/GuideKit/Plain.swift", "struct Plain { let a = 1 }\n")
    let diff = fixture.context.gitOutput(["diff", "-U0", "origin/main"]).stdout

    #expect(diff.contains("\u{1B}[") == false)
    #expect(diff.contains("+++ b/GuideKit/Sources/GuideKit/Plain.swift"))
    #expect(ChangedFiles.hunks(diff).count == 1)
  }

  @Test func `an untracked file makes the worktree dirty under status showUntrackedFiles no`() {
    let fixture = ChangedFilesTests.repository()
    fixture.git(["config", "status.showUntrackedFiles", "no"])
    #expect(fixture.context.isDirty == false)
    fixture.write("Notes.swift", "")
    #expect(fixture.context.isDirty)
  }

  @Test func `a changed path git would quote is read as it is`() throws {
    let fixture = ChangedFilesTests.repository()
    fixture.write("GuideKit/Sources/GuideKit/Say \"hi\"\tthere.swift", "struct Hi {}\n")

    #expect(
      try ChangedFilesTests.changes(fixture).changedPaths().contains(
        "GuideKit/Sources/GuideKit/Say \"hi\"\tthere.swift"
      )
    )
  }

  @Test func `every hunk of a diff with Windows line endings is read`() {
    let diff = "diff --git a/A.swift b/A.swift\r\n@@ -1 +1 @@\r\n-a\r\n+b\r\n@@ -5 +5,2 @@\r\n-c\r\n+d\r\n+e\r\n"
    #expect(ChangedFiles.hunks(diff).count == 2)
  }

  @Test func `a ticket note with Windows line endings reads its status`() {
    let note = "---\r\ndate: 2026-11-07\r\nstatus: ready-for-agent\r\n---\r\n\r\n# A ticket\r\n"
    #expect(FlowCommand.status(ofNote: note) == "ready-for-agent")
  }
}
