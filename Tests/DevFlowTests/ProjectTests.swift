@testable import DevFlow
import TaskEngine
import Testing

// MARK: - ProjectTests

/// The build names a project's config gives the Apple commands, and Xcode's defaults for a new app when it gives
/// none. Scripts/tests/test-xcode-project.sh runs the commands on them, and test-install.sh prints them with config
struct ProjectTests {
  @Test func `a config with only a name and a bundle id takes Xcode's defaults`() {
    let project = Project(json: ["project": ["name": "Lantern", "bundleID": "com.example.lantern"]])
    #expect(project.appScheme == "Lantern")
    #expect(project.configuration == "Debug")
    #expect(project.testScheme == "Lantern")
    #expect(project.devBundleID == "com.example.lantern")
    #expect(project.appName == "Lantern")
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

  @Test func `an app's own name names the app alone, and an empty one reads as left out`() {
    let project = Project(json: ["project": ["name": "Lantern", "appName": "Lantern Go"]])
    #expect(project.appName == "Lantern Go")
    #expect(project.name == "Lantern")
    #expect(project.workspace == "Lantern.xcworkspace")
    #expect(project.appScheme == "Lantern")
    #expect(project.testSimulator == "Lantern Tests")
    #expect(Project(json: ["project": ["name": "Lantern", "appName": ""]]).appName == "Lantern")
  }

  @Test func `the workspace and the Xcode project are in the config's folder, or at the root without one`() {
    let project = Project(json: ["project": ["name": "Lantern", "folder": "Apps/iOS"]])
    #expect(project.workspace == "Apps/iOS/Lantern.xcworkspace")
    #expect(project.xcodeproj == "Apps/iOS/Lantern.xcodeproj")
    #expect(Project(json: ["project": ["name": "Lantern"]]).workspace == "Lantern.xcworkspace")
  }

  @Test(arguments: ["Apps", "Apps/", "./Apps", "./Apps/"])
  func `a folder's spelling doesn't change it`(folder: String) {
    #expect(Project(json: ["project": ["folder": .string(folder)]]).appFolder == "Apps")
  }

  @Test(arguments: ["", ".", "./"])
  func `a folder that is the root reads as left out`(folder: String) {
    let project = Project(json: ["project": ["name": "Lantern", "folder": .string(folder)]])
    #expect(project.workspace == "Lantern.xcworkspace")
  }
}

// MARK: - BuildWarningsRuleTests

/// build.warnings loosens the warnings gate only for a config that says so in a word the tool knows
struct BuildWarningsRuleTests {
  @Test func `any warning fails a build unless the config gives another rule`() {
    #expect(Project(json: ["project": ["name": "Lantern"]]).buildWarnings == .all)
    #expect(Project(json: ["build": ["warnings": "all"]]).buildWarnings == .all)
    #expect(Project(json: ["build": ["warnings": "changed-and-new"]]).buildWarnings == .changedAndNew)
    #expect(Project(json: ["build": ["warnings": "none"]]).buildWarnings == .none)
  }

  @Test(arguments: [#""changed""#, #""None""#, #""""#, "false", "0", #"["none"]"#])
  func `an unknown value loosens nothing, and doctor reports it`(value: String) {
    let fixture = Fixture()
    fixture.write(Project.configFile, #"{"build": {"warnings": \#(value)}}"#)
    #expect(fixture.context.project.buildWarnings == .all)
    #expect(
      DoctorCommand.configProblems(fixture.context).contains(
        ".dev/config.json's build.warnings is none of all, changed-and-new, none, so any warning fails a build, as with all"
      )
    )
  }

  @Test(arguments: [
    "{}", #"{"build": {"warnings": "all"}}"#, #"{"build": {"warnings": "changed-and-new"}}"#,
    #"{"build": {"warnings": "none"}}"#,
  ])
  func `doctor reports no rule it knows, nor one left out`(config: String) {
    let fixture = Fixture()
    fixture.write(Project.configFile, config)
    #expect(DoctorCommand.configProblems(fixture.context).contains { $0.contains("build.warnings") } == false)
  }
}

// MARK: - RemovedKeyWarningsTests

/// What doctor says of the size keys 7.0.0 removed, which nothing reads: each, with its fix
struct RemovedKeyWarningsTests {
  @Test func `doctor names size.tests to move and the other removed size keys to delete, a null one included`() {
    let fixture = Fixture()
    fixture.write(
      Project.configFile,
      #"{"size": {"target": 300, "limit": 500, "tests": "^TestKit/", "counted": null, "uncounted": [], "snapshots": "^X"}}"#,
    )
    #expect(
      DoctorCommand.removedKeyWarnings(fixture.context) == [
        ".dev/config.json's size.tests is no longer read, so the tests gate takes none of its paths for tests: move it to a top-level tests",
        ".dev/config.json's size.counted is no longer read, since every added line counts: delete it",
        ".dev/config.json's size.uncounted is no longer read, since every added line counts: delete it",
        ".dev/config.json's size.snapshots is no longer read, since every added line counts: delete it",
      ]
    )
  }

  @Test func `a config with only the size's target and limit gets no warning`() {
    let fixture = Fixture()
    fixture.write(Project.configFile, #"{"size": {"target": 600, "limit": 1000}, "tests": "^TestKit/"}"#)
    #expect(DoctorCommand.removedKeyWarnings(fixture.context).isEmpty)
  }
}
