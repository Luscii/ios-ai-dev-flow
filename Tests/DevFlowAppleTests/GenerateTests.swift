@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// generate's view of the files the manifest's globbed targets take in, which --auto compares with the workspace's
struct GenerateTests {
  @Test func `the sources are every file git lists that exists, whatever glob takes it in, its resources' too`() {
    let fixture = Fixture()
    fixture.write("Project.swift", "sources: [\"\\(kit)/Tests/\\(kit)Tests/**\"],")
    fixture.write("Summit/Sources/App.swift", "")
    fixture.write("Summit/Sources/Assets.xcassets/Contents.json", "{}")
    fixture.write("HikeKit/Tests/HikeKitTests/HikeTests.swift", "")
    fixture.write(".gitignore", "Derived/\n")
    fixture.write("Derived/Bundle.swift", "")
    fixture.repository()
    let before = GenerateCommand.globbedSources(fixture.context)

    #expect(
      before
        == [
          ".dev/config.json", ".gitignore", "HikeKit/Tests/HikeKitTests/HikeTests.swift", "Project.swift",
          "Summit/Sources/App.swift", "Summit/Sources/Assets.xcassets/Contents.json",
        ].joined(separator: "\n")
    )
    // A file added under a glob a helper names by interpolation, before git tracks it
    fixture.write("HikeKit/Tests/HikeKitTests/SplitsTests.swift", "")
    let added = GenerateCommand.globbedSources(fixture.context)
    #expect(added.contains("HikeKit/Tests/HikeKitTests/SplitsTests.swift") && added != before)
    // An edit of a file's contents, which no workspace holds, changes nothing
    fixture.write("Summit/Sources/App.swift", "struct App {}")
    #expect(GenerateCommand.globbedSources(fixture.context) == added)
    // A deletion git doesn't have staged yet counts, and so does the file's restoration
    fixture.remove("Summit/Sources/App.swift")
    #expect(GenerateCommand.globbedSources(fixture.context).contains("Summit/Sources/App.swift") == false)
    fixture.write("Summit/Sources/App.swift", "")
    #expect(GenerateCommand.globbedSources(fixture.context) == added)
    // A resource a glob takes, such as a new localization, counts as a Swift file does
    fixture.write("Summit/Resources/es.lproj/Localizable.strings", "")
    let resource = GenerateCommand.globbedSources(fixture.context)
    #expect(resource.contains("Summit/Resources/es.lproj/Localizable.strings") && resource != added)
  }

  @Test func `the manifests are Tuist's own, its package's and its helpers'`() {
    let fixture = Fixture()
    fixture.write("Tuist/ProjectDescriptionHelpers/Kits.swift", "")

    #expect(
      GenerateCommand.manifests(fixture.context) == [
        "Project.swift", "Tuist.swift", "Workspace.swift", "Tuist/Package.swift",
        "Tuist/ProjectDescriptionHelpers/Kits.swift",
      ]
    )
  }

  @Test func `--auto generates nothing in a package, which has no Project.swift`() throws {
    let fixture = Fixture()
    for tool in ["tuist", "mise"] {
      fixture.fakeTool(tool, "echo \"\(tool) $*\" >> \"\(fixture.root)/calls.log\"")
    }
    try GenerateCommand.run(["--auto"], ctx: fixture.context)

    #expect(fixture.calls.isEmpty)
  }

  @Test func `with a folder in the config, Tuist's manifests are read there, and it runs there`() throws {
    let fixture = Fixture()
    fixture.write(Project.configFile, #"{"project": {"name": "Summit", "folder": "App"}}"#)
    fixture.write("App/Project.swift", "")
    fixture.write("App/Tuist/ProjectDescriptionHelpers/Kits.swift", "")
    fixture.write(".gitignore", "/bin/\n/calls.log\n*.xcworkspace/\n")
    fixture.repository()
    fixture.fakeTool("mise", "echo \"$* in ${PWD##*/}\" >> \"\(fixture.root)/calls.log\"\nmkdir -p Summit.xcworkspace")
    let generate = {
      try Log.$capture.withValue(Log.Capture()) {
        try GenerateCommand.run(["--auto"], ctx: fixture.context)
      }
    }
    try generate()
    #expect(fixture.calls == ["exec -- tuist generate --no-open in App"])
    #expect(GenerateCommand.manifests(fixture.context).contains("Tuist/ProjectDescriptionHelpers/Kits.swift"))
    // The workspace it made there is up to date, until a manifest there is newer
    try generate()
    #expect(fixture.calls.count == 1)
    try FileManager.default.setAttributes(
      [.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: "\(fixture.root)/App/Project.swift",
    )
    try generate()
    #expect(fixture.calls.count == 2)
  }
}
