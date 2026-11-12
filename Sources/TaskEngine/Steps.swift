import Foundation

/// The steps the flow calls at a stage, which a project supplies under `steps` in .dev/config.json: `check`, a
/// list run at S5, whose results S8 reads, and `verify-ui` (S6), `after-merge` (S10), `validate-release` (S11) and `deploy`
/// (S12), each a command or a reasoned skip, or `Scripts/<name>.sh` by convention. `idle` is the one step no stage
/// needs: it runs, when the project has it, as a task stops using what it holds. What reads only the config is
/// here, so the gates, the commands and doctor share one validation; what reads the filesystem or runs a
/// command is DevFlow's extension of this type.
public enum Steps {
  /// A step's entry in the config, as written
  public enum Entry: Equatable {
    case command(String)
    case skipped(String)
    case absent
    case malformed(String)
  }

  public static let names = ["check", "verify-ui", "idle", "after-merge", "validate-release", "deploy"]

  /// The checks: a non-empty list, each with its name and command. Never a command string, a skip or a
  /// convention script (the developer, 2026-11-04)
  public static func checks(_ config: JSON) throws -> [JSON] {
    let checks = config["steps"]["check"].elements
    guard checks.isEmpty == false, checks.allSatisfy({ $0["name"].string != nil && $0["command"].string != nil })
    else {
      throw TaskError(".dev/config.json needs steps.check, a list of checks each with its name and command")
    }

    // A check's results are kept by its name, so a second check of one name would never run, and pass with the first
    let names = checks.compactMap { $0["name"].string }
    let repeated = Set(names.filter { name in names.count(where: { $0 == name }) > 1 })
    if repeated.isEmpty == false {
      throw TaskError(
        "steps.check names \(repeated.sorted().joined(separator: ", ")) more than once in .dev/config.json: give each check a name of its own"
      )
    }
    if let empty = checks.first(where: {
      $0["command"].string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
    }) {
      throw TaskError(
        "steps.check's \(empty["name"].string ?? "") has no command in .dev/config.json: give it the command it runs"
      )
    }

    return checks
  }

  /// A step's entry other than check: its command, its skip and the reason, nothing, or a shape that's neither
  public static func entry(_ name: String, in config: JSON) -> Entry {
    let value = config["steps"][name]
    if value == .null {
      return .absent
    }
    if let command = value.string {
      return command.isEmpty ? .malformed("an empty command") : .command(command)
    }
    if value["skip"] != .null {
      let reason = value["skip"].string ?? ""
      return reason.isEmpty ? .malformed("a skip with no reason") : .skipped(reason)
    }
    return .malformed("neither a command nor {\"skip\": \"<why>\"}")
  }
}
