import Foundation
import TaskEngine

/// A step as a stage runs it: the config's entry, or the convention `Scripts/<name>.sh` when the config has none,
/// run from the worktree's root. The engine validates the config; this resolves against the checkout and runs.
extension Steps {
  /// What a stage runs for a step: a command and where it came from, a skip and its reason, or nothing
  public enum Resolution: Equatable {
    case command(String, source: String)
    case skipped(String)
    case missing
    case malformed(String)
  }

  public static func resolve(_ name: String, config: JSON, ctx: Context) -> Resolution {
    switch entry(name, in: config) {
    case .command(let command):
      return .command(command, source: "config")
    case .skipped(let reason):
      return .skipped(reason)
    case .malformed(let what):
      return .malformed(what)
    case .absent:
      guard FileManager.default.isExecutableFile(atPath: "\(ctx.root)/Scripts/\(name).sh") else {
        return .missing
      }

      return .command("./Scripts/\(name).sh", source: "convention")
    }
  }

  /// The refusal when a stage needs a step that resolves to nothing
  public static func fix(_ name: String, _ resolution: Resolution) -> String {
    if case .malformed(let what) = resolution {
      return "steps.\(name) in \(Project.configFile) is \(what). Give its command, or {\"skip\": \"<why>\"}"
    }
    return
      "This project has no \(name) step. Give steps.\(name) in \(Project.configFile), its command or {\"skip\": \"<why>\"}, or an executable Scripts/\(name).sh"
  }

  /// Runs a step's command from the worktree's root with both outputs in the log, and returns its exit code
  public static func run(_ command: String, environment: [String: String], log: String, ctx: Context) -> Int32 {
    try? FileManager.default.createDirectory(
      atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    return Shell.logged(command, in: ctx.root, environment: environment, to: log)
  }

  /// The last lines of a step's log, for the failure
  public static func tail(_ log: String) -> String {
    let lines =
      (try? String(contentsOfFile: log, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false)
      ?? []
    return lines.suffix(20).joined(separator: "\n")
  }
}
