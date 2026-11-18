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
          echo "    Summit (5C3A1F0E-0000-4000-8000-000000000001) (Booted)"
          for i in $(seq 3000); do echo "    iPhone $i (5C3A1F0E-0000-4000-8000-$(printf '%012d' "$i")) (Shutdown)"; done
          ;;
        "xctrace list devices")
          echo "== Devices =="
          echo "The developer's iPhone (26.0) (\(device))"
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
      echo "Information about workspace \\"Summit\\":"
      echo "    Schemes:"
      echo "        Summit Dev"
      for i in $(seq 3000); do echo "        Scheme $i"; done
      """,
    )
    return (fixture, fixture.context)
  }

  @Test func `a simulator listed early in a long list exists, and reads as booted`() throws {
    let (_, ctx) = Self.context()
    #expect(try Simulators.check("Summit", ctx))
    #expect(try Simulators.running("Summit", ctx) == "5C3A1F0E-0000-4000-8000-000000000001")
    #expect(try Simulators.udid(of: "Summit", ctx) == "5C3A1F0E-0000-4000-8000-000000000001")
  }

  @Test func `the Summit simulator is preferred when listed early`() throws {
    let (_, ctx) = Self.context()
    #expect(try Simulators.resolveDefault(ctx) == "Summit")
  }

  @Test func `a device listed early is connected, and the first of many is detected`() {
    let (_, ctx) = Self.context()
    #expect(Simulators.resolveDevice(Self.device, ctx) == Self.device)
    #expect(Simulators.resolveDevice(nil, ctx) == Self.device)
  }

  @Test func `a device is found by its exact UDID, whatever its name, and never by a part of it or an offline one`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      echo "== Devices =="
      echo "Sam's Mac (89EA46FE-3CEF-59DE-8970-20EB376178FA)"
      echo "Sam's Phone (27.2) (00008150-000A1B2C3D4E5F60)"
      echo ""
      echo "== Devices Offline =="
      echo "Old iPhone (27.2) (00008140-000204A82290801E)"
      """,
    )
    let ctx = fixture.context
    #expect(Simulators.resolveDevice("00008150-000A1B2C3D4E5F60", ctx) == "00008150-000A1B2C3D4E5F60")
    #expect(Simulators.resolveDevice("000A1B2C3D4E5F60", ctx) == nil)
    #expect(Simulators.resolveDevice("Sam's Phone", ctx) == nil)
    #expect(Simulators.resolveDevice("00008140-000204A82290801E", ctx) == nil)
    #expect(Simulators.connectedDevices(ctx).isEmpty)
  }

  @Test func `a scheme listed early is found`() {
    let (_, ctx) = Self.context()
    #expect(Xcode.checkScheme("Summit Dev", ctx))
    #expect(Xcode.checkScheme("Missing", ctx) == false)
  }

  @Test func `a simulator that isn't listed still doesn't exist`() throws {
    let (_, ctx) = Self.context()
    #expect(try Simulators.check("Missing", ctx) == false)
  }

  @Test func `a target or a configuration an Xcode project lists before its schemes isn't a scheme`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcodebuild",
      """
      printf '%s\\n' 'Information about project "Lantern":' '    Targets:' '        Lantern' '        LanternTests' '' \\
        '    Build Configurations:' '        Debug' '        Release' '' '    Schemes:' '        Lantern'
      """,
    )
    let ctx = fixture.context
    #expect(Xcode.checkScheme("Lantern", ctx))
    #expect(Xcode.checkScheme("LanternTests", ctx) == false)
    #expect(Xcode.checkScheme("Release", ctx) == false)
  }

  @Test func `a simctl listing that fails or doesn't answer fails the lookup, naming it, and makes no simulator`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      echo "xcrun $*" >> "\(fixture.root)/calls.log"
      [ ! -e "\(fixture.root)/hangs" ] || exec sleep 30
      echo "CoreSimulatorService connection became invalid" >&2
      exit 1
      """,
    )
    let ctx = fixture.context
    let failed = #expect(throws: Failure.self) { try Simulators.resolveDefault(ctx) }
    #expect(
      failed?.message == "xcrun simctl list devices available failed: CoreSimulatorService connection became invalid"
    )
    fixture.write("hangs", "")
    let hung = #expect(throws: Failure.self) {
      try Simulators.resolveDefault(ctx.with(["DEV_FLOW_SIMCTL_TIMEOUT": "1"]))
    }
    #expect(hung?.message == "xcrun simctl list devices available didn't answer in 1 seconds")
    #expect(fixture.calls.contains { $0.contains("simctl create") } == false)
  }
}

// MARK: - DeviceTypeTests

/// Without its own simulator, or Summit to copy, a checkout falls back on an iPhone of the newest iOS runtime that
/// has one, found by its device type, since a Mac's iPhones may all be named after projects. With no iPhone on the
/// Mac, it creates its own from the newest runtime's newest iPhone type
struct DeviceTypeTests {
  static let iOS26 = "com.apple.CoreSimulator.SimRuntime.iOS-26-0"
  static let iOS27 = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
  static let iOS272 = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"
  /// A runtime made for one device, a foldable, with the general one's version, which simctl lists after it
  static let foldable = "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"
  static let watchOS = "com.apple.CoreSimulator.SimRuntime.watchOS-27-2"

  /// The Mac's runtimes as simctl lists them, oldest first, each with its device types newest first
  static let macRuntimes = """
    {"runtimes": [
      {"identifier": "\(iOS27)", "platform": "iOS", "version": "27.0", "isAvailable": true,
       "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"}]},
      {"identifier": "\(iOS272)", "platform": "iOS", "version": "27.2", "isAvailable": true,
       "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"},
         {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"},
         {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPad-mini-A20-Pro"},
         {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-16GB"}]},
      {"identifier": "\(foldable)", "platform": "iOS", "version": "27.2", "isAvailable": true,
       "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}]},
      {"identifier": "\(watchOS)", "platform": "watchOS", "version": "27.2", "isAvailable": true,
       "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm"}]}
    ]}
    """

  /// A fake simctl listing these simulators, each a runtime, a name and a device type, oldest runtime first, in its
  /// text and its JSON, with the Mac's runtimes. It logs each simulator it creates
  static func fixture(_ simulators: [(runtime: String, name: String, type: String)], runtimes: String = macRuntimes)
    -> Fixture
  {
    let fixture = Fixture()
    var text: [String] = []
    var devices: [String: [[String: String]]] = [:]
    for (index, simulator) in simulators.enumerated() {
      let udid = String(format: "5C3A1F0E-0000-4000-8000-%012ld", index + 1)
      if devices[simulator.runtime] == nil {
        // As simctl heads each runtime's simulators, "-- iOS 27.2 --", the foldable's too
        let parts = simulator.runtime.components(separatedBy: "SimRuntime.").last?.split(separator: "-") ?? []
        text.append("-- \(parts.prefix(1).joined()) \(parts.dropFirst().prefix(2).joined(separator: ".")) --")
      }
      text.append("    \(simulator.name) (\(udid)) (Shutdown)")
      devices[simulator.runtime, default: []].append([
        "name": simulator.name, "udid": udid, "state": "Shutdown",
        "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.\(simulator.type)",
      ])
    }
    let json = (try? JSONSerialization.data(withJSONObject: ["devices": devices])) ?? Data()
    fixture.write("devices.json", String(decoding: json, as: UTF8.self))
    fixture.write("devices.txt", text.joined(separator: "\n") + "\n")
    fixture.write("runtimes.json", runtimes)
    fixture.fakeTool(
      "xcrun",
      """
      case "$*" in
        "simctl list devices"*"--json") cat "\(fixture.root)/devices.json" ;;
        "simctl list devices"*) cat "\(fixture.root)/devices.txt" ;;
        "simctl list runtimes --json") cat "\(fixture.root)/runtimes.json" ;;
        "simctl create "*) echo "$*" >> "\(fixture.root)/calls.log"; echo "5C3A1F0E-0000-4000-8000-0000000000FF" ;;
        *) echo "unexpected xcrun $*" >&2; exit 1 ;;
      esac
      """,
    )
    return fixture
  }

  @Test func `without Summit the first iPhone of the newest iOS runtime is chosen`() throws {
    let fixture = Self.fixture([
      (Self.iOS26, "iPhone 16", "iPhone-16"),
      (Self.iOS27, "iPad Pro", "iPad-Pro-13-inch-M4-8GB"),
      (Self.iOS27, "iPhone 17 Pro", "iPhone-17-Pro"),
      (Self.iOS27, "iPhone 17 Pro Max", "iPhone-17-Pro-Max"),
      (Self.watchOS, "Apple Watch Series 12", "Apple-Watch-Series-12-46mm"),
    ])
    #expect(try Simulators.resolveDefault(fixture.context) == "iPhone 17 Pro")
  }

  @Test func `with only iPhones named after projects, the newest runtime's is found by its device type`() throws {
    // After an iPad of the same runtime, and before the foldable's, whose runtime has the same version
    let fixture = Self.fixture([
      (Self.iOS27, "Harbor", "iPhone-17-Pro"),
      (Self.iOS272, "Quill iPad", "iPad-Pro-13-inch-M5-16GB"),
      (Self.iOS272, "Quill", "iPhone-18-Pro"),
      (Self.foldable, "Fold", "iPhone-Duo"),
      (Self.watchOS, "Quill Watch", "Apple-Watch-Series-12-46mm"),
    ])
    #expect(try Simulators.resolveDefault(fixture.context) == "Quill")
    #expect(fixture.calls.isEmpty)
  }

  @Test func `with no iPhone on the Mac, Summit is created from the newest runtime's newest iPhone type`() throws {
    let fixture = Self.fixture([(Self.watchOS, "Quill Watch", "Apple-Watch-Series-12-46mm")])
    #expect(try Simulators.resolveDefault(fixture.context) == "Summit")
    #expect(
      fixture.calls == ["simctl create Summit com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro \(Self.iOS272)"]
    )
  }

  @Test func `with no iPhone and no iOS runtime to create one from, there's none`() throws {
    let fixture = Self.fixture(
      [(Self.watchOS, "Quill Watch", "Apple-Watch-Series-12-46mm")], runtimes: #"{"runtimes": []}"#,
    )
    #expect(try Simulators.resolveDefault(fixture.context) == nil)
    #expect(fixture.calls.isEmpty)
  }
}

// MARK: - DerivedDataTests

/// run must launch the app built by this checkout, not one from another worktree's DerivedData folder. The
/// checkout's folder is its workspace's, or its Xcode project's when it has no workspace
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
    let app = "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/\(name)/Build/Products/\(products)/Summit.app"
    try? FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
  }

  @Test func `another worktree's build is never used, nor one for another configuration`() {
    let fixture = Fixture()
    try? FileManager.default.createDirectory(
      atPath: "\(fixture.root)/Summit.xcworkspace", withIntermediateDirectories: true,
    )
    let other = "\(fixture.root)/other-worktree"
    Self.derivedDataFolder(fixture, "Summit-other", workspace: "\(other)/Summit.xcworkspace")
    Self.builtApp(fixture, "Summit-other", "Dev-Debug-iphonesimulator")
    let ctx = fixture.context
    let messages = Log.Capture()
    Log.$capture.withValue(messages) {
      #expect(Xcode.derivedDataDirectory(ctx, quiet: false) == nil)
      #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == nil)
    }
    #expect(messages.contains("No DerivedData folder for \(fixture.root)/Summit.xcworkspace"))

    Self.derivedDataFolder(fixture, "Summit-mine", workspace: "\(fixture.root)/Summit.xcworkspace")
    Self.builtApp(fixture, "Summit-mine", "Dev-Debug-iphoneos")
    Log.$capture.withValue(messages) {
      #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == nil)
    }
    #expect(
      messages.contains(
        "App 'Summit.app' not found in this checkout's DerivedData or its build gate's (config=Dev-Debug, sdk=iphonesimulator)"
      )
    )

    Self.builtApp(fixture, "Summit-mine", "Dev-Debug-iphonesimulator")
    #expect(
      Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx)
        == "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/Summit-mine/Build/Products/Dev-Debug-iphonesimulator/Summit.app"
    )
  }

  @Test func `the app run launches is the one built last, the gate's or Xcode's, never an unverified gate's`() throws {
    let fixture = Fixture()
    try FileManager.default.createDirectory(
      atPath: "\(fixture.root)/Summit.xcworkspace", withIntermediateDirectories: true,
    )
    Self.derivedDataFolder(fixture, "Summit-mine", workspace: "\(fixture.root)/Summit.xcworkspace")
    Self.builtApp(fixture, "Summit-mine", "Dev-Debug-iphonesimulator")
    let ctx = fixture.context
    let xcode =
      "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/Summit-mine/Build/Products/Dev-Debug-iphonesimulator/Summit.app"
    let gate = "\(Xcode.gateFolder(ctx))/Build/Products/Dev-Debug-iphonesimulator/Summit.app"
    try FileManager.default.createDirectory(atPath: gate, withIntermediateDirectories: true)
    let dated = { (path: String, age: TimeInterval) in
      try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: path)
    }

    try dated(xcode, 600)
    try dated(gate, 60)
    #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == gate)
    try dated(xcode, 10)
    #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == xcode)
    try dated(gate, 1)
    FileManager.default.createFile(atPath: "\(Xcode.gateFolder(ctx))/\(Xcode.gateMarker)", contents: nil)
    #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphonesimulator", ctx) == xcode)
  }

  @Test func `the Mac launches a copy of the gate's app of its own, and the cleanup deletes the gate's folders`() throws
  {
    let fixture = Fixture()
    let ctx = fixture.context
    let gate = Xcode.gateFolder(ctx)
    // An iPhone app's Mac build, in the gate's folder for the Mac
    let app = "\(Xcode.gateFolder(ctx, sdk: "macosx"))/Build/Products/Debug/Summit.app"
    try FileManager.default.createDirectory(atPath: "\(app)/Contents/MacOS", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: "\(app)/Contents/MacOS/Summit", contents: Data("app".utf8))

    let first = try Xcode.launchCopy(of: app, ctx)
    let second = try Xcode.launchCopy(of: app, ctx)
    #expect(first.hasPrefix("\(gate)-run/") && second.hasPrefix("\(gate)-run/") && first != second)
    #expect(ctx.fileExists("\(first)/Contents/MacOS/Summit") && ctx.fileExists("\(second)/Contents/MacOS/Summit"))
    #expect(
      try Xcode.launchCopy(of: "\(fixture.root)/elsewhere/Summit.app", ctx) == "\(fixture.root)/elsewhere/Summit.app"
    )
    #expect(try Xcode.removeGate(ctx))
    #expect(ctx.directoryExists("\(gate)-macosx") == false && ctx.directoryExists("\(gate)-run") == false)
    #expect(try Xcode.removeGate(ctx) == false)
  }

  @Test func `the gate's own folder keeps the default destination's build, and each other SDK's goes beside it`() throws
  {
    let fixture = Fixture()
    let ctx = fixture.context
    let gate = Xcode.gateFolder(ctx)
    #expect(Xcode.gateFolder(ctx, sdk: "iphonesimulator") == gate)
    #expect(Xcode.gateFolder(ctx, sdk: "iphoneos") == "\(gate)-iphoneos")
    #expect(Xcode.gateFolder(ctx, sdk: "macosx") == "\(gate)-macosx")
    // A device's build is found in its own folder, and the cleanup deletes every SDK's
    let device = "\(gate)-iphoneos/Build/Products/Dev-Debug-iphoneos/Summit.app"
    try FileManager.default.createDirectory(atPath: device, withIntermediateDirectories: true)
    #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", sdk: "iphoneos", ctx) == device)
    #expect(Xcode.app(named: "Summit", configuration: "Dev-Debug", ctx) == nil)
    try FileManager.default.createDirectory(atPath: gate, withIntermediateDirectories: true)
    #expect(try Xcode.removeGate(ctx))
    #expect(ctx.directoryExists(gate) == false && ctx.directoryExists("\(gate)-iphoneos") == false)

    // A Mac-only app's default build is the Mac's, in the gate's own folder, which --products prints
    fixture.write(Project.configFile, #"{"project": {"name": "Lantern", "platforms": ["macos"]}}"#)
    let mac = fixture.context
    #expect(Xcode.gateFolder(mac, sdk: "macosx") == Xcode.gateFolder(mac))
    #expect(Xcode.gateFolder(mac, sdk: "iphonesimulator") == "\(Xcode.gateFolder(mac))-iphonesimulator")
  }

  @Test func `the cleanup deletes the UI test runs' result bundles, kept beside the gate's, with no gate build`() throws
  {
    let fixture = Fixture()
    let ctx = fixture.context
    let bundle = "\(Xcode.testResultsFolder(ctx))/run.xcresult"
    #expect(bundle.hasPrefix("\(Xcode.gateFolder(ctx))-tests/"))
    try FileManager.default.createDirectory(atPath: bundle, withIntermediateDirectories: true)
    #expect(try Xcode.removeGate(ctx))
    #expect(ctx.directoryExists(Xcode.testResultsFolder(ctx)) == false)
  }

  @Test func `the cleanup deletes the other configurations' builds, kept beside the gate's, with no gate build`() throws
  {
    let fixture = Fixture()
    let ctx = fixture.context
    let products = "\(Xcode.configurationsFolder(ctx))/Build/Products/Release-iphonesimulator"
    #expect(products.hasPrefix("\(Xcode.gateFolder(ctx))-configurations/"))
    try FileManager.default.createDirectory(atPath: products, withIntermediateDirectories: true)
    #expect(try Xcode.removeGate(ctx))
    #expect(ctx.directoryExists(Xcode.configurationsFolder(ctx)) == false)
  }

  @Test func `a lock's waiter names each holder that still holds it, and no shared holder that released it`() throws {
    let fixture = Fixture()
    let ctx = fixture.context
    let lock = "\(Xcode.gateFolder(ctx)).lock"
    try Xcode.withGateLock(ctx, shared: true) {
      // A second shared holder takes the lock after the first, and releases it first
      try Xcode.withGateLock(ctx, shared: true) {
        #expect(Xcode.holders(of: lock).components(separatedBy: "; ").count == 2)
      }
      #expect(Xcode.holders(of: lock).hasPrefix(", held by process \(getpid()), "))
      #expect(Xcode.holders(of: lock).contains(";") == false)
      // A record whose process ended, which the system released the lock of, is left out and removed
      let ended = "\(lock).holders/999999-3"
      FileManager.default.createFile(atPath: ended, contents: Data("process 999999".utf8))
      #expect(Xcode.holders(of: lock).contains("999999") == false)
      #expect(FileManager.default.fileExists(atPath: ended) == false)
    }
    #expect(Xcode.holders(of: lock).isEmpty)
  }

  @Test func `the cleanup waits for a gate build that holds the lock, and deletes what it made under it`() throws {
    let fixture = Fixture()
    let ctx = fixture.context
    let gate = Xcode.gateFolder(ctx)
    try FileManager.default.createDirectory(
      atPath: (gate as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    let lock = open("\(gate).lock", O_CREAT | O_RDWR, 0o644)
    #expect(flock(lock, LOCK_EX) == 0)
    // The build makes its folder and a Mac launch's copy only after the cleanup started waiting
    Thread.detachNewThread {
      Thread.sleep(forTimeInterval: 0.5)
      try? FileManager.default.createDirectory(atPath: "\(gate)/Build", withIntermediateDirectories: true)
      try? FileManager.default.createDirectory(atPath: "\(gate)-run/launch", withIntermediateDirectories: true)
      flock(lock, LOCK_UN)
      close(lock)
    }

    #expect(try Xcode.removeGate(ctx))
    #expect(ctx.directoryExists(gate) == false && ctx.directoryExists("\(gate)-run") == false)
  }

  @Test func `a checkout with no workspace runs the app its Xcode project built`() {
    let fixture = Fixture()
    try? FileManager.default.createDirectory(
      atPath: "\(fixture.root)/Summit.xcodeproj", withIntermediateDirectories: true,
    )
    // Xcode keys a project's build by the project's path, as it keys a workspace's by the workspace's
    Self.derivedDataFolder(fixture, "Summit-project", workspace: "\(fixture.root)/Summit.xcodeproj")
    Self.builtApp(fixture, "Summit-project", "Debug-iphonesimulator")
    #expect(
      Xcode.app(named: "Summit", configuration: "Debug", sdk: "iphonesimulator", fixture.context)
        == "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/Summit-project/Build/Products/Debug-iphonesimulator/Summit.app"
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
    ".agents/skills/new-skill/SKILL.md", ".claude/skills/new-skill",
    ".github/pull_request_template.md", "ModelKit/Sources/ModelKit/Models/Schema/Schema_1_4_0.swift",
    ".dev/config.json", ".dev/kit-dependencies.txt",
  ])
  func `logic, infrastructure, prompts, and the development process count`(path: String) {
    #expect(CountedFiles.isCounted(path, project: summit))
  }

  @Test(arguments: [
    "Kit/Tests/KitTests/RaceTests.swift", "SummitWatch/Tests/WatchTests.swift",
    "TestSupportKit/Sources/TestSupportKit/TestModelContainer.swift", "Scripts/tests/test-new.sh",
    "DataKit/Sources/DataKit/Services/DebugSeed/DebugNewRecipe.swift",
    "ModelPreviewKit/Sources/ModelPreviewKit/SampleData.swift",
    "Kit/Sources/Kit/Generated/Mocks.generated.swift",
    "ModelKit/Sources/ModelKit/Models/Schema/WorkoutSession_1_3_0.swift",
    "Kit/Sources/Kit/Resources/de.lproj/Localizable.strings",
    "Kit/Sources/Kit/Resources/de.lproj/Localizable.stringsdict",
    "Kit/Sources/Kit/Resources/Colors.xcassets/Contents.json", "Docs/AppStore/en.txt", "notes.md",
    "Docs/CloudKitSync.md", "Docs/development-process.md", "Skills/process/new-skill/SKILL.md",
  ])
  func `s, demo fixtures, generated files, snapshots, localizations, docs, and assets don't count`(path: String) {
    #expect(CountedFiles.isCounted(path, project: summit) == false)
  }

  @Test func `a project with no size keys counts a test helpers' package, and no text file under Sources`() {
    let plain = Project(json: .null)
    let helper = "TestSupportKit/Sources/TestSupportKit/TestModelContainer.swift"
    #expect(CountedFiles.isCounted(helper, project: plain))
    #expect(CountedFiles.isTest(helper, project: plain) == false)
    #expect(CountedFiles.isCounted("Kit/Sources/Kit/Resources/prompt-v1.txt", project: plain) == false)
  }

  @Test func `a rename counts only its changed lines, with its old path, and a binary file none`() {
    let numstat = "300\t0\tKit/New.swift\0" + "1\t0\t\0Kit/Big.swift\0Kit/Moved.swift\0" + "-\t-\tLogo.png\0"
    let counts = PRSizeCommand.parse(numstat).map { "\($0.added) \($0.old ?? "-") \($0.path)" }
    #expect(counts == ["300 - Kit/New.swift", "1 Kit/Big.swift Kit/Moved.swift"])
  }

  // MARK: Private

  /// Summit's project, from the suites' config
  private let summit: Project = .init(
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
      try Xcode.build(scheme: "Summit Dev", configuration: "Dev-Debug", destination: "generic", fixture.context)
    }
  }

  @Test func `a build with no warnings succeeds`() throws {
    let fixture = Fixture()
    fixture.fakeTool("xcodebuild", "exit 0")
    fixture.fakeTool("xcrun", #"echo '{"warnings": []}'"#)
    try Xcode.build(scheme: "Summit Dev", configuration: "Dev-Debug", destination: "generic", fixture.context)
  }
}

// MARK: - BuildFailureTests

/// build.sh ends a failed build with what its result bundle's errors show it was, which xcodebuild's code doesn't
struct BuildFailureTests {
  static var compile: [String: Any] {
    [
      "message": "Cannot convert value of type 'String' to specified type 'Int'",
      "sourceURL": "file:///Summit/ModelKit/Date.swift#EndingLineNumber=0&StartingColumnNumber=13&StartingLineNumber=0",
    ]
  }

  @Test func `an error in a source file is a compile error, whatever the others are`() {
    let signing: [String: Any] = ["message": #""Summit" requires a provisioning profile."#]
    #expect(Xcode.failure(code: 65, errors: [signing, Self.compile]) == "Build failed (compilation errors)")
  }

  @Test(arguments: [
    #""Summit" requires a provisioning profile. Select a provisioning profile in the Signing & Capabilities editor."#,
    #"Signing for "Summit" requires a development team."#,
    #"Device "iPhone" isn't registered in your developer account."#,
  ])
  func `errors about a provisioning profile, signing or an unregistered device are named as signing`(message: String) {
    // Xcode gives such an error the project's file, with no line
    let errors: [[String: Any]] = [["message": message, "sourceURL": "file:///Summit/Summit.xcodeproj"]]
    #expect(
      Xcode.failure(code: 65, errors: errors)
        == "Build failed (signing): no source failed to compile, and its errors, above, are about signing"
    )
  }

  @Test func `other errors in no source file are counted as that`() {
    let errors: [[String: Any]] = [["message": "Undefined symbol: _main"], ["message": "Linker command failed"]]
    #expect(Xcode.failure(code: 65, errors: errors) == "Build failed: its 2 error(s), above, are in no source file")
  }

  @Test func `xcodebuild's own error, such as a destination it couldn't use, is named whatever the bundle holds`() {
    let line = "Build failed: xcodebuild stopped on its own error, above, such as a destination it couldn't use"
    #expect(Xcode.failure(code: 70, errors: [Self.compile]) == line)
    #expect(Xcode.failure(code: 70, errors: nil) == line)
  }

  @Test func `a build with no errors to read, or another code, names no cause`() {
    #expect(Xcode.failure(code: 65, errors: nil) == "Build failed (exit code: 65)")
    #expect(Xcode.failure(code: 65, errors: []) == "Build failed (exit code: 65)")
    #expect(Xcode.failure(code: 1, errors: [Self.compile]) == "Build failed (exit code: 1)")
  }

  @Test func `the DEBUG line gives a shell each word as the build passed it`() {
    let fixture = Fixture()
    let arguments = [
      "xcodebuild", "-scheme", "Summit Dev", "-configuration", "Debug(Dev)", "-destination",
      "platform=iOS Simulator,name=Someone's iPhone", "PRICE=$HOME & more", "", "a\\b*?", "-derivedDataPath",
      "/tmp/gate-1",
    ]
    let line = Xcode.line(of: arguments)
    #expect(line.hasPrefix("xcodebuild -scheme 'Summit Dev' -configuration 'Debug(Dev)' -destination "))
    #expect(line.hasSuffix(" -derivedDataPath /tmp/gate-1"))
    let read = fixture.context.capture(["bash", "-c", "printf '%s\\n' \(line)"])
    #expect(read.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) == arguments + [""])
  }

  @Test func `a failed build ends with the line its bundle's errors give, and exits as xcodebuild did`() {
    let fixture = Fixture()
    fixture.fakeTool("xcodebuild", "exit 65")
    fixture.fakeTool(
      "xcrun",
      #"""
      [ "$1 $2 $3" = "xcresulttool get build-results" ] || exit 1
      echo '{"warnings": [], "errors": [{"message": "No signing certificate found for the team"}]}'
      """#,
    )
    let messages = Log.Capture()
    Log.$capture.withValue(messages) {
      #expect(throws: Exit.self) {
        try Xcode.build(scheme: "Summit Dev", configuration: "Dev-Debug", destination: "generic", fixture.context)
      }
    }
    #expect(messages.contains("Build failed (signing)"))
  }
}

// MARK: - TestFailuresTests

/// test.sh says why each test failed, from the result bundle its run left in the checkout's DerivedData
struct TestFailuresTests {
  /// The tree as xcresulttool prints it for a Swift Testing test with three issues, one with arguments that
  /// fails for two of them, an XCTest test with two failures, and a test that passed
  static let tree = #"""
    {"devices": [], "testNodes": [{"nodeType": "Test Plan", "name": "Probe-Package", "result": "Failed", "children": [
      {"nodeType": "Unit test bundle", "name": "ProbeTests", "result": "Failed", "children": [
        {"nodeType": "Test Suite", "name": "OldTests", "result": "Failed", "children": [
          {"nodeType": "Test Case", "name": "testTwo()", "nodeIdentifier": "OldTests/testTwo()", "result": "Failed",
           "children": [
            {"nodeType": "Failure Message", "name": "XCTAssertEqual failed: (\"1\") is not equal to (\"2\") - first"},
            {"nodeType": "Failure Message", "name": "XCTAssertEqual failed: (\"1\") is not equal to (\"3\") - second"}]}]},
        {"nodeType": "Test Suite", "name": "ProbeTests", "result": "Failed", "children": [
          {"nodeType": "Test Case", "name": "three issues", "nodeIdentifier": "ProbeTests/`three issues`()",
           "result": "Failed", "children": [
            {"nodeType": "Failure Message", "name": "Issue recorded: first text"},
            {"nodeType": "Failure Message", "name": "Issue recorded: second text"},
            {"nodeType": "Failure Message", "name": "Expectation failed: one == 2\none → 1: third text"}]},
          {"nodeType": "Test Case", "name": "passes()", "nodeIdentifier": "ProbeTests/passes()", "result": "Passed"},
          {"nodeType": "Test Case", "name": "with arguments", "nodeIdentifier": "ProbeTests/`with arguments`(word:)",
           "result": "Failed", "children": [
            {"nodeType": "Arguments", "name": "\"a\"", "result": "Failed", "children": [
              {"nodeType": "Failure Message", "name": "Issue recorded: saw a"},
              {"nodeType": "Failure Message", "name": "Expectation failed: word == \"b\"\nword → \"a\""}]},
            {"nodeType": "Arguments", "name": "\"b\"", "result": "Passed"},
            {"nodeType": "Arguments", "name": "\"c\"", "result": "Failed", "children": [
              {"nodeType": "Failure Message", "name": "Issue recorded: saw c"}]}]}]}]}]}]}
    """#

  /// The summary of the same run, which keeps the first failure of each test
  static let summary = #"""
    {"failedTests": 3, "testFailures": [
      {"testName": "three issues", "testIdentifierString": "ProbeTests/`three issues`()",
       "failureText": "Issue recorded: first text"},
      {"testName": "with arguments", "testIdentifierString": "ProbeTests/`with arguments`(word:)",
       "failureText": "Issue recorded: saw a"},
      {"testName": "testTwo()", "testIdentifierString": "OldTests/testTwo()",
       "failureText": "XCTAssertEqual failed: (\"1\") is not equal to (\"2\") - first"}]}
    """#

  /// The tree of a run with one retry, trimmed from the bundle of a throwaway package's run on Xcode 27.2: a test
  /// that failed twice, one that passed on its retry, and one that passed at once
  static let retries = #"""
    {"testNodes": [{"name": "Probe-Package", "nodeType": "Test Plan", "result": "Failed", "children": [
      {"name": "ProbeTests", "nodeType": "Unit test bundle", "result": "Failed", "children": [
        {"name": "FlowTests", "nodeType": "Test Suite", "result": "Failed", "children": [
          {"name": "testAlwaysFails()", "nodeIdentifier": "FlowTests/testAlwaysFails()", "nodeType": "Test Case",
           "result": "Failed", "children": [
            {"name": "First Run", "nodeIdentifier": "1", "nodeType": "Repetition", "result": "Failed", "children": [
              {"name": "failed - fails every time", "nodeType": "Failure Message"}]},
            {"name": "Retry 1", "nodeIdentifier": "2", "nodeType": "Repetition", "result": "Failed", "children": [
              {"name": "failed - fails every time", "nodeType": "Failure Message"}]}]},
          {"name": "testFlaky()", "nodeIdentifier": "FlowTests/testFlaky()", "nodeType": "Test Case",
           "result": "Passed", "children": [
            {"name": "First Run", "nodeIdentifier": "1", "nodeType": "Repetition", "result": "Failed", "children": [
              {"name": "failed - first try fails", "nodeType": "Failure Message"}]},
            {"name": "Retry 1", "nodeIdentifier": "2", "nodeType": "Repetition", "result": "Passed"}]},
          {"name": "testPasses()", "nodeIdentifier": "FlowTests/testPasses()", "nodeType": "Test Case",
           "result": "Passed"}]}]}]}]}
    """#

  /// A result bundle in a DerivedData folder, the checkout's unless another is named, made at the date given
  @discardableResult
  static func bundle(_ fixture: Fixture, _ name: String, in folder: String = "Summit-mine", made: Date) -> String {
    let path = "\(fixture.root)/home/Library/Developer/Xcode/DerivedData/\(folder)/Logs/Test/\(name)"
    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.creationDate: made], ofItemAtPath: path)
    return path
  }

  /// A fake xcresulttool that prints the bundle's tree of tests and its summary, each from its file when it's there
  static func results(_ fixture: Fixture, tests: String?, summary: String?) {
    tests.map { fixture.write("tests.json", $0) }
    summary.map { fixture.write("summary.json", $0) }
    fixture.fakeTool(
      "xcrun",
      #"[ "$1 $2 $3 $5 $6" = "xcresulttool get test-results --path run.xcresult" ] && cat "$(dirname "$0")/../$4.json""#,
    )
  }

  @Test func `each failed test reads with its failure text, its further lines indented`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      #"""
      [ "$*" = "xcresulttool get test-results summary --path run.xcresult" ] || exit 1
      echo '{"failedTests": 2, "testFailures": [{"testName": "The answer is right", "testIdentifierString": "ProbeTests/`The answer is right`()", "failureText": "Expectation failed: problems.isEmpty\nproblems → [\"first\"]"}, {"testName": "recorded()", "failureText": "Issue recorded: Its own text"}]}'
      """#,
    )
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        "ProbeTests/`The answer is right`(): Expectation failed: problems.isEmpty\n    problems → [\"first\"]",
        "recorded(): Issue recorded: Its own text",
      ]
    )
  }

  @Test func `every issue of a failed test reads, and one of a test with arguments names its argument`() {
    let fixture = Fixture()
    Self.results(fixture, tests: Self.tree, summary: Self.summary)
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        #"OldTests/testTwo(): XCTAssertEqual failed: ("1") is not equal to ("2") - first"#,
        #"OldTests/testTwo(): XCTAssertEqual failed: ("1") is not equal to ("3") - second"#,
        "ProbeTests/`three issues`(): Issue recorded: first text",
        "ProbeTests/`three issues`(): Issue recorded: second text",
        "ProbeTests/`three issues`(): Expectation failed: one == 2\n    one → 1: third text",
        #"ProbeTests/`with arguments`(word:), with "a": Issue recorded: saw a"#,
        "ProbeTests/`with arguments`(word:), with \"a\": Expectation failed: word == \"b\"\n    word → \"a\"",
        #"ProbeTests/`with arguments`(word:), with "c": Issue recorded: saw c"#,
      ]
    )
  }

  @Test func `a tree that can't be read leaves the summary's first failure of each test`() {
    let fixture = Fixture()
    Self.results(fixture, tests: nil, summary: Self.summary)
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        "ProbeTests/`three issues`(): Issue recorded: first text",
        "ProbeTests/`with arguments`(word:): Issue recorded: saw a",
        #"OldTests/testTwo(): XCTAssertEqual failed: ("1") is not equal to ("2") - first"#,
      ]
    )
  }

  @Test func `a failed test the tree has no message for keeps the summary's line, after the tree's`() {
    let fixture = Fixture()
    let tree = #"""
      {"testNodes": [{"nodeType": "Test Suite", "name": "ProbeTests", "result": "Failed", "children": [
        {"nodeType": "Test Case", "name": "crashes()", "nodeIdentifier": "ProbeTests/crashes()", "result": "Failed"},
        {"nodeType": "Test Case", "name": "known()", "nodeIdentifier": "ProbeTests/known()", "result": "Passed",
         "children": [{"nodeType": "Failure Message", "name": "A passed test's message"}]},
        {"nodeType": "Test Case", "name": "fails()", "nodeIdentifier": "ProbeTests/fails()", "result": "Failed",
         "children": [{"nodeType": "Failure Message", "name": "Issue recorded: one"}]}]}]}
      """#
    let summary = #"""
      {"testFailures": [
        {"testIdentifierString": "ProbeTests/crashes()", "failureText": "Crash: the test runner exited"},
        {"testIdentifierString": "ProbeTests/fails()", "failureText": "Issue recorded: one"}]}
      """#
    Self.results(fixture, tests: tree, summary: summary)
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        "ProbeTests/fails(): Issue recorded: one", "ProbeTests/crashes(): Crash: the test runner exited",
      ]
    )
  }

  @Test func `a test that passed only on its retry is named, never one that failed twice or passed at once`() {
    let fixture = Fixture()
    Self.results(fixture, tests: Self.retries, summary: nil)
    #expect(Xcode.retriedTests(inResults: "run.xcresult", fixture.context) == ["FlowTests/testFlaky()"])
    Self.results(fixture, tests: Self.tree, summary: nil)
    #expect(Xcode.retriedTests(inResults: "run.xcresult", fixture.context) == [])
  }

  @Test(arguments: ["exit 1", "echo 'not JSON'", #"echo '{"devices": []}'"#])
  func `a tree that can't be read, or lists no tests, names no retry and says so`(xcrun: String) {
    let fixture = Fixture()
    fixture.fakeTool("xcrun", xcrun)
    #expect(Xcode.retriedTests(inResults: "run.xcresult", fixture.context) == nil)
  }

  @Test func `a test that failed twice reads once for each repetition, after the argument it's of`() {
    let fixture = Fixture()
    let summary = #"""
      {"testFailures": [{"testIdentifierString": "FlowTests/testAlwaysFails()", "failureText": "failed - fails every time"}]}
      """#
    Self.results(fixture, tests: Self.retries, summary: summary)
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        "FlowTests/testAlwaysFails(), First Run: failed - fails every time",
        "FlowTests/testAlwaysFails(), Retry 1: failed - fails every time",
      ]
    )
    let arguments = #"""
      {"testNodes": [{"nodeType": "Test Case", "name": "w", "nodeIdentifier": "T/`w`(word:)", "result": "Failed",
        "children": [{"nodeType": "Arguments", "name": "\"a\"", "result": "Failed", "children": [
          {"nodeType": "Repetition", "name": "Retry 1", "result": "Failed", "children": [
            {"nodeType": "Failure Message", "name": "Issue recorded: saw a"}]}]}]}]}
      """#
    Self.results(fixture, tests: arguments, summary: #"{"testFailures": []}"#)
    #expect(
      Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [
        #"T/`w`(word:), with "a", Retry 1: Issue recorded: saw a"#
      ]
    )
  }

  @Test(arguments: [
    "echo 'xcresulttool: no such bundle' >&2; exit 1", "echo 'not JSON'", #"echo '{"failedTests": 0}'"#,
    #"echo '{"testFailures": []}'"#,
  ])
  func `a run that didn't compile, or a bundle that can't be read, has no failure to list`(xcrun: String) {
    let fixture = Fixture()
    fixture.fakeTool("xcrun", xcrun)
    #expect(Xcode.testFailures(inResults: "run.xcresult", fixture.context) == [])
  }

  @Test func `the run's bundle is the newest made since it started, in this checkout's DerivedData`() {
    let fixture = Fixture()
    try? FileManager.default.createDirectory(
      atPath: "\(fixture.root)/Summit.xcworkspace", withIntermediateDirectories: true,
    )
    let start = Date(timeIntervalSinceNow: -60)
    #expect(Xcode.testResults(since: start, fixture.context) == nil)

    DerivedDataTests.derivedDataFolder(fixture, "Summit-mine", workspace: "\(fixture.root)/Summit.xcworkspace")
    DerivedDataTests.derivedDataFolder(fixture, "Summit-other", workspace: "\(fixture.root)/other/Summit.xcworkspace")
    Self.bundle(fixture, "Test-earlier.xcresult", made: start.addingTimeInterval(-600))
    Self.bundle(fixture, "LogStoreManifest.plist", made: start.addingTimeInterval(50))
    Self.bundle(fixture, "Test-another-checkout.xcresult", in: "Summit-other", made: start.addingTimeInterval(50))
    #expect(Xcode.testResults(since: start, fixture.context) == nil)

    let run = Self.bundle(fixture, "Test-this-run.xcresult", made: start.addingTimeInterval(20))
    #expect(Xcode.testResults(since: start, fixture.context) == run)
    let rerun = Self.bundle(fixture, "Test-a-rerun.xcresult", made: start.addingTimeInterval(40))
    #expect(Xcode.testResults(since: start, fixture.context) == rerun)
  }
}

// MARK: - AuditSimulatorTests

/// The audit of 3.0.0's simulator, device and DerivedData fixes, each reproducing what it found
struct AuditSimulatorTests {
  static func context(_ fixture: Fixture, at root: String) -> Context {
    Context(root: root, scripts: "\(root)/Scripts", callerDirectory: root, environment: fixture.context.environment)
  }

  @Test func `a simulator is its whole name followed by its UDID, never a longer name that starts with it`() {
    let listing = [
      "-- iOS 26.0 --",
      "    Summit race (5C3A1F0E-0000-4000-8000-000000000001) (Shutdown)",
      "    WildSummit race (5C3A1F0E-0000-4000-8000-000000000002) (Shutdown)",
      "    Summit race 2 (5C3A1F0E-0000-4000-8000-000000000003) (Shutdown)",
      "    Summit race (archive) (5C3A1F0E-0000-4000-8000-000000000004) (Shutdown)",
      "    QuickNotes Tests (5C3A1F0E-0000-4000-8000-000000000005) (Booted)",
    ]
    #expect(Simulators.named("Summit race", in: listing)?.udid == "5C3A1F0E-0000-4000-8000-000000000001")
    #expect(Simulators.named("Summit race (archive)", in: listing)?.udid == "5C3A1F0E-0000-4000-8000-000000000004")
    #expect(Simulators.named("Notes Tests", in: listing) == nil)
  }

  @Test func `an offline device is no connected one`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      echo "== Devices =="
      echo "The developer's Mac (26.0) (00000000-0000000000000000)"
      echo "== Devices Offline =="
      echo "The developer's iPhone (26.0) (00008140-000A1B2C3D4E5F60)"
      echo "== Simulators =="
      echo "iPhone 17 (26.0) (5C3A1F0E-0000-4000-8000-000000000001)"
      """,
    )
    #expect(Simulators.connectedDevices(fixture.context).isEmpty)
  }

  @Test func `the newest Watch Series, then its largest case, ranks first`() {
    let types = [
      "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm",
      "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-42mm",
      "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-9-41mm",
    ]
    let newest = types.max {
      SimulatorsCommand.seriesRank($0).lexicographicallyPrecedes(SimulatorsCommand.seriesRank($1))
    }
    #expect(newest == types[0])
  }

  @Test func `the DerivedData lookup finds a name with spaces, a root through a symlink, and a custom location`() throws
  {
    let fixture = Fixture()
    let real = "\(fixture.root)/real"
    fixture.write("real/.dev/config.json", #"{"project": {"name": "My App"}}"#)
    try FileManager.default.createDirectory(atPath: "\(real)/My App.xcworkspace", withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: "\(fixture.root)/link", withDestinationPath: real)
    let custom = "\(fixture.root)/custom-derived-data"
    let preferences = "\(fixture.root)/home/Library/Preferences"
    try FileManager.default.createDirectory(atPath: preferences, withIntermediateDirectories: true)
    try FileManager.default.createFile(
      atPath: "\(preferences)/com.apple.dt.Xcode.plist",
      contents: PropertyListSerialization.data(
        fromPropertyList: ["IDECustomDerivedDataLocation": custom], format: .xml, options: 0,
      ),
    )
    let folder = "\(custom)/My_App-abcdefghij"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try FileManager.default.createFile(
      atPath: "\(folder)/info.plist",
      contents: PropertyListSerialization.data(
        fromPropertyList: ["WorkspacePath": "\(real)/My App.xcworkspace"], format: .xml, options: 0,
      ),
    )

    #expect(Xcode.derivedDataDirectory(Self.context(fixture, at: "\(fixture.root)/link"), quiet: true) == folder)
  }

  @Test func `a project in a subfolder of its repository tells its main checkout from a worktree`() {
    let fixture = Fixture()
    fixture.write("ios/.dev/config.json", #"{"project": {"name": "Summit"}}"#)
    fixture.repository()
    let main = Self.context(fixture, at: "\(fixture.root)/ios")
    #expect(main.isLinkedWorktree == false)
    #expect(Simulators.checkoutName(main) == "Summit")

    fixture.git(["worktree", "add", "-q", "\(fixture.root)/.worktrees/race", "-b", "feat/race"])
    let worktree = Self.context(fixture, at: "\(fixture.root)/.worktrees/race/ios")
    #expect(worktree.isLinkedWorktree)
    #expect(Simulators.checkoutName(worktree) == "Summit race")
  }

  @Test func `a worktree's tests run on a simulator of its own, and the main checkout's on the project's`() {
    let fixture = Fixture()
    fixture.write(".dev/config.json", #"{"project": {"name": "Summit"}}"#)
    fixture.repository()
    #expect(Simulators.testName(fixture.context) == "Summit Tests")

    fixture.git(["worktree", "add", "-q", "\(fixture.root)/.worktrees/race", "-b", "feat/race"])
    #expect(Simulators.testName(Self.context(fixture, at: "\(fixture.root)/.worktrees/race")) == "Summit race Tests")
  }
}
