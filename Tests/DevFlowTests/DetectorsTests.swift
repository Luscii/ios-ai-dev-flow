@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// The detectors a risk's detect names: the package a path is in, the lines of each public protocol declaration,
/// a diff's hunks, whether a branch's changes fall inside a public protocol in a package's Sources/, and whether
/// they change a public declaration there as the base has it
struct DetectorsTests {
  // MARK: Static

  static let store = """
    import Foundation

    /// Saves the hikes
    @MainActor
    public protocol Store: Sendable {
      func save()
    }

    struct LocalStore: Store {
      func save() {}
    }

    """

  static let manifest = "// swift-tools-version: 6.0\n"

  /// A protocol declared with a modifier, below its attribute and a block doc comment
  static let documented = """
    @MainActor
    /** Loads the hikes. */
    public nonisolated protocol Loader {
      func load()
    }

    """

  /// An engine's public API, as a thin package compiles against it: a public enum's methods, one with a switch,
  /// a parameter list and a return type across lines, a public extension's members, and a public enum an extension
  /// declares, with its cases
  static let api = """
    import Foundation

    /// Runs the task's stages
    public enum TaskCommand {
      public static func run(_ command: String) throws {
        switch command {
        case "start":
          print("start")
        default:
          print("?")
        }
      }

      /// Sets a stage's status
      public static func stage(
        _ id: String, _ status: String,
        candidate: String = "",
        reason: String
      ) throws {
        print(id)
      }

      public static func counted(_ commit: String) throws -> [(
        added: Int, path: String
      )] {
        []
      }

      static func helper(_ value: Int) {}

      /// Records the hikes
      public static func record() {}

      public static func reset() {}

      public static func value() ->
        String
      {
        ""
      }

      public static func pick<T>(_ items: [T]) -> T?
      where
        T: Equatable,
        T: Hashable
      {
        items.first
      }

      public static func result() -> Result<
        String,
        Error
      > {
        fatalError()
      }

      public static func items<C: Collection>(_ c: C) -> some
        Sequence
      where
        C.Element ==
        Int
      {
        c
      }
    }

    public struct Ledger {}

    public extension Ledger {
      func record(_ entry: String) {}

      private func flush() {}
    }

    extension Steps {
      public enum Resolution: Equatable {
        case command(String, source: String)
        case missing

        var isMissing: Bool {
          switch self {
          case .missing:
            true
          default:
            false
          }
        }
      }
    }

    public enum Catalog {
      public static let commands: [Entry] = [
        Entry(name: "start", summary: "Starts a task"),
        Entry(name: "stage", summary: "Sets a stage"),
      ]

      public static let aliases = [
        "begin": "start",
      ]
    }

    public let legacy = 1 < 2

    public enum Gear {
      case low
    }

    public enum Limits {
      public static let cap =
        "two rounds"

      public static let width: Int =
        5

      public typealias Handler =
        (String) -> Void

      public typealias Reply =
        // What the caller gets back

        (Int) -> Void

      public static let names = [1, 2]
        // As text

        .map(String.init)
    }

    """

  /// A repository whose origin/main has a public protocol in GuideKit with its attribute on the line above, one
  /// with a modifier and a block doc comment, an internal one, and a public one in TestKit, which only tests
  /// use. Each Kit is a package, with its manifest, and so is the root, whose Sources/ hold the engine's API
  static func repository() -> Fixture {
    let fixture = Fixture()
    fixture.write("Package.swift", Self.manifest)
    fixture.write("Sources/Engine/API.swift", Self.api)
    fixture.write("GuideKit/Package.swift", Self.manifest)
    fixture.write("TestKit/Package.swift", Self.manifest)
    fixture.write("GuideKit/Sources/GuideKit/Store.swift", Self.store)
    fixture.write("GuideKit/Sources/GuideKit/Loader.swift", Self.documented)
    fixture.write("GuideKit/Sources/GuideKit/Hidden.swift", "protocol Hidden {\n  func x()\n}\n")
    fixture.write("TestKit/Sources/TestKit/Fake.swift", "public protocol Fake {\n  func x()\n}\n")
    fixture.repository()
    return fixture
  }

