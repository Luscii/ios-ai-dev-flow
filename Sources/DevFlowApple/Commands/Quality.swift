import DevFlow
import Foundation

// MARK: - LintCommand

/// lint.sh: SwiftLint in strict mode, with the test code's own rules
public enum LintCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    try Usage.takeNone(arguments, usage)
    let config = ".swiftlint.yml"
    // Test code gets its own, smaller set of rules.
    let testsConfig = ".swiftlint-tests.yml"
    Log.step("Running SwiftLint...")
    // A pass for each config that's there, since SwiftLint refuses a --config naming no file. Without one, its own
    // walk would take in hidden folders and Generated/, so its defaults lint the files format.sh formats
    var passes = [["--config", config, "--strict", "--quiet"]]
    if ctx.fileExists("\(ctx.root)/\(config)") == false {
      Log.warning("No \(config) found, so SwiftLint's defaults lint the files format.sh formats")
      passes = [["--strict", "--quiet"] + FormatCommand.swiftFiles(ctx)]
    }
    if ctx.fileExists("\(ctx.root)/\(testsConfig)") {
      passes.append(["--config", testsConfig, "--strict", "--quiet"])
    }
    let start = Date()
    Log.info("Running SwiftLint in strict mode...")
    guard passes.allSatisfy({ ctx.runTool("swiftlint", $0) == 0 }) else {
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

  /// Whether format.sh formats this file: the files swiftFiles finds, so the two stay in sync. A file in a hidden
  /// folder, read from the root, is no file of this checkout's, as a main checkout's worktrees in .worktrees/ aren't
  public static func isFormatted(_ path: String, _ ctx: Context) -> Bool {
    let relative = ctx.relative(path)
    let normalized = "./" + (relative.hasPrefix("./") ? String(relative.dropFirst(2)) : relative)
    guard normalized.hasSuffix(".swift") else {
      return false
    }

    if excludedFolders.contains(where: { normalized.contains($0) })
      || normalized.split(separator: "/").dropFirst().dropLast().contains(where: { $0.hasPrefix(".") })
    {
      return false
    }
    return tuist(ctx) == false || tuistManifests.contains((normalized as NSString).lastPathComponent) == false
  }

  public static func run(_ arguments: [String], ctx: Context) throws {
    // Files, and no option: one would be taken for a file that isn't Swift, formatting nothing
    try Usage.takeNone(arguments.filter { $0.hasPrefix("-") }, usage)
    let start = Date()
    // SwiftFormat formats the whole checkout, or only the files given
    var formatPaths = ["."]
    let files: [String]
    if arguments.isEmpty {
      Log.debug("Finding Swift files...")
      files = swiftFiles(ctx)
    } else {
      formatPaths = arguments.filter { isFormatted($0, ctx) }
      files = formatPaths
    }
    if files.isEmpty {
      Log.warning("No Swift files found to format")
      return
    }
    Log.info("Found \(files.count) Swift files to format")

    // SwiftFormat refuses a --config naming no file, and a Tuist app's manifests stay out of both formatters
    let configured = ctx.fileExists("\(ctx.root)/\(swiftFormatConfig)")
    if configured == false {
      Log.warning("No \(swiftFormatConfig) found, using defaults")
    }
    let exclude = excludePatterns + (tuist(ctx) ? tuistManifests.map { ",**/\($0)" }.joined() : "")
    let formatArguments =
      formatPaths + (configured ? ["--config", swiftFormatConfig] : []) + ["--quiet", "--exclude", exclude]
    // Apple swift-format ships with the Swift toolchain
    guard ctx.capture(["xcrun", "--find", "swift-format"], errorOutput: .discard).succeeded else {
      Log.error("swift-format not found in the Xcode toolchain")
      Log.info("Make sure Xcode Command Line Tools are installed")
      throw Exit(1)
    }

    Log.debug("Using swift-format from the Xcode toolchain")
    var appleArguments = ["xcrun", "swift-format", "format", "--in-place"]
    var appleFailure = "Apple swift-format failed"
    if ctx.fileExists("\(ctx.root)/\(appleConfig)") {
      appleArguments += ["--configuration", appleConfig]
      appleFailure += " - check \(appleConfig)"
    } else {
      Log.warning("No \(appleConfig) found, using defaults")
    }

    // SwiftFormat leaves a long line to swift-format, which wraps it with the closing paren on the last
    // argument's line, and SwiftFormat moves that paren to its own line on the next pass: the pair settles on
    // its second pass, so the files are formatted until a pass changes none of them, in three at most
    let original = hashes(of: files)
    // Each file as the run found it, to put back when Apple swift-format refuses what SwiftFormat wrote
    let contents = files.reduce(into: [String: Data]()) { $0[$1] = FileManager.default.contents(atPath: $1) }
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
      let written = hashes(of: files).filter { before[$0.key] != $0.value }.keys.sorted()
      Log.step("Running Apple swift-format...")
      guard ctx.run(appleArguments + files) == 0 else {
        // A SwiftFormat rule can write Swift that doesn't parse, which swift-format then refuses, leaving every file
        // SwiftFormat changed in its style: the run puts each file back as it found it, with its date
        for (file, data) in contents where FileManager.default.contents(atPath: file) != data {
          try data.write(to: URL(fileURLWithPath: file))
          if let date = dates[file] {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file)
          }
        }
        Log.error(appleFailure)
        Log.info(
          "Every file is as it was before the run."
            + (written.isEmpty
              ? ""
              : " SwiftFormat had changed \(written.joined(separator: ", ")): swiftformat --lint <file> names the rule that wrote each.")
        )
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
    rewraps what the other wrapped. When Apple swift-format fails, every file is
    put back as the run found it.

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """

  static let swiftFormatConfig = ".swiftformat"
  static let appleConfig = "swift-format.json"
  static let excludePatterns = "**/SourceryTemplates/**,**/Generated/**,**/.build/**,**/build/**"
  static let excludedFolders = ["/SourceryTemplates/", "/Generated/", "/.build/", "/build/"]
  static let tuistManifests = ["Project.swift", "Tuist.swift"]

  /// Whether the checkout is a Tuist app, whose manifests neither formatter formats: a Project.swift in the app's folder, as
  /// generate and kit-deps read it
  static func tuist(_ ctx: Context) -> Bool {
    ctx.fileExists("\(ctx.appRoot)/Project.swift")
  }

  /// Every Swift file of the checkout but the ones never formatted, as ./paths
  static func swiftFiles(_ ctx: Context) -> [String] {
    ctx.visiblePaths().map { "./\($0)" }.filter { isFormatted($0, ctx) }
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
      // Every top-level folder with a configuration, as the incremental pass finds them, not only the Kits
      for kit in entries
      where kit.hasPrefix(".") == false && ctx.directoryExists(kit) && ctx.fileExists("\(kit)/.sourcery.yml") {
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
      Log.info("No .sourcery.yml at the root or in a Kit, so Sourcery is skipped")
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

/// swiftgen.sh: SwiftGen, for each swiftgen.yml at the root or in a top-level folder
public enum SwiftGenCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    try Usage.takeNone(arguments, usage)
    // SwiftGen's convention is a config at the root, and a Kit-based app keeps one in its localization Kit
    let folders = ((try? FileManager.default.contentsOfDirectory(atPath: ctx.root)) ?? []).sorted()
    let configured = (["."] + folders).filter { ctx.fileExists("\(ctx.root)/\($0)/swiftgen.yml") }
    guard configured.isEmpty == false else {
      Log.info("No swiftgen.yml at the root or in a top-level folder, so SwiftGen is skipped")
      return
    }

    for folder in configured {
      let name = folder == "." ? "the root" : folder
      Log.info("Running SwiftGen for \(name)...")
      guard ctx.runTool("swiftgen", ["--config", "swiftgen.yml"], in: "\(ctx.root)/\(folder)") == 0 else {
        Log.error("SwiftGen failed for \(name)")
        throw Exit(1)
      }
    }
    Log.success("SwiftGen completed successfully")
  }

  // MARK: Internal

  static let usage = """
    Usage: swiftgen.sh

    Run SwiftGen for each swiftgen.yml, at the root or in a top-level folder, in its folder

    Options:
      -h, --help    Show this help message
    """
}

// MARK: - AnalyzeCommand

/// analyze.sh: SwiftLint's analyzer rules (unused_import, typesafe_array_init) on a clean
/// build. The analyzer needs the compiler invocations of a full build, which goes into a DerivedData of the
/// command's own, so the checkout's, which test.sh and Xcode's previews build into, stays built. Xcode passes each
/// target's sources to
/// swiftc through an @<target>.SwiftFileList argument, which SwiftLint doesn't read, so the lists are expanded in
/// the build log first. Without that, the analyzer checks 0 files. An import the analyzer attributes elsewhere
/// goes in `.swiftlint.yml`'s `always_keep_imports`, with the reason. --changed analyzes only the branch's changed
/// files, which is short enough for a project's checks, where a full run takes minutes on a large app. It misses an
/// import orphaned in a file the branch doesn't touch, which the full run in local-pipeline.sh still finds.
public enum AnalyzeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    let changedOnly = arguments.contains("--changed")
    let target = try Simulators.Target.parse(
      arguments.filter { $0 != "--changed" }, script: "analyze.sh", usage: usage, ctx,
    )
    // Without its config SwiftLint turns on no analyzer rule, so a clean build would check nothing
    guard ctx.fileExists("\(ctx.root)/.swiftlint.yml") else {
      Log.info("No .swiftlint.yml, which turns on the analyzer rules, so analyze is skipped")
      return
    }

    let changed = changedOnly ? changedFiles(ctx) : nil
    if changed?.isEmpty == true {
      Log.info("No Swift file changed, so analyze is skipped")
      return
    }

    let destination = try Simulators.destination(
      useDevice: target.useDevice, deviceID: target.deviceID, simulator: target.simulator, useMac: target.useMac, ctx,
    )
    Log.info("Destination: \(destination)")
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try Xcode.requireContainer(ctx)

    // A folder no run before this one built into, so its build is a full one
    let workDir = NSTemporaryDirectory() + "dev-flow-analyze-\(UUID().uuidString)"
    let derivedData = "\(workDir)/DerivedData"
    try FileManager.default.createDirectory(atPath: workDir, withIntermediateDirectories: true)
    if ctx.debug {
      Log.debug("Keeping build logs in \(workDir)")
    }
    // The build goes with the command however it ends, an interruption included, since a DerivedData folder is
    // large, and so do the logs, unless DEBUG=1 keeps them
    let removed = ctx.debug ? derivedData : workDir
    let cleanup = Interrupts.shared.push {
      try? FileManager.default.removeItem(atPath: removed)
    }
    defer {
      Interrupts.shared.pop(cleanup)
      try? FileManager.default.removeItem(atPath: removed)
    }

    Log.step(
      "Clean-building \(Xcode.appScheme(ctx)) (\(ctx.project.configuration)) for the analyzer, into a DerivedData of its own..."
    )
    var start = Date()
    // The raw log, not xcbeautify's: the analyzer reads the swiftc command lines.
    let buildLog = "\(workDir)/build.log"
    let build = Shell.logged(
      ["xcodebuild"] + Xcode.containerOptions(ctx) + [
        "-scheme", Xcode.appScheme(ctx), "-configuration", ctx.project.configuration, "-destination", destination,
        "-derivedDataPath", derivedData, "build",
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
    let analyze = ["analyze", "--config", ".swiftlint.yml", "--strict"]
    let compilerLog = ["--compiler-log-path", expandedLog]
    let passed =
      if let changed {
        try analyzeNamed(analyze + ["--force-exclude"] + compilerLog + changed, workDir: workDir, ctx)
      } else {
        // The full pass --changed falls back to says how many files it analyzed too
        ctx.runTool("swiftlint", analyze + (changedOnly ? [] : ["--quiet"]) + compilerLog) == 0
      }
    guard passed else {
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

    Clean-build the app, into a DerivedData folder of the command's own, which it removes, and run SwiftLint's
    analyzer rules on it (strict: any finding fails)

    Options:
      -h, --help               Show this help message
      -d, --device [UUID]      Build for a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Build for a specific simulator
      -m, --mac                Build for the Mac, the default for a Mac-only app
      --changed                Analyze only the Swift files changed since origin/main

    Environment:
      DEBUG=1                  Enable verbose output and keep the build log
    """

  /// The files --changed analyzes, each by its absolute path, or nil for a full pass: with no origin/main to compare
  /// with, or when the pinned SwiftLint or its config changed, which can reach files the branch doesn't touch
  static func changedFiles(_ ctx: Context) -> [String]? {
    guard let changes = ChangedFiles(ctx) else {
      Log.warning("origin/main not found, so this is a full pass")
      return nil
    }

    // From the project's own folder, which can be a subfolder of its repository
    let paths = changes.changedPaths()
    if paths.contains(where: { ["mise.toml", ".swiftlint.yml"].contains($0) }) {
      Log.info("mise.toml or .swiftlint.yml changed, so this is a full pass")
      return nil
    }

    // The folder as git resolves it, since the build log's paths have no symlink left in them to match
    let top = ctx.git(["rev-parse", "--show-toplevel"]) ?? ctx.root
    let prefix = ctx.git(["rev-parse", "--show-prefix"]) ?? ""
    return paths.filter { $0.hasSuffix(".swift") && ctx.fileExists("\(ctx.root)/\($0)") }
      .map { "\(top)/\(prefix)\($0)" }
  }

  /// SwiftLint on files it's given by name, whether it passed. SwiftLint finds a file's compiler arguments by its
  /// absolute path and skips any other without a word, passing, so this run isn't quiet: its last line says how many
  /// files it analyzed. --force-exclude keeps out what the config excludes, as a full run does. When that leaves no
  /// file, SwiftLint exits 1 with an error of its own, which is no failure here.
  static func analyzeNamed(_ arguments: [String], workDir: String, _ ctx: Context) throws -> Bool {
    let path = "\(workDir)/swiftlint-errors.log"
    FileManager.default.createFile(atPath: path, contents: nil)
    guard let errors = FileHandle(forWritingAtPath: path) else {
      throw Failure("Couldn't write \(path)")
    }

    defer { try? errors.close() }
    let status = ctx.runTool("swiftlint", arguments, errorOutput: errors)
    let output = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    if status != 0, output.contains("No lintable files found") {
      Log.info("The config excludes every changed Swift file, so there's nothing to analyze")
      return true
    }

    Log.write(output)
    return status == 0
  }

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

  /// A swiftc line with its @....SwiftFileList arguments replaced by the files they list, escaped for the shell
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
