import DevFlow
import Foundation

// MARK: - LintCommand

/// lint.sh: SwiftLint in strict mode, with the test code's own rules
public enum LintCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let config = ".swiftlint.yml"
    // Test code gets its own, smaller set of rules.
    let testsConfig = ".swiftlint-tests.yml"
    Log.step("Running SwiftLint...")
    if ctx.fileExists(config) == false {
      Log.warning("No \(config) found, using defaults")
    }
    let start = Date()
    Log.info("Running SwiftLint in strict mode...")
    guard ctx.runTool("swiftlint", ["--config", config, "--strict", "--quiet"]) == 0,
      ctx.runTool("swiftlint", ["--config", testsConfig, "--strict", "--quiet"]) == 0
    else {
      Log.duration("Linting", since: start)
      Log.warning("SwiftLint found violations")
      Log.info("Run './Scripts/format.sh' to automatically fix some issues")
      throw Exit(1)
    }

    Log.duration("Linting", since: start)
    Log.success("Linting complete - no violations found")
  }

  // MARK: Internal

  static let usage = """
    Usage: lint.sh [OPTIONS]

    Lint Swift code using SwiftLint in strict mode

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """
}

// MARK: - FormatCommand

/// format.sh: SwiftFormat and Apple's swift-format, over every Swift file or only the files given
public enum FormatCommand {
  // MARK: Public

  /// Whether format.sh formats this file: the files swiftFiles finds, so the two stay in sync
  public static func isFormatted(_ path: String) -> Bool {
    let normalized = "./" + (path.hasPrefix("./") ? String(path.dropFirst(2)) : path)
    guard normalized.hasSuffix(".swift") else {
      return false
    }

    if excludedFolders.contains(where: { normalized.contains($0) }) {
      return false
    }
    return excludedNames.contains((normalized as NSString).lastPathComponent) == false
  }

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let start = Date()
    // SwiftFormat formats the whole checkout, or only the files given
    var formatPaths = ["."]
    let files: [String]
    if arguments.isEmpty {
      Log.debug("Finding Swift files...")
      files = swiftFiles()
    } else {
      formatPaths = arguments.filter(isFormatted)
      files = formatPaths
    }
    if files.isEmpty {
      Log.warning("No Swift files found to format")
      return
    }
    Log.info("Found \(files.count) Swift files to format")

    if ctx.fileExists(swiftFormatConfig) == false {
      Log.warning("No \(swiftFormatConfig) found, using defaults")
    }
    let formatArguments = formatPaths + ["--config", swiftFormatConfig, "--quiet", "--exclude", excludePatterns]
    // Apple swift-format ships with the Swift toolchain
    guard ctx.capture(["xcrun", "--find", "swift-format"], errorOutput: .discard).succeeded else {
      Log.error("swift-format not found in the Xcode toolchain")
      Log.info("Make sure Xcode Command Line Tools are installed")
      throw Exit(1)
    }

    Log.debug("Using swift-format from the Xcode toolchain")
    var appleArguments = ["xcrun", "swift-format", "format", "--in-place"]
    var appleFailure = "Apple swift-format failed"
    if ctx.fileExists(appleConfig) {
      appleArguments += ["--configuration", appleConfig]
      appleFailure += " - check \(appleConfig)"
    } else {
      Log.warning("No \(appleConfig) found, using defaults")
    }

