import Foundation
import TaskEngine

// MARK: - Agents

/// How this computer runs each family's models, which can differ per computer, as the vault does: the variable
/// the family's CLI sets in the session's shell, and the command that reviews as one of its models. Claude Code
/// and Codex are built in for the claude and gpt families, and Claude Code also gives the session's effort in its
/// shell. A computer that runs a family through another CLI sets DEV_FLOW_SHELL_<FAMILY>=<variable> and
/// DEV_FLOW_REVIEW_<FAMILY>=<command> in the main checkout's .dev/.env: the variable is read on each call, and the
/// command the task saves at its start and at a switch. Each built-in CLI gives its session's id in its shell, which the start matches with the agents' hook's
/// stamp. See "Reviews" in Docs/development-process.md. Tests: AgentsTests
enum Agents {
  /// The review commands review.sh runs itself, through claude -p and codex exec; any other is a project's script
  static let adapters = ["claude", "codex"]

  /// Claude Code's and Codex's, for the claude and gpt families: the variable each one's shell sets, the review
  /// command a start saves when the computer names none, the variable its shell gives its session's id in, which the
  /// agents' hook gets as session_id, and the variable its shell gives the session's effort in, when it gives one
  static let builtIn: [String: (shell: String, review: String, session: String, effort: String?)] = [
    "claude": ("CLAUDECODE", "claude", "CLAUDE_CODE_SESSION_ID", "CLAUDE_EFFORT"),
    "gpt": ("CODEX_THREAD_ID", "codex", "CODEX_SESSION_ID", nil),
  ]

  /// The built-in CLI that runs this shell: the family, in name order, whose shell variable is set and is the one
  /// this computer uses for it
  static func builtInRunning(ctx: Context) -> (shell: String, review: String, session: String, effort: String?)? {
    builtIn.keys
      .sorted()
      .lazy
      .compactMap { family in
        builtIn[family].flatMap { cli in
          shell(of: family, ctx: ctx) == cli.shell && ctx.environment[cli.shell]?.isEmpty == false ? cli : nil
        }
      }
      .first
  }

  /// The effort a built-in CLI gives the session it runs this shell for, or nil: Claude Code's CLAUDE_EFFORT, while
  /// its CLAUDECODE is set and this computer names no other variable for the claude family. Codex gives none
  static func effort(ctx: Context) -> String? {
    builtInRunning(ctx: ctx)?.effort.flatMap { ctx.environment[$0] }
  }

  /// The id of the session whose built-in CLI runs this shell, as its agents' hook gets it, or nil: Claude Code's
  /// CLAUDE_CODE_SESSION_ID, and Codex's CODEX_SESSION_ID, its root session's in every thread
  static func session(ctx: Context) -> String? {
    builtInRunning(ctx: ctx).flatMap { ctx.environment[$0.session] }.flatMap { $0.isEmpty ? nil : $0 }
  }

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

  /// The program a command runs, its first word as bash reads it: past any leading NAME=value, up to a blank or an
  /// operator, quotes and escapes removed, and a leading ~/ from HOME. Empty for a command that starts with an
  /// operator, such as ( cd x && … ). The rest isn't read, so a substitution in an argument can't stand in for it.
  /// The steps' check in doctor and the review commands' read it alike
  static func program(of command: String, home: String) -> String {
    let characters = Array(command)
    var index = 0
    while true {
      while index < characters.count, characters[index] == " " || characters[index] == "\t" {
        index += 1
      }
      let start = index
      var word = ""
      var quote: Character?
      while index < characters.count {
        let character = characters[index]
        if quote == nil, " \t\n;&|()<>".contains(character) {
          break
        }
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
        } else {
          word.append(character)
        }
      }
      // An assignment bash makes for the command, whose value may be quoted, with blanks inside the quotes
      if String(characters[start..<index]).prefixMatch(of: /[A-Za-z_][A-Za-z0-9_]*=/) != nil {
        continue
      }

      return word.hasPrefix("~/") ? home + word.dropFirst() : word
    }
  }
}
