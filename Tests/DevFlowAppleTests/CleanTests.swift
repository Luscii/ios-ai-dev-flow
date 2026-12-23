@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// clean deletes only what this checkout generated: its DerivedData folder, the workspace and project Tuist
/// generates from its Project.swift, and the Package.resolved files git doesn't track
struct CleanTests {
  /// A checkout of the sample app that pins its packages at the root, with Tuist's Project.swift or with an Xcode
  /// project git tracks, then the files a build leaves that git doesn't track. Its mise and tuist log their calls, so
  /// no clean reaches the caches every checkout shares
  static func checkout(tuist: Bool) -> Fixture {
    let fixture = Fixture()
    fixture.write("Package.resolved", "{}\n")
    fixture.write(tuist ? "Project.swift" : "Summit.xcodeproj/project.pbxproj", "// The app\n")
    fixture.repository()
    for tool in ["mise", "tuist"] {
      fixture.fakeTool(tool, "echo \"\(tool) $*\" >> \"$(dirname \"$0\")/../calls.log\"")
    }
    fixture.write("Summit.xcworkspace/contents.xcworkspacedata", "<Workspace/>\n")
    fixture.write("Vendor/Package.resolved", "{}\n")
    if tuist {
      fixture.write("Summit.xcodeproj/project.pbxproj", "// Generated\n")
    }
    return fixture
  }

  static func clean(_ fixture: Fixture) throws {
    try Log.$capture.withValue(Log.Capture()) {
      try CleanCommand.run([], ctx: fixture.context)
    }
  }

  static func exists(_ fixture: Fixture, _ path: String) -> Bool {
    FileManager.default.fileExists(atPath: "\(fixture.root)/\(path)")
  }

  @Test func `with Project.swift, the generated workspace and project go, and a Package.resolved git tracks stays`()
    throws
  {
    let fixture = Self.checkout(tuist: true)
    try Self.clean(fixture)
    #expect(Self.exists(fixture, "Summit.xcworkspace") == false)
    #expect(Self.exists(fixture, "Summit.xcodeproj") == false)
    #expect(Self.exists(fixture, "Vendor/Package.resolved") == false)
    #expect(Self.exists(fixture, "Package.resolved"))
    #expect(Self.exists(fixture, "Project.swift"))
    // Tuist's caches, which every checkout shares, are the developer's to clear
    #expect(fixture.calls.isEmpty)
  }

  @Test func `with a folder in the config, what Tuist generates there goes, and its manifest stays`() throws {
    let fixture = Fixture()
    fixture.write(Project.configFile, #"{"project": {"name": "Summit", "folder": "App"}}"#)
    fixture.write("App/Project.swift", "// The app\n")
    fixture.repository()
    fixture.write("App/Summit.xcworkspace/contents.xcworkspacedata", "<Workspace/>\n")
    fixture.write("App/Summit.xcodeproj/project.pbxproj", "// Generated\n")
    try Self.clean(fixture)
    #expect(Self.exists(fixture, "App/Summit.xcworkspace") == false)
    #expect(Self.exists(fixture, "App/Summit.xcodeproj") == false)
    #expect(Self.exists(fixture, "App/Project.swift"))
  }

  @Test func `a submodule's files stay, which git asked from the superproject doesn't list`() throws {
    let fixture = Self.checkout(tuist: true)
    fixture.write("Vendor/Lib/.git", "gitdir: ../../.git/modules/Lib\n")
    fixture.write("Vendor/Lib/Package.resolved", "{}")
    try Self.clean(fixture)
    #expect(Self.exists(fixture, "Vendor/Lib/Package.resolved"))
  }

  @Test func `without Project.swift, the project's files stay, tracked or not`() throws {
    let fixture = Self.checkout(tuist: false)
    try Self.clean(fixture)
    #expect(Self.exists(fixture, "Summit.xcodeproj/project.pbxproj"))
    #expect(Self.exists(fixture, "Summit.xcworkspace/contents.xcworkspacedata"))
    #expect(Self.exists(fixture, "Vendor/Package.resolved") == false)
    #expect(Self.exists(fixture, "Package.resolved"))
  }

  @Test func `only the DerivedData folder of this checkout's workspace goes`() throws {
    let fixture = Self.checkout(tuist: false)
    let derivedData = "\(fixture.root)/home/Library/Developer/Xcode/DerivedData"
    DerivedDataTests.derivedDataFolder(fixture, "Summit-mine", workspace: "\(fixture.root)/Summit.xcworkspace")
    DerivedDataTests.derivedDataFolder(
      fixture, "Summit-worktree", workspace: "\(fixture.root)/.worktrees/other/Summit.xcworkspace",
    )
    DerivedDataTests.derivedDataFolder(
      fixture, "Summit-main", workspace: "\((fixture.root as NSString).deletingLastPathComponent)/Summit.xcworkspace",
    )
    try Self.clean(fixture)
    #expect(FileManager.default.fileExists(atPath: "\(derivedData)/Summit-mine") == false)
    #expect(FileManager.default.fileExists(atPath: "\(derivedData)/Summit-worktree"))
    #expect(FileManager.default.fileExists(atPath: "\(derivedData)/Summit-main"))
  }
}
