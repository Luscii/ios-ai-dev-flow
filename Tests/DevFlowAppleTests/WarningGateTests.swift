@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// build.warnings: which warnings fail a gate build, and that an incremental one never hides a warning that counts. The
/// fake xcodebuild builds nothing, so each case says which warnings the build lists, as those of the files it recompiled
struct WarningGateTests {
  /// A checkout on a branch off origin/main, with two files of its own under Sources/
  static func fixture(_ rule: String?) -> Fixture {
    let fixture = Fixture()
    fixture.write(".gitignore", "bin/\nhome/\nwarnings.json\ncalls.log\nGenerated/\n")
    fixture.write("Sources/Old.swift", "let old = 1\nlet older = 2\nlet oldest = 3\n")
    fixture.write("Sources/Other.swift", "let other = 1\n")
    fixture.write("Project.xcconfig", "A = B\n")
    set(rule, fixture)
    fixture.repository()
    fixture.fakeTool("xcodebuild", "exit 0")
    fixture.fakeTool("xcbeautify", "cat")
    fixture.fakeTool("xcrun", #"cat "$(dirname "$0")/../warnings.json""#)
    return fixture
  }

  static func set(_ rule: String?, _ fixture: Fixture) {
    let build = rule.map { #", "build": {"warnings": "\#($0)"}"# } ?? ""
    fixture.write(Project.configFile, #"{"project": {"name": "Summit"}\#(build)}"#)
  }

  static func commit(_ message: String, _ fixture: Fixture) {
    fixture.git(["add", "-A"])
    fixture.git(["commit", "-q", "-m", message])
  }

  /// A gate build that lists a warning in each path given, "" for one in no file: whether it passed, what it printed, and
  /// whether it kept what the folder held
  static func build(_ fixture: Fixture, warnings paths: [String]) -> (passed: Bool, output: Log.Capture, kept: Bool) {
    let warnings = paths.map { path in
      let file = path.hasPrefix("/") ? path : "\(fixture.root)/\(path)"
      return path.isEmpty
        ? #"{"message": "A setting is off"}"#
        : #"{"message": "W", "sourceURL": "file://\#(file)#StartingLineNumber=0"}"#
    }
    fixture.write("warnings.json", #"{"warnings": [\#(warnings.joined(separator: ", "))]}"#)
    let ctx = fixture.context
    let earlier = "\(Xcode.gateFolder(ctx))/earlier"
    let had = FileManager.default.fileExists(atPath: Xcode.gateFolder(ctx))
    if had {
      FileManager.default.createFile(atPath: earlier, contents: nil)
    }
    let output = Log.Capture()
    let passed = Log.$capture.withValue(output) {
      (try? Xcode.gateBuild(scheme: "Summit", configuration: "Debug", destination: "generic", ctx)) != nil
    }
    return (passed, output, had && FileManager.default.fileExists(atPath: earlier))
  }

  // The rules

  @Test(arguments: [nil, "all", "unknown"])
  func `by default any warning fails the build and deletes it, whatever file it's in`(rule: String?) {
    for path in ["Sources/Old.swift", "", "/usr/include/a.h"] {
      let fixture = Self.fixture(rule)
      let build = Self.build(fixture, warnings: [path])
      #expect(build.passed == false)
      #expect(build.output.contains("Build failed: 1 warning(s), and this project builds with none"))
      #expect(FileManager.default.fileExists(atPath: Xcode.gateFolder(fixture.context)) == false)
    }
    let clean = Self.fixture(rule)
    #expect(Self.build(clean, warnings: []).passed)
    #expect(Self.build(clean, warnings: []).kept)
  }

  @Test func `with none, no warning fails the build, and they're counted`() {
    let fixture = Self.fixture("none")
    fixture.write("Sources/New.swift", "let new = 1\n")
    let build = Self.build(fixture, warnings: ["Sources/New.swift", "Sources/Old.swift", ""])
    #expect(build.passed)
    #expect(build.output.contains("Ignored 3 warning(s)"))
    fixture.fakeTool("xcodebuild", "exit 65")
    #expect(Self.build(fixture, warnings: []).passed == false)
  }

  @Test func `with changed-and-new, the failing warnings are printed and the ignored ones counted`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/New.swift", "let new = 1\n")
    let build = Self.build(fixture, warnings: ["Sources/New.swift", "Sources/Old.swift", "Sources/Other.swift"])
    #expect(build.passed == false)
    #expect(build.output.contains("Build failed: 1 warning(s) in files this branch changed or added"))
    #expect(build.output.contains("Sources/New.swift:1: W"))
    #expect(build.output.contains("Ignored 2 warning(s)"))
    #expect(build.output.contains("Sources/Old.swift:1: W") == false)
  }

  @Test func `a warning in no source file is printed, and fails nothing under changed-and-new`() {
    let build = Self.build(Self.fixture("changed-and-new"), warnings: [""])
    #expect(build.passed)
    #expect(build.output.contains("In no source file: A setting is off"))
  }

  // The branch's files

  @Test(arguments: ["committed", "staged", "unstaged"])
  func `an edited file counts, and one the branch left alone doesn't`(state: String) {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/Old.swift", "let old = 2\n")
    switch state {
    case "committed":
      Self.commit("edit", fixture)
    case "staged":
      fixture.git(["add", "-A"])
    default:
      break
    }
    #expect(Self.build(fixture, warnings: ["Sources/Old.swift"]).passed == false)
    #expect(Self.build(fixture, warnings: ["Sources/Other.swift"]).passed)
  }

  @Test func `an untracked file counts, whatever characters its name has, and an ignored one doesn't`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/Nëw + File.swift", "let new = 1\n")
    fixture.write("Generated/Strings.swift", "let strings = 1\n")
    #expect(Self.build(fixture, warnings: ["Sources/N%C3%ABw%20+%20File.swift"]).passed == false)
    #expect(Self.build(fixture, warnings: ["Generated/Strings.swift"]).passed)
  }

  @Test func `the index is left as it was`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/New.swift", "let new = 1\n")
    #expect(Self.build(fixture, warnings: []).passed)
    #expect(fixture.git(["status", "--porcelain"]).text == "?? Sources/New.swift")
  }

  @Test(arguments: ["committed", "staged", "unstaged", "new unstaged"])
  func `a file only moved doesn't count, and one moved and edited does`(state: String) {
    for edited in [false, true] {
      let fixture = Self.fixture("changed-and-new")
      fixture.remove("Sources/Old.swift")
      fixture.write("Moved/Renamed.swift", "let old = 1\nlet older = 2\nlet oldest = \(edited ? 4 : 3)\n")
      switch state {
      case "committed":
        Self.commit("move", fixture)
      case "staged":
        fixture.git(["add", "-A"])
      case "new unstaged":
        fixture.git(["add", "-N", "Moved"])
      default:
        break
      }
      #expect(Self.build(fixture, warnings: ["Moved/Renamed.swift"]).passed != edited)
    }
  }

  @Test func `a copy counts, since the file it copies is still there`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/Copy.swift", "let old = 1\nlet older = 2\nlet oldest = 3\n")
    #expect(Self.build(fixture, warnings: ["Sources/Copy.swift"]).passed == false)
  }

