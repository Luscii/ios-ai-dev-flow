@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What a refusal names of a risk the changes show: each changed line with its file, what a pattern's match shows
/// of them, what each detector found, and the main checkout's own changes, which stop a worktree's S4
struct FoundRisksTests {
  // MARK: Static

  /// A task of the checkout a context is in
  static func task(_ ctx: Context) -> Task {
    Task(ctx: ctx, kind: "ticket", name: "feat-test", branch: "feat/test", configPath: "")
  }

  /// A task's state with the risks given, each by its detect
  static func state(_ risks: [String: JSON]) -> TaskState {
    TaskState(json: ["config": ["risks": .object(risks.mapValues { ["title": "a risk", "detect": $0] })]], now: "")
  }

  @Test func `each changed line keeps its file: its diff's headers', or its untracked file's own`() throws {
    let fixture = DetectorsTests.repository()
    let task = Self.task(fixture.context)
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    let hidden = "GuideKit/Sources/GuideKit/Hidden.swift"
    let draft = "GuideKit/Sources/GuideKit/Draft.swift"
    fixture.write(store, DetectorsTests.store.replacing("func save()\n}", with: "func save() throws\n}"))
    fixture.git(["rm", "-q", hidden])
    // A file whose name has a space, which git ends with a tab in its header, and one with an accent, which it quotes
    fixture.write("GuideKit/Sources/GuideKit/Old Notes.swift", "let notes = 1\n")
    fixture.write("GuideKit/Sources/GuideKit/Café.swift", "let cafe = 1\n")
    fixture.commitAll("Notes")
    fixture.write(draft, "@Model final class Draft {}\n")
    let lines = try task.changedLines()
    // The text a pattern reads is these lines, as it was
    #expect(try task.changes() == lines.map { $0.text + "\n" }.joined())
    let files = Dictionary(grouping: lines, by: \.path).mapValues { $0.map(\.text) }
    #expect(files[store] == [store, "-  func save()", "+  func save() throws"])
    #expect(files[hidden] == [hidden, "-protocol Hidden {", "-  func x()", "-}"])
    #expect(files[draft] == [draft, "+@Model final class Draft {}", "+"])
    #expect(files["GuideKit/Sources/GuideKit/Old Notes.swift"]?.last == "+let notes = 1")
    let quoted = try #require(lines.first { $0.text == "+let cafe = 1" }?.path)
    #expect(quoted.hasPrefix("\"GuideKit/Sources/GuideKit/Caf") && quoted.hasSuffix(".swift\""))
    // With nothing changed, each part is one empty line of no file, as the text has it
    let clean = try Self.task(DetectorsTests.repository().context).changedLines()
    #expect(clean.map(\.text) == ["", "", ""] && clean.allSatisfy(\.path.isEmpty))
  }

  @Test func `a pattern's match shows the line it starts on and the one it ends on, a changed line with its file`()
    throws
  {
    let apple = "Sources/DevFlowApple/Core/Xcode.swift"
    let engine = "Sources/DevFlow/Commands/Task.swift"
    let lines = [
      (text: apple, path: apple), (text: "README.md", path: "README.md"), (text: engine, path: engine),
      (text: "", path: ""), (text: "+// é and 🏔 count two UTF-16 units and one", path: apple),
      (text: "+@Model", path: "GuideKit/Sources/GuideKit/Draft.swift"),
    ]
    let text = lines.map { $0.text + "\n" }.joined()
    let found = { (pattern: String) throws -> String? in
      try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        .firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        .map { Task.matched($0.range, in: lines) }
    }
    #expect(try found("^Sources/DevFlow/") == engine)
    #expect(try found("^Sources/DevFlowApple/[\\s\\S]*^Sources/(DevFlow|TaskEngine)/") == "\(apple) and \(engine)")
    // A changed line, after a line whose characters aren't one UTF-16 unit each
    #expect(try found("^[+-].*@Model\\b") == "GuideKit/Sources/GuideKit/Draft.swift: +@Model")
    #expect(try found("^Templates/") == nil)
  }

  @Test func `each detected risk has what its detector found`() throws {
    let state = Self.state([
      "schema": "^[+-].*@Model\\b",
      "modules": "^GuideKit/[\\s\\S]*^TestKit/|^TestKit/[\\s\\S]*^GuideKit/",
      "contracts": ["publicProtocols": true, "publicAPI": true, "pattern": "^Package\\.swift$"],
    ])
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    let api = "Sources/Engine/API.swift"
    // Nothing changed shows no risk
    #expect(try Self.task(DetectorsTests.repository().context).foundRisks(state).isEmpty)
    // A content-only match in a tracked file, and a public declaration's change
    let tracked = DetectorsTests.repository()
    tracked.write(store, DetectorsTests.store.replacing("struct LocalStore", with: "@Model struct LocalStore"))
    tracked.write(api, DetectorsTests.api.replacing("run(_ command: String)", with: "run(_: String)"))
    #expect(
      try Self.task(tracked.context).foundRisks(state) == [
        "schema": "\(store): +@Model struct LocalStore: Store {",
        "contracts": "\(api): public static func run(_ command: String) throws {",
      ]
    )
    // A content-only match in an untracked file, a match across two paths, from the first of the changed paths to
    // the last the pattern takes, and a protocol's change, which the protocols' detector finds first
    let untracked = DetectorsTests.repository()
    let draft = "GuideKit/Sources/GuideKit/Draft.swift"
    let fake = "TestKit/Sources/TestKit/Fake.swift"
    untracked.write(draft, "@Model\nfinal class Draft {}\n")
    untracked.write(fake, "public protocol Fake {\n  func y()\n}\n")
    untracked.write(store, DetectorsTests.store.replacing("func save()\n}", with: "func save() throws\n}"))
    #expect(
      try Self.task(untracked.context).foundRisks(state) == [
        "schema": "\(draft): +@Model", "modules": "\(store) and \(fake)",
        "contracts": "\(store): public protocol Store: Sendable {",
      ]
    )
  }
}
