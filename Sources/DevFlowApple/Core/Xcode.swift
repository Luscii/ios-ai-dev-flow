import CryptoKit
import DevFlow
import Foundation

// MARK: - Xcode

/// The workspace or the Xcode project, its schemes, xcodebuild, and the build products in DerivedData
public enum Xcode {
  // MARK: Public

  public static func workspace(_ ctx: Context) -> String {
    ctx.project.workspace
  }

  public static func appScheme(_ ctx: Context) -> String {
    ctx.project.appScheme
  }

  /// What the scripts build: the workspace, or the Xcode project when there's no workspace, as Xcode opens a
  /// project without one
  public static func container(_ ctx: Context) -> String {
    if ctx.directoryExists("\(ctx.root)/\(ctx.project.workspace)") {
      ctx.project.workspace
    } else {
      ctx.project.xcodeproj
    }
  }

  public static func requireContainer(_ ctx: Context) throws {
    guard ctx.directoryExists("\(ctx.root)/\(container(ctx))") else {
      throw Failure(
        "Neither \(ctx.project.workspace) nor \(ctx.project.xcodeproj) is in this checkout: the scripts build the workspace named after project.name in \(Project.configFile), or the Xcode project when there's no workspace"
      )
    }

    Log.debug("Found \(container(ctx))")
  }

  public static func checkScheme(_ scheme: String, _ ctx: Context) -> Bool {
    // A listing that fails names no scheme, which is never the config misnaming one
    let command = ["xcodebuild"] + containerOptions(ctx) + ["-list"]
    let listing = ctx.capture(command, errorOutput: .capture)
    guard listing.succeeded else {
      let error = listing.stderr.split(separator: "\n").last.map(String.init) ?? "exit \(listing.status)"
      Log.error("\(command.joined(separator: " ")) failed, so the schemes of \(container(ctx)) can't be read: \(error)")
      return false
    }

    // Only the Schemes section, as doctor reads it: an Xcode project lists its targets and configurations first
    let lines = listing.lines.map { $0.trimmingCharacters(in: .whitespaces) }
    let schemes = lines.drop { $0 != "Schemes:" }.dropFirst().prefix { $0.isEmpty == false }
    guard schemes.contains(scheme) else {
      Log.error(
        "Scheme '\(scheme)' not found in \(container(ctx)): project.scheme and project.testScheme in \(Project.configFile) name the schemes the scripts build and test"
      )
      Log.info("Available schemes:")
      for line in schemes {
        Log.write("  \(line)")
      }
      return false
    }

    Log.debug("Found scheme: \(scheme)")
    return true
  }

  public static func requireScheme(_ scheme: String, _ ctx: Context) throws {
    if checkScheme(scheme, ctx) == false {
      throw Exit(1)
    }
  }

  /// run_xcodebuild: builds the scheme, through xcbeautify when it's installed, into the DerivedData folder given,
  /// with its build settings, or into Xcode's own for the checkout, and fails with xcodebuild's code, or on any
  /// warning the gate counts, any unless the config's build.warnings says otherwise. The warnings it ignored, or nil when
  /// they couldn't be read, which only a gate that fails none lets pass
  @discardableResult
  public static func build(
    scheme: String, configuration: String, destination: String, derivedData: String?, settings: [String] = [],
    gate: WarningGate, _ ctx: Context,
  ) throws -> [BuildWarning]? {
    Log.step("Building \(scheme) (\(configuration))...")
    let start = Date()
    let results = "\(NSTemporaryDirectory())dev-flow-build-\(UUID().uuidString).xcresult"
    defer { try? FileManager.default.removeItem(atPath: results) }
    let arguments =
      ["xcodebuild"] + containerOptions(ctx) + [
        "-scheme", scheme, "-configuration", configuration, "-destination", destination, "-resultBundlePath", results,
      ] + (derivedData.map { ["-derivedDataPath", $0] } ?? []) + settings + ["build"]
    Log.debug(line(of: arguments))
    let code: Int32
    if ctx.which("xcbeautify") != nil {
      code = Shell.pipeline(arguments, ["xcbeautify"], environment: ctx.environment)
    } else {
      Log.warning("xcbeautify not found, output will be verbose")
      code = ctx.run(arguments)
    }
    Log.duration("Build", since: start)
    guard code == 0 else {
      Log.error(failure(code: code, errors: issues("errors", inResults: results, ctx)))
      throw Exit(code)
    }

    let found = warnings(inResults: results, ctx)
    if found == nil, gate.rule != .none {
      Log.error("Build failed: its result bundle's warnings couldn't be read, so none can be ruled out")
      throw Exit(1)
    }
    if let found {
      guard gate.report(found) else {
        throw Exit(1)
      }
    } else {
      Log.warning("The result bundle's warnings couldn't be read, so they aren't counted")
    }
    Log.success("Build successful")
    return found
  }