  /// Whether the change made to the repository touches a public protocol
  static func touches(_ change: (Fixture) -> Void) throws -> Bool {
    let fixture = Self.repository()
    change(fixture)
    return try #require(ChangedFiles(fixture.context))
      .publicChange(project: fixture.context.project, ChangedFiles.protocolChange) != nil
  }

  /// Whether the change made to the repository changes a public declaration as its base has it
  static func changesAPI(_ change: (Fixture) -> Void) throws -> Bool {
    let fixture = Self.repository()
    change(fixture)
    return try #require(ChangedFiles(fixture.context))
      .publicChange(project: fixture.context.project, ChangedFiles.apiChange) != nil
  }

  /// What a check finds in the change made to the repository: the file and the declaration's line
  static func found(
    _ check: ([ChangedFiles.Hunk], String?, String) -> String?, _ change: (Fixture) -> Void,
  ) throws -> String? {
    let fixture = Self.repository()
    change(fixture)
    return try #require(ChangedFiles(fixture.context)).publicChange(project: fixture.context.project, check)
  }

  // MARK: Sources

  @Test func `a path is in a package's sources: the folder before its Sources/ with a Package.swift, the root's too`() {
    let fixture = Fixture()
    for manifest in ["GuideKit/Package.swift", "Packages/Model/Package.swift", "Package.swift"] {
      fixture.write(manifest, Self.manifest)
    }
    let ctx = fixture.context
    #expect(ChangedFiles.package(of: "GuideKit/Sources/GuideKit/Store.swift", ctx) == "GuideKit")
    #expect(ChangedFiles.package(of: "Packages/Model/Sources/Model/Store.swift", ctx) == "Packages/Model")
    #expect(ChangedFiles.package(of: "Sources/DevFlow/Tool.swift", ctx) == ".")
    #expect(ChangedFiles.package(of: "GuideKit/Tests/GuideKitTests/StoreTests.swift", ctx) == nil)
    #expect(ChangedFiles.package(of: "GuideKit/Package.swift", ctx) == nil)
    #expect(ChangedFiles.package(of: "Summit/Sources/SummitApp.swift", ctx) == nil)
  }

  @Test func `a package the branch deletes whole is still one, by its manifest at the base`() {
    let fixture = Fixture()
    fixture.write("LedgerKit/Package.swift", Self.manifest)
    fixture.write("LedgerKit/Sources/LedgerKit/Ledger.swift", "public protocol Ledger {\n  func record()\n}\n")
    fixture.repository()
    fixture.git(["rm", "-q", "-r", "LedgerKit"])
    let ctx = fixture.context
    let base = ctx.git(["rev-parse", "origin/main"])
    #expect(ChangedFiles.package(of: "LedgerKit/Sources/LedgerKit/Ledger.swift", ctx, base: base) == "LedgerKit")
    #expect(ChangedFiles.package(of: "LedgerKit/Sources/LedgerKit/Ledger.swift", ctx) == nil)
  }

  // MARK: Declarations

  @Test func `a declaration runs from the attributes attached above it to its closing brace`() {
    let source = """
      import Foundation

      /// Saves the hikes
      @MainActor
      @available(
        iOS 18, *
      )
      /// Read once
      public protocol Store: Sendable {
        var name: String { get set }
        func save(_ text: String) throws
      }

      protocol Hidden {
        func x()
      }
      @MainActor public protocol Inline { func y() }
      final class Recorder {
        @objc func record() {}
      }
      public protocol Plain {}
      """
    #expect(ChangedFiles.protocols(in: source) == [4...12, 17...17, 21...21])
  }

