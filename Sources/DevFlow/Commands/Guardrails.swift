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
    // The folders a cd moves to, past its options and --, where a relative path sqlite3 opens lies
    let folders = commands.filter { ["cd", "pushd"].contains($0[0]) }
      .compactMap { $0.dropFirst().first { $0.hasPrefix("-") == false } }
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
    let names = assigned(in: words)
    if names.contains("PR_SIZE_OVERRIDE") {
      return
        "Only the developer sets PR_SIZE_OVERRIDE, in a size check they run themselves, which records their approval on the task up to its count: show them the count and propose a split, or give them the command to run, PR_SIZE_OVERRIDE=\"<reason>\" ./Scripts/pr-size.sh."
    }
    if names.contains(PrePushCommand.marker) {
      return
        "\(PrePushCommand.marker) is publish.sh's own, for its push: open or update the PR with ./Scripts/publish.sh."
    }
    for (index, word) in words.enumerated() {
      switch word.split(separator: "/").last.map(String.init) ?? word {
      case "gh":
        guard let pr = subcommand(after: index, in: words, valued: ["-R", "--repo"]), words[pr] == "pr",
          let action = subcommand(after: pr, in: words, valued: ["-R", "--repo"])
        else {
          continue
        }

        let options = flags(
          after: action, in: words, valued: ["-b", "--body", "-F", "--body-file", "-R", "--repo"], letters: "bFR",
        )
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

        let options = flags(
          after: action, in: words, valued: valued[words[action]] ?? [],
          letters: words[action] == "push" ? "o" : "mFCct", optional: words[action] == "push" ? "" : "Su",
        )
        // git takes an unambiguous prefix of a long option, so --no-veri is --no-verify
        let noVerify = options.contains { $0.count >= "--no-veri".count && "--no-verify".hasPrefix($0) }
        if noVerify && ["commit", "push"].contains(words[action])
          || words[action] == "commit" && clustered("n", in: options, valued: "mFCctSu")
        {
          return
            "--no-verify is the developer's way around the git hooks, not an agent's: fix what the hook refused, or ask the developer."
        }

      case "sqlite3":
        // The database it opens, and for a relative one, the folders a cd moved to
        let database = database(after: index, in: words)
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
    var names = before.compactMap(name)
    guard let command = start.dropFirst(before.count).first else {
      return names
    }

    var arguments = start.dropFirst(before.count + 1)
    switch command.split(separator: "/").last.map(String.init) ?? command {
    case "env":
      // Its assignments, up to the command it runs, past its options and their values: -u removes one
      while let argument = arguments.first, argument.hasPrefix("-") || name(argument) != nil {
        arguments = arguments.dropFirst()
        if let assignment = name(argument) {
          names.append(assignment)
          continue
        }

        // A split string, attached or the next word, is more of env's arguments. -u, -C and -P take the next
        // word unless their value is attached, short options run together included
        var split: String?
        if argument.hasPrefix("--split-string=") {
          split = String(argument.dropFirst("--split-string=".count))
        } else if ["--split-string", "--unset", "--chdir"].contains(argument) {
          split = argument == "--split-string" ? arguments.first : nil
          arguments = arguments.dropFirst()
        } else if argument.hasPrefix("--") == false, let stop = argument.dropFirst().firstIndex(where: "SuCP".contains)
        {
          let rest = String(argument[argument.index(after: stop)...])
          if rest.isEmpty {
            split = argument[stop] == "S" ? arguments.first : nil
            arguments = arguments.dropFirst()
          } else if argument[stop] == "S" {
            split = rest
          }
        }
        // env -S has a syntax of its own, so any split string that names the override or publish's marker counts
        // as setting it, whatever its quotes, escapes or ${…} expansions, the developer's choice on 2026-11-05
        let bare = split?.replacing(/\$\{[^}]*\}/, with: "").filter { "\"'\\".contains($0) == false }
        names += ["PR_SIZE_OVERRIDE", PrePushCommand.marker].filter { bare?.contains($0) == true }
      }

    case "declare",
      "export",
      "local",
      "readonly",
      "typeset":
      names += arguments.filter { $0.hasPrefix("-") == false }.map { name($0) ?? $0 }

    default:
      break
    }
    return names
  }

  /// The database sqlite3 opens: its first operand, past its options, the values of those that take one or two,
  /// and the `--` that ends them
  private static func database(after index: Int, in words: [String]) -> String {
    let one: Set = [
      "alg", "cmd", "escape", "hexkey", "init", "key", "maxsize", "newline", "nonce", "nullvalue", "screenwidth",
      "separator", "textkey", "vfs",
    ]
    var next = index + 1
    while next < words.count, words[next].hasPrefix("-") {
      let option = String(words[next].drop { $0 == "-" })
      next += option.isEmpty ? 1 : ["lookaside", "pagecache"].contains(option) ? 3 : one.contains(option) ? 2 : 1
      if option.isEmpty {
        break
      }
    }
    return next < words.count ? words[next] : ""
  }

  /// Whether a short option is among the words, alone or run together with others as getopt reads them: up to
  /// the first letter that takes a value, which the rest of the word is
  private static func clustered(_ flag: Character, in options: [String], valued: String) -> Bool {
    options.contains { option in
      shortOptions(option) && option.dropFirst().prefix { valued.contains($0) == false }.contains(flag)
    }
  }

  /// Whether a word is a run of short options: letters after one `-`, up to an attached value of any characters
  private static func shortOptions(_ word: String) -> Bool {
    word.count > 1 && word.hasPrefix("-") && word.hasPrefix("--") == false && word.dropFirst().first?.isLetter == true
  }

  /// The words after a subcommand, up to the `--` that ends its options, without the values of the options that
  /// take one: a message isn't a flag. In a run of short options, the first letter that takes a value takes the
  /// rest of the word, or the next word when it's the last
  private static func flags(
    after index: Int, in words: [String], valued: Set<String>, letters: String, optional: String = "",
  ) -> [String] {
    var flags: [String] = []
    var next = index + 1
    while next < words.count, words[next] != "--" {
      let word = words[next]
      // A letter whose value is optional takes only what's attached to it
      let letter = shortOptions(word) ? word.dropFirst().firstIndex { (letters + optional).contains($0) } : nil
      flags.append(word)
      let last = letter.map { letters.contains(word[$0]) && word.index(after: $0) == word.endIndex } == true
      next += valued.contains(word) || last ? 2 : 1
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

// MARK: - PreCommitCommand

/// The pre-commit hook: it refuses a commit on a protected branch, which changes only through a merged PR. A
/// detached HEAD, as in a rebase or a bisect, is on no branch, and passes
public enum PreCommitCommand {
  public static func run(_: [String], ctx: Context) throws {
    guard let branch = ctx.git(["symbolic-ref", "--short", "-q", "HEAD"]), PrePushCommand.protected.contains(branch)
    else {
      return
    }

    Log.write(
      "ERROR: A commit on '\(branch)' is blocked by the pre-commit hook: \(branch) changes only through a merged PR."
    )
    Log.write(
      "Make the ticket's worktree with ./Scripts/wt.sh new <type>/<kebab-slug>. --no-verify is the developer's way around this hook, for a commit of their own: an agent stops here and tells them."
    )
    throw Exit(1)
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

  /// The reserved words that can lead a command, before a case or a name
  private static let reserved: Set = ["if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"]

  private let text: [Character]
  private var index = 0

  /// Reads simple commands to the terminator, the `)` or backtick that closes a substitution, or to the end
  private mutating func parse(until terminator: Character?) {
    var words: [String] = []
    var word: String?
    var heredocs: [Heredoc] = []
    var redirecting = false  // whether the next word is a redirection's target, which is no argument
    var depth = 0  // the parentheses open inside a $(…), whose `)` doesn't close it
    var cases = 0  // the case statements open inside it, whose patterns' `)` doesn't either
    var patterns = false  // whether a case's patterns are being read: data, up to their `)`
    var firstPattern = false  // whether none of them is read yet, where esac closes the case
    var quoted = false  // whether any of the word was quoted, escaped or substituted, which makes it no keyword
    func endWord() {
      defer { quoted = false }
      if let word {
        if redirecting {
          redirecting = false
        } else if patterns {
          if firstPattern, word == "esac", quoted == false {
            cases -= 1
            patterns = false
          }
          firstPattern = false
        } else {
          let lead = words.drop(while: Self.reserved.contains)
          if quoted {
            // A keyword's spelling, quoted, is a word like any other
          } else if lead.isEmpty, word == "case" {
            cases += 1
          } else if lead.isEmpty, word == "esac", cases > 0 {
            cases -= 1
          } else if word == "in", lead.count == 2, lead.first == "case" {
            patterns = true
            firstPattern = true
          }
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
    while index < text.count {
      // A pending esac closes its case before the parenthesis after it is read
      if text[index] == ")", terminator == ")" {
        endWord()
      }
      if text[index] == terminator, depth + cases == 0 {
        break
      }
      if patterns, "|()".contains(text[index]) {
        // A pattern's alternatives, an optional opening parenthesis, and the one that ends them, the branch next
        endWord()
        if text[index] == ")" {
          patterns = false
          endCommand()
        } else if text[index] == "(" {
          firstPattern = false
        }
        index += 1
        continue
      }
      if text[index] == ";", index + 1 < text.count, text[index + 1] == ";" || text[index + 1] == "&", cases > 0 {
        // ;; ;& and ;;& end a case's branch, before its next patterns or its esac
        endCommand()
        index += text[index + 1] == ";" && index + 2 < text.count && text[index + 2] == "&" ? 3 : 2
        patterns = true
        firstPattern = true
        continue
      }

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
        if text[index] == "(" {
          depth += 1
        } else if text[index] == ")", depth > 0 {
          depth -= 1
        }
        endCommand()
        index += 1

      case "#" where word == nil:
        index = text[index...].firstIndex(of: "\n") ?? text.count

      case "\\":
        // A line continuation joins the lines; another escaped character is itself
        if let next, next != "\n" {
          word = (word ?? "") + String(next)
          quoted = true
        }
        index += 2

      case "'":
        let end = text[(index + 1)...].firstIndex(of: "'") ?? text.count
        word = (word ?? "") + String(text[(index + 1)..<end])
        index = end + 1
        quoted = true

      case "\"":
        index += 1
        var text = word ?? ""
        readQuoted(into: &text, closing: "\"")
        word = text
        quoted = true

      case "$" where next == "'":
        index += 2
        word = (word ?? "") + ansiC()
        quoted = true

      case "`",
        "$" where next == "(":
        word = (word ?? "") + substitution()
        quoted = true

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
  /// escapes and, while it's run rather than only unquoted, as a heredoc's delimiter is, its substitutions
  private mutating func readQuoted(into word: inout String, closing: Character?, running: Bool = true) {
    while index < text.count, text[index] != closing {
      let next = index + 1 < text.count ? text[index + 1] : nil
      switch text[index] {
      case "\\" where next.map { "$`\"\\\n".contains($0) } == true:
        if let next, next != "\n" {
          word.append(next)
        }
        index += 2

      case "`" where running,
        "$" where next == "(" && running:
        word += substitution()

      default:
        word.append(text[index])
        index += 1
      }
    }
    index += 1
  }

  /// A command substitution, `$(…)` or backticks, whose commands are read as the line's: its text, for its word.
  /// A backtick's program is its text without the backslashes before `$`, a backtick or a backslash, so a nested
  /// one is read in its turn
  private mutating func substitution() -> String {
    let start = index
    guard text[index] == "`" else {
      index += 2
      parse(until: ")")
      return String(text[start..<min(index, text.count)])
    }

    index += 1
    var program = ""
    while index < text.count, text[index] != "`" {
      if text[index] == "\\", index + 1 < text.count {
        program += "$`\\".contains(text[index + 1]) ? String(text[index + 1]) : "\\\(text[index + 1])"
        index += 2
      } else {
        program.append(text[index])
        index += 1
      }
    }
    index += 1
    commands += ShellCommands(program).commands
    return String(text[start..<min(index, text.count)])
  }

  /// An ANSI-C quoted string's text, `$'…'`, with its escapes decoded: a letter's, and a byte or a character in
  /// octal or hex
  private mutating func ansiC() -> String {
    let letters: [Character: String] = [
      "n": "\n", "t": "\t", "r": "\r", "a": "\u{07}", "b": "\u{08}", "e": "\u{1B}", "E": "\u{1B}", "f": "\u{0C}",
      "v": "\u{0B}",
    ]
    var out = ""
    while index < text.count, text[index] != "'" {
      guard text[index] == "\\", index + 1 < text.count else {
        out.append(text[index])
        index += 1
        continue
      }

      let escaped = text[index + 1]
      index += 2
      let width: [Character: Int] = ["x": 2, "u": 4, "U": 8]
      if let decoded = letters[escaped] {
        out += decoded
      } else if width[escaped] != nil || ("0"..."7").contains(escaped) {
        let octal = width[escaped] == nil
        var digits = octal ? String(escaped) : ""
        while index < text.count, digits.count < (width[escaped] ?? 3),
          octal ? ("0"..."7").contains(text[index]) : text[index].isHexDigit
        {
          digits.append(text[index])
          index += 1
        }
        out += UInt32(digits, radix: octal ? 8 : 16).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
      } else {
        out.append(escaped)
      }
    }
    index += 1
    return out
  }

  /// A heredoc's operator and its delimiter, whose body starts on the next line
  private mutating func heredoc() -> [Heredoc] {
    index += 2
    let stripsTabs = index < text.count && text[index] == "-"
    if stripsTabs {
      index += 1
    }
    // Blanks and line continuations come before the delimiter
    while index < text.count, text[index] == " " || text[index] == "\t" || continues(at: index) {
      index += text[index] == "\\" ? 2 : 1
    }
    var delimiter: String?
    var quoted = false
    while index < text.count, " \t\n;&|()<>".contains(text[index]) == false {
      if continues(at: index) {
        index += 2
        continue
      }

      delimiter = delimiter ?? ""
      if text[index] == "$", index + 1 < text.count, text[index + 1] == "'" {
        index += 2
        delimiter? += ansiC()
        quoted = true
      } else if text[index] == "'" {
        let end = text[(index + 1)...].firstIndex(of: "'") ?? text.count
        delimiter? += String(text[(index + 1)..<end])
        index = end + 1
        quoted = true
      } else if text[index] == "\"" {
        index += 1
        var unquoted = ""
        readQuoted(into: &unquoted, closing: "\"", running: false)
        delimiter? += unquoted
        quoted = true
      } else if text[index] == "\\" {
        // An escaped character is the delimiter's own, a space or a ; included
        if index + 1 < text.count {
          delimiter?.append(text[index + 1])
        }
        index += 2
        quoted = true
      } else {
        delimiter?.append(text[index])
        index += 1
      }
    }
    return delimiter.map { [Heredoc(delimiter: $0, expands: quoted == false, stripsTabs: stripsTabs)] } ?? []
  }

  /// The bodies of the heredocs a line started, each to the line that is exactly its delimiter, after its
  /// leading tabs for `<<-`. An unquoted one's substitutions run; its text is data
  private mutating func readBodies(of heredocs: [Heredoc]) {
    for heredoc in heredocs {
      var body = ""
      while index < text.count {
        var line = nextLine()
        // An unquoted body's line continuations join its lines before its delimiter is matched
        while heredoc.expands, line.reversed().prefix(while: { $0 == "\\" }).count % 2 == 1, index < text.count {
          line = String(line.dropLast()) + nextLine()
        }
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

  /// Whether a line continuation, a backslash before a newline, starts at the index
  private func continues(at index: Int) -> Bool {
    text[index] == "\\" && index + 1 < text.count && text[index + 1] == "\n"
  }

  /// The text up to the next newline, which it reads past
  private mutating func nextLine() -> String {
    let end = text[index...].firstIndex(of: "\n") ?? text.count
    defer { index = min(end + 1, text.count) }
    return String(text[index..<end])
  }
}
