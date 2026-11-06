@testable import DevFlow
import Foundation
import Testing

/// check's incremental pass: what it formats and where it runs Sourcery, in throwaway repositories whose
/// origin/main has ModelKit, which has Sourcery, and DesignKit, which doesn't
struct ChangedFilesTests {
  static func repository() -> Fixture {
    let fixture = Fixture()
    fixture.write("ModelKit/.sourcery.yml", "sources: [Sources]\n")
    fixture.write("ModelKit/SourceryTemplates/AutoMockable.stencil", "{{ mocks }}\n")
    fixture.write("ModelKit/Sources/ModelKit/Store.swift", "// sourcery: AutoMockable\nprotocol Store: Sendable {}\n")
    fixture.write("ModelKit/Sources/ModelKit/Plain.swift", "struct Plain {}\n")
    fixture.write(
      "ModelKit/Sources/ModelKit/Generated/AutoMockable.generated.swift", "final class StoreMock: Store {}\n",
    )
    fixture.write("DesignKit/Sources/DesignKit/Look.swift", "// sourcery: AutoMockable\nprotocol Look {}\n")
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
    fixture.write("ModelKit/Sources/ModelKit/Plain.swift", "struct Plain { let a = 1 }\n")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["ModelKit/Sources/ModelKit/Plain.swift"])
    #expect(changes.kitsWithChangedMocks() == [])
  }

  @Test func `a committed edit of a mocked protocol is formatted and runs Sourcery for its Kit`() throws {
    let fixture = Self.repository()
    fixture.write(
      "ModelKit/Sources/ModelKit/Store.swift",
      "// sourcery: AutoMockable\nprotocol Store: Sendable {}\nextension Store { func load() {} }\n",
    )
    fixture.commitAll("edit")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["ModelKit/Sources/ModelKit/Store.swift"])
    #expect(changes.kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `an untracked mocked protocol is formatted and runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write("ModelKit/Sources/ModelKit/Clock.swift", "// sourcery: AutoMockable\nprotocol Clock {}\n")
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["ModelKit/Sources/ModelKit/Clock.swift"])
    #expect(changes.kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `a deleted mocked protocol isn't formatted but runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.git(["rm", "-q", "ModelKit/Sources/ModelKit/Store.swift"])
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == [])
    #expect(changes.kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `a protocol no longer mocked runs Sourcery`() throws {
    let fixture = Self.repository()
    fixture.write("ModelKit/Sources/ModelKit/Store.swift", "protocol Store: Sendable {}\n")
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `a moved mocked protocol is formatted at its new path and runs Sourcery`() throws {
    let fixture = Self.repository()
    try FileManager.default.createDirectory(
      atPath: "\(fixture.root)/ModelKit/Sources/ModelKit/Stores", withIntermediateDirectories: true,
    )
    fixture.git(["mv", "ModelKit/Sources/ModelKit/Store.swift", "ModelKit/Sources/ModelKit/Stores/Store.swift"])
    let changes = try Self.changes(fixture)
    #expect(changes.changedSwiftFiles() == ["ModelKit/Sources/ModelKit/Stores/Store.swift"])
    #expect(changes.kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `a changed template or Sourcery config runs Sourcery for its Kit`() throws {
    let fixture = Self.repository()
    fixture.write("ModelKit/SourceryTemplates/AutoMockable.stencil", "{{ mocks }} {{ imports }}\n")
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == ["ModelKit"])
    let other = Self.repository()
    other.write("ModelKit/.sourcery.yml", "sources: [Sources, Tests]\n")
    #expect(try Self.changes(other).kitsWithChangedMocks() == ["ModelKit"])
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
      "ModelKit/Sources/ModelKit/Generated/AutoMockable.generated.swift",
      "final class StoreMock: Store { var calls = 0 }\n",
    )
    #expect(try Self.changes(fixture).kitsWithChangedMocks() == [])
    let other = Self.repository()
    other.write(
      "DesignKit/Sources/DesignKit/Look.swift",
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
