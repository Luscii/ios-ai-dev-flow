import Foundation
import TaskEngine

// MARK: - PreToolUseCommand

/// The agents' hook before each shell command, Claude Code's and Codex's alike, and Monitor command: it reads the
/// tool call on stdin and denies, with exit 2 and the reason on stderr, a command that would get around main or the
/// review gate, where the developer has DevFlow on: merging or approving a PR, a push or a gh api write to main, a way around the git hooks, and opening
/// a PR, marking it ready or pushing its branch outside publish.sh. It guards against an agent's mistakes, not an adversary: it reads a
/// command's plain words, and a call it can't read runs. Every checkout's hook runs the main checkout's tool, and when
/// that tool can't run, the families let the command run, as the developer decided on 2026-11-05: the bootstrap tells
/// the agent so.
public enum PreToolUseCommand {
  // MARK: Public

  public static func run(_: [String], ctx: Context) throws {
    let call = try? JSONDecoder().decode(JSON.self, from: FileHandle.standardInput.readDataToEndOfFile())
    // Claude Code gives a Monitor command as a Bash call under a Bash matcher, and as its own call under one that
    // includes Monitor, as `.*` does. A WebSocket watch runs no shell, and a call the hook can't read runs
    let tool = call?["tool_name"].string
    let cwd = call?["cwd"].string ?? ctx.callerDirectory
    // The file tools and Codex's patches are read for one thing: the developer's switch, which no agent writes
    let edited = editedPaths(tool, call?["tool_input"] ?? .null).map { resolve($0, from: cwd, home: ctx.home) }
    if edited.contains(where: { namesSwitch($0) && inFramework($0) == false }), holdsSwitch(cwd, ctx) {
      throw deny(switchReason)
    }
    guard tool == nil || tool == "Bash" || tool == "Monitor" && call?["tool_input"]["ws"] == .null,
      let command = call?["tool_input"]["command"].string
    else {
      return
    }

    let places = places(of: command, cwd: cwd, home: ctx.home)
    // dev-flow-work's own checkout runs no guard, so a call in it passes, unless it names a project's checkout too
    if inFramework(cwd), places.allSatisfy({ inFramework($0) || root(of: $0) == nil }) {
      return
    }
    // pr.noTrace is the main checkout's, which a worktree's own config, absent or edited, can't loosen. Only a
    // command that names gh reads it
    let noTrace =
      command.contains("gh") && Project.load(root: (try? WorktreeCommand.mainCheckout(ctx)) ?? ctx.root).prNoTrace
    let writesSwitch =
      places.contains(where: namesSwitch)
      || ShellCommands(command).commands.contains { $0.contains("user-prompt-submit") }
    let reason =
      writesSwitch && holdsSwitch(cwd, ctx)
      ? switchReason
      : denial(of: command, noTrace: noTrace, cwd: cwd, home: ctx.home) { head, folder in
        let flow = FlowSwitch(at: folder) ?? FlowSwitch(at: cwd) ?? FlowSwitch(at: ctx.root)
        guard let flow else {
          return true
        }

        return head.map { FlowSwitch(main: flow.main, branch: $0).isOn } ?? flow.isOn
      }
    if let reason {
      // Each denial goes on the run's log of the task of each worktree the call runs in or names, for the run's review
      logDenial(command, reason: reason, places: [cwd] + places, ctx: ctx)
      throw deny(reason)
    }
  }

  // MARK: Internal

  /// Why the flow denies an agent the command, or nil: from the simple commands it runs, its substitutions' included.
  /// With noTrace, the project's pr.noTrace, the traces an agent leaves on GitHub are denied too. isOn says whether
  /// DevFlow holds the branch a command is about, the one gh pr create's --head names or else its folder's: where the
  /// developer switched it off, nothing is denied
  static func denial(
    of command: String, noTrace: Bool = false, cwd: String = "/", home: String = "/",
    isOn: (_ head: String?, _ folder: String) -> Bool = { _, _ in true },
  ) -> String? {
    var folder = cwd
    for words in ShellCommands(command).commands {
      folder = moved(by: words, from: folder, home: home)
      if let reason = denial(of: words, noTrace: noTrace),
        isOn(head(in: words), gitFolder(of: words, from: folder, home: home))
      {
        return reason
      }
    }
    return nil
  }