  /// Xcode's DerivedData folder for this checkout's workspace, or its Xcode project when there's no workspace: the
  /// main checkout and each worktree get their own <project>-<hash> folder, whose info.plist names the workspace or
  /// the project it belongs to
  public static func derivedDataDirectory(_ ctx: Context, quiet: Bool = false) -> String? {
    let workspacePath = "\(ctx.root)/\(container(ctx))"
    let derivedData = derivedDataLocation(ctx)
    // Every folder's info.plist, since Xcode writes a name's spaces as _, compared through their symlinks
    let resolved = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    let wanted = resolved(workspacePath)
    let folders = ((try? FileManager.default.contentsOfDirectory(atPath: derivedData)) ?? []).sorted()
    for folder in folders {
      let directory = "\(derivedData)/\(folder)"
      if let data = FileManager.default.contents(atPath: "\(directory)/info.plist"),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        (plist["WorkspacePath"] as? String).map(resolved) == wanted
      {
        return directory
      }
    }
    if quiet == false {
      Log.error("No DerivedData folder for \(workspacePath) in \(derivedData)")
      Log.info("Build this checkout first: ./Scripts/build.sh", to: .stderr)
    }
    return nil
  }

  /// The app this checkout built last: in its DerivedData folder, where Xcode and test.sh build, or in the build
  /// gate's, where build.sh does, whichever was built last. The gate's counts only once its build was verified, so
  /// an unverified or half-written one is never taken. One built before a source of the checkout changed is refused,
  /// naming the file, as none is. Run it under the gate's lock, shared (withGateLock)
  public static func app(named name: String, configuration: String, sdk: String = "iphonesimulator", _ ctx: Context)
    -> String?
  {
    let products = sdk == "macosx" ? configuration : "\(configuration)-\(sdk)"
    var folders = derivedDataDirectory(ctx, quiet: true).map { [$0] } ?? []
    let gate = gateFolder(ctx, sdk: sdk)
    if ctx.fileExists("\(gate)/\(gateMarker)") == false {
      folders.append(gate)
    }
    let found = folders.map { "\($0)/Build/Products/\(products)/\(name).app" }.filter { ctx.directoryExists($0) }
    let option = ["macosx": " --mac", "iphoneos": " --device"][sdk] ?? ""
    guard let path = found.max(by: { built($0) < built($1) }) else {
      Log.error(
        "App '\(name).app' not found in this checkout's DerivedData or its build gate's (config=\(configuration), sdk=\(sdk))"
      )
      Log.info("Build it first: ./Scripts/build.sh\(option)", to: .stderr)
      return nil
    }

    if let stale = stale("\(name).app", built: built(path), ctx) {
      Log.error(stale)
      Log.info("Build it first: ./Scripts/build.sh\(option)", to: .stderr)
      return nil
    }

    Log.debug("Found app: \(path)", to: .stderr)
    return path
  }