  @Test func `a modifier before protocol, and a block comment between it and its attributes, keep it whole`() {
    let source = """
      @MainActor
      /** Saves the hikes. */
      public nonisolated protocol Store {
        func save()
      }
      @available(iOS 18, *)
      /**
       Loads them.
       */
      nonisolated public protocol Loader { func load() }
      /* An earlier note */
      final class Recorder {}
      public protocol Plain {}
      """
    #expect(ChangedFiles.protocols(in: source) == [1...5, 6...10, 13...13])
  }

  @Test func `a brace in a line's string or comment isn't code`() {
    let source = """
      public protocol Labels {
        // A } in a comment
        func label(_ text: String) -> String  // "}"
        @available(*, deprecated, message: "Use label { }")
        func title() -> String
      }
      struct After {}
      """
    #expect(ChangedFiles.protocols(in: source) == [1...6])
  }

  @Test func `a comment or a string across lines reads the declaration wide, never short`() {
    let comment = """
      public protocol Store {
        /** Example: } */
        func save()
      }
      struct After {}
      """
    #expect(ChangedFiles.protocols(in: comment) == [1...5])
    let message = """
      public protocol Old {
        @available(*, deprecated, message: \"\"\"
          Use { new }
          \"\"\")
        func x()
      }
      """
    #expect(ChangedFiles.protocols(in: message) == [1...6])
    // Before the declaration, a header's comment widens nothing, and an attribute's string is taken in
    let header = """
      /* Copyright */
      @available(*, deprecated, message: \"\"\"
        Use New
        \"\"\")
      public protocol Old {
        func x()
      }
      struct After {}
      """
    #expect(ChangedFiles.protocols(in: header) == [2...7])
    #expect(ChangedFiles.protocols(in: "public protocol Store {\n  func save()\n") == [1...3])
  }

  // MARK: Hunks

  @Test func `a hunk is the lines it removed at the base and those it added now`() {
    let diff = """
      diff --git a/A.swift b/A.swift
      --- a/A.swift
      +++ b/A.swift
      @@ -3 +3 @@ struct A {
      -  let a = 1
      +  let a = 2
      @@ -10,0 +11,2 @@ public protocol P {
      +  func b()
      +  func c()
      @@ -20,3 +22,0 @@
      -x
      """
    let hunks = ChangedFiles.hunks(diff)
    #expect(hunks.map(\.removed) == [3...3, nil, 20...22])
    #expect(hunks.map(\.added) == [3...3, 11...12, nil])
    // The base line each comes after: the one before what it removes, or the one a pure insertion follows
    #expect(hunks.map(\.after) == [2, 10, 19])
    // The declaration found, with its side: the current source's for an added line, the base's for a removed one
    let added = ChangedFiles.touches([(removed: nil, added: 11...12, after: 10)], before: [], now: [9...13])
    #expect(added?.range == 9...13 && added?.base == false)
    let removed = ChangedFiles.touches([(removed: 10...10, added: nil, after: 9)], before: [9...12], now: [9...11])
    #expect(removed?.range == 9...12 && removed?.base == true)
    #expect(ChangedFiles.touches([(removed: nil, added: 14...14, after: 12)], before: [9...12], now: [9...12]) == nil)
  }