  /// The files a file tool or a Codex patch writes, as the call gives them
  static func editedPaths(_ tool: String?, _ input: JSON) -> [String] {
    switch tool {
    case "Edit",
      "MultiEdit",
      "NotebookEdit",
      "Write":
      [input["file_path"].string, input["notebook_path"].string].compactMap(\.self)

    case "apply_patch":
      (input["command"].string ?? "").split(separator: "\n").compactMap { line in
        line.wholeMatch(of: /\*\*\* (?:Add File|Update File|Delete File|Move to): (.+?)\s*/).map { String($0.output.1) }
      }

    default:
      []
    }
  }

  /// Whether a path is the folder of the developer's switch or in it
  static func namesSwitch(_ path: String) -> Bool {
    "\(path)/".contains("/\(FlowSwitch.folder)/")
  }

  /// Where a denied command runs, and what it names, for the task whose worktree holds one: the folder each of its
  /// commands runs in, from the one it starts in and each cd or pushd before it, each word read from there as a path,
  /// as git -C reads a folder's bare name, and the files its redirections write
  static func places(of command: String, cwd: String, home: String) -> [String] {
    let shell = ShellCommands(command)
    var folder = cwd
    var places = shell.writes.map { resolve($0, from: cwd, home: home) }
    for words in shell.commands {
      folder = moved(by: words, from: folder, home: home)
      places += [folder] + words.map { resolve($0, from: folder, home: home) }
    }
    return places
  }

  /// The folder a simple command leaves the shell in: a cd's or a pushd's target, or the one it runs in
  static func moved(by words: [String], from folder: String, home: String) -> String {
    guard ["cd", "pushd"].contains(words.first ?? ""),
      let target = words.dropFirst().first(where: { $0.hasPrefix("-") == false })
    else {
      return folder
    }

    return resolve(target, from: folder, home: home)
  }

  /// Logs a denial on the run's log of the task of each checkout a place is in, its nearest folder with the flow's
  /// config: the task of the checkout's branch, which a detached HEAD or main doesn't have. Best effort and
  /// silent, so the denial stands as it is
  static func logDenial(_ call: String, reason: String, places: [String], ctx: Context) {
    var roots: [String] = []
    for place in places {
      if let folder = root(of: place), roots.contains(folder) == false {
        roots.append(folder)
      }
    }
    for root in roots {
      let checkout = Context(
        root: root, scripts: "\(root)/Scripts", callerDirectory: root, environment: ctx.environment,
      )
      guard let task = try? Task.current(checkout), task.exists, let state = try? task.load() else {
        continue
      }

      try? task.log { _ in
        RunLog.denial(command: call, reason: reason, stage: state.currentStage, at: state.now)
      }
    }
  }

  /// Whether a path is in dev-flow-work's own checkout, its main one or a worktree of it, which no guard holds: only the
  /// projects on the flow are held to it
  static func inFramework(_ path: String) -> Bool {
    root(of: path).map { FileManager.default.fileExists(atPath: "\($0)/Sources/DevFlow/Tool.swift") } ?? false
  }

  /// The checkout a place is in: the nearest folder up from it with the flow's config, or nil
  static func root(of place: String) -> String? {
    var folder = place
    while folder.count > 1, FileManager.default.fileExists(atPath: "\(folder)/\(Project.configFile)") == false {
      folder = (folder as NSString).deletingLastPathComponent
    }
    return folder.count > 1 ? folder : nil
  }

  /// The worktrees of the repository a folder is in, by their paths, as git lists them: none outside one
  static func worktrees(in folder: String) -> [String] {
    Shell.capture(
      ["git", "-C", folder, "worktree", "list", "--porcelain"], environment: ProcessInfo.processInfo.environment,
    )
    .lines
    .compactMap { $0.hasPrefix("worktree ") ? String($0.dropFirst("worktree ".count)) : nil }
  }

  /// A path as the shell reaches it from a folder: as it is when absolute, from the folder otherwise, and a leading
  /// ~/ from HOME, with its . and .. read and its doubled slashes as one
  static func resolve(_ path: String, from folder: String, home: String) -> String {
    URL(
      fileURLWithPath: path.hasPrefix("~/") ? home + path.dropFirst() : path,
      relativeTo: URL(fileURLWithPath: folder, isDirectory: true),
    )
    .standardized
    .path
    .replacing(/\/{2,}/, with: "/")
  }

