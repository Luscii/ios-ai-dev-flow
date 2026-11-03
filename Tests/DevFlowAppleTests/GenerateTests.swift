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
      sources: ["Tepuy/Sources/**"],
      sources: ["RaceKit/Tests/RaceKitTests/**"],
      sources: ["Watch/Sources/**/*.swift"],
      """,
    )
    fixture.write("Tepuy/Sources/App.swift", "")
    fixture.write("Tepuy/Sources/Views/Race.swift", "")
    fixture.write("Tepuy/Sources/Assets.xcassets/Contents.json", "{}")
    fixture.write("RaceKit/Tests/RaceKitTests/RaceTests.swift", "")
    fixture.write("RaceKit/Sources/RaceKit/Race.swift", "")
    fixture.write("Watch/Sources/WatchApp.swift", "")
    let before = GenerateCommand.globbedSources(fixture.context)

    #expect(
      before
        == """
        RaceKit/Tests/RaceKitTests/RaceTests.swift
        Tepuy/Sources/App.swift
        Tepuy/Sources/Views/Race.swift
        Watch/Sources/WatchApp.swift
        """
    )
    fixture.write("RaceKit/Tests/RaceKitTests/SplitsTests.swift", "")
    #expect(GenerateCommand.globbedSources(fixture.context) != before)
  }
}