  /// The app's bundle identifier, from its Info.plist, with a warning when it isn't the one expected
  public static func bundleIdentifier(of appPath: String, expected: String) -> String? {
    Log.step("Reading bundle identifier...", to: .stderr)
    guard let data = FileManager.default.contents(atPath: "\(appPath)/Info.plist"),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let identifier = plist["CFBundleIdentifier"] as? String, identifier.isEmpty == false
    else {
      Log.error("Could not read bundle identifier from \(appPath)/Info.plist")
      return nil
    }

    if expected.isEmpty == false, identifier != expected {
      Log.warning("Bundle ID mismatch: using \(identifier) instead of \(expected)", to: .stderr)
    }
    Log.info("Bundle ID: \(identifier)", to: .stderr)
    return identifier
  }

  // MARK: Internal

  /// The marker a gate build leaves in its folder until it passes the warnings gate: a folder with it is deleted first
  static let gateMarker = ".dev-flow-gate-unverified"
  /// The file a gate build that passed leaves in its folder, dated at its end, which dates the folder's app: a
  /// build with nothing to rebuild writes no bundle
  static let gateVerified = ".dev-flow-gate-verified"

  /// The script this process runs, with its arguments, as "test.sh --ui"
  static var caller: String {
    let script = CommandLine.arguments.dropFirst().first.map { "\($0).sh" } ?? "dev"
    return ([script] + CommandLine.arguments.dropFirst(2)).joined(separator: " ")
  }

  /// Where Xcode keeps DerivedData: the custom location its settings name, IDECustomDerivedDataLocation, read
  /// from this user's preferences under HOME, or its default
  static func derivedDataLocation(_ ctx: Context) -> String {
    let preferences = "\(ctx.home)/Library/Preferences/com.apple.dt.Xcode.plist"
    if let data = FileManager.default.contents(atPath: preferences),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let custom = plist["IDECustomDerivedDataLocation"] as? String, custom.isEmpty == false
    {
      return custom.hasPrefix("~/") ? ctx.home + custom.dropFirst() : custom
    }
    return "\(ctx.home)/Library/Developer/Xcode/DerivedData"
  }