  // MARK: Private

  /// git's own options before its command that take a value
  private static let gitOptions: Set = ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"]

  /// What makes git config write the setting it names rather than read it
  private static let writes: Set = ["set", "unset", "--add", "--replace-all", "--unset", "--unset-all"]

  /// The gh commands that leave an agent's trace on GitHub, which pr.noTrace denies
  private static let traces = [
    ["pr", "comment"], ["pr", "review"], ["issue", "comment"], ["issue", "create"], ["issue", "new"],
  ]

  private static let switchReason =
    "Only the developer switches DevFlow, by typing dev-flow on or dev-flow off in the chat. ./Scripts/dev switch prints the state."

  /// Whether the guard keeps the switch from an agent: DevFlow is on for the folder's branch, or saved on for another
  private static func holdsSwitch(_ folder: String, _ ctx: Context) -> Bool {
    (FlowSwitch(at: folder) ?? FlowSwitch(at: ctx.root)).map { $0.isOn || $0.anyOn } ?? true
  }

  /// The folder git works in for a command: its -C's, or the one it runs in
  private static func gitFolder(of words: [String], from folder: String, home: String) -> String {
    guard let git = words.firstIndex(where: { ($0 as NSString).lastPathComponent == "git" }),
      words.dropFirst(git + 1).first == "-C", git + 2 < words.count
    else {
      return folder
    }

    return resolve(words[git + 2], from: folder, home: home)
  }

  /// The branch gh pr create's --head or -H names, without the owner a fork's has, or nil
  private static func head(in words: [String]) -> String? {
    guard words.contains("pr"), words.contains("create") || words.contains("new") else {
      return nil
    }

    for (index, word) in words.enumerated() {
      if ["--head", "-H"].contains(word), index + 1 < words.count {
        return words[index + 1].split(separator: ":").last.map(String.init)
      }
      if word.hasPrefix("--head=") {
        return word.dropFirst("--head=".count).split(separator: ":").last.map(String.init)
      }
    }
    return nil
  }

  private static func deny(_ reason: String) -> Exit {
    Log.write("Denied by the flow's guardrails (dev pre-tool-use): \(reason)", to: .stderr)
    return Exit(2)
  }

