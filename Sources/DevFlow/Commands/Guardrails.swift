import Foundation
import TaskEngine

// MARK: - PreToolUseCommand

/// The agents' hook before each shell command, Claude Code's and Codex's alike: it reads the tool call on stdin
/// and denies, with exit 2 and the reason on stderr, a command making a move only the developer or publish.sh
/// makes. A shell call it can't read is denied too, since it can't tell whether the call is allowed. When the
/// tool itself can't run, the families let the command run, as the developer decided on 2026-11-05.
public enum PreToolUseCommand {
  // MARK: Public

  public static func run(_: [String], ctx _: Context) throws {
    let call = try? JSONDecoder().decode(JSON.self, from: FileHandle.standardInput.readDataToEndOfFile())
    if let tool = call?["tool_name"].string, tool != "Bash" {
      return
    }
    guard let command = call?["tool_input"]["command"].string else {
      throw deny(
        "the hook couldn't read the shell command it was given, so it can't tell whether the command is allowed. Tell the developer: the agent's hook input may have changed, which a newer dev-flow reads."
      )
    }

    if let reason = denial(of: command) {
      throw deny(reason)
    }
  }

  // MARK: Internal

  /// Why the flow denies an agent the command, or nil, from the simple commands it runs
  static func denial(of command: String) -> String? {
    let commands = ShellCommands(command).commands
    // The folders a cd moves to, where a relative path sqlite3 opens lies
    let folders = commands.filter { ["cd", "pushd"].contains($0[0]) }.compactMap { $0.dropFirst().first }
    return commands.lazy.compactMap { denial(of: $0, folders: folders) }.first
  }

  // MARK: Private

  /// The options of git's commit and push that take a value, which can say anything, a flag's name included
  private static let valued: [String: Set<String>] = [
    "commit": [
      "-m", "--message", "-F", "--file", "-C", "--reuse-message", "-c", "--reedit-message", "--author", "--date", "-t",
      "--template", "--cleanup", "--fixup", "--squash", "--trailer", "--pathspec-from-file",
    ],
    "push": ["--repo", "-o", "--push-option", "--receive-pack", "--exec"],
  ]

  private static func deny(_ reason: String) -> Exit {
    Log.write("Denied by the flow's guardrails (dev pre-tool-use): \(reason)", to: .stderr)
    return Exit(2)
  }

  /// Why the flow denies a simple command, from its words: a tool is any word naming it, so a wrapper such as
  /// env or xargs doesn't hide it, while a quoted mention is a word of its own, spaces and all
  private static func denial(of words: [String], folders: [String]) -> String? {
    if assigned(in: words).contains("PR_SIZE_OVERRIDE") {
      return
        "Only the developer sets PR_SIZE_OVERRIDE, by running the push themselves: show them the count and propose a split, or give them the command to run."
    }
    for (index, word) in words.enumerated() {
      switch word.split(separator: "/").last.map(String.init) ?? word {
      case "gh":
        guard let pr = subcommand(after: index, in: words, valued: ["-R", "--repo"]), words[pr] == "pr",
          let action = subcommand(after: pr, in: words, valued: ["-R", "--repo"])
        else {
          continue
        }

        let options = flags(after: action, in: words, valued: ["-b", "--body", "-F", "--body-file", "-R", "--repo"])
        switch words[action] {
        case "merge":
          return "Only the developer merges a PR. Stop at S9 and tell them it's ready for their review."

        case "create",
          "new":
          return
            "A PR opens through ./Scripts/publish.sh once the final local gate (S8) passes: it pushes the candidate and opens the PR with its report."

        case "review"
        where options.contains { $0 == "--approve" || $0.hasPrefix("--approve=") && $0 != "--approve=false" }
          || clustered("a", in: options, valued: "bFR"):
          return "Only the developer approves a PR. Post findings as review comments instead."

        default:
          continue
        }

      case "git":
        let global: Set = ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"]
        guard let action = subcommand(after: index, in: words, valued: global) else {
          continue
        }

        let options = flags(after: action, in: words, valued: valued[words[action]] ?? [])
        // git takes an unambiguous prefix of a long option, so --no-veri is --no-verify
        let noVerify = options.contains { $0.count >= "--no-veri".count && "--no-verify".hasPrefix($0) }
        if noVerify && ["commit", "push"].contains(words[action])
          || words[action] == "commit" && clustered("n", in: options, valued: "mFCct")
        {
          return
            "--no-verify is the developer's way around the git hooks, not an agent's: fix what the hook refused, or ask the developer."
        }

      case "sqlite3":
        // The database it opens, and for a relative one, the folders a cd moved to
        let database =
          subcommand(after: index, in: words, valued: ["-cmd", "-init", "-separator", "-newline"])
          .map { words[$0] } ?? ""
        let paths = database.hasPrefix("/") || database.hasPrefix("~") ? [database] : [database] + folders
        if paths.contains(where: { $0.contains("CoreSimulator") || $0.contains("simctl") }) {
          return
            "A simulator's rows come from the project's datasets or through the app, never from sqlite3 on its store (validate-ui skill)."
        }

      default:
        continue
      }
    }
    return nil
  }

