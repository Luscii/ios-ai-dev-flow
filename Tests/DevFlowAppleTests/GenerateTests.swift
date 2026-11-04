@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// generate's view of the files the manifest's globbed targets take in, which --auto compares with the workspace's
struct GenerateTests {
  @Test func `the globbed sources are the Swift files under each ** glob, and change when one is added`() {
    let fixture = Fixture()
    fixture.write(
      "Project.swift",
      """
      sources: ["Summit/Sources/**"],
      sources: ["RaceKit/Tests/RaceKitTests/**"],
      sources: ["Watch/Sources/**/*.swift"],
      """,
    )
    fixture.write("Summit/Sources/App.swift", "")
    fixture.write("Summit/Sources/Views/Race.swift", "")
    fixture.write("Summit/Sources/Assets.xcassets/Contents.json", "{}")
    fixture.write("RaceKit/Tests/RaceKitTests/RaceTests.swift", "")
    fixture.write("RaceKit/Sources/RaceKit/Race.swift", "")
    fixture.write("Watch/Sources/WatchApp.swift", "")
    let before = GenerateCommand.globbedSources(fixture.context)

    #expect(
      before
        == """
        RaceKit/Tests/RaceKitTests/RaceTests.swift
        Summit/Sources/App.swift
        Summit/Sources/Views/Race.swift
        Watch/Sources/WatchApp.swift
        """
    )
    fixture.write("RaceKit/Tests/RaceKitTests/SplitsTests.swift", "")
    #expect(GenerateCommand.globbedSources(fixture.context) != before)
  }

  @Test func `--auto generates nothing in a package, which has no Project.swift`() throws {
    let fixture = Fixture()
    for tool in ["tuist", "mise"] {
      fixture.fakeTool(tool, "echo \"\(tool) $*\" >> \"\(fixture.root)/calls.log\"")
    }
    try GenerateCommand.run(["--auto"], ctx: fixture.context)

    #expect(fixture.calls.isEmpty)
  }
}
