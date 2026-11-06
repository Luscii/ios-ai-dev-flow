import Foundation
import TaskEngine

// MARK: - Agents

/// How this computer runs each family's models, which can differ per computer, as the vault does: the variable
/// the family's CLI sets in the session's shell, and the command that reviews as one of its models. Claude Code
/// and Codex are built in for the claude and gpt families. A computer that runs a family through another CLI sets
/// DEV_FLOW_SHELL_<FAMILY>=<variable> and DEV_FLOW_REVIEW_<FAMILY>=<command> in the main checkout's .dev/.env,
/// read on each call and never saved in a task. See "Reviews" in Docs/development-process.md. Tests: AgentsTests
enum Agents {
  /// The review commands review.sh runs itself, through claude -p and codex exec; any other is a project's script
  static let adapters = ["claude", "codex"]

  /// Claude Code's and Codex's, for the claude and gpt families: the review command a task started before 2.1.0
  /// keeps, since it saved none
  static let builtIn: [String: (shell: String, review: String)] = [
    "claude": ("CLAUDECODE", "claude"), "gpt": ("CODEX_THREAD_ID", "codex"),
  ]

  /// The variable the family's CLI sets in the session's shell, or nil when this computer names none
  static func shell(of family: String, ctx: Context) -> String? {
    ctx.setting(key("SHELL", family)) ?? builtIn[family]?.shell
  }

  /// The command that reviews as one of the family's models on this computer, or nil when it names none
  static func review(of family: String, ctx: Context) -> String? {
    ctx.setting(key("REVIEW", family)) ?? builtIn[family]?.review
  }

  /// A family's line in .dev/.env: DEV_FLOW_<SETTING>_<FAMILY>, the family in capitals, and anything but a letter
  /// or a digit as _
  static func key(_ setting: String, _ family: String) -> String {
    "DEV_FLOW_\(setting)_" + String(family.uppercased().map { $0.isLetter || $0.isNumber ? $0 : "_" })
  }

  /// The config's families whose CLI runs this shell, each with the variable that says so
  static func running(_ config: JSON, ctx: Context) -> [(family: String, variable: String)] {
    config["families"].fields.keys.sorted().compactMap { family in
      shell(of: family, ctx: ctx).flatMap { ctx.environment[$0]?.isEmpty == false ? (family, $0) : nil }
    }
  }

  /// Why the review command can't run here, or nil: an adapter's CLI isn't on PATH, or a script's program isn't
  /// executable, from the worktree's root when it names a path
  static func unavailable(_ command: String, ctx: Context) -> String? {
    let program = program(of: command, home: ctx.home)
    let path = program.contains("/") && program.hasPrefix("/") == false ? "\(ctx.root)/\(program)" : program
    return ctx.which(path) == nil ? "\(program) isn't installed or can't run here" : nil
  }

  /// The program a command runs, its first word as bash reads it: quotes and escapes removed, and a leading ~/
  /// from HOME. The rest isn't read, so a substitution in an argument can't stand in for it
  static func program(of command: String, home: String) -> String {
    let characters = Array(command.drop { $0 == " " || $0 == "\t" })
    var word = ""
    var quote: Character?
    var index = 0
    while index < characters.count {
      let character = characters[index]
      index += 1
      if character == "\\", quote != "'", index < characters.count {
        // In double quotes, a backslash escapes only what they'd otherwise read
        if quote == "\"", "$`\"\\".contains(characters[index]) == false {
          word.append(character)
        }
        word.append(characters[index])
        index += 1
      } else if let open = quote {
        if character == open {
          quote = nil
        } else {
          word.append(character)
        }
      } else if character == "'" || character == "\"" {
        quote = character
      } else if character == " " || character == "\t" {
        break
      } else {
        word.append(character)
      }
    }
    return word.hasPrefix("~/") ? home + word.dropFirst() : word
  }
}
