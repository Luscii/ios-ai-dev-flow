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

  /// The refusal when a stage needs a step that resolves to nothing. A started task's step (`saved`) comes from the
  /// config it keeps, which an edit doesn't reach, so its fix is the convention script
  public static func fix(_ name: String, _ resolution: Resolution, saved: Bool = false) -> String {
    if case .malformed(let what) = resolution {
      return "steps.\(name) in \(Project.configFile) is \(what). Give its command, or {\"skip\": \"<why>\"}"
    }
    if saved {
      return
        "This task's config has no \(name) step, and a task keeps the config it started with, which an edit to \(Project.configFile) doesn't reach: give it an executable Scripts/\(name).sh, which it runs by convention"
    }
    return
      "This project has no \(name) step. Give steps.\(name) in \(Project.configFile), its command or {\"skip\": \"<why>\"}, or an executable Scripts/\(name).sh"
  }

  /// A step as it resolves in this checkout, for doctor and the reviewer's handoff
  public static func describe(_ name: String, config: JSON, ctx: Context) -> String {
    if name == "check" {
      return "check: \(((try? checks(config)) ?? []).compactMap { $0["name"].string }.joined(separator: ", "))"
    }
    switch resolve(name, config: config, ctx: ctx) {
    case .command(let command, let source):
      return "\(name): \(command) (\(source))"
    case .skipped(let reason):
      return "\(name): skipped, \(reason)"
    case .missing:
      return "\(name): none; Scripts/\(name).sh by convention when it exists"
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
