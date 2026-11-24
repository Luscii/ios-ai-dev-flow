@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// lint and analyze pass SwiftLint a config only when the checkout has it, since SwiftLint refuses a --config
/// naming no file
struct QualityTests {
  /// A checkout with a source, a generated one and a worktree's, whose fake mise and xcodebuild log their calls
  static func fixture() -> Fixture {
    let fixture = Fixture()
    fixture.write("App/Sources/Store.swift", "struct Store {}\n")
    fixture.write("App/Sources/Generated/Mocks.swift", "struct StoreMock {}\n")
    fixture.write(".worktrees/other/App/Sources/Store.swift", "struct Store {}\n")
    for tool in ["mise", "xcodebuild"] {
      fixture.fakeTool(tool, "echo \"\(tool) $*\" >> \"$(dirname \"$0\")/../calls.log\"")
    }
    return fixture
  }

  static func run(_ command: ([String], Context) throws -> Void, in fixture: Fixture) throws {
    try Log.$capture.withValue(Log.Capture()) {
      try command([], fixture.context)
    }
  }

  /// A repository whose origin/main has a source, SwiftLint's config and the pinned tools, on a branch with no change
  static func repository() -> Fixture {
    let fixture = Fixture()
    fixture.write("App/Sources/Store.swift", "struct Store {}\n")
    fixture.write("App/Sources/Gone.swift", "struct Gone {}\n")
    fixture.write(".swiftlint.yml", "analyzer_rules: [unused_import]\n")
    fixture.write("mise.toml", "[tools]\n")
    fixture.repository()
    return fixture
  }

  /// changedFiles, with what it logs kept off the test's output
  static func changedFiles(_ context: Context) -> [String]? {
    Log.$capture.withValue(Log.Capture()) {
      AnalyzeCommand.changedFiles(context)
    }
  }

  @Test func `lint without configs runs once on defaults, over format's files`() throws {
    let fixture = Self.fixture()
    try Self.run(LintCommand.run, in: fixture)
    #expect(fixture.calls == ["mise exec -- swiftlint --strict --quiet ./App/Sources/Store.swift"])
  }

  @Test func `lint with both configs runs twice, each with its file`() throws {
    let fixture = Self.fixture()
    fixture.write(".swiftlint.yml", "opt_in_rules: []\n")
    fixture.write(".swiftlint-tests.yml", "opt_in_rules: []\n")
    try Self.run(LintCommand.run, in: fixture)
    #expect(
      fixture.calls == [
        "mise exec -- swiftlint --config .swiftlint.yml --strict --quiet",
        "mise exec -- swiftlint --config .swiftlint-tests.yml --strict --quiet",
      ]
    )
  }

  @Test func `analyze without .swiftlint.yml skips before any build`() throws {
    let fixture = Self.fixture()
    try Self.run(AnalyzeCommand.run, in: fixture)
    #expect(fixture.calls.isEmpty)
  }

  @Test func `analyze --changed has nothing to analyze when no Swift file changed`() {
    let fixture = Self.repository()
    fixture.write("README.md", "# Lantern\n")
    #expect(Self.changedFiles(fixture.context) == [])
  }

  /// SwiftLint finds a file's compiler arguments by its absolute path, as the build log writes it with no symlink
  /// left, and skips any other path without a word, passing. On a Mac a temporary folder's path starts with one
  @Test func `analyze --changed names a changed file by the absolute path git resolves, and no deleted one`() throws {
    let fixture = Self.repository()
    fixture.write("App/Sources/Store.swift", "struct Store { let a = 1 }\n")
    fixture.remove("App/Sources/Gone.swift")
    let root = try #require(fixture.context.git(["rev-parse", "--show-toplevel"]))
    #expect(root.hasPrefix("/"))
    #expect(Self.changedFiles(fixture.context) == ["\(root)/App/Sources/Store.swift"])
  }

  /// git names a changed path from its repository's top, and an untracked one from the folder it runs in, which
  /// differ for a project kept in a subfolder of its repository
  @Test func `analyze --changed reads a project in a subfolder of its repository from that folder`() throws {
    let fixture = Fixture()
    fixture.write("ios/App/Store.swift", "struct Store {}\n")
    fixture.write("ios/.swiftlint.yml", "analyzer_rules: [unused_import]\n")
    fixture.write("web/Other.swift", "struct Other {}\n")
    fixture.write(".swiftlint.yml", "analyzer_rules: []\n")
    fixture.repository()
    let folder = "\(fixture.root)/ios"
    let project = Context(
      root: folder, scripts: "\(folder)/Scripts", callerDirectory: folder, environment: fixture.context.environment,
    )
    let top = try #require(fixture.context.git(["rev-parse", "--show-toplevel"]))

    fixture.write("ios/App/Store.swift", "struct Store { let a = 1 }\n")
    fixture.write("ios/App/New.swift", "struct New {}\n")
    fixture.write("web/Other.swift", "struct Other { let a = 1 }\n")
    fixture.write(".swiftlint.yml", "analyzer_rules: [unused_import]\n")
    #expect(Self.changedFiles(project) == ["\(top)/ios/App/New.swift", "\(top)/ios/App/Store.swift"])

    fixture.write("ios/.swiftlint.yml", "# changed\n")
    #expect(Self.changedFiles(project) == nil)
  }

  @Test(arguments: [".swiftlint.yml", "mise.toml"])
  func `analyze --changed runs a full pass when SwiftLint or its config changed`(path: String) {
    let fixture = Self.repository()
    fixture.write("App/Sources/Store.swift", "struct Store { let a = 1 }\n")
    fixture.write(path, "# changed\n")
    #expect(Self.changedFiles(fixture.context) == nil)
  }

  @Test func `analyze --changed runs a full pass with no origin/main to compare with`() {
    let fixture = Self.repository()
    fixture.git(["update-ref", "-d", "refs/remotes/origin/main"])
    #expect(Self.changedFiles(fixture.context) == nil)
  }
}
