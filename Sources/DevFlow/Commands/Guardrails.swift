import Foundation
import TaskEngine

// MARK: - PreToolUseCommand

/// The agents' hook before each shell command, Claude Code's and Codex's alike, Monitor command, file tool call and
/// patch: it reads the tool call on stdin and denies, with exit 2 and the reason on stderr, a command making a move
/// only the developer or publish.sh makes, and a write of a task's records. A shell call or a patch it can't read is
/// denied too, since it can't tell whether the call is allowed, and so is a guarded word beside grammar it doesn't
/// read. A start it lets through is stamped in the start's worktree, with the session's id, for the start to see
/// that its session's CLI runs the hook. Every checkout's hook runs the main checkout's tool, and when that tool can't
/// run, the families let the command run, as the developer decided on 2026-11-05: the bootstrap tells the agent so.
public enum PreToolUseCommand {
  // MARK: Public

  public static func run(_: [String], ctx: Context) throws {
    let call = try? JSONDecoder().decode(JSON.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let cwd = call?["cwd"].string ?? ctx.callerDirectory
    // A start the hook lets through is stamped, which the start asks for in every checkout
    func stamp(_ command: String) {
      for start in starts(in: command, cwd: cwd, home: ctx.home) {
        HookStamp.write(start.call, session: call?["session_id"].string ?? "", root: start.root)
      }
    }
    // dev-flow-work's own checkout runs no guard, so a call in it passes, unless it names a project's checkout too
    if inFramework(cwd),
      places(of: call, cwd: cwd, home: ctx.home).allSatisfy({ inFramework($0) || root(of: $0) == nil })
    {
      if call?["tool_name"].string != "apply_patch", let command = call?["tool_input"]["command"].string {
        stamp(command)
      }
      return
    }
    // Each denial goes on the run's log of the task of each worktree the call runs in or names, for the run's review
    func denied(_ reason: String, _ what: String, _ places: [String] = []) -> Exit {
      logDenial(what, reason: reason, places: [cwd] + places, ctx: ctx)
      return deny(reason)
    }
    // Claude Code's file tools: a write under a worktree's .dev/tasks/ forges the flow's records, which only its
    // scripts write. Any other path passes
    if let tool = call?["tool_name"].string, fileTools.contains(tool) {
      let input = call?["tool_input"] ?? .null
      if let reason = fileDenial(input, cwd: cwd, home: ctx.home) {
        let path = input["file_path"].string ?? input["notebook_path"].string ?? ""
        throw denied(reason, "\(tool) \(path)", [resolve(path, from: cwd, home: ctx.home)])
      }
      return
    }
    // Codex's apply_patch: the files its patch's headers name, from its command, as Codex 0.165 gives it, or, for a
    // freeform tool, the input itself. A patch the hook can't read is denied
    if call?["tool_name"].string == "apply_patch" {
      guard let patch = call?["tool_input"]["command"].string ?? call?["tool_input"].string else {
        throw denied(
          "the hook couldn't read the patch it was given, so it can't tell whether it writes a task's records. Tell the developer: the agent's hook input may have changed, which a newer dev-flow-work reads.",
          "apply_patch",
        )
      }

      if let reason = patchDenial(patch, cwd: cwd, home: ctx.home) {
        let paths = patchPaths(patch)
        throw denied(
          reason, "apply_patch \(paths.joined(separator: " "))", paths.map { resolve($0, from: cwd, home: ctx.home) },
        )
      }
      return
    }
    // Claude Code gives a Monitor command as a Bash call under a Bash matcher, and as its own call under one that
    // includes Monitor, as `.*` does. A WebSocket watch runs no shell
    if let tool = call?["tool_name"].string, tool != "Bash", tool != "Monitor" || call?["tool_input"]["ws"] != .null {
      return
    }
    guard let command = call?["tool_input"]["command"].string else {
      throw denied(
        "the hook couldn't read the shell command it was given, so it can't tell whether the command is allowed. Tell the developer: the agent's hook input may have changed, which a newer dev-flow-work reads.",
        call?["tool_name"].string ?? "A call",
      )
    }

    // approved.sh runs a step on the developer's yes, and a checked task.sh command records their words, which only
    // the session that asked them heard: a subagent's or an in-process teammate's call, which its input names by
    // agent_id, hands the step back to the session
    let commands = ShellCommands(command).commands
    if call?["agent_id"].string.map({ $0.isEmpty == false }) == true,
      let name = commands.lazy
        .compactMap({ DevelopersWords.call($0)?.name ?? approved($0).map { _ in "dev approved" } })
        .first
    {
      throw denied(
        "\(name) records the developer's words, which only the session that asked them heard: hand the step back to it.",
        command,
      )
    }
    // The no-trace option and the deploy step are the main checkout's, which a worktree's own config, absent or
    // edited, can't loosen
    let main = (try? WorktreeCommand.mainCheckout(ctx)) ?? ctx.root
    let config = (try? JSON.read(file: URL(fileURLWithPath: "\(main)/\(Project.configFile)"))) ?? .null
    let deploy: String? =
      if case .command(let step) = Steps.entry("deploy", in: config) {
        step
      } else {
        nil
      }
    // Codex's input, which names its turn, gives its session's folder, not the workdir its shell call may run in.
    // A reason that records the developer's words is checked against the session's transcript (DevelopersWords)
    let turn = call?["turn_id"].string
    if let reason = denial(
      of: command, cwd: cwd, home: ctx.home, elsewhere: turn != nil, noTrace: Project(json: config).prNoTrace,
      deploy: deploy,
    ) ?? DevelopersWords.denial(of: commands, transcript: call?["transcript_path"].string, turn: turn) {
      throw denied(reason, command, places(of: command, cwd: cwd, home: ctx.home))
    }
    stamp(command)
  }

  // MARK: Internal

  /// What the rules guard, which a command beside grammar the reader doesn't read mustn't name: the variables
  /// anywhere, since env -S runs a name into its option, and the tools as words of their own, the scripts whose
  /// calls record the developer's words among them
  static let guarded = (
    variables: ["PR_SIZE_OVERRIDE", PrePushCommand.marker, ApprovedCommand.marker],
    tools: ["gh", "git", "sqlite3", "approved.sh", "task.sh", "dev"],
  )

  /// Claude Code's tools that write a file, each given its path
  static let fileTools: Set = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

  /// The programs that only read the files they're given, so a tee, cp, mv, rm, sqlite3 or simctl among their
  /// arguments is a name, not a command, and so is a script whose call records the developer's words
  static let readers: Set = ["grep", "rg", "cat", "jq", "head", "tail", "wc", "ls"]

  /// The shell's builtins and keywords that run no program, which a deploy step's setup is, so their words are only
  /// names
  static let builtins: Set = [
    "cd", "pushd", "popd", "export", "set", "unset", "true", "false", ":", "echo", "printf", "test", "[", "local",
    "declare", "readonly", "umask", "ulimit", "trap", "shopt",
  ]

  /// Why the flow denies an agent the command, or nil: from the simple commands it runs and the files its
  /// redirections write, then from a guarded word anywhere in it beside grammar the reader doesn't read, where those
  /// commands may not be what the shell runs. A relative path is read from the folder the command starts in, and
  /// from each one a cd or pushd moves it to, and a Codex call's start (elsewhere) by an absolute path only. With
  /// noTrace, the project's pr.noTrace, commenting, reviewing, opening an issue and any gh api write are denied too,
  /// and with deploy, the main checkout's deploy step, each program it runs
  static func denial(
    of command: String, cwd: String = "/", home: String = "", elsewhere: Bool = false, noTrace: Bool = false,
    deploy: String? = nil,
  ) -> String? {
    let shell = ShellCommands(command)
    // The folders the command moves through: the one it starts in, then each one a cd or pushd moves to, past its
    // options and --, from the one before. A call that may start elsewhere starts in a folder that doesn't exist
    // too, so a relative path to a task's record counts wherever it is
    var folders: [String] = []
    for start in elsewhere ? [cwd, workdir] : [cwd] {
      folders.append(start)
      for words in shell.commands.map(movement) where ["cd", "pushd"].contains(words.first ?? "") {
        if let target = words.dropFirst().first(where: { $0.hasPrefix("-") == false }) {
          folders.append(resolve(target, from: folders[folders.count - 1], home: home))
        }
      }
    }
    let deploys = deploy.map { invocations(of: $0, home: home) } ?? []
    if let reason = shell.commands
      .lazy
      .compactMap({ words in
        // approved.sh's own call: the words after it are its step, which it reads itself, by stricter rules, so the
        // rules here read only what leads to it
        denial(
          of: approved(words).map { Array(words[...$0]) } ?? words, in: command, folders: folders, home: home,
          noTrace: noTrace, deploys: deploys,
        )
      })
      .first
    {
      return reason
    }
    if starts(in: command, cwd: cwd, home: home, elsewhere: elsewhere).contains(where: \.held) {
      return
        "The hook can't tell which worktree this start runs in: a variable, a command substitution or a cd before it names the folder, or it's a Codex call's relative path, which Codex's hook input reads from the session's folder rather than the call's. Run the start by its script's path written out, its absolute path in Codex, <worktree>/Scripts/dev flow start …, with its options as plain words."
    }
    if let reason = recordDenial(records, shell.writes, folders: folders, home: home) {
      return reason
    }
    let tools = named(in: command)
    guard let grammar = (shell.unread + shell.commands.compactMap(program)).first,
      let word = guarded.variables.first(where: command.contains) ?? guarded.tools.first(where: tools.contains)
    else {
      return nil
    }

    // A commit's message of several lines goes in a file, and a variable is only named, as no agent sets it
    let commits = shell.commands.contains { words in
      words.indices.contains { index in
        (words[index] as NSString).lastPathComponent == "git"
          && subcommand(after: index, in: words, valued: gitOptions).map { words[$0] } == "commit"
      }
    }
    let remedy =
      grammar.hasPrefix("ANSI-C") && commits
      ? "write the commit's message to a file and commit with git commit -F <file>"
      : "\(guarded.variables.contains(word) ? "name" : "run") \(word) in a call of its own"
    return
      "The hook doesn't read \(grammar), and this command names \(word), so it can't tell whether the command makes a move only the developer or dev publish makes. Write it without \(grammar), or \(remedy)."
  }

  /// Why a file tool's call is denied: a path under a worktree's .dev/tasks/, from Write's, Edit's or MultiEdit's
  /// file_path or NotebookEdit's notebook_path
  static func fileDenial(_ input: JSON, cwd: String, home: String) -> String? {
    let path = input["file_path"].string ?? input["notebook_path"].string
    return path.flatMap { recordDenial(records, [$0], folders: [cwd], home: home) }
  }

  /// Why a Codex patch is denied: a file under a worktree's .dev/tasks/ that one of its headers adds, updates,
  /// deletes or moves a file to
  static func patchDenial(_ patch: String, cwd: String, home: String) -> String? {
    recordDenial(records, patchPaths(patch), folders: [cwd], home: home)
  }

  /// The files a Codex patch's headers add, update, delete or move a file to: a header in any case, padded or not,
  /// on a line any line ending ends, as Codex's parser may take it
  static func patchPaths(_ patch: String) -> [String] {
    patch.split(whereSeparator: \.isNewline).compactMap { line in
      line.trimmingCharacters(in: .whitespaces)
        .firstMatch(of: /^\*\*\*\s*(?:Add File|Update File|Delete File|Move to)\s*:\s*(.+)$/.ignoresCase())
        .map { String($0.1) }
    }
  }

  /// The words a command names the guarded tools by: a word of its own or a path's last part, as /usr/bin/git and
  /// "git" are, not a part of a longer name, as gh is of gh-pages; and git for a path into a .git folder, whose write
  /// moves a ref or changes a remote without git, but for the engine's cache in it, .git/dev-flow-tool
  static func named(in command: String) -> Set<String> {
    var names = Set<String>()
    for word in command.split(whereSeparator: { ($0.isLetter || $0.isNumber || "_-./~".contains($0)) == false }) {
      let parts = word.split(separator: "/", omittingEmptySubsequences: false)
      names.insert(String(parts.last ?? ""))
      // A path into the engine's cache that doesn't climb out of it
      let cached = { (git: Int) in
        parts.dropFirst(git + 1).first == "dev-flow-tool" && parts[git...].contains("..") == false
      }
      if parts.indices.contains(where: { parts[$0] == ".git" && cached($0) == false }) {
        names.insert("git")
      }
    }
    return names
  }

  /// Where a denied command runs, and what it names, for the task whose worktree holds one: the folder each of its
  /// commands runs in, from the one it starts in and each cd or pushd before it, each word read from there as a path,
  /// as git -C reads a folder's bare name, and the files its redirections write. A word's value after its = is a path
  /// too, as git --git-dir=<path> and GIT_DIR=<path> give one, and each word and value is also read from every folder
  /// the command's -C options give, each -C from the one before it, wherever in the command they stand
  static func places(of command: String, cwd: String, home: String) -> [String] {
    let shell = ShellCommands(command)
    var folder = cwd
    var places = shell.writes.map { resolve($0, from: cwd, home: home) }
    for words in shell.commands {
      let moving = movement(words)
      if ["cd", "pushd"].contains(moving.first ?? ""),
        let target = moving.dropFirst().first(where: { $0.hasPrefix("-") == false })
      {
        folder = resolve(target, from: folder, home: home)
      }
      // Every folder the command's -C options give, each from the one before it, whatever comes before or after them
      var folders = [folder]
      let attached = { (word: String) in word.hasPrefix("-C") && word.count > 2 ? String(word.dropFirst(2)) : nil }
      for (index, word) in words.enumerated() {
        if let next = index > 0 && words[index - 1] == "-C" ? word : attached(word) {
          folders.append(resolve(next, from: folders[folders.count - 1], home: home))
        }
      }
      places += folders
      for word in words {
        let value = word.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init)
        for path in [word, value, attached(word)].compactMap(\.self) {
          places += folders.map { resolve(path, from: $0, home: home) }
        }
      }
    }
    return places
  }

