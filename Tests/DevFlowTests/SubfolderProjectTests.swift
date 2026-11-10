@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// A project kept in a subfolder of its repository, ios/ beside web/: every path the engine reads from git is from
/// the project's folder, as its config's patterns are, and nothing outside it, so each gate reads it as it would at
/// the repository's top. git names a diff's paths from the top unless told otherwise, and an untracked one, or a
/// <rev>:./<path>, from the folder it runs in.
struct SubfolderProjectTests {
  // MARK: Static

  /// The repository, with origin/main at its base and a feature branch checked out, and the project's context
  static func repository() -> (fixture: Fixture, project: Context) {
    let fixture = Fixture()
    fixture.remove(Project.configFile)
    fixture.write("ios/\(Project.configFile)", Fixture.config)
    fixture.write("ios/ModelKit/.sourcery.yml", "sources: [Sources]\n")
    fixture.write("ios/ModelKit/Sources/ModelKit/Store.swift", "// sourcery: AutoMockable\nprotocol Store {}\n")
    fixture.write("ios/ModelKit/Sources/ModelKit/Plain.swift", "struct Plain {}\n")
    fixture.write("ios/TestSupportKit/Sources/TestSupportKit/Fake.swift", "struct Fake {}\n")
    fixture.write("ios/LedgerKit/Package.swift", "// swift-tools-version: 6.0\n")
    fixture.write(
      "ios/LedgerKit/Sources/LedgerKit/Ledger.swift",
      "public protocol Ledger {\n  func record()\n}\n\npublic func balance() -> Int { 0 }\n",
    )
    fixture.write("web/Other.swift", "struct Other {}\n")
    fixture.repository()
    let folder = "\(fixture.root)/ios"
    let project = Context(
      root: folder, scripts: "\(folder)/Scripts", callerDirectory: folder, environment: fixture.context.environment,
    )
    return (fixture, project)
  }

  static func changes(_ project: Context) throws -> ChangedFiles {
    try #require(ChangedFiles(project))
  }

  @Test func `the changed paths are from the project's folder, committed, unstaged and untracked, and none outside`()
    throws
  {
    let (fixture, project) = Self.repository()
    fixture.write("ios/ModelKit/Sources/ModelKit/Plain.swift", "struct Plain { let a = 1 }\n")
    fixture.commitAll("Plain")
    fixture.write("ios/TestSupportKit/Sources/TestSupportKit/Fake.swift", "struct Fake { let a = 1 }\n")
    fixture.write("ios/New.swift", "struct New {}\n")
    fixture.write("ios/Scripts/lint.sh", "#!/bin/bash\n")
    fixture.write("web/Other.swift", "struct Other { let a = 1 }\n")
    let changes = try Self.changes(project)
    #expect(
      changes.changedPaths() == [
        "ModelKit/Sources/ModelKit/Plain.swift", "New.swift", "Scripts/lint.sh",
        "TestSupportKit/Sources/TestSupportKit/Fake.swift",
      ]
    )
    // What check.sh formats, and the script tests it runs
    #expect(
      changes.changedSwiftFiles() == [
        "ModelKit/Sources/ModelKit/Plain.swift", "New.swift", "TestSupportKit/Sources/TestSupportKit/Fake.swift",
      ]
    )
    #expect(changes.scriptsChanged())
  }

  @Test func `a Kit whose mocked protocol the base had runs Sourcery, from the base's file in the project's folder`()
    throws
  {
    let (fixture, project) = Self.repository()
    fixture.write("ios/ModelKit/Sources/ModelKit/Store.swift", "struct Store {}\n")
    #expect(try Self.changes(project).kitsWithChangedMocks() == ["ModelKit"])
  }

  @Test func `a Kit deleted whole still touches its public protocol and its public API`() throws {
    let (fixture, project) = Self.repository()
    fixture.git(["rm", "-q", "-r", "ios/LedgerKit"])
    let changes = try Self.changes(project)
    #expect(changes.touchesPublic(project: project.project, ChangedFiles.protocolChange))
    #expect(changes.touchesPublic(project: project.project, ChangedFiles.apiChange))
  }

  @Test func `the size counts the project's files by its patterns, and none outside it`() throws {
    let (fixture, project) = Self.repository()
    fixture.write("ios/ModelKit/Sources/ModelKit/Plain.swift", "struct Plain {}\nstruct Plain2 {}\n")
    fixture.write("ios/ModelPreviewKit/Sources/ModelPreviewKit/Sample.swift", "struct Sample {}\n")
    fixture.write("ios/TestSupportKit/Sources/TestSupportKit/Fake.swift", "struct Fake {}\nstruct Fake2 {}\n")
    fixture.write("web/Other.swift", "struct Other {}\nstruct Other2 {}\n")
    let counted = try PRSizeCommand.counted(project, commit: "", project: project.project)
    #expect(counted.map(\.path) == ["ModelKit/Sources/ModelKit/Plain.swift"])
  }

  @Test func `S4 tells a changed test by the project's patterns`() throws {
    let (fixture, project) = Self.repository()
    let config = try JSONDecoder().decode(JSON.self, from: Data(Fixture.config.utf8))
    let state = TaskState(json: ["config": config], now: "")
    let task = Task(ctx: project, kind: "ticket", name: "feat-test", branch: "feat/test", configPath: "")
    fixture.write("ios/ModelKit/Sources/ModelKit/Plain.swift", "struct Plain { let a = 1 }\n")
    #expect(try task.untestedSources(state) == ["ModelKit/Sources/ModelKit/Plain.swift"])
    // TestSupportKit's files are tests by the config's size.tests, ^TestSupportKit/
    fixture.write("ios/TestSupportKit/Sources/TestSupportKit/Fake.swift", "struct Fake { let a = 1 }\n")
    #expect(try task.untestedSources(state).isEmpty)
  }

  @Test func `the start refuses a config the project's HEAD doesn't commit`() throws {
    let (_, project) = Self.repository()
    let committed = try JSONDecoder().decode(JSON.self, from: Data(Fixture.config.utf8))
    let edited = try JSONDecoder().decode(
      JSON.self, from: Data(Fixture.config.replacing("\"limit\": 500", with: "\"limit\": 501").utf8),
    )
    #expect(edited != committed)
    let problems = { (config: JSON) in
      StartGates.problems(model: "claude-opus-5-5", branch: nil, config: config, ctx: project).problems
    }
    #expect(problems(edited).contains { $0.contains("isn't the one HEAD commits") })
    #expect(problems(committed).contains { $0.contains("isn't the one HEAD commits") } == false)
  }
}
