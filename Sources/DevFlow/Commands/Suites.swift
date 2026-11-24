import Foundation

// MARK: - SuitesCommand

/// suites.sh: the process scripts' own tests, the bash suites in Scripts/tests, each without this run's own variables, and
/// the tool's Swift tests. check runs them when anything under Scripts/ changed; the dev-flow-work repository runs
/// them as one of its checks.
public enum SuitesCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    try Usage.takeNone(arguments, usage)
    try runAll(ctx)
    Log.success("Every suite passed")
  }

  /// The bash suites in Scripts/tests, each without this run's own variables, and the tool's own Swift tests
  public static func runAll(_ ctx: Context) throws {
    // One log per run, since the Swift tests run several at once
    let log = NSTemporaryDirectory() + "dev-flow-suite-\(getpid())-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: log) }
    // The root and the Scripts folder of this checkout, which a suite's stand-in scripts would take for their
    // own, publish's marker given to this gate, which no suite's cases expect, and DEBUG, whose
    // lines no case's expected output has
    // Nothing of this run reaches the suites, DEV_FLOW_TOOL least of all: each tests the tool its stand-ins build
    let suiteContext = ctx.with([
      "DEV_FLOW_ROOT": nil, "SCRIPT_DIR": nil, "DEV_FLOW_SCRIPTS": nil, "DEV_FLOW_TOOL": nil,
      PrePushCommand.marker: nil, "DEBUG": nil,
    ])
    var failed: [String] = []
    let tests = "\(ctx.scripts)/tests"
    let suites = ((try? FileManager.default.contentsOfDirectory(atPath: tests)) ?? [])
      .filter { $0.hasPrefix("test-") && $0.hasSuffix(".sh") }
      .sorted()
    // The framework's suites are its acceptance tests, so a run that finds none there checked nothing
    if ctx.isFramework, suites.isEmpty {
      throw Failure(
        "No suite in \(ctx.relative(tests)), so nothing of the flow was tested: a suite is named test-<area>.sh"
      )
    }
    // In the framework's own checkout, whose suites each run their stand-ins and write in a temp folder of their own,
    // four run at once on the engine built before them, the largest first, so the slowest don't start last, each to
    // its own log, read in order. The engine alone is the checkout's: the bootstrap builds it there and keeps it in
    // the repository's shared cache, for a suite as for any command.
    // A project's run one after another. An engine that doesn't build stops the run, since each suite would
    // fail on its own build of it
    if ctx.isFramework, logged(["\(ctx.scripts)/dev", "engine"], suiteContext, to: log) != 0 {
      Log.write((try? String(contentsOfFile: log, encoding: .utf8)) ?? "")
      throw Failure("The engine didn't build, so no suite ran")
    }
    let runs = suites.map { SuiteRun(["bash", "\(tests)/\($0)"], suiteContext, log: "\(log)-\($0)") }
    let sizes = suites.map {
      (try? FileManager.default.attributesOfItem(atPath: "\(tests)/\($0)"))?[.size] as? Int ?? 0
    }
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = ctx.isFramework ? 4 : 1
    queue.addOperations(
      ctx.isFramework ? zip(runs, sizes).sorted { $0.1 > $1.1 }.map(\.0) : runs, waitUntilFinished: false,
    )
    for (suite, run) in zip(suites, runs) {
      run.waitUntilFinished()
      defer { try? FileManager.default.removeItem(atPath: run.log) }
      let name = String(suite.dropLast(3))
      if run.status == 0 {
        Log.success("\(name) passed")
      } else {
        Log.write((try? String(contentsOfFile: run.log, encoding: .utf8)) ?? "")
        Log.error("\(name) failed")
        failed.append(name)
      }
    }
    // The tool's own tests, Swift Testing in the project's Scripts/Tool. A thin package with no tests, as the
    // template starts, has none to run, nor has dev-flow-work's checkout, whose package's tests are its test check's
    let tool = "\(ctx.scripts)/Tool"
    if ctx.directoryExists("\(tool)/Tests") == false {
      Log.info("No Swift tests in Scripts/Tool/Tests to run")
    } else if logged(["swift", "test", "--package-path", tool], ctx, to: log) == 0 {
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

  // MARK: Internal

  static let usage = """
    Usage: suites.sh

    Runs the bash suites in Scripts/tests/ and the tool's own Swift tests, Scripts/Tool's. A suite gets this run's
    environment less DEBUG, SCRIPT_DIR and the tool's own DEV_FLOW_ROOT, DEV_FLOW_SCRIPTS,
    DEV_FLOW_TOOL and DEV_FLOW_PUBLISH, and nothing as its input, whatever this run's is.
    In dev-flow-work's own checkout, four suites run at once, each to its own log, and swift test runs the Swift tests.

    Options:
      -h, --help    Show this help message
    """

  /// A command with both outputs in a log file and nothing as its input, so one that reads it by mistake ends at once,
  /// where this run's own input, left open as an agent's background shell leaves it, would keep it waiting for good
  static func logged(_ arguments: [String], _ ctx: Context, to log: String) -> Int32 {
    FileManager.default.createFile(atPath: log, contents: nil)
    guard let handle = FileHandle(forWritingAtPath: log) else {
      return 1
    }

    defer { try? handle.close() }
    return Shell.stream(
      arguments, in: ctx.root, environment: ctx.environment, output: handle, errorOutput: handle,
      input: FileHandle.nullDevice,
    )
  }
}

// MARK: - SuiteRun

/// A suite run to its own log by a queue that runs several at once, keeping its exit status for the reader
private final class SuiteRun: Operation, @unchecked Sendable {
  // MARK: Lifecycle

  init(_ arguments: [String], _ ctx: Context, log: String) {
    self.arguments = arguments
    self.ctx = ctx
    self.log = log
  }

  // MARK: Internal

  let arguments: [String]
  let ctx: Context
  let log: String
  var status: Int32 = 1

  override func main() {
    status = SuitesCommand.logged(arguments, ctx, to: log)
  }
}