  /// The places a call names, whichever tool makes it: a file tool's path, a patch's files, or a shell command's
  static func places(of call: JSON?, cwd: String, home: String) -> [String] {
    let input = call?["tool_input"] ?? .null
    if let path = input["file_path"].string ?? input["notebook_path"].string {
      return [resolve(path, from: cwd, home: home)]
    }
    guard let command = input["command"].string ?? input.string else {
      return []
    }

    return call?["tool_name"].string == "apply_patch"
      ? patchPaths(command).map { resolve($0, from: cwd, home: home) }
      : places(of: command, cwd: cwd, home: home)
  }

  /// Whether a path is in dev-flow-work's own checkout, its main one or a worktree of it, which no guard holds: only
  /// the projects on the flow are held to it
  static func inFramework(_ path: String) -> Bool {
    root(of: path).map { FileManager.default.fileExists(atPath: "\($0)/Sources/DevFlow/Tool.swift") } ?? false
  }

  /// Logs a denial on the run's log of the task of each checkout a place is in, its nearest folder with the flow's
  /// config: the task of the checkout's branch, which a detached HEAD, main, or a release doesn't have. Best effort and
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

  /// The starts a command runs, flow.sh's or task.sh's, as dev's flow or task too, each with its call as the start
  /// gets it and the worktree it starts in: the parent of its script's folder, from the folder the command starts in
  /// and any cd before it. A variable or a substitution that holds the script's path, or a folder a cd before it moves
  /// to, leaves the hook unable to read which worktree that is (held), and so does a Codex call's (elsewhere) relative
  /// path, as its input gives the session's folder; an option holding one is the stamp's to take
  static func starts(in command: String, cwd: String, home: String, elsewhere: Bool = false)
    -> [(root: String, call: [String], held: Bool)]
  {
    let holds = { (word: String) in word.contains("$") || word.contains("`") }
    // A path read from the folder before it, which a held folder leaves held
    let relative = { (path: String) in path.hasPrefix("/") == false && path.hasPrefix("~/") == false }
    // Each scope's folder, and whether a variable holds it. A substitution begins in the folder of the scope around
    // it as that is when the substitution runs, which the reader has read by then, and a cd there moves only its own
    var places: [[Int]: (folder: String, held: Bool)] = [[]: (cwd, elsewhere)]
    var starts: [(root: String, call: [String], held: Bool)] = []
    let shell = ShellCommands(command)
    for (words, scope) in zip(shell.commands, shell.scopes) {
      let around = (0...scope.count).reversed().lazy.compactMap { places[Array(scope.prefix($0))] }.first
      var (folder, held) = around ?? (cwd, elsewhere)
      let moving = movement(words)
      if ["cd", "pushd"].contains(moving.first ?? ""),
        let target = moving.dropFirst().first(where: { $0.hasPrefix("-") == false })
      {
        folder = resolve(target, from: folder, home: home)
        held = holds(target) || held && relative(target)
      }
      places[scope] = (folder, held)
      // A start's script among a reader's or a builtin's words, as echo's argument, is only mentioned, so a variable
      // there holds no start, while behind any other program, a wrapper the hook doesn't read past included, it may
      // run. A mention's stamp may serve the session's next start, which is harmless: the session's CLI ran the hook
      let runs = mentions(words) ? words.count : executed(words)
      for (index, word) in words.enumerated().dropLast() {
        var name = (word as NSString).lastPathComponent
        var call = Array(words[(index + 1)...])
        // dev runs the command it's given as its script does, so dev flow start is flow.sh start
        if name == "dev", let command = call.first, ["flow", "task"].contains(command) {
          name = "\(command).sh"
          call.removeFirst()
        }
        // task.sh reads a leading --release <version> as it reads it after the command, and so is the call stamped
        if name == "task.sh" {
          call = TaskCommand.released(call)
        }
        if ["flow.sh", "task.sh"].contains(name), call.first == "start" {
          let script = resolve(word, from: folder, home: home) as NSString
          let root = (script.deletingLastPathComponent as NSString).deletingLastPathComponent
          let unread = index >= runs && (holds(word) || held && relative(word))
          starts.append((root, [String(name.dropLast(3))] + call, unread))
        }
      }
    }
    return starts
  }