  @Test func `a check names the file and the line of the declaration it found`() throws {
    let api = "Sources/Engine/API.swift"
    let found = { (old: String, new: String) in
      try Self.found(ChangedFiles.apiChange) { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    // A parameter renamed on the declaration's own line, by the line the base has
    #expect(
      try found("run(_ command: String)", "run(_: String)")
        == "\(api): public static func run(_ command: String) throws {"
    )
    // A line of a parameter list across lines names the line its declaration starts on
    #expect(try found("    reason: String\n", "    reason: String = \"\"\n") == "\(api): public static func stage(")
    // A case removed, by its line at the base, and one inserted into a public enum, by its line now
    #expect(try found("    case missing\n", "") == "\(api): case missing")
    #expect(try found("  case low\n", "  case low\n  case high\n") == "\(api): case high")
    // An attribute inserted above a declaration, by the declaration it attaches to
    let reset = "  public static func reset() {}\n"
    #expect(try found(reset, "  @available(*, deprecated)\n" + reset) == "\(api): public static func reset() {}")
    // A body's line is no declaration's
    #expect(try found("print(id)", "print(status)") == nil)
    // A protocol's requirement names the protocol's own line, past its attribute
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    let requirement = try Self.found(ChangedFiles.protocolChange) {
      $0.write(store, Self.store.replacing("func save()\n}", with: "func save() throws\n}"))
    }
    #expect(requirement == "\(store): public protocol Store: Sendable {")
  }

  // MARK: Contracts

  @Test func `a requirement added, changed or removed is a contract change, committed or not`() throws {
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    #expect(
      try Self.touches {
        $0.write(store, Self.store.replacing("func save()\n}", with: "func save()\n  func load()\n}"))
      }
    )
    #expect(
      try Self.touches { $0.write(store, Self.store.replacing("  func save()\n}", with: "  func save() throws\n}")) }
    )
    #expect(try Self.touches { $0.write(store, Self.store.replacing("  func save()\n}", with: "}")) })
    #expect(
      try Self.touches { fixture in
        fixture.write(store, Self.store.replacing("func save()\n}", with: "func save()\n  func load()\n}"))
        fixture.commitAll("Load")
      }
    )
  }

  @Test func `an attribute added above or removed is a contract change`() throws {
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    #expect(try Self.touches { $0.write(store, Self.store.replacing("@MainActor\n", with: "")) })
    #expect(
      try Self.touches {
        $0.write(store, Self.store.replacing("@MainActor\n", with: "@MainActor\n@available(iOS 18, *)\n"))
      }
    )
  }

  @Test func `a protocol with a modifier, or an attribute above its block doc, changes the contract`() throws {
    let loader = "GuideKit/Sources/GuideKit/Loader.swift"
    #expect(try Self.touches { $0.write(loader, Self.documented.replacing("@MainActor\n", with: "")) })
    #expect(try Self.touches { $0.write(loader, Self.documented.replacing("@MainActor", with: "@preconcurrency")) })
    #expect(
      try Self.touches {
        $0.write(loader, Self.documented.replacing("func load()\n", with: "func load()\n  func reload()\n"))
      }
    )
    #expect(
      try Self.touches {
        $0.write("HikeKit/Package.swift", Self.manifest)
        $0.write("HikeKit/Sources/HikeKit/Hiking.swift", "public nonisolated protocol Hiking {\n  func hike()\n}\n")
      }
    )
  }

  @Test func `a new file's public protocol is a contract change`() throws {
    #expect(
      try Self.touches {
        $0.write("HikeKit/Package.swift", Self.manifest)
        $0.write("HikeKit/Sources/HikeKit/Hiking.swift", "public protocol Hiking {\n  func hike()\n}\n")
      }
    )
  }

  @Test func `a change after the declaration, to an internal protocol, its doc, or a test's, is none`() throws {
    let store = "GuideKit/Sources/GuideKit/Store.swift"
    #expect(
      try Self.touches { $0.write(store, Self.store.replacing("func save() {}", with: "func save() { print(1) }")) }
        == false
    )
    #expect(
      try Self.touches { $0.write(store, Self.store.replacing("/// Saves the hikes", with: "/// Saves them")) } == false
    )
    #expect(
      try Self.touches { $0.write("GuideKit/Sources/GuideKit/Hidden.swift", "protocol Hidden {\n  func y()\n}\n") }
        == false
    )
    #expect(
      try Self.touches {
        $0.write("TestKit/Sources/TestKit/Fake.swift", "public protocol Fake {\n  func y()\n}\n")
      } == false
    )
    #expect(
      try Self.touches {
        $0.write("GuideKit/Tests/GuideKitTests/StoreTests.swift", "public protocol Probe {\n  func y()\n}\n")
      } == false
    )
  }

  // MARK: Signatures

  @Test
  func `a public declaration's signature runs from its attributes to its body, and a public enum's cases each count`() {
    let source = """
      import Foundation

      public enum Tools {
        static let usage = \"\"\"
          Usage: tools { start | stop (
          \"\"\"

        @discardableResult
        @available(
          *, deprecated
        )
        public static func start(
          _ name: String
        ) -> Bool {
          true
        }
      }

      extension Steps {
        public indirect enum Resolution {
          case command(
            String, source: String
          )
          case missing

          func label() -> String {
            switch self {
            case .missing: "missing"
            default: "command"
            }
          }
        }
      }
      """
    let signatures = ChangedFiles.signatures(in: source)
    #expect(signatures.ranges == [3...3, 8...14, 20...20, 21...23, 24...24])
    #expect(signatures.cases.map(\.lines) == [21...23, 24...24])
    #expect(signatures.cases.map(\.type) == ["Steps.Resolution", "Steps.Resolution"])
    #expect(signatures.enums == ["Tools", "Steps.Resolution"])
    let api = ChangedFiles.signatures(in: Self.api)
    #expect(
      api.ranges == [
        4...4, 5...5, 15...19, 23...25, 32...32, 34...34, 36...38, 42...46, 50...53, 57...62, 67...67, 69...69,
        70...70, 76...76, 77...77, 78...78, 91...91, 92...92, 95...95, 97...99, 102...102, 104...104, 105...105,
        // An inferred type's value and a typealias's type after their =, and a declared type's value there left out
        108...108, 109...110, 112...112, 115...116, 118...121, 123...126,
      ]
    )
    #expect(api.enums == ["TaskCommand", "Steps.Resolution", "Catalog", "Gear", "Limits"])
  }

  @Test func `an attribute attaches to the declaration below it, past comments and other attributes`() {
    let lines = """
      @available(*, unavailable)

      /// Saves the hikes
      /* Once
       a day */
      @MainActor
      @available(
        iOS 18, *
      )
      public func save() {}
      @discardableResult public func load() -> Int { 1 }
      """.components(separatedBy: "\n")
    #expect(ChangedFiles.attached(from: 1, in: lines) == 10)
    #expect(ChangedFiles.attached(from: 7, in: lines) == 10)
    #expect(ChangedFiles.attached(from: 11, in: lines) == 11)
  }

  @Test func `a line the hunks leave maps to its base line, past an insertion, a deletion and a change above it`() {
    let hunks: [ChangedFiles.Hunk] = [
      (removed: nil, added: 4...5, after: 3), (removed: 10...11, added: nil, after: 9),
      (removed: 20...20, added: 20...21, after: 19),
    ]
    #expect([2, 6, 11, 12, 22].map { ChangedFiles.position(of: $0, in: hunks) } == [2, 4, 9, 12, 21])
  }

  @Test func `a change to an existing public declaration's signature shows the public API changed`() throws {
    let api = "Sources/Engine/API.swift"
    let changed = { (old: String, new: String) in
      try Self.changesAPI { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    // A multiline parameter list, a return type across lines, and a public extension's member
    #expect(try changed("    candidate: String = \"\",\n", ""))
    #expect(try changed("added: Int, path: String\n", "added: Int, path: String, removed: Int\n"))
    #expect(try changed("func record(_ entry: String) {}", "func record(_ entry: String, at: Int) {}"))
    // A line inserted between two of its parameter lines
    #expect(
      try changed("    candidate: String = \"\",\n", "    candidate: String = \"\",\n    force: Bool = false,\n")
    )
    // A public enum's case, its associated values changed or the case removed, with the enum's header as it was
    #expect(try changed("case command(String, source: String)", "case command(String, source: String, at: Int)"))
    #expect(try changed("    case command(String, source: String)\n", ""))
  }

  @Test func `a typed property's value is no part of its signature, while an inferred type's value is`() throws {
    let api = "Sources/Engine/API.swift"
    let changed = { (old: String, new: String) in
      try Self.changesAPI { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    // An entry's summary changed, and an entry added, in the value of a property that declares its type
    #expect(try changed("\"Sets a stage\"", "\"Sets a task's stage\"") == false)
    let stage = "    Entry(name: \"stage\", summary: \"Sets a stage\"),\n"
    #expect(try changed(stage, stage + "    Entry(name: \"note\", summary: \"Notes it\"),\n") == false)
    // The declared type, and the value of a property whose type it gives
    #expect(try changed("commands: [Entry] = [", "commands: [Entry?] = ["))
    #expect(try changed("\"begin\": \"start\"", "\"begin\": 1"))
  }

  @Test func `each typed binding leaves out the lines inside its value's brackets, its type across lines too`() {
    // A second binding after a comma, a type across lines, and a binding on the line its previous value closes on
    let source = """
      public enum Catalog {
        public let first: Int = 1,
          second: String = ""

        public static let values: Array<
          Int
        > = [
          1,
        ]

        public static let pairs: [Int] = [
          1,
        ], others: Set<String> = [
          "a",
        ]
      }
      """
    let signatures = ChangedFiles.signatures(in: source)
    #expect(signatures.ranges == [1...1, 2...3, 5...7, 9...9, 11...11, 13...13, 15...15])
    // Each range a value cut off keeps the line its declaration starts on, so a change of the second binding's type,
    // on a line that declares nothing, still names it
    #expect(signatures.declared[9...9] == 5 && signatures.declared[13...13] == 11 && signatures.declared[15...15] == 11)
    let retyped = source.replacing("others: Set<String>", with: "others: Set<Int>")
    #expect(
      ChangedFiles.apiChange([(removed: 13...13, added: 13...13, after: 12)], base: source, now: retyped)
        == "public static let pairs: [Int] = ["
    )
  }

  @Test func `a line that starts a declaration ends a signature its counts left open above it`() {
    // An unspaced comparison's < counts as an angle, and the enum below still gets its signature and its case
    let signatures = ChangedFiles.signatures(in: "public let tight = a<b\n\npublic enum Flag {\n  case on\n}\n")
    #expect(signatures.ranges == [1...2, 3...3, 4...4])
    #expect(signatures.enums == ["Flag"])
  }

  @Test func `a change on a signature's continuation lines shows it, its return type's and its constraints'`() throws {
    let api = "Sources/Engine/API.swift"
    let changed = { (old: String, new: String) in
      try Self.changesAPI { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    // A return type on the line after its arrow, and each line of a where clause across lines
    #expect(try changed("    String\n", "    Int\n"))
    #expect(try changed("    T: Equatable,\n", "    T: Comparable,\n"))
    #expect(try changed("    T: Hashable\n", "    T: Codable\n"))
    // A generic return type's arguments across lines, its closing angle bracket, an opaque type after a trailing
    // some, and a same-type constraint after a trailing ==
    #expect(try changed("    String,\n", "    Int,\n"))
    #expect(try changed("  > {\n", "  >? {\n"))
    #expect(try changed("    Sequence\n", "    Collection\n"))
    #expect(try changed("    Int\n", "    String\n"))
    // A comparison in an initializer opens no angle, and leaves the public enum below it seen
    #expect(try changed("  case low\n", "  case high\n"))
    // An inferred type's value and a typealias's type on the line after their =, while a declared type's value
    // there is no part of it
    #expect(try changed("    \"two rounds\"\n", "    2\n"))
    #expect(try changed("    (String) -> Void\n", "    (Int) -> Void\n"))
    #expect(try changed("    5\n", "    6\n") == false)
    // The same past a comment's line and a blank one between the = and the type
    #expect(try changed("    (Int) -> Void\n", "    (Int) -> Bool\n"))
    // An inferred type's value chained on, on a line that starts with a dot, past a comment's line and a blank one
    #expect(try changed("    .map(String.init)\n", "    .map(Double.init)\n"))
    // The body below the signature is the implementation's
    #expect(try changed("    items.first\n", "    items.last\n") == false)
    #expect(try changed("    fatalError()\n", "    fatalError(\"unused\")\n") == false)
  }

  @Test func `an attribute inserted above an existing public declaration shows it, wherever the hunks fall`() throws {
    let api = "Sources/Engine/API.swift"
    let changed = { (old: String, new: String) in
      try Self.changesAPI { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    let reset = "  public static func reset() {}"
    #expect(try changed(reset, "  @available(*, unavailable)\n\(reset)"))
    // Above a doc comment, or between it and its declaration
    #expect(try changed("  /// Records the hikes\n", "  @available(*, unavailable)\n  /// Records the hikes\n"))
    #expect(
      try changed("  public static func record() {}", "  @available(*, unavailable)\n  public static func record() {}")
    )
    // One insertion that adds a new function and makes the next one, which it leaves as it was, unavailable
    #expect(try changed(reset, "  public static func added() {}\n\n  @available(*, unavailable)\n\(reset)"))
    // A blank line away, and across three lines
    #expect(try changed(reset, "  @available(*, unavailable)\n\n\(reset)"))
    #expect(try changed(reset, "  @available(\n    *, unavailable\n  )\n\(reset)"))
  }

  @Test func `a case inserted into an existing public enum, at its own depth, shows it`() throws {
    let api = "Sources/Engine/API.swift"
    #expect(
      try Self.changesAPI {
        $0.write(api, Self.api.replacing("    case missing\n", with: "    case missing\n    case deferred\n"))
      }
    )
  }

  @Test func `a new public declaration, a doc comment or a change no thin package sees doesn't show it`() throws {
    let api = "Sources/Engine/API.swift"
    let changed = { (old: String, new: String) in
      try Self.changesAPI { $0.write(api, Self.api.replacing(old, with: new)) }
    }
    let reset = "  public static func reset() {}"
    // A new function, one with its own attribute right above an existing one, and a new enum with its cases
    #expect(
      try changed(
        "  static func helper(_ value: Int) {}\n",
        "  static func helper(_ value: Int) {}\n\n  public static func added() {}\n",
      ) == false
    )
    #expect(try changed(reset, "  @discardableResult\n  public static func added() -> Int { 1 }\n\(reset)") == false)
    #expect(
      try changed(
        "public struct Ledger {}\n", "public struct Ledger {}\n\npublic enum Mode {\n  case fast\n  case slow\n}\n",
      )
        == false
    )
    #expect(
      try Self.changesAPI {
        $0.write("Sources/Engine/New.swift", "public func fresh() {}\n\npublic enum Speed {\n  case fast\n}\n")
      }
        == false
    )
    #expect(try changed(reset, "  /// Resets them\n\(reset)") == false)
    // A new subcommand's case in a public enum's method, a body, an internal signature, and a public extension's private one
    #expect(
      try changed("      print(\"start\")\n", "      print(\"start\")\n    case \"note\":\n      print(\"note\")\n")
        == false
    )
    #expect(try changed("    print(id)\n", "    print(id, status)\n") == false)
    #expect(try changed("static func helper(_ value: Int)", "static func helper(_ value: Int, _ more: Int)") == false)
    #expect(try changed("private func flush()", "private func flush(_ all: Bool)") == false)
  }

  @Test func `dev-flow-work's own config gives no risks, so its tickets start and classify routine`() throws {
    let file = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent(".dev/config.json")
    let config = try JSON.read(file: file)
    var state = try TaskState.start(
      task: "chore-detects", kind: "ticket", branch: "chore/detects", model: "claude-opus-5-5", effort: "high",
      config: config, now: "2026-11-06T10:00:00Z",
    )
    #expect(config["risks"] == [:])
    try state.classify(as: "routine", risks: [], reason: "A change to the engine", detected: [])
    #expect(state.json["classification"]["design"] == false)
  }
}
