@testable import DevFlow
import TaskEngine
import Testing

/// The build names a project's config gives the Apple commands, and Xcode's defaults for a new app when it gives
/// none. Scripts/tests/test-xcode-project.sh runs the commands on them, and test-install.sh prints them with config
struct ProjectTests {
  @Test func `a config without the fork's options keeps upstream's behavior`() {
    let project = Project(json: ["project": ["name": "Lantern"], "size": ["target": 200]])
    #expect(project.sizeCommand == nil)
    #expect(project.prDraft == false)
    #expect(project.prTitle == nil)
    #expect(project.prViewed)
    #expect(project.prLocalReport == false)
    #expect(project.prAttribution == [])
    #expect(project.prNoTrace == false)
  }

  @Test func `the fork's options are read from size.command and pr`() {
    let project = Project(
      json: [
        "size": ["command": "./Scripts/ci-size.sh"],
        "pr": [
          "draft": true, "title": "^feat", "viewed": false, "report": "local", "attribution": ["generated with"],
          "noTrace": true,
        ],
      ]
    )
    #expect(project.sizeCommand == "./Scripts/ci-size.sh")
    #expect(project.prDraft)
    #expect(project.prTitle == "^feat")
    #expect(project.prViewed == false)
    #expect(project.prLocalReport)
    #expect(project.prAttribution == ["generated with"])
    #expect(project.prNoTrace)
  }

  @Test func `a config without the private layer's options installs as upstream does`() {
    let project = Project(json: ["project": ["name": "Lantern"]])
    #expect(project.installPrivate == false)
    #expect(project.installHooks == nil)
    #expect(project.installSkipSkills == [])
    #expect(project.worktreeGenerate == nil)
  }

  @Test func `the private layer's options are read from install and worktree`() {
    let project = Project(
      json: [
        "install": ["private": true, "hooks": "hooks", "skipSkills": ["writing-spec", "roadmap"]],
        "worktree": ["generate": "./Scripts/generate.sh"],
      ]
    )
    #expect(project.installPrivate)
    #expect(project.installHooks == "hooks")
    #expect(project.installSkipSkills == ["writing-spec", "roadmap"])
    #expect(project.worktreeGenerate == "./Scripts/generate.sh")
  }

  @Test func `an empty hooks folder or generate command is none`() {
    let project = Project(json: ["install": ["hooks": ""], "worktree": ["generate": ""]])
    #expect(project.installHooks == nil)
    #expect(project.worktreeGenerate == nil)
  }

  @Test func `an empty command or title is none, and a report other than local goes on the PR`() {
    let project = Project(json: ["size": ["command": ""], "pr": ["title": "", "report": "pr"]])
    #expect(project.sizeCommand == nil)
    #expect(project.prTitle == nil)
    #expect(project.prLocalReport == false)
  }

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