  /// Why the flow denies a simple command, from its words: gh or git as any word naming it, so a wrapper such as env
  /// or sudo doesn't hide it, while a quoted mention is a word of its own, spaces and all
  private static func denial(of words: [String], noTrace: Bool) -> String? {
    // publish.sh's marker tells the pre-push hook a branch's push is its own, of a candidate the checks and the
    // review passed, so an agent's assignment of it, a command's, env's or export's, is a push past the review
    let marker = PrePushCommand.marker
    if words.contains(where: { word in
      [marker + "=", marker + "+="].contains(where: word.hasPrefix) && word.contains(where: \.isWhitespace) == false
    }) {
      return "\(marker) is publish.sh's own, for its push: open or update the PR with ./Scripts/publish.sh."
    }
    for (index, word) in words.enumerated() {
      switch (word as NSString).lastPathComponent {
      case "gh":
        guard let group = subcommand(after: index, in: words, valued: ["-R", "--repo"]) else {
          continue
        }

        let api = words[group] == "api" ? apiCall(Array(words[(group + 1)...])) : nil
        if api?.moves == true {
          return
            "Through gh api too, only the developer merges, queues or approves a PR, and no agent writes main or master: stop at S9 and tell the developer it's ready for their review."
        }
        let action = subcommand(after: group, in: words, valued: ["-R", "--repo"])
        // Help right after the command only prints it
        if let action, ["--help", "-h"].contains(words.dropFirst(action + 1).first) {
          continue
        }
        // A comment, a review, an issue opened and a gh api write are an agent's traces on GitHub, which a project
        // shared with people who don't use the flow turns off (Docs/options.md). peer-review.sh post, whose gh call
        // is the tool's own, is the one way through
        if noTrace, api?.writes ?? action.map({ traces.contains([words[group], words[$0]]) }) == true {
          return
            "This project's agents leave no trace on GitHub (pr.noTrace): only the developer comments on a PR or an issue, reviews a PR or opens an issue, and gh api runs only as a read. Tell the developer what you'd have written, and read a PR with gh pr view <number> --json <fields>. A peer's PR gets the comments the developer picked through ./Scripts/peer-review.sh post (reviewing-pr skill)."
        }
        guard words[group] == "pr", let action else {
          continue
        }

        let options = words[(action + 1)...]
        switch words[action] {
        case "merge":
          return "Only the developer merges a PR. Stop at S9 and tell them it's ready for their review."

        case "create",
          "new":
          return
            "A PR opens through ./Scripts/publish.sh once the final local gate (S8) passes: it pushes the candidate and opens the PR with its report."

        // A return to an earlier stage makes the PR a draft, from inside the tool, which only the next candidate
        // lifts: neither is an agent's own call, as the developer decided on 2026-11-18
        case "ready":
          return
            "A PR is made a draft by its task's return to an earlier stage, ./Scripts/task.sh back, and marked ready by ./Scripts/publish.sh, with the task's next candidate: neither is an agent's own call."

        case "review" where options.contains { $0 == "--approve" || $0 == "-a" }:
          return "Only the developer approves a PR. Post findings as review comments instead."

        default:
          continue
        }

      case "git":
        guard let action = subcommand(after: index, in: words, valued: gitOptions) else {
          continue
        }

        // core.hooksPath, set for this command or by git config, which a value or an unset after its name says,
        // turns the hooks off. Reading it passes
        let config = words[action] == "config" ? Array(words[(action + 1)...]) : []
        let key = config.firstIndex { $0.lowercased() == "core.hookspath" }
        if words[(index + 1)..<action].contains(where: { $0.lowercased().contains("hookspath") })
          || key.map({
            config[($0 + 1)...].contains { $0.hasPrefix("-") == false }
              || config[..<$0].contains(where: writes.contains)
          }) == true
        {
          return
            "core.hooksPath is where git runs the hooks from, Scripts/hooks as install sets it, and setting it otherwise turns them off: only the developer changes it, and ./Scripts/dev install sets it back."
        }
        let options = Array(words[(action + 1)...].prefix { $0 != "--" })
        // git takes an unambiguous prefix of a long option, so --no-veri is --no-verify. commit's -n counts as a
        // word of its own: one that only starts with a dash may be a message, as -m "- Handle nil" gives it
        let noVerify = options.contains { $0.count >= "--no-veri".count && "--no-verify".hasPrefix($0) }
        if noVerify && ["commit", "merge", "pull", "push"].contains(words[action])
          || words[action] == "commit" && options.contains("-n")
        {
          return
            "--no-verify is the developer's way around the git hooks, not an agent's: fix what the hook refused, or ask the developer."
        }
        // A push to main or master, by a refspec after the remote whose destination is either, as main, HEAD:main,
        // +main and :refs/heads/main give it. Any other push is the pre-push hook's to decide
        let refspecs = options.filter { $0.hasPrefix("-") == false }.dropFirst()
        if words[action] == "push",
          refspecs.contains(where: { spec in
            let destination = String(spec.split(separator: ":", omittingEmptySubsequences: false).last ?? "")
            return PrePushCommand.protected.contains(destination.replacing(/^\+?(refs\/heads\/)?/, with: ""))
          })
        {
          return
            "A push to main or master is a merge, which only the developer makes: push the branch with ./Scripts/publish.sh, which opens or updates its PR."
        }

      default:
        continue
      }
    }
    return nil
  }

