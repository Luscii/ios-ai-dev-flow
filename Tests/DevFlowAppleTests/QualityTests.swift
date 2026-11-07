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
}