  @Test func `a file only main changed since the branch left it doesn't count`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.git(["checkout", "-q", "main"])
    fixture.write("Sources/Old.swift", "let old = 5\n")
    Self.commit("main moves on", fixture)
    fixture.git(["update-ref", "refs/remotes/origin/main", "HEAD"])
    fixture.git(["checkout", "-q", "feat/test"])
    #expect(Self.build(fixture, warnings: ["Sources/Old.swift"]).passed)
  }

  @Test func `a path the build spells through a symlink is still the branch's file`() throws {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/New.swift", "let new = 1\n")
    let link = "\(fixture.root)/home/link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: fixture.root)
    #expect(Self.build(fixture, warnings: ["\(link)/Sources/New.swift"]).passed == false)
  }

  @Test func `without origin/main the build fails before it starts, saying why`() {
    let fixture = Self.fixture("changed-and-new")
    #expect(Self.build(fixture, warnings: []).passed)
    fixture.git(["update-ref", "-d", "refs/remotes/origin/main"])
    fixture.fakeTool("xcodebuild", #"touch "$(dirname "$0")/../calls.log""#)
    let ctx = fixture.context
    let failure = #expect(throws: Failure.self) {
      try Xcode.gateBuild(scheme: "Summit", configuration: "Debug", destination: "generic", ctx)
    }
    #expect(failure?.message.contains("Couldn't work out the files this branch changed since origin/main") == true)
    #expect(FileManager.default.fileExists(atPath: "\(fixture.root)/calls.log") == false)
    #expect(FileManager.default.fileExists(atPath: Xcode.gateFolder(ctx)))
  }

  // Incremental builds, which list nothing for a file they don't recompile

  @Test func `a build after one that ignored a warning stays incremental while nothing new counts`() {
    let fixture = Self.fixture("changed-and-new")
    #expect(Self.build(fixture, warnings: ["Sources/Old.swift"]).passed)
    fixture.write("Sources/Other.swift", "let other = 2\n")
    let next = Self.build(fixture, warnings: [])
    #expect(next.passed)
    #expect(next.kept)
    // An edit recompiles its file, so the build lists its warning itself
    fixture.write("Sources/Old.swift", "let old = 2\n")
    #expect(Self.build(fixture, warnings: []).kept)
  }

  @Test func `an ignored warning whose file comes to count without an edit is built again from scratch`() {
    let fixture = Self.fixture("changed-and-new")
    fixture.write("Sources/New.swift", "let new = 1\n")
    Self.commit("new file", fixture)
    // As if origin/main held the file: the branch hasn't changed it
    fixture.git(["update-ref", "refs/remotes/origin/main", "HEAD"])
    #expect(Self.build(fixture, warnings: ["Sources/New.swift"]).passed)
    // An incremental build between, which doesn't list it, keeps it on record
    #expect(Self.build(fixture, warnings: []).kept)
    fixture.git(["update-ref", "refs/remotes/origin/main", "main"])
    let build = Self.build(fixture, warnings: ["Sources/New.swift"])
    #expect(build.kept == false)
    #expect(build.output.contains("ignored a warning that counts now"))
    #expect(build.passed == false)
  }

  @Test(arguments: ["all", "changed-and-new"])
  func `a rule tightened after a build under none starts from scratch, once`(rule: String) {
    let fixture = Self.fixture("none")
    fixture.write("Sources/New.swift", "let new = 1\n")
    #expect(Self.build(fixture, warnings: ["Sources/New.swift"]).passed)
    #expect(Self.build(fixture, warnings: []).kept)
    Self.set(rule, fixture)
    #expect(Self.build(fixture, warnings: []).kept == false)
    #expect(Self.build(fixture, warnings: []).kept)
  }

  @Test func `a warning in no file, ignored, starts a build under all from scratch`() {
    let fixture = Self.fixture("changed-and-new")
    #expect(Self.build(fixture, warnings: [""]).passed)
    #expect(Self.build(fixture, warnings: []).kept)
    Self.set("all", fixture)
    #expect(Self.build(fixture, warnings: []).kept == false)
  }

  @Test func `warnings none couldn't read are distrusted by a stricter rule`() {
    let fixture = Self.fixture("none")
    let read = #"cat "$(dirname "$0")/../warnings.json""#
    fixture.fakeTool("xcrun", "exit 1")
    #expect(Self.build(fixture, warnings: []).passed)
    fixture.fakeTool("xcrun", read)
    #expect(Self.build(fixture, warnings: []).kept)
    Self.set("changed-and-new", fixture)
    #expect(Self.build(fixture, warnings: []).kept == false)
    fixture.fakeTool("xcrun", "exit 1")
    #expect(Self.build(fixture, warnings: []).passed == false)
  }
}
