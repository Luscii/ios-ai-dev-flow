@testable import DevFlow
@testable import DevFlowApple
import Foundation
import TaskEngine
import Testing

// MARK: - SimulatorCheckTests

/// The simulator, device, and scheme checks, with listings as long as a Mac with several runtimes and devices
/// prints, and the line looked for first
struct SimulatorCheckTests {
  static let device = "00008140-000A1B2C3D4E5F60"

  static func context() -> (Fixture, Context) {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      case "$*" in
        "simctl list devices"*)
          echo "-- iOS 26.0 --"
          echo "    Tepuy (5C3A1F0E-0000-4000-8000-000000000001) (Booted)"
          for i in $(seq 3000); do echo "    iPhone $i (5C3A1F0E-0000-4000-8000-$(printf '%012d' "$i")) (Shutdown)"; done
          ;;
        "xctrace list devices")
          echo "== Devices =="
          echo "Javier's iPhone (26.0) (\(device))"
          for i in $(seq 3000); do echo "iPhone $i (26.0) ($(printf '%024d' "$i"))"; done
          echo "== Simulators =="
          ;;
        *) echo "unexpected xcrun $*" >&2; exit 1 ;;
      esac
      """,
    )
    fixture.fakeTool(
      "xcodebuild",
      """
      echo "Information about workspace \\"Tepuy\\":"
      echo "    Schemes:"
      echo "        Tepuy Dev"
      for i in $(seq 3000); do echo "        Scheme $i"; done
      """,
    )
    return (fixture, fixture.context)
  }

  @Test func `a simulator listed early in a long list exists, and reads as booted`() {
    let (_, ctx) = Self.context()
    #expect(Simulators.check("Tepuy", ctx))
    #expect(Simulators.waitForBoot("Tepuy", maxWait: 1, ctx))
    #expect(Simulators.udid(of: "Tepuy", ctx) == "5C3A1F0E-0000-4000-8000-000000000001")
  }

  @Test func `the Tepuy simulator is preferred when listed early`() {
    let (_, ctx) = Self.context()
    #expect(Simulators.resolveDefault(ctx) == "Tepuy")
  }

  @Test func `a device listed early is connected, and the first of many is detected`() {
    let (_, ctx) = Self.context()
    #expect(Simulators.resolveDevice(Self.device, ctx) == Self.device)
    #expect(Simulators.resolveDevice(nil, ctx) == Self.device)
  }

  @Test func `a scheme listed early is found`() {
    let (_, ctx) = Self.context()
    #expect(Xcode.checkScheme("Tepuy Dev", ctx))
    #expect(Xcode.checkScheme("Missing", ctx) == false)
  }

  @Test func `a simulator that isn't listed still doesn't exist`() {
    let (_, ctx) = Self.context()
    #expect(Simulators.check("Missing", ctx) == false)
  }

  @Test func `without Tepuy the first iPhone of the newest iOS runtime is chosen`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      echo "-- iOS 26.0 --"
      echo "    iPhone 16 (11111111-1111-4111-8111-111111111111) (Shutdown)"
      echo "-- iOS 27.0 --"
      echo "    iPad Pro (33333333-3333-4333-8333-333333333333) (Shutdown)"
      echo "    iPhone 17 Pro (22222222-2222-4222-8222-222222222222) (Shutdown)"
      echo "    iPhone 17 Pro Max (44444444-4444-4444-8444-444444444444) (Shutdown)"
      echo "-- watchOS 27.0 --"
      echo "    Apple Watch Series 12 (55555555-5555-4555-8555-555555555555) (Shutdown)"
      """,
    )
    #expect(Simulators.resolveDefault(fixture.context) == "iPhone 17 Pro")
  }
}

// MARK: - DerivedDataTests

/// run must launch the app built by this checkout, not one from another worktree's DerivedData folder
struct DerivedDataTests {
  static func derivedDataFolder(_ fixture: Fixture, _ name: String, workspace: String) {
    let folder = "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/\(name)"
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let plist = try? PropertyListSerialization.data(
      fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0,
    )
    FileManager.default.createFile(atPath: "\(folder)/info.plist", contents: plist)
  }

  static func builtApp(_ fixture: Fixture, _ name: String, _ products: String) {
    let app = "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/\(name)/Build/Products/\(products)/Tepuy.app"
    try? FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
  }

  @Test func `another worktree's build is never used, nor one for another configuration`() {
    let fixture = Fixture()
    let other = "\(fixture.root)/other-worktree"
    Self.derivedDataFolder(fixture, "Tepuy-other", workspace: "\(other)/Tepuy.xcworkspace")
    Self.builtApp(fixture, "Tepuy-other", "Dev-Debug-iphonesimulator")
    let ctx = fixture.context
    let messages = Log.Capture()
    Log.$capture.withValue(messages) {
      #expect(Xcode.derivedDataDirectory(ctx, quiet: false) == nil)
      #expect(Xcode.app(named: "Tepuy", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == nil)
    }
    #expect(messages.contains("No DerivedData folder for \(fixture.root)/Tepuy.xcworkspace"))

    Self.derivedDataFolder(fixture, "Tepuy-mine", workspace: "\(fixture.root)/Tepuy.xcworkspace")
    Self.builtApp(fixture, "Tepuy-mine", "Dev-Debug-iphoneos")
    Log.$capture.withValue(messages) {
      #expect(Xcode.app(named: "Tepuy", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == nil)
    }
    #expect(
      messages.contains(
        "App 'Tepuy.app' not found in \(fixture.root)/home/Library/Developer/Xcode/DerivedData/Tepuy-mine"
      )
    )