  /// Whether a gh api call merges, queues or approves a PR, or writes main or master, read from its endpoint, its
  /// method, and its event, query and branch fields: a REST write, by a method other than GET or a field or an input
  /// that makes gh send a POST, to a merge's endpoint, a review's with event=APPROVE, main's or master's ref, or a
  /// file's contents on the default branch or either; or a GraphQL mutation that merges, queues or approves. And
  /// whether it writes at all, as every GraphQL call with its query in a field does
  private static func apiCall(_ arguments: [String]) -> (moves: Bool, writes: Bool) {
    let valued: Set = [
      "-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field", "--input", "-q", "--jq", "-t",
      "--template", "--hostname", "-p", "--preview", "--cache",
    ]
    var endpoint: String?
    var method: String?
    var sends = false
    var fields: [String: String] = [:]
    var rest = arguments[...]
    while let word = rest.popFirst() {
      // A long option's value after its =, or the next word
      let name = word.hasPrefix("--") ? String(word.prefix { $0 != "=" }) : word
      guard valued.contains(name) else {
        if word.hasPrefix("-") == false {
          endpoint = endpoint ?? word.lowercased()
        }
        continue
      }

      let value = name == word ? rest.popFirst() ?? "" : String(word.dropFirst(name.count + 1))
      switch name {
      case "--method",
        "-X":
        method = value.uppercased()

      case "--field",
        "--raw-field",
        "-f",
        "-F":
        let parts = value.split(separator: "=", maxSplits: 1).map { String($0).lowercased() }
        fields[parts.first ?? ""] = parts.count > 1 ? parts[1] : ""
        sends = true

      case "--input":
        sends = true

      default:
        break
      }
    }
    // The path it requests: a full URL's scheme and host, and a GitHub Enterprise host's /api/v3, dropped, and its
    // query, its fragment, and the slashes at either end
    let full = (endpoint ?? "").replacing(/^https?:\/\/[^\/]+/, with: "").replacing(/^\/api\/v3(?=\/)/, with: "")
    let path = String(full.prefix { $0 != "?" && $0 != "#" }).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let writes = method.map { $0 != "GET" } ?? sends
    if path == "graphql" {
      let query = fields["query"] ?? ""
      return (query.contains("mutation") && query.contains(/merge|enqueue|approve/), writes)
    }
    guard writes else {
      return (false, false)
    }

    let branch = fields["branch"]
    let moves =
      path.contains(/\/merge(s|-upstream)?$/)
      || path.contains(/\/reviews(\/\d+\/events)?$/) && fields["event"] == "approve"
      || path.contains(/\/git\/refs\/heads\/(main|master)$/)
      || path.contains(/\/contents(\/|$)/) && (branch.map(PrePushCommand.protected.contains) ?? true)
    return (moves, true)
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

/// The pre-commit hook, which pre-merge-commit runs too: it refuses a commit or a merge commit on a protected
/// branch, which changes only through a merged PR. A detached HEAD, as in a rebase or a bisect, is on no branch, and
/// passes
public enum PreCommitCommand {
  public static func run(_: [String], ctx: Context) throws {
    // dev-flow-work's own checkout runs no guard: only the projects on the flow are held to it
    guard ctx.isFramework == false, let branch = ctx.git(["symbolic-ref", "--short", "-q", "HEAD"]),
      PrePushCommand.protected.contains(branch),
      FlowSwitch(at: ctx.root)?.isOn ?? true
    else {
      return
    }

    Log.write(
      "ERROR: A commit or merge on '\(branch)' is blocked by the git hooks: \(branch) changes only through a merged PR, which the developer merges on GitHub."
    )
    Log.write(
      "Make the ticket's worktree with ./Scripts/wt.sh new <type>/<kebab-slug>. --no-verify is the developer's way around this hook, for a commit or merge of their own: an agent stops here and tells them."
    )
    throw Exit(1)
  }
}

// MARK: - ShellCommands

/// The simple commands a shell command runs, each as its words after quote removal, read without running
/// anything, the ones its command substitutions run included. Single quotes and a heredoc with a quoted
/// delimiter are literal; double quotes, an unquoted heredoc's body and unquoted text keep their substitutions,
/// `$(…)` and backticks. A substitution's text stays in its word, so an operand one builds still shows its source,
/// and a variable stays in its word as written. The files its redirections write are in `writes`. Grammar it doesn't
/// read, such as a case statement or ANSI-C quotes, is read as plain words, and what it makes of them is no move.
struct ShellCommands {
  // MARK: Lifecycle

  /// Read by scalar, as the shell reads bytes: a CRLF's \r stays in its word, as the shell keeps it, and its \n ends
  /// the line
  init(_ command: String) {
    text = command.unicodeScalars.map(Character.init)
    parse(until: nil)
  }

  /// An unquoted heredoc's body: data, but for the substitutions in it
  private init(expanding body: String) {
    text = body.unicodeScalars.map(Character.init)
    var data = ""
    readQuoted(into: &data, closing: nil)
  }

  // MARK: Internal

  private(set) var commands: [[String]] = []
  /// The files its output redirections write, its substitutions' included, as their words give them: not a
  /// descriptor one duplicates or closes
  private(set) var writes: [String] = []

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
    var writing = false  // whether that redirection writes its target
    var depth = 0  // the parentheses open inside a $(…), whose `)` doesn't close it
    func endWord() {
      if let word {
        if redirecting {
          redirecting = false
          // A file it writes, not a descriptor it duplicates or closes
          if writing, word.allSatisfy(\.isNumber) == false, word != "-" {
            writes.append(word)
          }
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
    while index < text.count {
      if text[index] == terminator, depth == 0 {
        break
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

      case "(" where next == "(" && word == nil && arithmetic(at: index) != nil:
        // Arithmetic, (( … )), where << shifts rather than opens a heredoc: read past it, as it holds no command
        index = arithmetic(at: index) ?? index
        endCommand()

      case ";",
        "(",
        ")",
        "&",
        "|":
        endCommand()
        if text[index] == "(" {
          depth += 1
        } else if text[index] == ")", depth > 0 {
          depth -= 1
        }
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
        var text = word ?? ""
        readQuoted(into: &text, closing: "\"")
        word = text

      case "`",
        "$" where next == "(":
        word = (word ?? "") + substitution()

      case "<" where next == "<" && (index + 2 < text.count && text[index + 2] == "<") == false:
        endWord()
        heredocs += heredoc()

      case "<",
        ">":
        // A redirection, here-strings included: its target is no argument, nor is a descriptor's number before it.
        // One whose operator has a > writes its target
        if word?.allSatisfy(\.isNumber) == true {
          word = nil
        }
        endWord()
        let start = index
        index += 1
        while index < text.count, "<>&|".contains(text[index]) {
          index += 1
        }
        redirecting = true
        writing = text[start..<index].contains(">")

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
    let substituted = ShellCommands(program)
    commands += substituted.commands
    writes += substituted.writes
    return String(text[start..<min(index, text.count)])
  }

  /// Where arithmetic, (( … )), that starts at the index ends, past its )), or nil when its text isn't plain
  /// arithmetic: a ;, a newline, a quote or a substitution, or a parenthesis that closes before one opens, as nested
  /// subshells' ((cmd); (cmd)) do, is read as any other command is
  private func arithmetic(at start: Int) -> Int? {
    var index = start + 2
    var depth = 0
    while index + 1 < text.count {
      let character = text[index]
      if depth == 0, character == ")", text[index + 1] == ")" {
        return index + 2
      }
      if character == "(" {
        depth += 1
      } else if character == ")" {
        depth -= 1
        if depth < 0 {
          return nil
        }
      } else if ";\n`'\"\\".contains(character) || character == "$" && text[index + 1] == "(" {
        return nil
      }
      index += 1
    }
    return nil
  }

  /// A heredoc's operator and its delimiter, whose body starts on the next line: a word, plain, or with quotes or a
  /// backslash, which make the body literal
  private mutating func heredoc() -> [Heredoc] {
    index += 2
    let stripsTabs = index < text.count && text[index] == "-"
    if stripsTabs {
      index += 1
    }
    while index < text.count, text[index] == " " || text[index] == "\t" {
      index += 1
    }
    let start = index
    while index < text.count, " \t\n;&|()<>".contains(text[index]) == false {
      index += 1
    }
    let word = String(text[start..<index])
    let delimiter = word.filter { "'\"\\".contains($0) == false }
    return word.isEmpty ? [] : [Heredoc(delimiter: delimiter, expands: delimiter == word, stripsTabs: stripsTabs)]
  }

  /// The bodies of the heredocs a line started, each to the line that is exactly its delimiter, after its
  /// leading tabs for `<<-`, or to the end. An unquoted one's substitutions run; its text is data
  private mutating func readBodies(of heredocs: [Heredoc]) {
    for heredoc in heredocs {
      var body = ""
      var ended = false
      while index < text.count, ended == false {
        let line = nextLine()
        ended = (heredoc.stripsTabs ? String(line.drop { $0 == "\t" }) : line) == heredoc.delimiter
        body += ended ? "" : line + "\n"
      }
      if heredoc.expands {
        let expanded = ShellCommands(expanding: body)
        commands += expanded.commands
        writes += expanded.writes
      }
    }
  }

  /// The text up to the next newline, which it reads past
  private mutating func nextLine() -> String {
    let end = text[index...].firstIndex(of: "\n") ?? text.count
    defer { index = min(end + 1, text.count) }
    return String(text[index..<end])
  }
}
