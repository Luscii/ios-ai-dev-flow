import Foundation
import TaskEngine

/// A step as a stage runs it, the config's entry, from the worktree's root. The engine validates the config; this
/// runs it.
extension Steps {
  /// The refusal when a stage needs a step its config gives neither as a command nor as a skip
  public static func fix(_ name: String, _ entry: Entry) -> String {
    if case .malformed(let what) = entry {
      return "steps.\(name) in \(Project.configFile) is \(what). Give its command, or {\"skip\": \"<why>\"}"
    }
    return
      "This project has no \(name) step. Give steps.\(name) in \(Project.configFile), its command or {\"skip\": \"<why>\"}"
  }

  /// A step as the config gives it, for doctor
  public static func describe(_ name: String, config: JSON) -> String {
    if name == "check" {
      return "check: \(((try? checks(config)) ?? []).compactMap { $0["name"].string }.joined(separator: ", "))"
    }
    switch entry(name, in: config) {
    case .command(let command):
      return "\(name): \(command)"
    case .skipped(let reason):
      return "\(name): skipped, \(reason)"
    case .absent:
      return "\(name): none"
    case .malformed(let what):
      return "\(name): \(what)"
    }
  }

  /// Runs a step's command from the worktree's root with both outputs in the log, and returns its exit code
  public static func run(_ command: String, environment: [String: String], log: String, ctx: Context) -> Int32 {
    run(command, environment: environment, log: log, limit: nil, ctx: ctx).status
  }

  /// run, stopped once it runs past the limit given, in seconds, with whether it did
  public static func run(
    _ command: String, environment: [String: String], log: String, limit: TimeInterval?, ctx: Context,
  ) -> (status: Int32, timedOut: Bool) {
    try? FileManager.default.createDirectory(
      atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    return Shell.logged(["bash", "-c", command], in: ctx.root, environment: environment, to: log, timeout: limit)
  }

  /// The last lines of a step's log, for the failure
  public static func tail(_ log: String) -> String {
    let lines =
      (try? String(contentsOfFile: log, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false)
      ?? []
    return lines.suffix(20).joined(separator: "\n")
  }
}