    Self.builtApp(fixture, "Tepuy-mine", "Dev-Debug-iphonesimulator")
    #expect(
      Xcode.app(named: "Tepuy", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx)
        == "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/Tepuy-mine/Build/Products/Dev-Debug-iphonesimulator/Tepuy.app"
    )
  }
}

// MARK: - PRSizeTests

/// Which changed files count toward a PR's size, and how git's numstat is read
struct PRSizeTests {
  // MARK: Internal

  @Test(arguments: [
    "Kit/Sources/Kit/New.swift", "Scripts/new.sh", "Scripts/hooks/pre-commit", "Scripts/kit-dependencies.txt",
    ".swiftlint.yml", "mise.toml", "App/Info.plist", "Kit/Sources/Kit/Resources/prompt-v1.txt", "AGENTS.md",
    "Docs/development-process.md", ".agents/skills/new-skill/SKILL.md", ".claude/skills/new-skill",
    ".github/pull_request_template.md", "ModelKit/Sources/ModelKit/Models/Schema/Schema_1_4_0.swift",
    ".dev/config.json", ".dev/kit-dependencies.txt",
  ])
  func `logic, infrastructure, prompts, and the development process count`(path: String) {
    #expect(CountedFiles.isCounted(path, project: tepuy))
  }

  @Test(arguments: [
    "Kit/Tests/KitTests/RaceTests.swift", "TepuyWatch/Tests/WatchTests.swift",
    "TestSupportKit/Sources/TestSupportKit/TestModelContainer.swift", "Scripts/tests/test-new.sh",
    "DataKit/Sources/DataKit/Services/DebugSeed/DebugNewRecipe.swift",
    "ModelPreviewKit/Sources/ModelPreviewKit/SampleData.swift",
    "Kit/Sources/Kit/Generated/Mocks.generated.swift",
    "ModelKit/Sources/ModelKit/Models/Schema/WorkoutSession_1_3_0.swift",
    "Kit/Sources/Kit/Resources/de.lproj/Localizable.strings",
    "Kit/Sources/Kit/Resources/de.lproj/Localizable.stringsdict",
    "Kit/Sources/Kit/Resources/Colors.xcassets/Contents.json", "Docs/AppStore/en.txt", "notes.md",
    "Docs/CloudKitSync.md",
  ])
  func `s, demo fixtures, generated files, snapshots, localizations, docs, and assets don't count`(path: String) {
    #expect(CountedFiles.isCounted(path, project: tepuy) == false)
  }

  @Test func `a rename counts only its changed lines, and a binary file none`() {
    let numstat = "300\t0\tKit/New.swift\0" + "1\t0\t\0Kit/Big.swift\0Kit/Moved.swift\0" + "-\t-\tLogo.png\0"
    let counts = PRSizeCommand.parse(numstat).map { "\($0.added) \($0.path)" }
    #expect(counts == ["300 Kit/New.swift", "1 Kit/Moved.swift"])
  }

  // MARK: Private

  /// Tepuy's project, from the suites' config
  private let tepuy: Project = .init(
    json: (try? JSON.read(file: URL(fileURLWithPath: Fixture().root + "/" + Project.configFile))) ?? .null
  )
}

// MARK: - BuildWarningsTests

/// build.sh fails on any warning the build's result bundle holds, with each one's file and line
struct BuildWarningsTests {
  @Test func `each warning reads with its file, its line counted from 1, and its message`() {
    let fixture = Fixture()
    let root = fixture.context.root
    fixture.fakeTool(
      "xcrun",
      """
      echo '{"warningCount": 2, "warnings": [{"message": "attributed was deprecated", "sourceURL": "file://\(root)/LocalizationKit/Date.swift#EndingColumnNumber=21&EndingLineNumber=6&StartingColumnNumber=21&StartingLineNumber=6"}, {"message": "A project-wide warning"}]}'
      """,
    )
    #expect(
      Xcode.warnings(inResults: "build.xcresult", fixture.context) == [
        "LocalizationKit/Date.swift:7: attributed was deprecated", "A project-wide warning",
      ]
    )
  }

  @Test func `a build with no warnings has none to report`() {
    let fixture = Fixture()
    fixture.fakeTool("xcrun", #"echo '{"warningCount": 0, "warnings": []}'"#)
    #expect(Xcode.warnings(inResults: "build.xcresult", fixture.context) == [])
  }

  @Test(arguments: [
    "echo 'xcresulttool: no such bundle' >&2; exit 1", "echo 'not JSON'", #"echo '{"warningCount": 0}'"#,
  ])
  func `a result bundle that can't be read rules no warning out`(xcrun: String) {
    let fixture = Fixture()
    fixture.fakeTool("xcrun", xcrun)
    #expect(Xcode.warnings(inResults: "build.xcresult", fixture.context) == nil)
  }

  @Test(arguments: [#"echo '{"warnings": [{"message": "A warning"}]}'"#, "exit 1"])
  func `a build that succeeds fails on a warning, or on warnings it can't read`(xcrun: String) {
    let fixture = Fixture()
    fixture.fakeTool("xcodebuild", "exit 0")
    fixture.fakeTool("xcrun", xcrun)
    #expect(throws: Exit.self) {
      try Xcode.build(scheme: "Tepuy Dev", configuration: "Dev-Debug", destination: "generic", fixture.context)
    }
  }

  @Test func `a build with no warnings succeeds`() throws {
    let fixture = Fixture()
    fixture.fakeTool("xcodebuild", "exit 0")
    fixture.fakeTool("xcrun", #"echo '{"warnings": []}'"#)
    try Xcode.build(scheme: "Tepuy Dev", configuration: "Dev-Debug", destination: "generic", fixture.context)
  }
}