  /// The names a simple command assigns or exports: its assignments before its name, past the reserved words
  /// and wrappers that lead it, and the arguments of a command that assigns or exports them
  private static func assigned(in words: [String]) -> [String] {
    let leading: Set = ["if", "then", "else", "elif", "do", "while", "until", "!", "{", "time", "command", "builtin"]
    let name = { (word: String) in word.firstMatch(of: /^([A-Za-z_][A-Za-z0-9_]*)\+?=/).map { String($0.1) } }
    let start = words.drop { leading.contains($0) }
    let before = start.prefix { name($0) != nil }
    let command = start.dropFirst(before.count).first ?? ""
    let after =
      ["export", "env", "declare", "typeset", "local", "readonly"].contains(command)
      ? start.dropFirst(before.count + 1).filter { $0.hasPrefix("-") == false }.map { name($0) ?? $0 } : []
    return before.compactMap(name) + after
  }

  /// Whether a short option is among the words, alone or run together with others as getopt reads them: up to
  /// the first letter that takes a value, which the rest of the word is
  private static func clustered(_ flag: Character, in options: [String], valued: String) -> Bool {
    options.contains { option in
      option.wholeMatch(of: /-[A-Za-z]+/) != nil
        && option.dropFirst().prefix { valued.contains($0) == false }.contains(flag)
    }
  }

  /// The words after a subcommand, up to the `--` that ends its options, without the values of the options that
  /// take one: a message isn't a flag
  private static func flags(after index: Int, in words: [String], valued: Set<String>) -> [String] {
    var flags: [String] = []
    var next = index + 1
    while next < words.count, words[next] != "--" {
      flags.append(words[next])
      next += valued.contains(words[next]) ? 2 : 1
    }
    return flags
  }

  /// The index of the subcommand after the word at `index`: the first word after it that isn't an option or an
  /// option's value, for the options that take one
  private static func subcommand(after index: Int, in words: [String], valued: Set<String>) -> Int? {
    var next = index + 1
    while next < words.count, words[next].hasPrefix("-") {
      next += valued.contains(words[next]) ? 2 : 1
    }
    return next < words.count ? next : nil
  }
}

// MARK: - ShellCommands

/// The simple commands a shell command runs, each as its words after quote removal, read without running
/// anything, the ones its command substitutions run included. Single quotes and a heredoc with a quoted
/// delimiter are literal; double quotes, an unquoted heredoc's body and unquoted text keep their substitutions,
/// `$(…)` and backticks. A substitution's text stays in its word, so an operand one builds still shows its source.
struct ShellCommands {
  // MARK: Lifecycle

  init(_ command: String) {
    text = Array(command)
    parse(until: nil)
  }

  /// An unquoted heredoc's body: data, but for the substitutions in it
  private init(expanding body: String) {
    text = Array(body)
    var data = ""
    readQuoted(into: &data, closing: nil)
  }

  // MARK: Internal

  private(set) var commands: [[String]] = []

  // MARK: Private

  /// A heredoc: the line that ends its body, whether its substitutions run, and whether `<<-` strips its tabs
  private struct Heredoc {
    let delimiter: String
    let expands: Bool
    let stripsTabs: Bool
  }

  private let text: [Character]
  private var index = 0