    // SwiftFormat leaves a long line to swift-format, which wraps it with the closing paren on the last
    // argument's line, and SwiftFormat moves that paren to its own line on the next pass: the pair settles on
    // its second pass, so the files are formatted until a pass changes none of them, in three at most
    let original = hashes(of: files)
    let dates = files.reduce(into: [String: Date]()) { dates, file in
      dates[file] = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    }
    for pass in 1...3 {
      let before = hashes(of: files)
      Log.step("Running SwiftFormat...")
      guard ctx.runTool("swiftformat", formatArguments) == 0 else {
        Log.error("SwiftFormat failed - check your configuration")
        throw Exit(1)
      }

      Log.success("SwiftFormat complete")
      Log.step("Running Apple swift-format...")
      guard ctx.run(appleArguments + files) == 0 else {
        Log.error(appleFailure)
        throw Exit(1)
      }

      Log.success("Apple swift-format complete")
      let changed = hashes(of: files).count(where: { before[$0.key] != $0.value })
      if changed == 0 {
        break
      }
      if pass < 3 {
        Log.info("The formatters changed \(changed) file(s). Formatting again, until a pass changes none")
      } else {
        Log.warning("The formatters still changed \(changed) file(s) on pass \(pass). Run format.sh again")
      }
    }
    // The formatters rewrite a file even when its content ends as it started, so it keeps its date, or Xcode
    // and Scripts/dev rebuild what didn't change
    for (file, hash) in hashes(of: files) where original[file] == hash {
      if let date = dates[file] {
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file)
      }
    }
    Log.duration("Formatting", since: start)
    Log.success("All formatting complete")
  }

  // MARK: Internal

  static let usage = """
    Usage: format.sh [OPTIONS] [FILE...]

    Format Swift code using SwiftFormat and Apple swift-format. With files, formats
    only those, skipping any that format.sh never formats, such as generated code.
    Runs the pair until a pass changes no file, three passes at most, since each
    rewraps what the other wrapped.

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """

  static let swiftFormatConfig = ".swiftformat"
  static let appleConfig = "swift-format.json"
  static let excludePatterns =
    "**/SourceryTemplates/**,**/Generated/**,**/.build/**,**/cli-build/**,**/build/**,**/Project.swift,**/Tuist.swift"
  static let excludedFolders = ["/SourceryTemplates/", "/Generated/", "/.build/", "/cli-build/", "/build/"]
  static let excludedNames = ["Project.swift", "Tuist.swift"]

  /// Every Swift file under the root but the ones never formatted, as ./paths
  static func swiftFiles() -> [String] {
    var files: [String] = []
    guard let enumerator = FileManager.default.enumerator(atPath: ".") else {
      return files
    }

    while let path = enumerator.nextObject() as? String {
      let file = "./\(path)"
      if isFormatted(file) {
        files.append(file)
      }
    }
    return files
  }

  /// Each file's content hash, to tell whether a pass changed it
  static func hashes(of files: [String]) -> [String: String] {
    Dictionary(files.map { ($0, Shell.sha256(of: $0) ?? "") }, uniquingKeysWith: { first, _ in first })
  }
}

// MARK: - SourceryCommand

/// sourcery.sh: Sourcery's mocks for every Kit with a .sourcery.yml, or only the Kits given
public enum SourceryCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let start = Date()
    var packages: [String] = []
    if arguments.isEmpty == false {
      Log.step("Starting Sourcery for \(arguments.joined(separator: " "))...")
      for kit in arguments {
        guard ctx.fileExists("\(kit)/.sourcery.yml") else {
          throw Failure("\(kit) has no .sourcery.yml")
        }

        packages.append(kit)
      }
    } else {
      Log.step("Starting Sourcery for all packages...")
      Log.step("Discovering packages with Sourcery configuration...")
      let entries = ((try? FileManager.default.contentsOfDirectory(atPath: ".")) ?? []).sorted()
      for kit in entries
      where kit.hasSuffix("Kit") && ctx.directoryExists(kit) && ctx.fileExists("\(kit)/.sourcery.yml") {
        packages.append(kit)
        Log.debug("Found Sourcery configuration in \(kit)")
      }
      // A package repository keeps its one package at the root
      if ctx.fileExists("\(ctx.root)/.sourcery.yml") {
        packages.append(".")
        Log.debug("Found Sourcery configuration at the root")
      }
    }
    if packages.isEmpty {
      Log.warning("No packages with .sourcery.yml found")
      return
    }
    Log.info("Found \(packages.count) package(s) with Sourcery configuration")
    for package in packages where runSourcery(for: package, ctx) == false {
      throw Failure("Failed to run Sourcery for \(package)")
    }
    Log.duration("Sourcery", since: start)
    Log.success("All Sourcery operations completed successfully!")
  }

  // MARK: Internal

  static let usage = """
    Usage: sourcery.sh [OPTIONS] [KIT...]

    Run Sourcery code generation for all packages, or only the Kits given

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output

    Notes:
      - Auto-discovers packages with .sourcery.yml configuration
    """

  static func runSourcery(for package: String, _ ctx: Context) -> Bool {
    Log.step("Running Sourcery for \(package)...")
    guard ctx.directoryExists(package) else {
      Log.error("Package directory not found: \(package)")
      return false
    }
    guard ctx.fileExists("\(package)/.sourcery.yml") else {
      Log.debug("No .sourcery.yml found in \(package), skipping")
      return true
    }

    let code = ctx.runTool("sourcery", ["--config", ".sourcery.yml"], in: "\(ctx.root)/\(package)")
    guard code == 0 else {
      Log.error("Sourcery failed for \(package) with exit code: \(code)")
      return false
    }

    Log.success("Sourcery completed for \(package)")
    return true
  }
}

