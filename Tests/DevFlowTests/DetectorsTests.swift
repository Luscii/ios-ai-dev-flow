@testable import DevFlow
import Foundation
import Testing

/// The detectors a risk's detect names: the package a path is in, the lines of each public protocol declaration,
/// a diff's hunks, and whether a branch's changes fall inside a public protocol in a package's Sources/
struct DetectorsTests {
  // MARK: Static

  static let store = """
    import Foundation

    /// Saves the races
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
    /** Loads the races. */
    public nonisolated protocol Loader {
      func load()
    }

    """

  /// A repository whose origin/main has a public protocol in ModelKit with its attribute on the line above, one
  /// with a modifier and a block doc comment, an internal one, and a public one in TestSupportKit, which only tests
  /// use. Each Kit is a package, with its manifest
  static func repository() -> Fixture {
    let fixture = Fixture()
    fixture.write("ModelKit/Package.swift", Self.manifest)
    fixture.write("TestSupportKit/Package.swift", Self.manifest)
    fixture.write("ModelKit/Sources/ModelKit/Store.swift", Self.store)
    fixture.write("ModelKit/Sources/ModelKit/Loader.swift", Self.documented)
    fixture.write("ModelKit/Sources/ModelKit/Hidden.swift", "protocol Hidden {\n  func x()\n}\n")
    fixture.write("TestSupportKit/Sources/TestSupportKit/Fake.swift", "public protocol Fake {\n  func x()\n}\n")
    fixture.repository()
    return fixture
  }

  /// Whether the change made to the repository touches a public protocol
  static func touches(_ change: (Fixture) -> Void) throws -> Bool {
    let fixture = Self.repository()
    change(fixture)
    return try #require(ChangedFiles(fixture.context)).touchesPublicProtocol(project: fixture.context.project)
  }

  // MARK: Sources

  @Test func `a path is in a package's sources: the folder before its Sources/ with a Package.swift, the root's too`() {
    let fixture = Fixture()
    for manifest in ["ModelKit/Package.swift", "Packages/Model/Package.swift", "Package.swift"] {
      fixture.write(manifest, Self.manifest)
    }
    let ctx = fixture.context
    #expect(ChangedFiles.package(of: "ModelKit/Sources/ModelKit/Store.swift", ctx) == "ModelKit")
    #expect(ChangedFiles.package(of: "Packages/Model/Sources/Model/Store.swift", ctx) == "Packages/Model")
    #expect(ChangedFiles.package(of: "Sources/DevFlow/Tool.swift", ctx) == ".")
    #expect(ChangedFiles.package(of: "ModelKit/Tests/ModelKitTests/StoreTests.swift", ctx) == nil)
    #expect(ChangedFiles.package(of: "ModelKit/Package.swift", ctx) == nil)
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

      /// Saves the races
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
      /** Saves the races. */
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
    #expect(ChangedFiles.touches([(removed: nil, added: 11...12)], before: [], now: [9...13]))
    #expect(ChangedFiles.touches([(removed: 10...10, added: nil)], before: [9...12], now: [9...11]))
    #expect(ChangedFiles.touches([(removed: nil, added: 14...14)], before: [9...12], now: [9...12]) == false)
  }

  // MARK: Contracts

  @Test func `a requirement added, changed or removed is a contract change, committed or not`() throws {
    let store = "ModelKit/Sources/ModelKit/Store.swift"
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
    let store = "ModelKit/Sources/ModelKit/Store.swift"
    #expect(try Self.touches { $0.write(store, Self.store.replacing("@MainActor\n", with: "")) })
    #expect(
      try Self.touches {
        $0.write(store, Self.store.replacing("@MainActor\n", with: "@MainActor\n@available(iOS 18, *)\n"))
      }
    )
  }

  @Test func `a protocol with a modifier, or an attribute above its block doc, changes the contract`() throws {
    let loader = "ModelKit/Sources/ModelKit/Loader.swift"
    #expect(try Self.touches { $0.write(loader, Self.documented.replacing("@MainActor\n", with: "")) })
    #expect(try Self.touches { $0.write(loader, Self.documented.replacing("@MainActor", with: "@preconcurrency")) })
    #expect(
      try Self.touches {
        $0.write(loader, Self.documented.replacing("func load()\n", with: "func load()\n  func reload()\n"))
      }
    )
    #expect(
      try Self.touches {
        $0.write("RaceKit/Package.swift", Self.manifest)
        $0.write("RaceKit/Sources/RaceKit/Racing.swift", "public nonisolated protocol Racing {\n  func race()\n}\n")
      }
    )
  }

  @Test func `a new file's public protocol is a contract change`() throws {
    #expect(
      try Self.touches {
        $0.write("RaceKit/Package.swift", Self.manifest)
        $0.write("RaceKit/Sources/RaceKit/Racing.swift", "public protocol Racing {\n  func race()\n}\n")
      }
    )
  }

  @Test func `a change after the declaration, to an internal protocol, its doc, or a test's, is none`() throws {
    let store = "ModelKit/Sources/ModelKit/Store.swift"
    #expect(
      try Self.touches { $0.write(store, Self.store.replacing("func save() {}", with: "func save() { print(1) }")) }
        == false
    )
    #expect(
      try Self.touches { $0.write(store, Self.store.replacing("/// Saves the races", with: "/// Saves them")) } == false
    )
    #expect(
      try Self.touches { $0.write("ModelKit/Sources/ModelKit/Hidden.swift", "protocol Hidden {\n  func y()\n}\n") }
        == false
    )
    #expect(
      try Self.touches {
        $0.write("TestSupportKit/Sources/TestSupportKit/Fake.swift", "public protocol Fake {\n  func y()\n}\n")
      } == false
    )
    #expect(
      try Self.touches {
        $0.write("ModelKit/Tests/ModelKitTests/StoreTests.swift", "public protocol Probe {\n  func y()\n}\n")
      } == false
    )
  }
}
