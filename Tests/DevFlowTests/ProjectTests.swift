@testable import DevFlow
import TaskEngine
import Testing

/// The build names a project's config gives the Apple commands, and Xcode's defaults for a new app when it gives
/// none. Scripts/tests/test-xcode-project.sh runs the commands on them, and test-install.sh prints them with config
struct ProjectTests {
  @Test func `a config with only a name and a bundle id takes Xcode's defaults`() {
    let project = Project(json: ["project": ["name": "Lantern", "bundleID": "com.example.lantern"]])
    #expect(project.appScheme == "Lantern")
    #expect(project.configuration == "Debug")
    #expect(project.testScheme == "Lantern")
    #expect(project.devBundleID == "com.example.lantern")
  }

  @Test func `the config's build names replace the defaults`() {
    let project = Project(
      json: [
        "project": [
          "name": "Lantern", "bundleID": "com.example.lantern", "scheme": "Lantern Dev", "configuration": "Dev-Debug",
          "testScheme": "AllTests", "devBundleID": "com.example.lantern.dev",
        ]
      ]
    )
    #expect(project.appScheme == "Lantern Dev")
    #expect(project.configuration == "Dev-Debug")
    #expect(project.testScheme == "AllTests")
    #expect(project.devBundleID == "com.example.lantern.dev")
  }

  @Test func `a scheme with no test scheme is the one tests run`() {
    let project = Project(json: ["project": ["name": "Lantern", "scheme": "Lantern Dev"]])
    #expect(project.appScheme == "Lantern Dev")
    #expect(project.testScheme == "Lantern Dev")
  }
}