// MARK: - SwiftGenCommand

/// swiftgen.sh: SwiftGen's Strings enum for LocalizationKit
public enum SwiftGenCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard ctx.fileExists("\(ctx.root)/LocalizationKit/swiftgen.yml") else {
      Log.info("No LocalizationKit/swiftgen.yml, so SwiftGen is skipped")
      return
    }

    Log.info("Running SwiftGen for LocalizationKit...")
    guard ctx.runTool("swiftgen", ["--config", "swiftgen.yml"], in: "\(ctx.root)/LocalizationKit") == 0 else {
      Log.error("SwiftGen failed")
      throw Exit(1)
    }

    Log.success("SwiftGen completed successfully")
  }

  // MARK: Internal

  static let usage = """
    Usage: swiftgen.sh

    Run SwiftGen code generation for LocalizationKit, which regenerates its Strings enum

    Options:
      -h, --help    Show this help message
    """
}

// MARK: - AnalyzeCommand

/// analyze.sh: SwiftLint's analyzer rules (unused_import, typesafe_array_init) on a clean
/// build. The analyzer needs the compiler invocations of a full build. Xcode passes each target's sources to
/// swiftc through an @<target>.SwiftFileList argument, which SwiftLint doesn't read, so the lists are expanded in
/// the build log first. Without that, the analyzer checks 0 files. An import the analyzer attributes elsewhere
/// goes in `.swiftlint.yml`'s `always_keep_imports`, with the reason.
public enum AnalyzeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    let target = try Simulators.Target.parse(arguments, script: "analyze.sh", usage: usage, ctx)
    let destination = try Simulators.destination(
      useDevice: target.useDevice, deviceID: target.deviceID, simulator: target.simulator, useMac: target.useMac, ctx,
    )
    Log.info("Destination: \(destination)")
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try Xcode.requireContainer(ctx)

    let workDir = NSTemporaryDirectory() + "dev-flow-analyze-\(getpid())"
    try FileManager.default.createDirectory(atPath: workDir, withIntermediateDirectories: true)
    if ctx.debug {
      Log.debug("Keeping build logs in \(workDir)")
    }
    // The logs go with the command however it ends, an interruption included
    let cleanup = Interrupts.shared.push {
      if ctx.debug == false {
        try? FileManager.default.removeItem(atPath: workDir)
      }
    }
    defer {
      Interrupts.shared.pop(cleanup)
      if ctx.debug == false {
        try? FileManager.default.removeItem(atPath: workDir)
      }
    }

    Log.step("Clean-building \(Xcode.appScheme(ctx)) (\(ctx.project.configuration)) for the analyzer...")
    var start = Date()
    // The raw log, not xcbeautify's: the analyzer reads the swiftc command lines.
    let buildLog = "\(workDir)/build.log"
    let build = Shell.logged(
      ["xcodebuild"] + Xcode.containerOptions(ctx) + [
        "-scheme", Xcode.appScheme(ctx), "-configuration", ctx.project.configuration, "-destination", destination,
        "clean", "build",
      ],
      in: ctx.root, environment: ctx.environment, to: buildLog,
    )
    // The log runs to tens of megabytes, so it's read a line at a time, as awk read it
    guard build == 0 else {
      var shown = 0
      try forEachLine(of: buildLog) { line in
        if shown < 20, line.contains("error:") {
          Log.write(line)
          shown += 1
        }
      }
      Log.error("Build failed; the analyzer needs a successful build")
      throw Exit(1)
    }

    Log.duration("Build", since: start)

    // Each @<path>.SwiftFileList argument on a swiftc line becomes the paths it lists, while the build's
    // DerivedData still holds the lists.
    let expandedLog = "\(workDir)/build-expanded.log"
    FileManager.default.createFile(atPath: expandedLog, contents: nil)
    guard let expanded = FileHandle(forWritingAtPath: expandedLog) else {
      throw Failure("Couldn't write \(expandedLog)")
    }

    defer { try? expanded.close() }
    try forEachLine(of: buildLog) { line in
      try expanded.write(contentsOf: Data((expand(Substring(line)) + "\n").utf8))
    }

    Log.step("Running SwiftLint analyzer rules...")
    start = Date()
    let analyzeArguments = [
      "analyze", "--config", ".swiftlint.yml", "--strict", "--quiet", "--compiler-log-path",
      "\(workDir)/build-expanded.log",
    ]
    guard ctx.runTool("swiftlint", analyzeArguments) == 0 else {
      Log.duration("Analysis", since: start)
      Log.error(
        "Analyzer found violations: delete the unused import, or add its module to always_keep_imports in .swiftlint.yml with the reason"
      )
      throw Exit(1)
    }

    Log.duration("Analysis", since: start)
    Log.success("Analyzer found no violations")
  }

  // MARK: Internal

  static let usage = """
    Usage: analyze.sh [OPTIONS]

    Clean-build the app and run SwiftLint's analyzer rules on it (strict: any finding fails)

    Options:
      -h, --help               Show this help message
      -d, --device [UUID]      Build for a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Build for a specific simulator
      -m, --mac                Build for the Mac, the default for a Mac-only app

    Environment:
      DEBUG=1                  Enable verbose output and keep the build log
    """

  /// A swiftc line with its @....SwiftFileList arguments replaced by the files they list, escaped for the shell
  /// Reads a text file a line at a time, each without its newline
  static func forEachLine(of path: String, _ body: (String) throws -> Void) throws {
    guard let file = fopen(path, "r") else {
      throw Failure("Couldn't read \(path)")
    }

    defer { fclose(file) }
    var buffer: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer { free(buffer) }
    while getline(&buffer, &capacity, file) > 0, let buffer {
      var line = String(cString: buffer)
      if line.hasSuffix("\n") {
        line.removeLast()
      }
      try body(line)
    }
  }

  static func expand(_ line: Substring) -> String {
    guard line.contains("bin/swiftc ") else {
      return String(line)
    }

    return line.split(whereSeparator: { $0 == " " || $0 == "\t" })
      .lazy
      .map { word -> String in
        guard word.hasPrefix("@"), word.hasSuffix(".SwiftFileList"),
          let listed = try? String(contentsOfFile: String(word.dropFirst()), encoding: .utf8)
        else {
          return String(word)
        }

        let paths = listed.split(separator: "\n").map { $0.replacing(" ", with: "\\ ") }
        return paths.isEmpty ? String(word) : paths.joined(separator: " ")
      }
      .joined(separator: " ")
  }
}
