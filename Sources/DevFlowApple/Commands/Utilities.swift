import DevFlow
import Foundation

// MARK: - GraphCommand

/// graph.sh: Tuist's dependency graph
public enum GraphCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    Log.step("Generating dependency graph...")
    let start = Date()
    let code = ctx.runTool("tuist", ["graph"])
    if code != 0 {
      throw Exit(code)
    }
    Log.duration("Graph generation", since: start)
    Log.success("Dependency graph generated")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev graph [OPTIONS]

    Generate and display dependency graph using Tuist

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """
}

// MARK: - LogsCommand

/// logs.sh: the app's console logs, streamed until Ctrl-C
public enum LogsCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let process = ctx.project.name
    var command = [
      "log", "stream", "--predicate", "process == \"\(process)\"", "--level", "debug", "--style", "compact",
    ]
    // An app on a simulator logs in the simulator, which a Mac-only app or --mac reads the Mac's log in place of
    if arguments.contains("--mac") == false, ctx.project.isMacOnly == false {
      guard let simulator = try Simulators.resolveDefault(ctx), let udid = try Simulators.udid(of: simulator, ctx)
      else {
        throw Exit(1)
      }

      Log.info("On the \(simulator) simulator")
      command = ["xcrun", "simctl", "spawn", udid] + command
    }
    Log.info("Streaming logs for: \(process)")
    Log.separator()
    let code = Shell.exec(command, environment: ctx.environment)
    throw Exit(code)
  }

  // MARK: Internal

  static let usage = """
    Usage: dev logs [OPTIONS]

    Stream console logs for the app: from this checkout's simulator, or the Mac's for a Mac-only app or --mac

    Options:
      --mac         Stream the Mac's log
      -h, --help    Show this help message

    Notes:
      - Press Ctrl+C to stop streaming
      - Logs are filtered to show only the app's process output
    """
}

// MARK: - LocalPipelineCommand

/// local-pipeline.sh: this checkout's deep clean, then generate, check, build, test and analyze
public enum LocalPipelineCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    Log.step("Running full local pipeline...")
    let start = Date()
    try CleanCommand.run([], ctx: ctx)
    try CleanPackagesCommand.run([], ctx: ctx)
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try CheckCommand.run(["--all"], ctx: ctx)
    try BuildCommand.run([], ctx: ctx)
    try TestCommand.run([], ctx: ctx)
    try AnalyzeCommand.run([], ctx: ctx)
    Log.duration("Local pipeline", since: start)
    Log.success("Local pipeline complete")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev local-pipeline [OPTIONS]

    Run dev clean, dev clean-packages, dev generate --auto, dev check --all, dev build, dev test and dev analyze in this
    checkout, with its workspace closed in Xcode first (XcodeCloseWorkspace), since dev clean deletes its DerivedData.

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """
}