  /// Reads simple commands to the terminator, the `)` or backtick that closes a substitution, or to the end
  private mutating func parse(until terminator: Character?) {
    var words: [String] = []
    var word: String?
    var heredocs: [Heredoc] = []
    var redirecting = false  // whether the next word is a redirection's target, which is no argument
    var depth = 0  // the parentheses open inside a $(…), whose `)` doesn't close it
    func endWord() {
      if let word {
        if redirecting {
          redirecting = false
        } else {
          words.append(word)
        }
      }
      word = nil
    }
    func endCommand() {
      endWord()
      redirecting = false
      if words.isEmpty == false {
        commands.append(words)
      }
      words = []
    }
    while index < text.count, text[index] != terminator || terminator == ")" && depth > 0 {
      let next = index + 1 < text.count ? text[index + 1] : nil
      switch text[index] {
      case " ",
        "\t":
        endWord()
        index += 1

      case "\n":
        endCommand()
        index += 1
        readBodies(of: heredocs)
        heredocs = []

      case "&" where next == ">":
        // &> redirects both streams: the > that follows reads its target
        endWord()
        index += 1

      case ";",
        "(",
        ")",
        "&",
        "|":
        if terminator == ")" {
          depth += text[index] == "(" ? 1 : text[index] == ")" ? -1 : 0
        }
        endCommand()
        index += 1

      case "#" where word == nil:
        index = text[index...].firstIndex(of: "\n") ?? text.count

      case "\\":
        // A line continuation joins the lines; another escaped character is itself
        if let next, next != "\n" {
          word = (word ?? "") + String(next)
        }
        index += 2

      case "'":
        let end = text[(index + 1)...].firstIndex(of: "'") ?? text.count
        word = (word ?? "") + String(text[(index + 1)..<end])
        index = end + 1

      case "\"":
        index += 1
        var quoted = word ?? ""
        readQuoted(into: &quoted, closing: "\"")
        word = quoted

      case "`",
        "$" where next == "(":
        word = (word ?? "") + substitution()

      case "<" where next == "<" && (index + 2 < text.count && text[index + 2] == "<") == false:
        endWord()
        heredocs += heredoc()

      case "<",
        ">":
        // A redirection, here-strings included: its target is no argument, nor is a descriptor's number before it
        if word?.allSatisfy(\.isNumber) == true {
          word = nil
        }
        endWord()
        index += 1
        while index < text.count, "<>&|".contains(text[index]) {
          index += 1
        }
        redirecting = true

      default:
        word = (word ?? "") + String(text[index])
        index += 1
      }
    }
    index += 1
    endCommand()
  }

  /// Reads double-quoted text, or an unquoted heredoc's body to its end, into the word: literal but for its
  /// escapes and its substitutions
  private mutating func readQuoted(into word: inout String, closing: Character?) {
    while index < text.count, text[index] != closing {
      let next = index + 1 < text.count ? text[index + 1] : nil
      switch text[index] {
      case "\\" where next.map { "$`\"\\\n".contains($0) } == true:
        if let next, next != "\n" {
          word.append(next)
        }
        index += 2

      case "`",
        "$" where next == "(":
        word += substitution()

      default:
        word.append(text[index])
        index += 1
      }
    }
    index += 1
  }

  /// A command substitution, `$(…)` or backticks, whose commands are read as the line's: its text, for its word
  private mutating func substitution() -> String {
    let start = index
    let backtick = text[index] == "`"
    index += backtick ? 1 : 2
    parse(until: backtick ? "`" : ")")
    return String(text[start..<min(index, text.count)])
  }

  /// A heredoc's operator and its delimiter, whose body starts on the next line
  private mutating func heredoc() -> [Heredoc] {
    index += 2
    let stripsTabs = index < text.count && text[index] == "-"
    if stripsTabs {
      index += 1
    }
    while index < text.count, text[index] == " " || text[index] == "\t" {
      index += 1
    }
    var delimiter = ""
    var quoted = false
    while index < text.count, " \t\n;&|()<>".contains(text[index]) == false {
      if text[index] == "'" || text[index] == "\"" {
        let end = text[(index + 1)...].firstIndex(of: text[index]) ?? text.count
        delimiter += String(text[(index + 1)..<end])
        index = end + 1
        quoted = true
      } else if text[index] == "\\" {
        // An escaped character is the delimiter's own, a space or a ; included
        if index + 1 < text.count {
          delimiter.append(text[index + 1])
        }
        index += 2
        quoted = true
      } else {
        delimiter.append(text[index])
        index += 1
      }
    }
    return delimiter.isEmpty ? [] : [Heredoc(delimiter: delimiter, expands: quoted == false, stripsTabs: stripsTabs)]
  }

  /// The bodies of the heredocs a line started, each to the line that is exactly its delimiter, after its
  /// leading tabs for `<<-`. An unquoted one's substitutions run; its text is data
  private mutating func readBodies(of heredocs: [Heredoc]) {
    for heredoc in heredocs {
      var body = ""
      while index < text.count {
        let end = text[index...].firstIndex(of: "\n") ?? text.count
        let line = String(text[index..<end])
        index = min(end + 1, text.count)
        if (heredoc.stripsTabs ? String(line.drop { $0 == "\t" }) : line) == heredoc.delimiter {
          break
        }
        body += line + "\n"
      }
      if heredoc.expands {
        commands += ShellCommands(expanding: body).commands
      }
    }
  }
}
