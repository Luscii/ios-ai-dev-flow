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
    Usage: graph.sh [OPTIONS]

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
    Log.info("Streaming logs for: \(process)")
    Log.separator()
    let code = Shell.exec(
      ["log", "stream", "--predicate", "process == \"\(process)\"", "--level", "debug", "--style", "compact"],
      environment: ctx.environment,
    )
    throw Exit(code)
  }

  // MARK: Internal

  static let usage = """
    Usage: logs.sh [OPTIONS]

    Stream console logs for the app

    Options:
      -h, --help    Show this help message

    Notes:
      - Press Ctrl+C to stop streaming
      - Logs are filtered to show only the app's process output
    """
}

// MARK: - LocalPipelineCommand

/// local-pipeline.sh: close Xcode, deep clean, regenerate, check, build, test, analyze
public enum LocalPipelineCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    Log.step("Running full local pipeline...")
    let start = Date()
    if ctx.capture(["pgrep", "-x", "Xcode"], errorOutput: .discard).succeeded {
      Log.info("Force quitting Xcode...")
      _ = ctx.capture(["killall", "-9", "Xcode"], errorOutput: .discard)
      Log.success("Xcode closed")
    } else {
      Log.debug("Xcode is not running")
    }
    try CleanCommand.run([], ctx: ctx)
    try CleanPackagesCommand.run([], ctx: ctx)
    try GenerateCommand.run([], ctx: ctx)
    try CheckCommand.run(["--all"], ctx: ctx)
    try BuildCommand.run([], ctx: ctx)
    try TestCommand.run([], ctx: ctx)
    try AnalyzeCommand.run([], ctx: ctx)
    Log.duration("Local pipeline", since: start)
    Log.success("Local pipeline complete")
  }

  // MARK: Internal

  static let usage = """
    Usage: local-pipeline.sh [OPTIONS]

    Run the full local CI pipeline:
      1. Close Xcode
      2. ./Scripts/clean.sh
      3. ./Scripts/clean-packages.sh
      4. ./Scripts/generate.sh
      5. ./Scripts/check.sh --all
      6. ./Scripts/build.sh
      7. ./Scripts/test.sh
      8. ./Scripts/analyze.sh

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1       Enable verbose output
    """
}
