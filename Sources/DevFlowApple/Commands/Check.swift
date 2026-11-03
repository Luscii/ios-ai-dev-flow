import DevFlow
import Foundation

// MARK: - CheckCommand

/// check.sh: the quality gate, in order: the mise tools, SwiftGen, Sourcery, formatting, linting, the Kit
/// dependency rules, the process scripts' tests when anything under Scripts/ changed, and the PR size. main is
/// always formatted and its mocks are current, so it formats only the Swift files changed since the branch left
/// origin/main, and runs Sourcery only for the Kits whose mocked protocols changed. --all does a full pass, and
/// so does a change to mise.toml or a formatter config.
public enum CheckCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    var fullPass = false
    if arguments.first == "--all" {
      fullPass = true
    } else if let first = arguments.first, first.isEmpty == false {
      Log.error("Unknown option: \(first)")
      Log.write("Run 'check.sh --help' for usage")
      throw Exit(1)
    }

    Log.step("Starting code quality checks...")
    let start = Date()

    var changes: ChangedFiles?
    if fullPass == false {
      if let changed = ChangedFiles(ctx) {
        if changed.toolsChanged() {
          Log.info("mise.toml or a formatter config changed, so this is a full pass")
          fullPass = true
        } else {
          Log.info("Checking the changes since origin/main. Run with --all for a full pass.")
          changes = changed
        }
      } else {
        Log.warning("origin/main not found, so this is a full pass")
        fullPass = true
      }
    }

    // The mise-managed tools (no-op when already installed)
    if ctx.which("mise") != nil {
      Log.step("Installing mise tools...")
      if ctx.run(["mise", "install"]) == 0 {
        Log.success("mise tools up to date")
      } else {
        Log.warning("Failed to install mise tools, continuing...")
      }
    } else {
      Log.warning("mise not found - install via: brew install mise")
    }

    Log.step("Running SwiftGen for LocalizationKit...")
    do {
      try SwiftGenCommand.run([], ctx: ctx)
    } catch {
      Log.warning("SwiftGen script skipped")
    }

    // Sourcery for every package, or only the Kits whose mocked protocols changed
    if let changes {
      let kits = changes.kitsWithChangedMocks()
      if kits.isEmpty {
        Log.info("No mocked protocol changed, so Sourcery is skipped")
      } else {
        Log.step("Running Sourcery for the Kits whose mocked protocols changed...")
        do {
          try SourceryCommand.run(kits, ctx: ctx)
        } catch {
          Log.warning("Sourcery script skipped")
        }
      }
    } else {
      Log.step("Running Sourcery for all packages...")
      do {
        try SourceryCommand.run([], ctx: ctx)
      } catch {
        Log.warning("Sourcery script skipped")
      }
    }

    // Formatting, of every Swift file or only the changed ones
    Log.step("Running code formatting...")
    if let changes {
      let files = changes.changedSwiftFiles()
      if files.isEmpty {
        Log.info("No Swift file changed, so formatting is skipped")
      } else {
        try FormatCommand.run(files, ctx: ctx)
      }
    } else {
      try FormatCommand.run([], ctx: ctx)
    }

    Log.step("Running code linting...")
    try LintCommand.run([], ctx: ctx)

    Log.step("Running the Kit dependency check...")
    try KitDepsCommand.run([], ctx: ctx)

    // The process scripts' own tests, when a script, the tool, a test, or the workflow changed
    Log.step("Checking the process scripts...")
    if fullPass || changes?.scriptsChanged() == true {
      try runScriptTests(ctx)
    } else {
      Log.info("Nothing under Scripts/ changed, so the script tests are skipped")
    }

    Log.step("Checking the PR size limit...")
    try PRSizeCommand.run([], ctx: ctx)

    Log.duration("All quality checks", since: start)
    Log.success("All code quality checks completed!")
  }

  // MARK: Internal

  static let usage = """
    Usage: check.sh [OPTIONS]

    Run all code quality checks in sequence. Formatting and Sourcery cover only
    the changes since origin/main: the Swift files changed, and the Kits whose
    mocked protocols changed. A change to mise.toml or a formatter config makes
    it a full pass.

    Options:
      --all         Full pass: format every Swift file, run Sourcery for every Kit
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output

    Checks performed:
      - mise tools install
      - SwiftGen code generation
      - Sourcery code generation
      - Code formatting (SwiftFormat)
      - Code linting (SwiftLint)
      - Kit dependency layers (kit-deps.sh)
      - Process script tests (Scripts/tests/ and the tool's, when anything under Scripts/ changed)
      - PR size limit (pr-size.sh)

    """

  /// The bash suites in Scripts/tests, each in its own environment, and the tool's own Swift tests
  static func runScriptTests(_ ctx: Context) throws {
    let log = NSTemporaryDirectory() + "dev-flow-suite-\(getpid()).log"
    defer { try? FileManager.default.removeItem(atPath: log) }
    // The root and the Scripts folder of this checkout, which a suite's stand-in scripts would take for their
    // own, and a size override given to this gate, which is no part of what the size suite checks
    // Nothing of this run reaches the suites, DEV_FLOW_TOOL least of all: each tests the tool its stand-ins build
    let suiteContext = ctx.with([
      "PROJECT_ROOT": nil, "SCRIPT_DIR": nil, "DEV_FLOW_SCRIPTS": nil, "PR_SIZE_OVERRIDE": nil, "DEV_FLOW_TOOL": nil,
    ])
    var failed: [String] = []
    let tests = "\(ctx.scripts)/tests"
    let suites = ((try? FileManager.default.contentsOfDirectory(atPath: tests)) ?? [])
      .filter { $0.hasPrefix("test-") && $0.hasSuffix(".sh") }
      .sorted()
    for suite in suites {
      let name = String(suite.dropLast(3))
      if logged(["bash", "\(tests)/\(suite)"], suiteContext, to: log) == 0 {
        Log.success("\(name) passed")
      } else {
        Log.write((try? String(contentsOfFile: log, encoding: .utf8)) ?? "")
        Log.error("\(name) failed")
        failed.append(name)
      }
    }
    // The tool's own tests, Swift Testing in the project's Scripts/Tool, or the framework's own package
    let package = ctx.directoryExists("\(ctx.scripts)/Tool/Tests") ? "\(ctx.scripts)/Tool" : ctx.root
    if logged(["swift", "test", "--package-path", package], ctx, to: log) == 0 {
      Log.success("The tool's tests passed")
    } else {
      let lines = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n")
      Log.write(lines.suffix(40).joined(separator: "\n"))
      Log.error("The tool's tests failed")
      failed.append("Tool")
    }
    if failed.isEmpty == false {
      throw Failure("Script tests failed: \(failed.joined(separator: " "))")
    }
  }

  /// A command with both outputs in a log file
  static func logged(_ arguments: [String], _ ctx: Context, to log: String) -> Int32 {
    FileManager.default.createFile(atPath: log, contents: nil)
    guard let handle = FileHandle(forWritingAtPath: log) else {
      return 1
    }

    defer { try? handle.close() }
    return Shell.stream(arguments, in: ctx.root, environment: ctx.environment, output: handle, errorOutput: handle)
  }
}