  /// The warnings gate's own DerivedData, one per checkout, by the SHA-256 of its resolved root, outside it.
  /// It holds only the products of gate builds that passed, so a file a gate build doesn't recompile had no warning
  /// when it last compiled, or, under a looser build.warnings, one the folder's record names (WarningGate). Xcode,
  /// test.sh and the previews build into the checkout's own, which the gate's incremental build would otherwise not
  /// see: it lists only the warnings of the files it recompiles
  static func gateFolder(_ ctx: Context) -> String {
    let root = URL(fileURLWithPath: ctx.root).resolvingSymlinksInPath().path
    let digest = SHA256.hash(data: Data(root.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
    let name = ctx.project.name.replacing(" ", with: "_")
    return "\(ctx.home)/Library/Developer/Xcode/DerivedData/dev-flow-gate/\(name)-\(digest)"
  }

  /// The gate's folder for an SDK's builds: its own for the app's default destination's, the Mac's for a Mac-only
  /// app and the simulator's otherwise, which --products prints, and one beside it for each other SDK's, so a build
  /// that fails for a device or the Mac never deletes the default destination's verified one
  static func gateFolder(_ ctx: Context, sdk: String) -> String {
    if sdk == (ctx.project.isMacOnly ? "macosx" : "iphonesimulator") {
      gateFolder(ctx)
    } else {
      "\(gateFolder(ctx))-\(sdk)"
    }
  }

  /// The gate's lock, a file beside its folder, never in it: exclusive for a gate build and the cleanup, shared for
  /// run.sh while it takes an app. The system releases a flock however its process ends
  static func withGateLock<T>(_ ctx: Context, shared: Bool, _ body: () throws -> T) throws -> T {
    let lock = try hold(
      "\(gateFolder(ctx)).lock", shared: shared, named: "the build gate's lock",
      waiting: "this checkout's other build gate run, build or launch", ctx,
    )
    defer { lock.release() }
    return try body()
  }

  /// A test run's lock on its simulator, by the simulator's name, beside the gates' locks: exclusive, and held
  /// until it's released or the process ends. A run takes it before it finds its simulator, or makes it
  /// on first use, and keeps it until the simulator is shut down again: two runs started together would each make
  /// one, no clone keeps two runs on one simulator apart, and the first to end would shut it down under the other
  /// A script that makes a simulator on first use takes it too, while it does
  static func holdTestLock(
    _ simulator: String, _ ctx: Context, waiting: String = "another test run on this simulator",
  ) throws -> Hold {
    try hold(simulatorLock(simulator, ctx), shared: false, named: "the test simulator's lock", waiting: waiting, ctx)
  }

  /// A boot's lock on its simulator, by its UDID, beside the gates' locks: exclusive, held from the boot through
  /// simctl bootstatus and the margin after a fresh boot, so another script on that simulator goes on only once its
  /// system has started
  static func holdBootLock(_ udid: String, _ ctx: Context) throws -> Hold {
    try hold(
      simulatorLock(udid, kind: "boot-", ctx), shared: false, named: "the simulator's boot lock",
      waiting: "another script's boot of this simulator", ctx,
    )
  }

  /// A simulator's lock file, beside the gates' locks: by its name, or a boot's by its UDID
  static func simulatorLock(_ key: String, kind: String = "", _ ctx: Context) -> String {
    let folder = (gateFolder(ctx) as NSString).deletingLastPathComponent
    let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
    return "\(folder)/simulator-\(kind)\(digest).lock"
  }

  /// Removes a lock's file and its holders' records, once what it locks is going for good, a worktree or a
  /// simulator: a script waiting on one that lives on would hold a file no longer at its path
  static func removeLock(_ path: String) {
    try? FileManager.default.removeItem(atPath: path)
    try? FileManager.default.removeItem(atPath: "\(path).holders")
  }

  /// build.sh's build, the warnings gate: into the gate's folder, or the folder given, under the gate's lock,
  /// which the cleanup takes too. A folder a build left unverified (failed on an error or a warning, or interrupted) is
  /// deleted first, as is one whose products hold a warning an earlier build ignored and this one wouldn't, and this
  /// build's marker goes only once it passes
  static func gateBuild(
    scheme: String, configuration: String, destination: String, folder: String? = nil, _ ctx: Context,
  ) throws {
    let gate = folder ?? gateFolder(ctx)
    try withGateLock(ctx, shared: false) {
      let warningGate = try WarningGate(ctx)
      let marker = "\(gate)/\(gateMarker)"
      if ctx.fileExists(marker) {
        Log.info("The build gate's last build wasn't verified clean, so this one starts from scratch")
        try FileManager.default.removeItem(atPath: gate)
      } else if warningGate.distrusts(gate, ctx) {
        Log.info("An earlier build ignored a warning that counts now, so this one starts from scratch")
        try FileManager.default.removeItem(atPath: gate)
      }
      try FileManager.default.createDirectory(atPath: gate, withIntermediateDirectories: true)
      guard FileManager.default.createFile(atPath: marker, contents: nil) else {
        throw Failure("Couldn't write the build gate's marker, \(marker)")
      }

      do {
        let ignored = try build(
          scheme: scheme, configuration: configuration, destination: destination, derivedData: gate,
          settings: ["COMPILER_INDEX_STORE_ENABLE=NO"], gate: warningGate, ctx,
        )
        try warningGate.record(ignored, in: gate, ctx)
      } catch {
        try? FileManager.default.removeItem(atPath: gate)
        throw error
      }
      try FileManager.default.removeItem(atPath: marker)
      guard FileManager.default.createFile(atPath: "\(gate)/\(gateVerified)", contents: nil) else {
        throw Failure("Couldn't write the build gate's date, \(gate)/\(gateVerified)")
      }
    }
  }

  /// The app run.sh launches on the Mac, which runs a bundle in place: the gate's is copied, under the gate's lock,
  /// into a folder of this launch's own, which no other launch touches and only the cleanup deletes
  static func launchCopy(of app: String, _ ctx: Context) throws -> String {
    guard app.hasPrefix("\(gateFolder(ctx, sdk: "macosx"))/") else {
      return app
    }

    let copy = "\(gateFolder(ctx))-run/\(UUID().uuidString)/\((app as NSString).lastPathComponent)"
    try FileManager.default.createDirectory(
      atPath: (copy as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    guard ctx.run(["ditto", app, copy]) == 0 else {
      throw Failure("Couldn't copy the build gate's app to launch it: \(copy)")
    }

    return copy
  }

  /// The DerivedData build.sh --configuration builds another configuration into, beside the gate's, which neither
  /// run.sh nor --products reads. One for every other configuration, since xcodebuild keeps each one's apart there
  static func configurationsFolder(_ ctx: Context) -> String {
    "\(gateFolder(ctx))-configurations"
  }

  /// The checkout's gate folders: each SDK's, the Mac launches' copies, the UI test runs' result bundles and the
  /// other configurations' builds
  static func gateFolders(_ ctx: Context) -> [String] {
    ["iphonesimulator", "iphoneos", "macosx"].map { gateFolder(ctx, sdk: $0) }
      + ["\(gateFolder(ctx))-run", testResultsFolder(ctx), configurationsFolder(ctx)]
  }

  /// Deletes the checkout's gate folders, under the gate's lock, so no build or launch is using them. Whether there
  /// was anything to delete
  @discardableResult
  static func removeGate(_ ctx: Context) throws -> Bool {
    let folders = gateFolders(ctx)
    // No lock and no folder: no gate build, launch or UI test run ever ran here. Otherwise the folders are looked
    // for under the lock, after any build or launch holding it made them
    guard ctx.fileExists("\(gateFolder(ctx)).lock") || folders.contains(where: ctx.directoryExists) else {
      return false
    }

    return try withGateLock(ctx, shared: false) {
      let folders = folders.filter { ctx.directoryExists($0) }
      for folder in folders {
        try FileManager.default.removeItem(atPath: folder)
      }
      return folders.isEmpty == false
    }
  }

  /// When a bundle was built: the latest of its own date and its executable's, plist's and signature's, which a
  /// build rewrites in place without always touching the bundle's folder, and, in a gate's folder, of the last
  /// build that passed, four folders up from the bundle in Build/Products/<configuration>
  static func built(_ app: String) -> Date {
    let name = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
    let paths = [
      app, "\(app)/\(name)", "\(app)/Info.plist", "\(app)/_CodeSignature/CodeResources",
      "\(app)/Contents/MacOS/\(name)",
      "\(app)/Contents/Info.plist", "\(app)/Contents/_CodeSignature/CodeResources",
      "\(app)/../../../../\(gateVerified)",
    ]
    return paths.compactMap(modified).max() ?? .distantPast
  }

  /// When a file last changed, or nil without it
  static func modified(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
  }

  /// The checkout's source that changed last, when that was after the date: of the files git lists, tracked or
  /// untracked and not ignored, less the tests and the Markdown outside a Sources or Resources folder, which build
  /// into no app. Any other file counts, one no target takes too, which the tool can't tell from a resource: a
  /// build.sh that passes dates the gate's app after it. A deleted file has no date, and an ignored one isn't read
  static func changed(since date: Date, _ ctx: Context) -> (path: String, date: Date)? {
    let project = ctx.project
    let bundled = #"/(Sources|Resources)/"#
    return ctx.paths(["ls-files", "-z", "--cached", "--others", "--exclude-standard"])
      .filter { path in
        project.isTest(path) == false
          && (path.hasSuffix(".md") == false || ("/" + path).range(of: bundled, options: .regularExpression) != nil)
      }
      .compactMap { path in modified("\(ctx.root)/\(path)").map { (path: path, date: $0) } }
      .filter { $0.date > date }
      .max { $0.date < $1.date }
  }

  /// The refusal of a build older than the checkout's sources, naming the source and both times, or nil when none
  /// changed after it: run.sh's of the app it would install, and build.sh --products' of the gate's folder
  static func stale(_ build: String, built date: Date, _ ctx: Context) -> String? {
    changed(since: date, ctx).map { source in
      let time = { (date: Date) in date.formatted(date: .numeric, time: .standard) }
      return
        "\(build) was built at \(time(date)), before \(source.path) changed, at \(time(source.date)): an app older than the checkout's sources isn't installed"
    }
  }

  /// xcodebuild's option for what this checkout builds, -workspace or -project, and its file
  static func containerOptions(_ ctx: Context) -> [String] {
    let container = container(ctx)
    return [container.hasSuffix(".xcworkspace") ? "-workspace" : "-project", container]
  }

  /// The warnings a build's result bundle holds, as Xcode's Issue Navigator lists them: each with its file and line,
  /// relative to the checkout, whichever way through a symlink, such as /tmp, the build spelled its path. Nil when the
  /// bundle can't be read
  static func warnings(inResults path: String, _ ctx: Context) -> [BuildWarning]? {
    let root = URL(fileURLWithPath: ctx.root).resolvingSymlinksInPath().path
    return issues("warnings", inResults: path, ctx)?.map { warning in
      let message = warning["message"] as? String ?? ""
      guard let url = (warning["sourceURL"] as? String).flatMap(URLComponents.init(string:)), url.path.isEmpty == false
      else {
        return BuildWarning(path: nil, text: message)
      }

      let source = URL(fileURLWithPath: url.path).resolvingSymlinksInPath().path
      let file = source.hasPrefix("\(root)/") ? String(source.dropFirst(root.count + 1)) : url.path
      // Xcode counts lines from 0
      let line =
        url.fragment?
        .split(separator: "&")
        .first { $0.hasPrefix("StartingLineNumber=") }
        .flatMap { Int($0.dropFirst("StartingLineNumber=".count)) }
        .map { ":\($0 + 1)" } ?? ""
      return BuildWarning(path: file, text: "\(file)\(line): \(message)")
    }
  }

  /// The warnings or the errors of a build's result bundle, as xcresulttool reads them. Nil when the bundle can't
  /// be read
  static func issues(_ kind: String, inResults path: String, _ ctx: Context) -> [[String: Any]]? {
    let output = ctx.capture(["xcrun", "xcresulttool", "get", "build-results", "--path", path], errorOutput: .discard)
    guard output.succeeded, let data = output.stdout.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return nil
    }

    return root[kind] as? [[String: Any]]
  }

  /// A command as a line to paste into a shell, which reads each word as it is: every word goes in single quotes
  /// but one of letters, digits and the few marks no shell reads
  static func line(of arguments: [String]) -> String {
    let words = arguments.map { word in
      let plain = word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.,:=/@%+-".contains($0)) }
      return plain && word.isEmpty == false ? word : "'\(word.replacing("'", with: #"'\''"#))'"
    }
    return words.joined(separator: " ")
  }

  /// A failed build's last line, from its result bundle's errors: xcodebuild's code is 65 for a missing provisioning
  /// profile as for a compile error, and 70 for a destination it can't use. Only an error in a source file has a
  /// line, and with no errors to read, the line names no cause
  static func failure(code: Int32, errors: [[String: Any]]?) -> String {
    if code == 70 {
      return "Build failed: xcodebuild stopped on its own error, above, such as a destination it couldn't use"
    }
    guard code == 65, let errors, errors.isEmpty == false else {
      return "Build failed (exit code: \(code))"
    }

    if errors.contains(where: { ($0["sourceURL"] as? String)?.contains("StartingLineNumber=") == true }) {
      return "Build failed (compilation errors)"
    }
    let signing = ["provisioning profile", "signing", "registered in your developer account"]
    let messages = errors.compactMap { $0["message"] as? String }
    if messages.contains(where: { message in signing.contains { message.localizedCaseInsensitiveContains($0) } }) {
      return "Build failed (signing): no source failed to compile, and its errors, above, are about signing"
    }
    return "Build failed: its \(errors.count) error(s), above, are in no source file"
  }

  /// The result bundle of the test run that started at the date given: the newest one made since in this
  /// checkout's DerivedData, where xcodebuild keeps it and its log names it. By when it was made, since reading
  /// a bundle with xcresulttool modifies it. Nil when the run left none
  static func testResults(since start: Date, _ ctx: Context) -> String? {
    guard let folder = derivedDataDirectory(ctx, quiet: true).map({ "\($0)/Logs/Test" }) else {
      return nil
    }

    let made = { (path: String) in
      (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date ?? .distantPast
    }
    return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
      .filter { $0.hasSuffix(".xcresult") }
      .map { "\(folder)/\($0)" }
      .filter { made($0) >= start }
      .max { made($0) < made($1) }
  }

  /// Where test.sh --ui keeps each run's result bundle, one folder per checkout beside the build gate's, so a run
  /// reads the bundle at the path it gave xcodebuild and never an overlapping run's. removeGate deletes it
  static func testResultsFolder(_ ctx: Context) -> String {
    "\(gateFolder(ctx))-tests"
  }

  /// A part of a result bundle's test results, "tests" or "summary", as xcresulttool reads it. Nil when the bundle
  /// can't be read
  static func testResult(_ part: String, inResults path: String, _ ctx: Context) -> [String: Any]? {
    let output = ctx.capture(
      ["xcrun", "xcresulttool", "get", "test-results", part, "--path", path], errorOutput: .discard,
    )
    guard output.succeeded, let data = output.stdout.data(using: .utf8) else {
      return nil
    }

    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  /// The tests of a run with retries that passed only on a retry: each passed test with a repetition that failed,
  /// as xcodebuild's -retry-tests-on-failure records it, at any depth under it, such as a test plan's
  /// configuration's. Nil when the bundle's tree of tests can't be read
  static func retriedTests(inResults path: String, _ ctx: Context) -> [String]? {
    guard let nodes = testResult("tests", inResults: path, ctx)?["testNodes"] as? [[String: Any]] else {
      return nil
    }

    func failedOnce(_ node: [String: Any]) -> Bool {
      (node["nodeType"] as? String == "Repetition" && node["result"] as? String == "Failed")
        || (node["children"] as? [[String: Any]] ?? []).contains(where: failedOnce)
    }
    func retried(_ node: [String: Any]) -> [String] {
      let children = node["children"] as? [[String: Any]] ?? []
      guard node["nodeType"] as? String == "Test Case" else {
        return children.flatMap(retried)
      }

      let test = node["nodeIdentifier"] as? String ?? node["name"] as? String ?? ""
      return node["result"] as? String == "Passed" && children.contains(where: failedOnce) ? [test] : []
    }
    return nodes.flatMap(retried)
  }

  /// Why each failed test of a result bundle failed, as Xcode's Report navigator says it: the test, then an
  /// expectation that failed or an issue recorded, its further lines indented, once for each one, and for a test
  /// with arguments, with the argument it's of, for a test plan with configurations, the configuration it's of, and
  /// for a run with retries, the repetition it's of. They're read from the bundle's tree of tests, since its summary
  /// keeps only a test's first, and the summary gives the failed tests the tree has no message for, which is every
  /// one when the tree can't be read. Empty when the bundle can't be read
  static func testFailures(inResults path: String, _ ctx: Context) -> [String] {
    var failures: [String] = []
    var told = Set<String>()
    // A failed test's messages are its children, or those of each argument it failed for, or each repetition
    func walk(_ node: [String: Any], test: String?, labels: [String]) {
      let type = node["nodeType"] as? String
      let name = node["name"] as? String ?? ""
      if type == "Failure Message", let test {
        told.insert(test)
        failures.append("\(([test] + labels).joined(separator: ", ")): \(name)".replacing("\n", with: "\n    "))
      }
      guard type != "Test Case" || node["result"] as? String == "Failed" else {
        return
      }

      let label =
        type == "Arguments" ? ["with \(name)"] : ["Repetition", "Test Plan Configuration"].contains(type) ? [name] : []
      for child in node["children"] as? [[String: Any]] ?? [] {
        walk(
          child, test: type == "Test Case" ? node["nodeIdentifier"] as? String ?? name : test, labels: labels + label,
        )
      }
    }
    for node in testResult("tests", inResults: path, ctx)?["testNodes"] as? [[String: Any]] ?? [] {
      walk(node, test: nil, labels: [])
    }
    for failure in testResult("summary", inResults: path, ctx)?["testFailures"] as? [[String: Any]] ?? [] {
      let test = failure["testIdentifierString"] as? String ?? failure["testName"] as? String ?? ""
      if told.contains(test) == false {
        failures.append("\(test): \(failure["failureText"] as? String ?? "")".replacing("\n", with: "\n    "))
      }
    }
    return failures
  }

  /// The holders a lock's records name, as ", held by <holder>; <holder>", each with its process, command and
  /// folder, and since when. A record whose process has ended, which the system released the lock of, is left out
  /// and removed
  static func holders(of path: String) -> String {
    let folder = "\(path).holders"
    let live = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { name in
      guard let pid = Int32(name.prefix { $0 != "-" }), kill(pid, 0) == 0 else {
        try? FileManager.default.removeItem(atPath: "\(folder)/\(name)")
        return String?.none
      }

      return try? String(contentsOfFile: "\(folder)/\(name)", encoding: .utf8).trimmingCharacters(in: .newlines)
    }
    return live.isEmpty ? "" : ", held by \(live.joined(separator: "; "))"
  }

  /// This process as a lock's holder: its process, its script, the checkout it runs in, and since when
  static func holder(_ ctx: Context) -> String {
    "process \(getpid()), \(caller), in \(ctx.root), since \(Date().formatted(date: .omitted, time: .standard))"
  }

  // MARK: Private

  /// Takes a flock on the file, made on first use, saying what it waits for when it's taken, and its holders, each
  /// of which leaves a record of its own beside it once it has the lock, since a shared lock has several
  private static func hold(_ path: String, shared: Bool, named name: String, waiting: String, _ ctx: Context) throws
    -> Hold
  {
    try FileManager.default.createDirectory(atPath: "\(path).holders", withIntermediateDirectories: true)
    let lock = open(path, O_CREAT | O_RDWR, 0o644)
    guard lock >= 0 else {
      throw Failure("Couldn't open \(name), \(path)")
    }

    let mode = shared ? LOCK_SH : LOCK_EX
    if flock(lock, mode | LOCK_NB) != 0 {
      // On stderr, so a command whose stdout a snippet reads, as --products or simulators.sh phone, prints that alone
      Log.info("Waiting for \(waiting) to finish\(holders(of: path))...", to: .stderr)
      guard flock(lock, mode) == 0 else {
        close(lock)
        throw Failure("Couldn't take \(name), \(path)")
      }
    }
    let record = "\(path).holders/\(getpid())-\(lock)"
    FileManager.default.createFile(atPath: record, contents: Data("\(holder(ctx))\n".utf8))
    return Hold(descriptor: lock, record: record)
  }
}

// MARK: - Hold

/// A lock Xcode's hold took: its descriptor, which holds it until it's closed, and its holder's record
struct Hold {
  let descriptor: Int32
  let record: String

  /// Removes the holder's record, then closes the descriptor, which releases the lock
  func release() {
    try? FileManager.default.removeItem(atPath: record)
    close(descriptor)
  }
}