  /// Where approved.sh is the program a simple command runs, by any path or as dev approved, or nil
  static func approved(_ words: [String]) -> Int? {
    let runs = executed(words)
    guard runs < words.count else {
      return nil
    }

    let name = (words[runs] as NSString).lastPathComponent
    return name == "approved.sh" || name == "dev" && words.dropFirst(runs + 1).first == "approved" ? runs : nil
  }

  /// Whether a simple command only names its words: a reader's or a builtin's, which runs none of them
  static func mentions(_ words: [String]) -> Bool {
    let runs = executed(words)
    let program = runs < words.count ? (words[runs] as NSString).lastPathComponent : ""
    return readers.contains(program) || builtins.contains(program)
  }

  /// The index of the word a simple command runs, past the reserved words and the assignments that lead it and the
  /// wrappers that run a program they're given: env, sudo, nohup, exec, timeout, nice, caffeinate, xargs, mise exec
  /// … -- and a shell given a script, each with its own arguments. Its count when none is left
  static func executed(_ words: [String]) -> Int {
    var rest = words.indices.drop { leading.contains(words[$0]) }.drop { name(words[$0]) != nil }
    while let first = rest.first {
      let after = Array(words[(first + 1)...])
      let own: Int
      switch words[first].split(separator: "/").last.map(String.init) ?? words[first] {
      case "env":
        own = env(after).count

      case "sudo":
        own = sudo(after).count

      case "exec",
        "nohup":
        own = 0

      case "timeout":
        // Its options, then its duration
        own = options(after, valued: ["-s", "-k", "--signal", "--kill-after"]) + 1

      case "nice":
        own = options(after, valued: ["-n"])

      case "caffeinate":
        own = options(after, valued: ["-t", "-w"])

      case "xargs":
        own = options(
          after,
          valued: [
            "-a", "-d", "-E", "-I", "-J", "-L", "-n", "-P", "-R", "-S", "-s", "--arg-file", "--delimiter", "--max-args",
            "--max-chars", "--max-lines", "--max-procs", "--process-slot-var",
          ],
        )

      case "mise" where ["exec", "x"].contains(after.first ?? ""):
        // Its tools, up to the -- before the program
        own = (after.firstIndex(of: "--") ?? after.count - 1) + 1

      case let shell where shells.contains(shell):
        own = after.prefix { $0.hasPrefix("-") }.count

      default:
        return first
      }
      rest = rest.dropFirst(1 + own)
    }
    return words.count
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

  /// The checkout whose task's record a resolved path is, under its .dev/tasks/ or that folder itself, or nil, each
  /// part a glob may match as the shell's does, so .dev/task* and .dev/* name the folder too. A folder that exists
  /// without a .dev/config.json, such as a fixture's, is no checkout. One that doesn't exist yet can't be told apart,
  /// so it counts, as the hook fails closed
  static func checkout(of path: String) -> String? {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    let folder = Task.folder.split(separator: "/").map(String.init)
    guard
      let start = parts.indices.dropLast(folder.count - 1).first(where: { index in
        zip(parts[index...], folder).allSatisfy { fnmatch($0, $1, FNM_PERIOD) == 0 }
      })
    else {
      return nil
    }

    let checkout = parts[..<start].joined(separator: "/")
    return FileManager.default.fileExists(atPath: "\(checkout)/\(Project.configFile)")
      || FileManager.default.fileExists(atPath: checkout) == false ? checkout : nil
  }

  /// Whether a resolved path, or one its globs expand to, is an existing checkout's root or its .dev, whose
  /// .dev/tasks/ holds anything, which removing or moving the folder takes with it
  static func holdsRecords(_ path: String) -> Bool {
    var paths = [path]
    if path.contains(where: { "*?[".contains($0) }) {
      var matches = glob_t()
      defer { globfree(&matches) }
      paths =
        glob(path, 0, nil, &matches) == 0
        ? (0..<Int(matches.gl_pathc)).compactMap { matches.gl_pathv[$0].map { String(cString: $0) } } : []
    }
    return paths.contains { path in
      let root =
        (path as NSString).lastPathComponent == Project.folder ? (path as NSString).deletingLastPathComponent : path
      return FileManager.default.fileExists(atPath: "\(root)/\(Project.configFile)")
        && (try? FileManager.default.contentsOfDirectory(atPath: "\(root)/\(Task.folder)"))?.isEmpty == false
    }
  }

  /// A word as the shell's brace expansion makes it: each comma list's alternatives in turn, nested ones included,
  /// so .dev/tasks{,.bak} is .dev/tasks and .dev/tasks.bak. A word with none is itself
  static func braces(_ word: String) -> [String] {
    let characters = Array(word)
    var depth = 0
    var open = 0
    var commas: [Int] = []
    for (index, character) in characters.enumerated() {
      if character == "{" {
        open = depth == 0 ? index : open
        commas = depth == 0 ? [] : commas
        depth += 1
      } else if character == ",", depth == 1 {
        commas.append(index)
      } else if character == "}", depth > 0 {
        depth -= 1
        if depth == 0, commas.isEmpty == false {
          let bounds = [open] + commas + [index]
          return zip(bounds, bounds.dropFirst()).flatMap { start, end in
            braces(String(characters[..<open] + characters[(start + 1)..<end] + characters[(index + 1)...]))
          }
        }
      }
    }
    return [word]
  }

  /// The programs a deploy step runs, each with its words, as the hook reads a call's: past each simple command's
  /// assignments and wrappers, less a shell builtin, which runs none, so a step's setup isn't its deploy. A relative
  /// program is read from the folder the step's cd or pushd moved to, in its scope, as starts reads a start's, as a
  /// path from the checkout's root, with no leading slash; every other path is absolute. Each is guarded, since which
  /// of several deploys can't be told from its words, as the developer decided on 2026-11-18
  static func invocations(of step: String, home: String) -> [[String]] {
    // Each scope's folder, and whether a cd took it outside the checkout: a subshell's cd moves only its own
    var places: [[Int]: (folder: String, outside: Bool)] = [[]: ("/", false)]
    var found: [[String]] = []
    let shell = ShellCommands(step)
    for (words, scope) in zip(shell.commands, shell.scopes) {
      let around = (0...scope.count).reversed().lazy.compactMap { places[Array(scope.prefix($0))] }.first
      var (folder, outside) = around ?? ("/", false)
      let moving = movement(words)
      if ["cd", "pushd"].contains(moving.first ?? ""),
        let target = moving.dropFirst().first(where: { $0.hasPrefix("-") == false })
      {
        outside = outside || target.hasPrefix("/") || target.hasPrefix("~")
        folder = resolve(target, from: folder, home: home)
      }
      places[scope] = (folder, outside)
      if ["cd", "pushd"].contains(moving.first ?? "") {
        continue
      }
      let runs = executed(words)
      guard runs < words.count, builtins.contains(words[runs]) == false else {
        continue
      }

      var call = Array(words[runs...])
      if call[0].contains("/") {
        let path = resolve(call[0], from: folder, home: home)
        call[0] = call[0].hasPrefix("/") || call[0].hasPrefix("~") || outside ? path : String(path.dropFirst())
      }
      found.append(call)
    }
    return found
  }

  // MARK: Private

  /// The words that can lead a simple command before its assignments and its name, time's -p among them
  private static let leading: Set = [
    "if", "then", "else", "elif", "do", "while", "until", "!", "{", "time", "-p", "command", "builtin",
  ]

  /// git's own options before its command that take a value
  private static let gitOptions: Set = ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"]

  /// What makes git config write the setting it names rather than read it
  private static let writes: Set = ["set", "unset", "--add", "--replace-all", "--unset", "--unset-all"]

  /// The shells whose language the guarded commands are written in
  private static let shells: Set = ["bash", "dash", "fish", "ksh", "sh", "zsh"]

  /// Why an agent's write of a task's records is denied, whichever tool makes it
  private static let records =
    "A task's records in .dev/tasks/ change only through the flow's scripts: run the dev task command for the move (./Scripts/dev task --help), or ask the developer."

  /// Why an agent's removal of a task's records is denied, which no script makes
  private static let removal =
    "Removing a task's records in .dev/tasks/, its reviews and approvals among them, is no agent's: dev merged removes them with the worktree, once its PR merges. An rm there or of its checkout's .dev or root, an mv of any of them, git clean with -x or -X, git stash with -a and git worktree remove of the worktree remove them; git clean without -x and -X keeps them. A task the developer drops before its PR merges goes on their word alone: ask them, and run ./Scripts/dev task abandon --reason <the developer's words> in its worktree."

  /// What a denial of a record whose checkout doesn't exist adds, since the hook can't tell a fixture's from it
  private static let unplaced =
    "The hook can't tell a folder that doesn't exist, or the workdir a Codex call runs in, which its input leaves out, from a checkout's: for a fixture's, make the folder first in a call of its own, then name it by its path written out."

  /// The folder a Codex call's workdir stands for, which its hook input leaves out: one that never exists
  private static let workdir = "/(the workdir the hook input leaves out)"

  private static func deny(_ reason: String) -> Exit {
    Log.write("Denied by the flow's guardrails (dev pre-tool-use): \(reason)", to: .stderr)
    return Exit(2)
  }

  /// Why the flow denies a simple command, from its words and the call it's in: a tool is any word naming it, so a
  /// wrapper such as env, sudo, xargs or find's -exec doesn't hide it, while a quoted mention is a word of its own,
  /// spaces and all, and a word a reader is given is only a name. An option's value that spells an option counts as
  /// that option. With noTrace, the project's pr.noTrace, the traces an agent leaves on GitHub are denied too
  private static func denial(
    of words: [String], in call: String, folders: [String], home: String, noTrace: Bool, deploys: [[String]],
  ) -> String? {
    let names = assigned(in: words)
    let runs = executed(words)
    if runs < words.count,
      deploys.contains(where: { invokes(Array(words[runs...]), $0, folders: folders, home: home) })
    {
      return
        "The project's deploy step ships a release, which is the developer's: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- ./Scripts/dev deploy --release <version>, which runs it in the main checkout at the commit the release's S11 validated."
    }
    let reads = runs < words.count && readers.contains((words[runs] as NSString).lastPathComponent)
    if names.contains("PR_SIZE_OVERRIDE") {
      return
        "A size past the limit is the developer's to approve: show them the count, and propose a split or ask for their yes to a count, with room for the local review's fixes. On their yes, run the size check with their words and that count, ./Scripts/dev approved --reason \"<their words>\" -- PR_SIZE_OVERRIDE=\"<their words>\" ./Scripts/dev pr-size --up-to <count>, which records their approval on the task up to it."
    }
    if names.contains(PrePushCommand.marker) {
      return
        "\(PrePushCommand.marker) is dev publish's own, for its push: open or update the PR with ./Scripts/dev publish."
    }
    if names.contains(ApprovedCommand.marker) {
      return
        "\(ApprovedCommand.marker) is dev approved's own, for the step it runs on the developer's yes: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- <step>."
    }
    for (index, word) in words.enumerated() {
      switch word.split(separator: "/").last.map(String.init) ?? word {
      case "gh":
        guard let pr = subcommand(after: index, in: words, valued: ["-R", "--repo"]) else {
          continue
        }

        // Help right after the command only prints it, as no option takes it for its value there
        let action = subcommand(after: pr, in: words, valued: ["-R", "--repo"])
        if let action, ["--help", "-h"].contains(words.dropFirst(action + 1).first) {
          continue
        }
        // A mention starts an agent on GitHub, where none runs, so a call that writes names none, as publish's body
        // names none. A read passes whatever it names: gh search, a view, a list, a status, a diff or checks
        let writes =
          words[pr] == "api"
          ? apiWrites(Array(words[(pr + 1)...]))
          : words[pr] != "search"
            && action.map { ["view", "list", "status", "diff", "checks"].contains(words[$0]) == false } == true
        if writes,
          let mention = ["@claude", "@codex"].first(where: { mention in
            words.contains { $0.range(of: mention, options: .caseInsensitive) != nil }
          })
        {
          return
            "\(mention) starts a cloud agent on GitHub, and agents only run locally: write it without the mention, as dev publish's body has none."
        }
        // The repository and its settings are the developer's to decide, as they decided on 2026-11-14: a change of
        // them runs through approved.sh, on their yes, as the API's write of a name or an archiving does
        if words[pr] == "api" && Self.writesSettings(Array(words[(pr + 1)...]))
          || words[pr] == "repo"
            && action.map({ ["edit", "delete", "archive", "unarchive", "rename"].contains(words[$0]) }) == true
        {
          return
            "The repository and its settings are the developer's to decide: ask them. On their yes, run a change of its settings, its name or its archiving with ./Scripts/dev approved --reason \"<their words>\" -- <the command>, gh repo edit or gh api -X PATCH repos/<owner>/<repo>, which records their words; deleting it is theirs, on GitHub. Read the settings with gh api repos/<owner>/<repo> or gh repo view."
        }
        if words[pr] == "api", Self.movesThroughAPI(Array(words[(pr + 1)...])) {
          return
            "Through gh api too, only the developer merges, approves or queues a PR, only dev publish opens one, and no agent writes a branch, main or master included, or a tag, marks a PR ready, updates its branch or requests changes on it: stop at S9 and tell the developer it's ready for their review. Read a PR's state with gh pr view <number> --json <fields>. A comment or a reply passes whatever it names, and so does a review's body= text."
        }
        // A release creates its tag or removes it, as the developer decided on 2026-11-13
        if words[pr] == "release", let action, ["create", "new", "delete"].contains(words[action]) {
          return
            "dev merged tags dev-flow-work's versions, on the merge of a release's PR, and a project's release tag is the developer's: on their yes, ./Scripts/dev approved --reason \"<their words>\" -- git push <remote> v<version> pushes it. A GitHub release of a tag that exists is the developer's to decide too: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- gh release create <tag> --verify-tag …, or gh release delete <tag>. Read a release with gh release view or gh release list."
        }
        // A comment, a review, an issue opened, a close's or a reopen's comment, in any spelling of -c, and a gh api
        // write, as every rule reads one
        let verb = [words[pr], action.map { words[$0] } ?? ""]
        let traces = [
          ["pr", "comment"], ["pr", "review"], ["issue", "comment"], ["issue", "create"], ["issue", "new"],
        ]
        let commented =
          ["pr", "issue"].contains(verb[0]) && ["close", "reopen"].contains(verb[1])
          && words[(pr + 1)...].contains { word in
            word == "--comment" || word.hasPrefix("--comment=")
              || shortOptions(word) && word.dropFirst().first(where: { "cRr".contains($0) }) == "c"
          }
        if noTrace, words[pr] == "api" ? writes : traces.contains(verb) || commented {
          return
            "This project's agents leave no trace on GitHub (pr.noTrace): only the developer comments on a PR or an issue, reviews a PR or opens an issue, and gh api runs only as a read. Tell the developer what you'd have written, and read a PR with gh pr view <number> --json <fields>."
        }
        guard words[pr] == "pr", let action else {
          continue
        }

        let options = Array(words[(action + 1)...].prefix { $0 != "--" })
        switch words[action] {
        case "merge":
          return "Only the developer merges a PR. Stop at S9 and tell them it's ready for their review."

        case "create",
          "new":
          return
            "A PR opens through ./Scripts/dev publish once the final local gate (S8) passes: it pushes the candidate and opens the PR with its report."

        case "edit" where options.contains { $0.firstMatch(of: /^(-[tbF]|--(title|body|body-file)(=|$))/) != nil }:
          return
            "A PR's title and body change through ./Scripts/dev publish --title <title> --body <file>, which checks them as it checks a new PR's and keeps its report."

        case "review" where set("--approve", "a", in: options, valued: "bFR"):
          return "Only the developer approves a PR. Post findings as review comments instead."

        case "review" where set("--request-changes", "r", in: options, valued: "bFR"):
          return
            "A review of a PR posts its findings as one review with the COMMENT event: gh pr review <number> --comment --body-file <file>."

        // A returned PR stays a draft, so it can't merge at what the task went back from, and its branch stays the
        // candidate the review passed, until publish.sh pushes and marks ready the next, from inside the tool
        case "ready":
          return
            "Only the flow and the developer mark a PR ready or a draft: a return (dev task back) makes it a draft, and dev publish marks it ready with the next candidate the final local gate (S8) passed. Run ./Scripts/dev flow, which names the next step."

        case "update-branch":
          return
            "gh pr update-branch moves the PR's branch past the candidate its review passed: merge origin/main into the worktree's branch, take it through S4–S8 (dev task back S4 --reason <why>), and dev publish pushes it."

        case "close":
          return
            "Closing a PR is the developer's, on GitHub, and so is removing its branch: ask them. On their yes to the branch's removal, run ./Scripts/dev approved --reason \"<their words>\" -- git push <remote> --delete <branch>."

        default:
          continue
        }

      case "git":
        guard let action = subcommand(after: index, in: words, valued: gitOptions) else {
          continue
        }

        // A setting given for this command, or by git config, which a value or an unset after its name says. Reading
        // it passes
        let config = words[action] == "config" ? Array(words[(action + 1)...]) : []
        func sets(_ given: String, key: (String) -> Bool) -> Bool {
          words[(index + 1)..<action].contains { $0.lowercased().contains(given) }
            || config.firstIndex(where: { key($0.lowercased()) }).map {
              config[($0 + 1)...].contains { $0.hasPrefix("-") == false }
                || config[..<$0].contains(where: writes.contains)
            } == true
        }
        // core.hooksPath turns the hooks off
        if sets("hookspath", key: { $0 == "core.hookspath" }) {
          return
            "core.hooksPath is where git runs the hooks from, Scripts/hooks as install sets it, and setting it otherwise turns them off: only the developer changes it, and ./Scripts/dev install sets it back."
        }
        // An alias runs a git command by a name of its own, a push's included
        if sets("alias.", key: { $0.hasPrefix("alias.") }) {
          return
            "A git alias runs a command by a name the hook can't read, a push's included: run the git command itself, by its own name."
        }
        // A push is the tool's, from inside it, publish.sh's of a PR's branch and merged.sh's of dev-flow-work's version tag,
        // or the developer's, as they decided on 2026-11-13, run on their yes as they decided on 2026-11-15. send-pack
        // is its plumbing
        if ["push", "send-pack"].contains(words[action]) {
          return
            "An agent runs no git push: ./Scripts/dev publish pushes a PR's branch, and dev merged dev-flow-work's version tags. A branch's removal and a project's release tag are the developer's: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- git push <remote> --delete <branch>, or git push <remote> v<version>. A scratch repository's own bare origin takes a fetch instead: git --git-dir=<origin> fetch <checkout> <branch>:<branch>."
        }
        let options = Array(words[(action + 1)...].prefix { $0 != "--" })
        // git takes an unambiguous prefix of a long option, so --no-veri is --no-verify
        let noVerify = options.contains { $0.count >= "--no-veri".count && "--no-verify".hasPrefix($0) }
        if noVerify && ["commit", "merge", "pull"].contains(words[action])
          || words[action] == "commit" && clustered("n", in: options, valued: "mFCctSu")
        {
          return
            "--no-verify is the developer's way around the git hooks, not an agent's: fix what the hook refused, or ask the developer."
        }
        // -x and -X remove the ignored files, a task's records among them, and -e takes a value
        if words[action] == "clean",
          clustered("x", in: options, valued: "e") || clustered("X", in: options, valued: "e")
        {
          return removal
        }
        // The folders git runs in, each -C's read from the one before, and the word after the command, which git
        // stash and git worktree take as theirs: a stash whose first word is an option, or none, is a push
        let places = words[(index + 1)..<action].indices.filter { words[$0] == "-C" }.reduce(folders) { places, flag in
          places.map { resolve(words[flag + 1], from: $0, home: home) }
        }
        let next = words.dropFirst(action + 1).first
        // A stash's -a and --all take the ignored files too, a task's records among them, in a checkout that holds them
        if words[action] == "stash", next.map({ $0.hasPrefix("-") || $0 == "push" || $0 == "save" }) ?? true,
          options.contains(where: { $0.count > 2 && "--all".hasPrefix($0) })
            || clustered("a", in: options, valued: "m"),
          places.contains(where: { root(of: $0).map(holdsRecords) == true })
        {
          return removal
        }
        // git worktree remove takes a worktree's ignored files with it, as git counts none of them: one that holds
        // records, named by its path or by its last parts, as git finds it among the repository's worktrees
        if words[action] == "worktree", next == "remove",
          let named = words.dropFirst(action + 2).first(where: { $0.hasPrefix("-") == false }),
          places.contains(where: { place in
            ([resolve(named, from: place, home: home)] + worktrees(in: place).filter { $0.hasSuffix("/\(named)") })
              .contains(where: holdsRecords)
          })
        {
          return removal
        }

      case "sqlite3" where reads == false:
        // A simulator's store anywhere in the call, as a variable, a pipe, find's -exec or a heredoc's .open gives it,
        // or a relative one in a folder the command moves through
        if ([call] + folders).contains(where: { $0.contains("CoreSimulator") || $0.contains("simctl") }) {
          return
            "A simulator's rows come from the project's datasets or through the app, never from sqlite3 on its store (validate-ui skill)."
        }

      // A boot, which bootstatus -b makes too
      case "simctl"
      where reads == false
        && (words[(index + 1)...].contains("boot")
          || words[(index + 1)...].contains("bootstatus")
            && clustered("b", in: Array(words[(index + 1)...]), valued: "")):
        return
          "A simulator boots through ./Scripts/dev run, which installs the app, or ./Scripts/dev simulators boot for a check with no app to run: both boot this checkout's own simulator under its lock and wait until it finished booting, which simctl boot and bootstatus -b go around (validate-ui skill)."

      case "tee" where reads == false:
        if let reason = recordDenial(records, files(after: index, in: words), folders: folders, home: home) {
          return reason
        }

      case "rm" where reads == false:
        if let reason = removalDenial(files(after: index, in: words), folders: folders, home: home) {
          return reason
        }

      case "cp" where reads == false,
        "mv" where reads == false:
        // The destination, -t's value or else the last word, as itself and with each source's last component after
        // it, as they place a source in a folder, up to the end of a command find's -exec runs; and mv's sources
        var operands: [String] = []
        var destination: String?
        var rest = ArraySlice(words[(index + 1)...].prefix { $0 != ";" && $0 != "+" }.flatMap(braces))
        while let word = rest.popFirst() {
          if ["-t", "--target-directory"].contains(word) {
            destination = rest.popFirst()
          } else if let value = word.firstMatch(of: /^(?:-t|--target-directory=)(.+)/)?.1 {
            destination = String(value)
          } else if word.hasPrefix("-") == false {
            operands.append(word)
          }
        }
        let target = destination ?? operands.popLast()
        // An mv removes its sources first
        if word.hasSuffix("mv"), let reason = removalDenial(operands, folders: folders, home: home) {
          return reason
        }
        // A .dev folder takes its tasks/ with it, to the target or into it, and so do its contents, .dev/.
        if let target,
          let reason = recordDenial(
            records,
            [target] + operands.map { "\(target)/\(($0 as NSString).lastPathComponent)" }
              + operands.filter { (($0 as NSString).standardizingPath as NSString).lastPathComponent == Project.folder }
              .flatMap { _ in ["\(target)/tasks", "\(target)/\(Task.folder)"] },
            folders: folders, home: home,
          )
        {
          return reason
        }

      default:
        continue
      }
    }
    return nil
  }

  /// The words after the one at the index that aren't options, the files a tee writes or an rm removes, as the
  /// shell's brace expansion makes them, up to the end of a command find's -exec runs
  private static func files(after index: Int, in words: [String]) -> [String] {
    words[(index + 1)...].prefix { $0 != ";" && $0 != "+" }.flatMap(braces).filter { $0.hasPrefix("-") == false }
  }

  /// Why an rm's or an mv's removal of the paths is denied: a task's record, or an existing checkout's root or .dev
  /// that holds them, a relative path read from each folder the command moves through
  private static func removalDenial(_ paths: [String], folders: [String], home: String) -> String? {
    paths.contains { path in folders.contains { holdsRecords(resolve(path, from: $0, home: home)) } }
      ? removal : recordDenial(removal, paths, folders: folders, home: home)
  }

  /// Whether a call's words, from the program it runs, start with a deploy step's invocation: its program by its path
  /// within a checkout, the folder up from it with the flow's config, from any folder the command moves through, when
  /// the step gives a relative one, by its path when an absolute one, and by its name otherwise
  private static func invokes(_ call: [String], _ invocation: [String], folders: [String], home: String) -> Bool {
    guard call.dropFirst().starts(with: invocation.dropFirst()) else {
      return false
    }

    let step = invocation[0]
    guard step.contains("/") else {
      return (call[0] as NSString).lastPathComponent == step
    }

    return folders.contains { folder in
      let path = resolve(call[0], from: folder, home: home)
      return step.hasPrefix("/")
        ? path == step
        : path.hasSuffix("/\(step)")
          && FileManager.default.fileExists(atPath: "\(path.dropLast(step.count))\(Project.configFile)")
    }
  }

  /// The grammar a simple command hands a program it runs to read, which the hook doesn't: eval's arguments, a
  /// shell's -c or stdin, and env's split string
  private static func program(_ words: [String]) -> String? {
    let lead = words.drop { leading.contains($0) }.drop { name($0) != nil }
    if lead.first == "eval" {
      return "eval"
    }
    for (index, word) in words.enumerated() {
      let name = word.split(separator: "/").last.map(String.init) ?? word
      let rest = Array(words[(index + 1)...])
      // A shell given -c, or one that's the command itself with no script, which reads its stdin
      if shells.contains(name),
        clustered("c", in: rest, valued: "oO") || lead.first == word && rest.allSatisfy({ $0.hasPrefix("-") })
      {
        return "a program for \(name), from -c or its stdin"
      }
      if name == "env" {
        let own = env(rest)
        if own.contains(where: { $0.hasPrefix("--s") }) || clustered("S", in: own, valued: "uCP") {
          return "env -S"
        }
      }
    }
    return nil
  }

  /// The names a simple command assigns or exports: its assignments before its name, past the reserved words
  /// and wrappers that lead it, and the arguments of a command that assigns or exports them
  private static func assigned(in words: [String]) -> [String] {
    let start = words.drop { leading.contains($0) }
    let before = start.prefix { name($0) != nil }
    var names = before.compactMap(name)
    guard let command = start.dropFirst(before.count).first else {
      return names
    }

    let arguments = start.dropFirst(before.count + 1)
    // env's and sudo's assignments wherever a wrapper puts them, as nohup env, exec env, xargs env or mise exec --
    // env do, and sudo -E NAME=value
    for (index, word) in start.enumerated() {
      let rest = Array(start.dropFirst(index + 1))
      switch word.split(separator: "/").last.map(String.init) ?? word {
      case "env":
        names += env(rest).compactMap(name)

      case "sudo":
        names += sudo(rest).compactMap(name)

      default:
        break
      }
    }
    switch command.split(separator: "/").last.map(String.init) ?? command {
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

  /// How many of a wrapper's words are its options, up to the program it runs, through a --, read as getopt reads
  /// them: a valued one takes the next word when it ends its word, a long one without = or the last of a cluster of
  /// short ones, and the rest of its word otherwise, as -n1 does
  private static func options(_ arguments: [String], valued: Set<String>) -> Int {
    var count = 0
    while count < arguments.count, arguments[count].hasPrefix("-") {
      let word = arguments[count]
      count += 1
      if word == "--" {
        break
      }
      if word.hasPrefix("--") {
        count += valued.contains(word) ? 1 : 0
      } else if let flag = word.dropFirst().firstIndex(where: { valued.contains("-\($0)") }) {
        count += word.index(after: flag) == word.endIndex ? 1 : 0
      }
    }
    return count
  }

  /// sudo's own arguments, up to the command it runs: its options, with the values theirs take, and its assignments
  private static func sudo(_ arguments: [String]) -> [String] {
    var own: [String] = []
    var rest = arguments[...]
    while let argument = rest.first, argument.hasPrefix("-") || name(argument) != nil {
      let valued = [
        "-u", "-g", "-C", "-h", "-p", "-r", "-t", "-U", "-D", "-R", "-T", "--user", "--group", "--close-from", "--host",
        "--prompt", "--role", "--type", "--other-user", "--chdir", "--chroot", "--command-timeout",
      ].contains(argument)
      own += rest.prefix(valued ? 2 : 1)
      rest = rest.dropFirst(valued ? 2 : 1)
    }
    return own
  }

  /// A simple command past the reserved words and the assignments that can lead it, where a cd or pushd starts
  private static func movement(_ words: [String]) -> [String] {
    Array(words.drop { leading.contains($0) }.drop { name($0) != nil })
  }

  /// Whether a gh api call naming a merge, an approval or a request for changes, a merge queued, a PR marked ready or
  /// its branch updated, a PR opened (repos/<owner>/<repo>/pulls, createPullRequest), or a branch or a tag written
  /// (refs/heads/, refs/tags/, git/refs, branches/, contents/,
  /// releases, createCommitOnBranch, a ref's mutation), outside a body field's text, may make it: any but a read, as
  /// apiWrites reads one. Each word is read as it is and by its path, so a query, a fragment or a host hides no
  /// endpoint. Failing closed this way reads none of GraphQL, so no spelling of a write gets past it, as the developer
  /// chose on 2026-11-07 ("Fail closed, simpler"), and for the other writes on 2026-11-13. A call to an issue's, a
  /// PR's or a commit's comments, one of them, or a reply to one, makes none, whatever it names, a review's reads only
  /// its event=, and only gh's endpoint, as gh reads the arguments, makes it one: a word elsewhere, such as an
  /// option's value, doesn't
  private static func movesThroughAPI(_ arguments: [String]) -> Bool {
    let lowered = arguments.map { $0.lowercased() }
    // A ref's or a release's write names its ref only in its payload, which may be a file
    let moves =
      /merge|approve|enqueue|request_changes|markpullrequestreadyforreview|update(pullrequest|-)branch|createpullrequest|createcommitonbranch|(create|update|delete)ref|refs\/(heads|tags)\/|\/git\/refs|branches\/|\/contents\/|(^|\/)repos\/[^\/]+\/[^\/]+\/(pulls\/?$|releases(\/|$))/
    // A review's call reads only its event=, which decides an approval, so its body and its comments' paths and text
    // pass, as gh's endpoint gives it
    let called = api(arguments)?.endpoint.map { endpoint($0.lowercased()) }
    let review = called?.wholeMatch(of: /repos\/[^\/]+\/[^\/]+\/pulls\/\d+\/reviews(\/\d+(\/events)?)?/) != nil
    // A field, in any spelling of the field options, after one or joined to it (-fkey=…, -Fkey=…, --field=key=…), is
    // read by its value, as gh sends it: a key such as allow_merge_commit names no merge, while a value, such as a
    // GraphQL query's mutation, still does. A body field passes whatever it names
    let read = lowered.indices.compactMap { index -> String? in
      let word = lowered[index]
      let after = index > 0 && lowered[index - 1].wholeMatch(of: /-[a-z]*f|--(raw-)?field/) != nil
      guard let field = after ? word : word.wholeMatch(of: /(-[a-z]*?f|--(raw-)?field=)(.+)/).map({ String($0.3) })
      else {
        return review ? nil : word
      }

      let parts = field.split(separator: "=", maxSplits: 1)
      if review {
        return parts.count == 2 && parts[0] == "event" ? String(parts[1]) : nil
      }
      return parts.count < 2 ? field : parts[0] == "body" ? nil : String(parts[1])
    }
    let comment =
      /repos\/[^\/]+\/[^\/]+\/((issues|pulls|commits)\/[^\/]+\/comments(\/\d+\/replies)?|((issues|pulls)\/)?comments\/\d+)/
    guard called?.wholeMatch(of: comment) == nil,
      read.contains(where: { $0.contains(moves) || endpoint($0).contains(moves) })
    else {
      return false
    }

    return apiWrites(arguments)
  }

  /// Whether gh api's arguments change the repository's settings: a write to exactly repos/<owner>/<repo>, however
  /// its endpoint is spelled
  private static func writesSettings(_ arguments: [String]) -> Bool {
    arguments.contains { endpoint($0).wholeMatch(of: /repos\/[^\/]+\/[^\/]+/) != nil } && apiWrites(arguments)
  }

  /// Whether gh api's arguments write, read as gh reads them, so no option's value, such as a --template's, passes
  /// for the method: the one reading of every rule. GraphQL writes, as its reads and writes share one form. Otherwise
  /// the last method given decides, so a GET is a read whatever fields it sends as its query; without one, a field or
  /// an input makes gh send a POST. An option the hook doesn't know reads as a write, failing closed
  private static func apiWrites(_ arguments: [String]) -> Bool {
    guard let call = api(arguments) else {
      return true
    }

    let path = call.endpoint.map { endpoint($0.lowercased()) } ?? ""
    return path == "graphql" || path.hasSuffix("/graphql") || call.method.map { $0.uppercased() != "GET" } ?? call.sends
  }

  /// gh api's arguments as gh reads them, each valued option taking its value, as the next word or joined, in a
  /// cluster of short options too: its
  /// endpoint when it gives exactly one, the last method given, and whether a field or an input sends a body. nil when
  /// an option the hook doesn't know, which may take a word, leaves the reading unsure
  private static func api(_ arguments: [String]) -> (endpoint: String?, method: String?, sends: Bool)? {
    let valued: Set = [
      "-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field", "--input", "-q", "--jq", "-t",
      "--template", "--hostname", "-p", "--preview", "--cache",
    ]
    let bare: Set = ["-i", "--include", "--paginate", "--silent", "--slurp", "--verbose"]
    var positionals: [String] = []
    var method: String?
    var sends = false
    var index = 0
    while index < arguments.count {
      let word = arguments[index]
      index += 1
      if word == "--" {
        positionals += arguments[index...]
        break
      }
      guard word.hasPrefix("-"), word != "-" else {
        positionals.append(word)
        continue
      }

      let long = word.hasPrefix("--")
      // A cluster of short options reads as gh reads it: its bare -i first, each alone, then one that takes a value
      let option = long ? word : "-" + word.dropFirst().drop { $0 == "i" }
      if option == "-" {
        continue
      }
      let name = long ? String(option.prefix { $0 != "=" }) : String(option.prefix(2))
      guard valued.contains(name) else {
        // Only a bare option of gh's own, alone, takes no word
        if bare.contains(option) {
          continue
        }

        return nil
      }

      let joined =
        long
        ? option.contains("=") ? String(option.drop { $0 != "=" }.dropFirst()) : nil
        : option.count > 2 ? String(option.dropFirst(2)) : nil
      let value = joined ?? arguments.dropFirst(index).first
      if joined == nil {
        index += 1
      }
      if ["-X", "--method"].contains(name) {
        method = value
      }
      sends = sends || ["-f", "--raw-field", "-F", "--field", "--input"].contains(name)
    }
    return (positionals.count == 1 ? positionals[0] : nil, method, sends)
  }

  /// gh api's endpoint as the path it requests: a full URL's scheme and host, and a GitHub Enterprise host's /api/v3,
  /// dropped, and its query, its fragment, and the slashes at either end
  private static func endpoint(_ word: String) -> String {
    let path = word.replacing(/^https?:\/\/[^\/]+/, with: "").replacing(/^\/api\/v3(?=\/)/, with: "")
    return String(path.prefix { $0 != "?" && $0 != "#" }).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
  }

  /// env's own arguments, up to the command it runs: its options, with the values -u, -C and -P take, and its
  /// assignments
  private static func env(_ arguments: [String]) -> [String] {
    var own: [String] = []
    var rest = arguments[...]
    while let argument = rest.first, argument.hasPrefix("-") || name(argument) != nil {
      let count = ["-u", "-C", "-P", "--unset", "--chdir"].contains(argument) ? 2 : 1
      own += rest.prefix(count)
      rest = rest.dropFirst(count)
    }
    return own
  }

  /// The name a word assigns, NAME=value or NAME+=value, or nil
  private static func name(_ word: String) -> String? {
    word.firstMatch(of: /^([A-Za-z_][A-Za-z0-9_]*)\+?=/).map { String($0.1) }
  }

  /// The reason given when one of the paths a command writes or removes is a task's record, a relative one read from
  /// each folder the command moves through, with what a fixture's needs when no checkout of one exists
  private static func recordDenial(_ reason: String, _ paths: [String], folders: [String], home: String) -> String? {
    let checkouts = paths.flatMap { path in folders.compactMap { checkout(of: resolve(path, from: $0, home: home)) } }
    guard checkouts.isEmpty == false else {
      return nil
    }

    return checkouts.contains { FileManager.default.fileExists(atPath: $0) } ? reason : "\(reason) \(unplaced)"
  }

  /// Whether a boolean option is set among the words: its long spelling, alone or given any value but false, or its
  /// short one, clustered too
  private static func set(_ long: String, _ short: Character, in options: [String], valued: String) -> Bool {
    options.contains { $0 == long || $0.hasPrefix(long + "=") && $0 != long + "=false" }
      || clustered(short, in: options, valued: valued)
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

// MARK: - HookStamp

/// What the agents' hook leaves in a worktree's .dev/tasks/ when it lets a start through, and the start takes: the
/// start's call as the hook read it, and the session whose CLI ran the hook, so the start sees that its own session's
/// CLI ran the hook on its own call
enum HookStamp {
  static let file = "\(Task.folder)/hook-stamp.json"

  /// Leaves the call and the session in the worktree, when it has the flow's folder. A stamp it can't write is the
  /// start's to refuse
  static func write(_ call: [String], session: String, root: String) {
    guard FileManager.default.fileExists(atPath: "\(root)/\(Project.folder)") else {
      return
    }

    try? FileManager.default.createDirectory(atPath: "\(root)/\(Task.folder)", withIntermediateDirectories: true)
    try? (JSON.object(["call": .array(call.map(JSON.string)), "session": .string(session)]).text() + "\n")
      .write(toFile: "\(root)/\(file)", atomically: true, encoding: .utf8)
  }

  /// Whether the hook stamped this call, as the start got it, in the start's own session, which takes the stamp
  /// either way. A word with a substitution or a variable stands for what the shell made of it, and ~/ for HOME
  static func take(_ call: [String], ctx: Context) -> Bool {
    let path = "\(ctx.root)/\(file)"
    let stamp = (try? JSON.read(file: URL(fileURLWithPath: path))) ?? .null
    try? FileManager.default.removeItem(atPath: path)
    let stamped = stamp["call"].elements.compactMap(\.string)
    let session = stamp["session"].string ?? ""
    return session.isEmpty == false && session == Agents.session(ctx: ctx) && stamped.count == call.count
      && zip(stamped, call).allSatisfy { seen, given in
        seen == given || seen.contains("$") || seen.contains("`")
          || seen.hasPrefix("~/") && ctx.home + seen.dropFirst() == given
      }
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
      PrePushCommand.protected.contains(branch)
    else {
      return
    }

    Log.write(
      "ERROR: A commit or merge on '\(branch)' is blocked by the git hooks: \(branch) changes only through a merged PR, which the developer merges on GitHub."
    )
    Log.write(
      "Make the ticket's worktree with ./Scripts/dev wt new <type>/<kebab-slug>. --no-verify is the developer's way around this hook, for a commit or merge of their own: an agent stops here and tells them."
    )
    throw Exit(1)
  }
}

// MARK: - ShellCommands

/// The simple commands a shell command runs, each as its words after quote removal, read without running
/// anything, the ones its command substitutions run included. Single quotes and a heredoc with a quoted
/// delimiter are literal; double quotes, an unquoted heredoc's body and unquoted text keep their substitutions,
/// `$(…)` and backticks. A substitution's text stays in its word, so an operand one builds still shows its source.
/// The files its redirections write are in `writes`. The grammar it doesn't read is named in `unread`, for the hook
/// to fail closed on: a case statement, ANSI-C quotes, and a heredoc whose delimiter isn't a word, plain, in quotes or
/// after a backslash, or never comes.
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
  /// Each command's scope: the command substitutions and ( … ) subshells it runs in, an unquoted heredoc's included,
  /// outermost first, by an id of its own, empty for the line's own. A cd in a subshell moves only its scope
  private(set) var scopes: [[Int]] = []
  /// The files its output redirections write, its substitutions' included, as their words give them: not a
  /// descriptor one duplicates or closes
  private(set) var writes: [String] = []
  /// The grammar it met and doesn't read, by name
  private(set) var unread: [String] = []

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
  /// The substitutions and subshells the reader is in, and the last id it gave one
  private var scope: [Int] = []
  private var lastScope = 0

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
          // A case's patterns end in a `)` the reader takes for a subshell's
          if word == "case", words.allSatisfy(Self.reserved.contains) {
            unread.append("a case statement")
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
        scopes.append(scope)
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
        // A subshell's ( … ) is a scope of its own, as a substitution is, so a cd there moves only its commands
        if text[index] == "(" {
          depth += 1
          lastScope += 1
          scope.append(lastScope)
        } else if text[index] == ")", depth > 0 {
          depth -= 1
          scope.removeLast()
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
        // After a $, ANSI-C quotes, whose escapes it doesn't decode: their text stays as written
        if word?.last == "$" {
          unread.append("ANSI-C quotes ($'…')")
        }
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
    lastScope += 1
    scope.append(lastScope)
    defer { scope.removeLast() }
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
    adopt(substituted.scopes)
    commands += substituted.commands
    writes += substituted.writes
    unread += substituted.unread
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

  /// A heredoc's operator and its delimiter, whose body starts on the next line. The delimiter is a word, plain,
  /// or whole in quotes or after a backslash, which make the body literal: any other is grammar it doesn't read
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
    if word.wholeMatch(of: /[\w.-]+|'[\w.-]*'|"[\w.-]*"|\\[\w.-]+/) == nil {
      unread.append("a heredoc delimiter with quotes or escapes inside it, \(word)")
    }
    let delimiter = word.filter { "'\"\\".contains($0) == false }
    return word.isEmpty ? [] : [Heredoc(delimiter: delimiter, expands: delimiter == word, stripsTabs: stripsTabs)]
  }

  /// The bodies of the heredocs a line started, each to the line that is exactly its delimiter, after its
  /// leading tabs for `<<-`. An unquoted one's substitutions run; its text is data. One whose delimiter line never
  /// comes may end where the shell ends it and the reader doesn't
  private mutating func readBodies(of heredocs: [Heredoc]) {
    for heredoc in heredocs {
      var body = ""
      var ended = false
      while index < text.count, ended == false {
        let line = nextLine()
        ended = (heredoc.stripsTabs ? String(line.drop { $0 == "\t" }) : line) == heredoc.delimiter
        body += ended ? "" : line + "\n"
      }
      if ended == false {
        unread.append("a heredoc that never reaches its \(heredoc.delimiter) line")
      }
      if heredoc.expands {
        let expanded = ShellCommands(expanding: body)
        adopt(expanded.scopes)
        commands += expanded.commands
        writes += expanded.writes
        unread += expanded.unread
      }
    }
  }

  /// Takes in the scopes of commands another reader read inside this one's scope, each id made this reader's own
  private mutating func adopt(_ inner: [[Int]]) {
    let offset = lastScope
    scopes += inner.map { scope + $0.map { $0 + offset } }
    lastScope += inner.joined().max() ?? 0
  }

  /// The text up to the next newline, which it reads past
  private mutating func nextLine() -> String {
    let end = text[index...].firstIndex(of: "\n") ?? text.count
    defer { index = min(end + 1, text.count) }
    return String(text[index..<end])
  }
}
