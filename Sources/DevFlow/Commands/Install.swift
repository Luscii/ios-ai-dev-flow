import Foundation
import TaskEngine

// MARK: - Framework

/// The framework a checkout runs on: its version, its tags, and the tag its own merges make
enum Framework {
  /// The version the framework's changelog names first: the one its checkout is
  static func version(at root: String) throws -> String {
    let changelog = (try? String(contentsOfFile: "\(root)/CHANGELOG.md", encoding: .utf8)) ?? ""
    if let version = version(in: changelog) {
      return version
    }
    throw Failure(
      "The framework at \(root) names no version in its CHANGELOG.md (a \"## <major>.<minor>.<patch>\" heading)"
    )
  }

  /// The version a commit's changelog names first: the one a merge tags, as the PR's head on GitHub left it
  static func version(of commit: String, _ ctx: Context) throws -> String {
    if let version = version(in: ctx.git(["show", "\(commit):./CHANGELOG.md"]) ?? "") {
      return version
    }
    throw Failure(
      "The merge \(commit.prefix(7)) names no version in its CHANGELOG.md (a \"## <major>.<minor>.<patch>\" heading)"
    )
  }

  /// The version of a changelog's first "## <major>.<minor>.<patch>" heading, alone on its line, so a pre-release's
  /// "## 2.0.0-beta.1" names none. Lines end at "\n" or "\r\n", as an editor may save them
  static func version(in changelog: String) -> String? {
    changelog.split(whereSeparator: \.isNewline)
      .lazy
      .compactMap { $0.wholeMatch(of: /## ([0-9]+\.[0-9]+\.[0-9]+)\s*/) }
      .first
      .map { String($0.1) }
  }

  /// The thin package's pin of the framework, as the last resolve wrote it: its location, version and revision
  static func pin(_ ctx: Context) -> JSON? {
    let resolved = (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/Scripts/Tool/Package.resolved"))) ?? .null
    return resolved["pins"].array?.first { $0["identity"].string == "dev-flow" }
  }

  /// What's wrong with the pinned checkout against the pin: a bump can run a binary another checkout built
  /// while this checkout's is the version before, until install resolves it
  static func staleCheckout(_ ctx: Context) -> String? {
    guard let pin = pin(ctx), let revision = pin["state"]["revision"].string else {
      return nil
    }

    // The pin is the exact version the manifest gives dev-flow, as SwiftPM evaluates it, whatever else it
    // depends on: the resolve that wrote Package.resolved may be of the version before
    let dump = ctx.with(["DEV_FLOW_PATH": nil]).capture(
      ["swift", "package", "dump-package", "--package-path", "\(ctx.root)/Scripts/Tool"]
    )
    guard dump.succeeded, let manifest = try? JSONDecoder().decode(JSON.self, from: Data(dump.stdout.utf8)) else {
      return
        "Scripts/Tool/Package.swift doesn't evaluate: \(dump.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    let version = pin["state"]["version"].string
    let devFlow = manifest["dependencies"]
      .elements
      .lazy
      .map { $0["sourceControl"][0] }
      .first { $0["identity"].string == "dev-flow" }
    if let pinned = devFlow?["requirement"]["exact"][0].string, pinned != version {
      return
        "Scripts/Tool/Package.swift pins dev-flow \(pinned), but the last resolve was of \(version ?? "another version"): run ./Scripts/dev install"
    }
    guard let checkout = ctx.git(["rev-parse", "HEAD"], in: ctx.frameworkCheckout), checkout != revision else {
      return nil
    }

    return
      "\(ctx.relative(ctx.frameworkCheckout)) is at \(checkout.prefix(7)), not the pin's \(revision.prefix(7))\(version.map { " (\($0))" } ?? ""): run ./Scripts/dev install"
  }

  /// The latest version tagged where the framework comes from: the thin package's pin, or the checkout's origin
  static func latestTag(of framework: String, _ ctx: Context) -> String? {
    guard let url = pin(ctx)?["location"].string ?? ctx.git(["remote", "get-url", "origin"], in: framework) else {
      return nil
    }

    let tags = ctx.capture(["git", "ls-remote", "--tags", "--refs", url], errorOutput: .discard)
      .lines
      .compactMap { $0.split(separator: "refs/tags/").last.map(String.init) }
      .compactMap { tag in tag.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/).map { _ in tag } }
    return tags.max { $0.compare($1, options: .numeric) == .orderedAscending }
  }

  /// Tags the merge merged.sh verified with the version its changelog names, and pushes the tag, once per version:
  /// the framework's merge step, since only the developer merges and publish can't tag. Main was at the commit
  /// given before the merge, past the PR's commits a rebase copied
  static func tagMerge(_ task: Task, merge commit: String, before: String, _ ctx: Context) throws {
    let version = try version(of: commit, ctx)
    guard let number = try task.load().json["pr"]["number"].int else {
      throw Failure("This task has no PR, so there's no merge to tag")
    }

    // Only the merge that brought the version in releases it. A PR merged after the release names it too, and
    // recording that merge first would otherwise tag it with the release's version
    if let before = try? self.version(of: before, ctx), before == version {
      Log.info("PR #\(number) releases nothing: its merge's changelog names \(version), as main's did before it")
      return
    }
    // A release that left a changelog file waiting, which a PR merged after it gathered the others, ships without it
    let folder = ChangesCommand.folder
    let waiting = ChangesCommand.entries(ctx.paths(["ls-tree", "-r", "-z", "--name-only", commit, "--", "\(folder)/"]))
    if waiting.isEmpty == false {
      Log.warning(
        "PR #\(number)'s merge names \(version), but holds \(waiting.joined(separator: ", ")), which it didn't gather, so \(version) isn't tagged: the next release gathers them"
      )
      return
    }

    let remote = ctx.capture(["git", "ls-remote", "--tags", "origin", "refs/tags/\(version)"])
    guard remote.succeeded else {
      throw Failure(
        "Couldn't read origin's tags, so whether \(version) is tagged isn't known: record the merge again once origin answers. \(remote.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }

    if remote.text.isEmpty == false {
      Log.info("\(version) is tagged already; the changelog names no new version")
      return
    }
    // A tag a run made here before its push failed is pushed now; a tag of another commit is refused
    let local = ctx.git(["rev-parse", "--verify", "--quiet", "refs/tags/\(version)^{commit}"])
    if let local, local != commit {
      throw Failure(
        "\(version) is tagged here on \(local.prefix(7)), not on PR #\(number)'s merge \(commit.prefix(7)): delete that tag (git tag -d \(version)), then record the merge again"
      )
    }
    guard ctx.gitOutput(["fetch", "--quiet", "origin", "main"], errorOutput: .terminal).succeeded,
      // Unsigned, whatever tag.gpgSign says, so it needs no editor or passphrase
      local != nil
        || ctx.gitOutput(["-c", "tag.gpgSign=false", "tag", version, commit], errorOutput: .terminal).succeeded
    else {
      throw Failure("Couldn't tag \(commit) as \(version)")
    }
    guard ctx.gitOutput(["push", "--quiet", "origin", version], errorOutput: .terminal).succeeded else {
      throw Failure(
        "\(version) is tagged here but not pushed: record the merge again, which pushes it, or ask the developer to push it, as no agent pushes"
      )
    }

    Log.success("Tagged PR #\(number)'s merge \(commit.prefix(7)) as \(version) and pushed it")
  }
}

// MARK: - Setup

/// What `dev install` writes into a project and `dev doctor` checks, from the framework's files the checkout
/// runs on: the link to them, the bootstrap, the shims and the hooks as copies, the skills and the process doc as
/// links through that link, the PR template as a copy, the block of AGENTS.md, and the flow's entries among the
/// project's own in the agents' configs: the guardrails' hook in Claude's settings and in Codex's block of
/// .codex/config.toml, and for the Apple set Xcode's MCP server in .mcp.json and in that block. In the framework's
/// own checkout, only what derives from its sources: the shims, the skills linked from its own Skills/, and the
/// agents' hooks, which run the main checkout's tool
struct Setup {
  // MARK: Lifecycle

  init(_ ctx: Context, framework: String) throws {
    self.ctx = ctx
    self.framework = framework
    version = try Framework.version(at: framework)
    isFramework = ctx.isFramework
    // The Apple set: the block's Apple rules, and Xcode's MCP server for both agents, which the framework's own
    // checkout never gets
    let apple = isFramework == false && ctx.project.skills.contains("apple")
    let read = { (file: String) throws -> String in
      guard let content = try? String(contentsOfFile: "\(framework)/\(file)", encoding: .utf8) else {
        throw Failure("The framework at \(framework) has no \(file)")
      }

      return content
    }
    // No shim for deploy, which is the project's own step by convention, or for the hooks' commands, nor in a
    // project for changes, since only the framework's own checkout keeps changelog files
    let unshimmed = ["deploy", "pre-commit", "pre-push", "pre-tool-use"] + (isFramework ? [] : ["changes"])
    let commands = Tool.registered.filter { unshimmed.contains($0.name) == false }
    // The framework's own checkout has its sources in their place: the bootstrap, the git hooks and the doc
    var items: [Item] =
      try isFramework
      ? []
      : [
        .link(".dev/framework", target: framework),
        .file(".dev/.gitignore", content: "tasks/\nreview/\nframework\n.env\napproved.log\n"),
        .file("Scripts/dev", content: read("Scripts/dev"), executable: true),
        .file("Scripts/hooks/pre-commit", content: read("Scripts/hooks/pre-commit"), executable: true),
        .file("Scripts/hooks/pre-push", content: read("Scripts/hooks/pre-push"), executable: true),
        .file(
          "Scripts/hooks/pre-merge-commit", content: read("Scripts/hooks/pre-merge-commit"), executable: true,
        ),
      ]
    for command in commands {
      let shim = """
        #!/bin/bash
        # \(command.summary): `dev \(command.name)`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
        exec "$(dirname "$0")/dev" \(command.name) "$@"

        """
      items.append(.file("Scripts/\(command.name).sh", content: shim, executable: true))
    }
    for set in ctx.project.skills {
      let folder = "\(framework)/Skills/\(set)"
      guard let skills = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
        throw Failure("The framework at \(framework) has no skill set \(set) (Skills/\(set)/)")
      }

      for skill in skills.sorted() where ctx.directoryExists("\(folder)/\(skill)") {
        for home in [".agents/skills", ".claude/skills"] {
          items.append(.link("\(home)/\(skill)", target: "\(Self.skillsTarget(isFramework))/\(set)/\(skill)"))
        }
      }
    }
    if isFramework == false {
      try items += [
        .link("Docs/development-process.md", target: "../.dev/framework/Docs/development-process.md"),
        .file(".github/pull_request_template.md", content: read("Templates/pull_request_template.md")),
      ]
    }
    self.items = items
    let servers = apple ? try read("Templates/mcp-apple.json") : "{}"
    mcpServers = try JSONDecoder().decode(JSON.self, from: Data(servers.utf8))["mcpServers"].fields
    codexXcode = apple ? try read("Templates/codex-apple.toml") : ""
    // In the framework's own checkout, the hook runs the main checkout's tool, as Claude's does
    let hook = try read("Templates/codex-config.toml")
    codexHook =
      isFramework
      ? hook.replacing(
        "$(git rev-parse --show-toplevel)/Scripts/dev",
        with: "$(git rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev",
      ) : hook
    let width = commands.map(\.name.count).max() ?? 0
    let table = commands.map {
      "./Scripts/\($0.name).sh".padding(toLength: width + 13, withPad: " ", startingAt: 0) + "# \($0.summary)"
    }
    // The Apple rules go to a project with the Apple set; the checks are the project's own
    let appleRules = apple ? try read("Templates/AGENTS-apple.md") : ""
    let config = (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))) ?? .null
    // Each by its name, which task.sh check takes, with its command
    let checks = ((try? Steps.checks(config)) ?? []).compactMap { check in
      check["command"].string.map { "\(check["name"].string ?? "") (`\($0)`)" }
    }
    let rules = try read("Templates/AGENTS.md")
      .replacing("{{commands}}", with: table.joined(separator: "\n"))
      .replacing("{{apple}}\n", with: appleRules)
      .replacing("{{checks}}", with: checks.joined(separator: ", "))
      .replacing("{{target}}", with: "\(ctx.project.sizeTarget)")
      .replacing("{{limit}}", with: "\(ctx.project.sizeLimit)")
    block = "\(Self.opening) \(version) -->\n\(rules)\(Self.closing)"
  }

  // MARK: Internal

  enum Item {
    case file(String, content: String, executable: Bool = false)
    case link(String, target: String)

    // MARK: Internal

    var path: String {
      switch self {
      case .file(let path, _, _),
        .link(let path, _):
        path
      }
    }
  }

  static let opening = "<!-- dev-flow"
  static let closing = "<!-- /dev-flow -->"
  static let settingsFile = ".claude/settings.json"
  static let mcpFile = ".mcp.json"
  static let codexFile = ".codex/config.toml"
  /// The agents' guardrails, as Claude Code runs them before each shell command, Monitor command and file tool call
  static let guardCommand = "\"$CLAUDE_PROJECT_DIR\"/Scripts/dev pre-tool-use"
  /// The guardrails in the framework's own checkout: the main checkout's tool, the common git folder's parent's,
  /// built from main, so a ticket's edits to the guard never guard its own session
  static let frameworkGuardCommand =
    "\"$(git -C \"$CLAUDE_PROJECT_DIR\" rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev\" pre-tool-use"
  /// The tools the guardrails read: shell commands, Monitor's, and the file tools, which never write a task's records
  static let guardedTools = ["Bash", "Monitor", "Write", "Edit", "MultiEdit", "NotebookEdit"]

  let ctx: Context
  let framework: String
  let version: String
  /// Whether the checkout is the framework's own, whose bootstrap, git hooks, doc, templates and AGENTS.md are its
  /// sources
  let isFramework: Bool
  let items: [Item]
  /// The block of AGENTS.md, markers included: the hard rules and the commands table of this version
  let block: String
  /// The servers .mcp.json gets among the project's own: Xcode's for the Apple set, and none otherwise
  let mcpServers: [String: JSON]
  /// Codex's block, in two pieces: Xcode's tables for the Apple set, empty otherwise, and the guardrails' hook
  let codexXcode: String
  let codexHook: String

  /// The block of .codex/config.toml, its markers AGENTS.md's inside a TOML comment
  var codexBlock: String {
    "# \(Self.opening) \(version) -->\n"
      + [codexXcode, codexHook].filter { $0.isEmpty == false }.joined(separator: "\n") + "# \(Self.closing)"
  }

  /// The settings with the guardrails' hook after the project's own, or nil when they run it already: a
  /// synchronous command hook with no `if` condition, under a matcher that covers each of the guarded tools. The
  /// guard's hook elsewhere, as 2.2.0's entry under Bash, gives way to that one entry, so it runs once a call
  static func guarded(_ settings: JSON, command: String) -> JSON? {
    let entries = settings["hooks"]["PreToolUse"].array ?? []
    let isGuard = { (hook: JSON) in hook["command"].string == command }
    let covered = entries.contains { entry in
      let matcher = entry["matcher"].string ?? ""
      let all =
        ["", "*"].contains(matcher)
        || (try? Regex(matcher)).map { regex in guardedTools.allSatisfy { $0.wholeMatch(of: regex) != nil } } == true
      return all
        && (entry["hooks"].array ?? []).contains {
          $0["type"].string == "command" && $0["async"].bool != true && $0["asyncRewake"].bool != true
            && $0["if"].isNull && isGuard($0)
        }
    }
    guard covered == false else {
      return nil
    }

    // The project's own entries without the guard's hook, and none it leaves empty
    let own = entries.compactMap { entry -> JSON? in
      let hooks = entry["hooks"].elements
      guard hooks.contains(where: isGuard) else {
        return entry
      }

      let kept = hooks.filter { isGuard($0) == false }
      guard kept.isEmpty == false else {
        return nil
      }

      var mine = entry
      mine["hooks"] = .array(kept)
      return mine
    }
    // Codex's default timeout, so a version's first call, which builds the tool, finishes the build
    var guarded = settings
    guarded["hooks"]["PreToolUse"] = .array(
      own + [
        [
          "matcher": .string(guardedTools.joined(separator: "|")),
          "hooks": [["type": "command", "command": .string(command), "timeout": 600]],
        ]
      ]
    )
    return guarded
  }

  /// Where a skill link points: the framework's Skills/ through the framework link, or in the framework's own
  /// checkout its Skills/. Static, since init calls it before every property is set
  static func skillsTarget(_ isFramework: Bool) -> String {
    if isFramework {
      "../../Skills"
    } else {
      "../../.dev/framework/Skills"
    }
  }

  /// The setup of the framework's files at that folder, once a pinned checkout is the pin's version: one behind its
  /// pin holds the version before's files, which may lack one this version reads, as 3.0.0's lacked the
  /// pre-merge-commit hook, so the checkout is the problem to name, with install, before anything reads them
  static func current(_ ctx: Context, framework: String) throws -> Setup {
    // A link install writes again: one to a folder that's gone, as a removed .build or a moved project leaves it,
    // and one an earlier DEV_FLOW_PATH left once it's unset, whose files aren't the pin's
    if ctx.directoryExists(framework) == false {
      throw Failure(
        "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which doesn't exist: run ./Scripts/dev install"
      )
    }
    if ctx.frameworkOverride == nil, ctx.isFramework == false, framework != ctx.frameworkCheckout {
      throw Failure(
        "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which an earlier DEV_FLOW_PATH left, and it's unset: run ./Scripts/dev install"
      )
    }
    if framework == ctx.frameworkCheckout, let stale = Framework.staleCheckout(ctx) {
      throw Failure(stale)
    }
    return try Setup(ctx, framework: framework)
  }

  /// What install would change in a project's checkout, which S5 refuses before its checks run: a config edit
  /// without install leaves the AGENTS.md block behind, and the next worktree's install would put the change in
  /// that ticket's PR. A thin package with no framework linked was never set up, so it's refused. None in a checkout
  /// with neither, as the suites' stand-ins, nor in the framework's own, whose suites check what install writes there
  static func drift(_ ctx: Context) throws -> [String] {
    guard ctx.isFramework == false else {
      return []
    }
    guard let framework = ctx.framework else {
      if ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") {
        throw Failure(
          "No framework is linked at \(ctx.relative(ctx.frameworkLink)), so the setup can't be compared with what install writes: run ./Scripts/dev install"
        )
      }
      return []
    }

    return try current(ctx, framework: framework).problems()
  }

  /// Why the project can't be set up where it is: its .dev/config.json in a subfolder of its repository, whose git
  /// hooks git would run from the top, so never, as the developer decided on 2026-11-13. Physical paths, so a
  /// checkout reached through a symlink isn't one
  static func subfolderProblem(_ ctx: Context) -> String? {
    guard let top = ctx.git(["rev-parse", "--show-toplevel"]),
      WorktreeCommand.physical(top) != WorktreeCommand.physical(ctx.root)
    else {
      return nil
    }

    return
      "\(ctx.root) is a subfolder of its repository, \(top), whose git hooks never run from there: keep .dev/ and Scripts/ at the repository's top. Nothing was changed"
  }

  /// Why .dev/config.json can't be read as the project's: a file that doesn't parse, or whose project.skills isn't a
  /// list, reads as the defaults, with no skill sets, and install would remove every skill link
  static func unreadableConfig(_ ctx: Context) -> String? {
    let path = "\(ctx.root)/\(Project.configFile)"
    guard FileManager.default.fileExists(atPath: path) else {
      return nil
    }

    let json: JSON
    do {
      json = try JSON.read(file: URL(fileURLWithPath: path))
    } catch {
      return "\(Project.configFile) can't be read: \(error). Fix it: nothing was changed"
    }
    return json["project"]["skills"].array?.allSatisfy { $0.string != nil } == true
      ? nil
      : "\(Project.configFile)'s project.skills isn't a list of skill sets, such as [\"process\"]. Fix it: nothing was changed"
  }

  /// What a ticket's or a release's start would refuse in a config, by the start's own validation, and a session's of
  /// each family, by the start's resolution of its settings and its reviewer's, for a model its prefix names. A start
  /// resolves only its own session's family
  static func startRefusals(_ config: JSON) -> [String] {
    let families = config["families"].fields.keys.sorted()
    let starts: [() throws -> Void] =
      ["ticket", "release"].map { kind in { _ = try TaskState.validate(config: config, kind: kind) } }
      + families.map { family in
        {
          guard let prefix = config["families"][family]["modelPrefix"].string, prefix.isEmpty == false else {
            throw TaskError(
              "families.\(family) in \(Project.configFile) has no modelPrefix, so no session of it starts"
            )
          }

          _ = try TaskState.resolve(model: prefix, effort: nil, in: config)
        }
      }
    var refusals = families.isEmpty ? ["\(Project.configFile) has no families, so no session's start resolves"] : []
    for start in starts {
      do {
        try start()
      } catch {
        refusals += refusals.contains("\(error)") ? [] : ["\(error)"]
      }
    }
    return refusals
  }

  /// What's wrong with what install writes, as doctor and S5 check it: an item, a link to a skill no configured set
  /// holds, the AGENTS.md block outside the framework's own checkout, Claude's settings, and the flow's entries in
  /// .mcp.json and .codex/config.toml
  func problems() -> [String] {
    let stale = staleSkills().map {
      "\($0) links to a skill no configured set has at \(version): ./Scripts/dev install removes it, and a "
        + "project that still uses the skill keeps a copy of its own there"
    }
    let block = isFramework ? nil : blockProblem()
    return items.compactMap(problem) + stale + [block, settingsProblem()].compactMap(\.self) + mergeProblems()
  }

  /// Writes an item when what's there differs, and says so. A project's own file where a link goes was refused
  /// before anything was written (owned())
  func write(_ item: Item) throws -> String? {
    let path = "\(ctx.root)/\(item.path)"
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    switch item {
    case .file(_, let content, let executable):
      let permissions = executable ? 0o755 : 0o644
      let attributes = try? FileManager.default.attributesOfItem(atPath: path)
      if (try? String(contentsOfFile: path, encoding: .utf8)) == content,
        (attributes?[.posixPermissions] as? Int ?? 0) & 0o777 == permissions
      {
        return nil
      }
      try content.write(toFile: path, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)

    case .link(_, let target):
      if let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
        if existing == target {
          return nil
        }
        try FileManager.default.removeItem(atPath: path)
      }
      try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }
    return item.path
  }

  /// What's wrong with an item as the project has it, or nil
  func problem(with item: Item) -> String? {
    let path = "\(ctx.root)/\(item.path)"
    switch item {
    case .file(_, let content, let executable):
      guard let existing = try? String(contentsOfFile: path, encoding: .utf8) else {
        return "\(item.path) is missing"
      }

      if existing != content {
        return "\(item.path) differs from version \(version)'s"
      }
      // Git skips a hook it can't run, and a shim that can't run stops a script
      return executable && FileManager.default.isExecutableFile(atPath: path) == false
        ? "\(item.path) isn't executable" : nil

    case .link(_, let target):
      guard let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
        return "\(item.path) isn't a link to the framework's"
      }

      if existing != target {
        return "\(item.path) links to \(existing), not \(target)"
      }
      return FileManager.default.fileExists(atPath: path) ? nil : "\(item.path) is a dangling link to \(target)"
    }
  }

  /// The paths where the framework's links and shims go that hold a file or a folder of the project's own, which
  /// install doesn't replace
  func owned() -> [String] {
    items.compactMap { item in
      let path = "\(ctx.root)/\(item.path)"
      // A shim is told by its exec line
      if case .file = item, item.path.hasSuffix(".sh"),
        let existing = try? String(contentsOfFile: path, encoding: .utf8)
      {
        return existing.contains(#"exec "$(dirname "$0")/dev""#) ? nil : item.path
      }
      guard case .link = item, FileManager.default.fileExists(atPath: path),
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil
      else {
        return nil
      }

      return item.path
    }
  }

  /// The framework's skill links the project has that no configured set holds at this version: a skill a later
  /// version removed, or one of a set the config no longer lists
  func staleSkills() -> [String] {
    let current = Set(items.map(\.path))
    return [".agents/skills", ".claude/skills"].flatMap { home in
      let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/\(home)")) ?? []
      return names.sorted().map { "\(home)/\($0)" }.filter { path in
        let target = try? FileManager.default.destinationOfSymbolicLink(atPath: "\(ctx.root)/\(path)")
        return current.contains(path) == false && target?.hasPrefix("\(Self.skillsTarget(isFramework))/") == true
      }
    }
  }

  /// A project's file with the flow's block replaced, or added at the end after the project's own lines, and
  /// whether that changed it: AGENTS.md's block, or Codex's, whose markers follow a TOML comment's `# `
  func merged(_ file: String, _ block: String, marker: String = "") throws -> (text: String, changed: Bool) {
    let existing = (try? String(contentsOfFile: "\(ctx.root)/\(file)", encoding: .utf8)) ?? ""
    // None of the markers, or one of each with the opening first: a lone one would make the block swallow the
    // project's own text between it and the next install's
    let openings = existing.ranges(of: marker + Self.opening).count
    let closings = existing.ranges(of: marker + Self.closing).count
    if openings + closings > 0, openings != 1 || closings != 1 || blockRange(in: existing, marker: marker) == nil {
      throw Failure(
        "\(file) has \(openings) opening and \(closings) closing dev-flow marker(s): leave one of each around the flow's block, or none, then install again. Nothing was written"
      )
    }
    guard let range = blockRange(in: existing, marker: marker) else {
      let separator = existing.isEmpty || existing.hasSuffix("\n\n") ? "" : (existing.hasSuffix("\n") ? "\n" : "\n\n")
      return (existing + separator + block + "\n", true)
    }

    return (existing.replacingCharacters(in: range, with: block), existing[range] != block)
  }

  /// The project's .mcp.json with the framework's servers set among its own, and whether that changed it, for the
  /// Apple set: a server of the framework's name is replaced. A file that isn't a JSON object, or whose mcpServers
  /// isn't one, throws, since the servers can't be added to it. Without the Apple set nothing is read or written
  func mcp() throws -> (text: String, changed: Bool) {
    guard mcpServers.isEmpty == false else {
      return ("", false)
    }

    let path = "\(ctx.root)/\(Self.mcpFile)"
    var config = JSON.object([:])
    if FileManager.default.fileExists(atPath: path) {
      guard let read = try? JSON.read(file: URL(fileURLWithPath: path)), read.object != nil,
        read["mcpServers"].isNull || read["mcpServers"].object != nil
      else {
        throw Failure(
          "\(Self.mcpFile) isn't a JSON object with its mcpServers an object, so Xcode's MCP server can't be added to it: fix it, then install again"
        )
      }

      config = read
    }
    let servers = config["mcpServers"].fields.merging(mcpServers) { _, framework in framework }
    guard JSON.object(servers) != config["mcpServers"] else {
      return ("", false)
    }

    config["mcpServers"] = .object(servers)
    return try (config.text() + "\n", true)
  }

  /// The project's .codex/config.toml with the flow's block, and whether that changed it. The flow's entries
  /// outside the block, as versions before 3.0.0 wrote the whole file, throw: TOML refuses a table defined twice,
  /// and the hook would run twice. A table the block doesn't define, as Xcode's without the Apple set, is the
  /// project's
  func codexConfig() throws -> (text: String, changed: Bool) {
    let merged = try merged(Self.codexFile, codexBlock, marker: "# ")
    let outside = merged.text.replacing(codexBlock, with: "")
    if (["pre-tool-use"] + (codexXcode.isEmpty ? [] : ["[mcp_servers.xcode]"])).contains(where: outside.contains) {
      throw Failure(
        "\(Self.codexFile) has the flow's entries outside its dev-flow block, as versions before 3.0.0 wrote the whole file: remove them, or the file when nothing else in it is the project's, then install again"
      )
    }
    return merged
  }

  /// What's wrong with the project's block, or nil
  func blockProblem() -> String? {
    let existing = (try? String(contentsOfFile: "\(ctx.root)/AGENTS.md", encoding: .utf8)) ?? ""
    guard let range = blockRange(in: existing) else {
      return "AGENTS.md has no dev-flow block (\(Self.opening) \(version) --> … \(Self.closing))"
    }

    let found = existing[range]
    if found == block {
      return nil
    }
    let marker = found.split(separator: "\n").first.map(String.init) ?? ""
    let other = marker.replacing("\(Self.opening) ", with: "").replacing(" -->", with: "")
    return other == version
      ? "AGENTS.md's dev-flow block differs from version \(version)'s"
      : "AGENTS.md's dev-flow block is version \(other), not \(version)"
  }

  /// The project's Claude settings with the guardrails' hook, and whether that changed them. Settings Claude
  /// Code couldn't read throw, since the hook can't be added to them, and so do settings that turn every hook off
  func settings() throws -> (text: String, changed: Bool) {
    let path = "\(ctx.root)/\(Self.settingsFile)"
    var settings = JSON.object([:])
    if FileManager.default.fileExists(atPath: path) {
      guard let read = try? JSON.read(file: URL(fileURLWithPath: path)), read.object != nil,
        read["hooks"].isNull || read["hooks"].object != nil,
        read["hooks"]["PreToolUse"].isNull || read["hooks"]["PreToolUse"].array != nil
      else {
        throw Failure(
          "\(Self.settingsFile) isn't a JSON object with its hooks an object and their PreToolUse a list, so the agents' guardrails can't be added to it: fix it, then install again"
        )
      }

      settings = read
    }
    if settings["disableAllHooks"].bool == true {
      throw Failure(
        "\(Self.settingsFile) sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it, then install again"
      )
    }
    guard let guarded = Self.guarded(settings, command: isFramework ? Self.frameworkGuardCommand : Self.guardCommand)
    else {
      return ("", false)
    }

    return try (guarded.text() + "\n", true)
  }

  /// What's wrong with the project's Claude settings, or nil
  func settingsProblem() -> String? {
    do {
      return try settings().changed
        ? "\(Self.settingsFile) doesn't run the flow's guardrails before each shell command, Monitor command and file tool call (dev pre-tool-use): run ./Scripts/dev install"
        : nil
    } catch {
      return "\(error)"
    }
  }

  /// What's wrong with the flow's entries in .mcp.json and .codex/config.toml: a file install can't merge them
  /// into, by its reason, or one it would change
  func mergeProblems() -> [String] {
    let merges: [(problem: String, merge: () throws -> (text: String, changed: Bool))] = [
      (
        "\(Self.mcpFile) doesn't give the agents Xcode's MCP server, as version \(version) does for the apple set", mcp,
      ),
      ("\(Self.codexFile) has no dev-flow block, or not version \(version)'s", codexConfig),
    ]
    return merges.compactMap { problem, merge in
      do {
        return try merge().changed ? "\(problem): run ./Scripts/dev install" : nil
      } catch {
        return "\(error)"
      }
    }
  }

  // MARK: Private

  private func blockRange(in text: String, marker: String = "") -> Range<String.Index>? {
    guard let start = text.range(of: marker + Self.opening),
      let end = text.range(of: marker + Self.closing, range: start.upperBound..<text.endIndex)
    else {
      return nil
    }

    return start.lowerBound..<end.upperBound
  }
}

// MARK: - InstallCommand

/// install.sh: sets a project up on the framework it runs on, and again after a version bump: the link to the
/// framework, the bootstrap and the shims, the hooks, the skills and the process doc, the PR template, the block
/// of AGENTS.md, and the flow's entries among the project's own: the Claude hook in its settings, Codex's block of
/// .codex/config.toml, and for the Apple set Xcode's MCP server in .mcp.json. Everything outside the blocks and
/// those entries is the project's. A second run changes nothing.
public enum InstallCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if let refusal = Setup.subfolderProblem(ctx) ?? Setup.unreadableConfig(ctx) {
      throw Failure(refusal)
    }
    let setup = try Setup(ctx, framework: framework(ctx))
    // Read before anything is written, so a file it can't merge into, or a project's own file where a link goes,
    // leaves the project as it was
    let settings = try setup.settings()
    let merges = try [(Setup.mcpFile, setup.mcp()), (Setup.codexFile, setup.codexConfig())]
    // The framework's own AGENTS.md is hand-written
    let agents = setup.isFramework ? nil : try setup.merged("AGENTS.md", setup.block)
    let owned = setup.owned()
    if let last = owned.last {
      let paths = owned.count == 1 ? last : owned.dropLast().joined(separator: ", ") + " and \(last)"
      throw Failure(
        owned.count == 1
          ? "\(paths) is the project's own, where the framework's link or shim goes. Move it, then install again: nothing was written"
          : "\(paths) are the project's own, where the framework's links or shims go. Move each, then install again: nothing was written"
      )
    }
    var written: [String] = []
    for item in setup.items {
      if let path = try setup.write(item) {
        written.append(path)
      }
    }
    // Install made these links, so a skill the sets no longer hold leaves with its own
    for path in setup.staleSkills() {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(path)")
      written.append("\(path) removed: no configured set has it at \(setup.version)")
    }
    let hooks = "Scripts/hooks"
    if ctx.git(["config", "core.hooksPath"]) != hooks {
      guard ctx.gitOutput(["config", "core.hooksPath", hooks], errorOutput: .terminal).succeeded else {
        throw Failure("Couldn't set core.hooksPath to \(hooks)")
      }

      written.append("core.hooksPath = \(hooks)")
    }
    if let agents, agents.changed {
      try agents.text.write(toFile: "\(ctx.root)/AGENTS.md", atomically: true, encoding: .utf8)
      written.append("AGENTS.md (the dev-flow \(setup.version) block)")
    }
    if settings.changed {
      try FileManager.default.createDirectory(atPath: "\(ctx.root)/.claude", withIntermediateDirectories: true)
      try settings.text.write(toFile: "\(ctx.root)/\(Setup.settingsFile)", atomically: true, encoding: .utf8)
      written.append("\(Setup.settingsFile) (the agents' guardrails)")
    }
    for (file, merge) in merges where merge.changed {
      let path = "\(ctx.root)/\(file)"
      try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
      )
      try merge.text.write(toFile: path, atomically: true, encoding: .utf8)
      written.append("\(file) (the flow's entries)")
    }
    if written.isEmpty {
      Log.success("The project is set up for dev-flow \(setup.version); nothing to change")
    } else {
      for path in written {
        Log.write("  \(path)")
      }
      Log.success("Set up for dev-flow \(setup.version): \(written.count) changed")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: install.sh

    Sets the project up on the framework its thin package pins, or on the folder DEV_FLOW_PATH names: the
    link .dev/framework to the framework's files, the bootstrap and the shims in Scripts/, the git hooks, the
    skills of the configured sets into .agents/skills and .claude/skills, where it removes its links to any
    skill they no longer hold, Docs/development-process.md, the PR template, the dev-flow block of AGENTS.md
    between its markers, and the flow's entries among the project's own: the agents' guardrails hook in
    .claude/settings.json and in the dev-flow block of .codex/config.toml, and, when project.skills lists
    apple, Xcode's MCP server in .mcp.json and in that block.
    Everything outside the markers and those entries is the project's. Running it again changes nothing.
    In the framework's own checkout, whose bootstrap, git hooks, doc, templates and AGENTS.md are its sources,
    it writes the shims, the configured sets' skills linked from its own Skills/, and the agents' hooks, which
    run the main checkout's tool. A project's own file where a link or a shim goes stops it before anything is
    written, and so do a project in a subfolder of its repository and a config that doesn't parse or whose
    project.skills isn't a list.
    """

  /// The framework's files to set the project up on: the override, this checkout when it's the framework, or
  /// the pinned checkout, resolved so it's the pin's version
  static func framework(_ ctx: Context) throws -> String {
    if let framework = ctx.frameworkOverride ?? (ctx.isFramework ? ctx.root : nil) {
      return framework
    }
    let package = "\(ctx.root)/Scripts/Tool"
    guard ctx.fileExists("\(package)/Package.swift") else {
      throw Failure("No Scripts/Tool package pins the framework, and DEV_FLOW_PATH names no folder of it")
    }

    // Every time: a bump can run a binary another checkout built while this checkout's checkout is still the
    // version before
    Log.step("Resolving the pinned framework...")
    guard ctx.run(["swift", "package", "resolve", "--package-path", package]) == 0,
      ctx.directoryExists(ctx.frameworkCheckout)
    else {
      throw Failure("The pinned framework didn't resolve into \(ctx.relative(ctx.frameworkCheckout))")
    }

    return ctx.frameworkCheckout
  }
}

// MARK: - DoctorCommand

/// doctor.sh: checks a project's setup against the framework version it runs on, and names what's wrong
public enum DoctorCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if let refusal = Setup.subfolderProblem(ctx) ?? Setup.unreadableConfig(ctx) {
      throw Failure(refusal)
    }
    guard let framework = ctx.framework else {
      throw Failure(
        "No framework is linked at \(ctx.relative(ctx.frameworkLink)). Set the project up: ./Scripts/dev install"
      )
    }

    let setup = try Setup.current(ctx, framework: framework)
    if let override = ctx.frameworkOverride {
      Log.warning("A path override is in use, DEV_FLOW_PATH=\(override), not the pinned version")
    }
    // What install fixes, then what it doesn't
    var fixable = setup.problems()
    if ctx.git(["config", "core.hooksPath"]) != "Scripts/hooks" {
      fixable.append("The git hooks aren't installed: core.hooksPath isn't Scripts/hooks")
    }
    let problems = fixable + configProblems(ctx) + schemeProblems(ctx) + ignoreProblems(ctx)
    computerWarnings(ctx).forEach { Log.warning($0) }
    if let merges = mergeSettings(ctx) {
      Log.warning(merges)
    }
    // dev-flow's own vault is optional: without it, a run's review logs dev-flow's findings in the project's backlog
    if let vault = ctx.frameworkVault, ctx.directoryExists(vault) == false {
      Log.info(
        "The dev-flow vault folder \(vault) doesn't exist on this computer: check DEV_FLOW_FRAMEWORK_VAULT in \(ctx.settingsFile)"
      )
    } else if ctx.frameworkVault == nil {
      Log.info(ctx.frameworkVaultUnset)
    }
    if let config = try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)")) {
      Log.info(
        "Steps: \(Steps.names.lazy.map { Steps.describe($0, config: config, ctx: ctx) }.joined(separator: "; "))"
      )
      // An app's simulators stay booted after a task's check, holding the Mac's memory, unless its idle step
      // shuts them down. The step is optional, so this warns
      if ctx.isFramework == false, ctx.project.skills.contains("apple"),
        Steps.resolve("idle", config: config, ctx: ctx) == .missing
      {
        Log.warning(
          "No idle step, so a task's simulators stay booted once its check ends: give steps.idle in \(Project.configFile), \"./Scripts/simulators.sh shutdown\" or {\"skip\": \"<why>\"}"
        )
      }
    }
    if let latest = Framework.latestTag(of: framework, ctx) {
      let note = latest == setup.version ? "the latest" : "the latest tag is \(latest)"
      Log.info("dev-flow \(setup.version), \(note)")
    } else {
      Log.info("dev-flow \(setup.version); the latest tag couldn't be read")
    }
    guard problems.isEmpty else {
      for problem in problems {
        Log.error(problem)
      }
      let install =
        fixable.isEmpty
        ? ""
        : fixable.count == problems.count
          ? ", which ./Scripts/dev install fixes" : ". ./Scripts/dev install fixes the first \(fixable.count)"
      throw Failure("\(problems.count) problem(s)\(install)")
    }

    Log.success("The project is set up for dev-flow \(setup.version)")
  }

  // MARK: Internal

  static let usage = """
    Usage: doctor.sh

    Checks the project's setup against the framework version it runs on, and exits 1 naming each problem, and
    install for those it fixes: a missing shim, hooks not installed, an invalid or incomplete config, one a
    ticket's or a release's start would refuse, .worktrees/ or Scripts/Tool/.build/ that git doesn't ignore, a
    framework link to a folder that's gone or one an earlier DEV_FLOW_PATH left, a UI-test scheme it names that the
    workspace or the Xcode project lacks, a missing or dangling skill or doc link,
    a link to a skill no configured set holds, an AGENTS.md block missing or of another version, a PR template
    differing from the version's, Claude's settings without the guardrails' hook, a .codex/config.toml without
    the version's block or with the flow's entries outside it, and, for the apple set, a .mcp.json without
    Xcode's MCP server. A pinned checkout behind its pin, as a pull of a bump without install leaves it, is
    the one problem it names, before anything reads the version before's files, and so are a project in a
    subfolder of its repository, whose git hooks never run, and a config that doesn't parse or whose
    project.skills isn't a list. It warns of GitHub settings that allow a merge other than the flow's squash of
    a PR's title and description, with its branch deleted, naming the gh api command that changes them.
    It reports the version against the latest tag, and a path override in use. It warns of what this computer
    lacks for the flow: mise, gh, the review command of each family the reviewers are of, signed in for codex and
    claude where a reviewer runs, in the environment DEV_FLOW_REVIEWER_ENV adds to, the vault the main
    checkout's .dev/.env sets and its folder, Xcode's permission when the project's agents use its MCP
    server, and, for a project the apple set ships on the Mac, the terminal's Screen Recording, Accessibility
    and Automation of System Events, which validate-ui's steps there need, read without asking for any, with
    System Events launched hidden to answer. It also warns of a project.vault in the config, which .dev/.env
    holds now, and notes when this computer names no dev-flow vault, DEV_FLOW_FRAMEWORK_VAULT in
    ~/.config/dev-flow/settings, or one that isn't a folder.
    In the framework's own checkout, it checks what install writes there.
    """

  /// What this computer lacks for the flow that doctor can check, as the README's "A new computer" lists it:
  /// warnings, since dev install fixes none of them
  static func computerWarnings(_ ctx: Context) -> [String] {
    var tools: [(command: [String], fix: String, ctx: Context)] = [
      (
        ["mise", "--version"], "mise isn't installed, and it installs the tools a project pins: brew install mise", ctx,
      ),
      (["gh", "auth", "status"], "gh isn't installed or signed in, or GitHub can't be reached: gh auth login", ctx),
    ]
    // The review command of each family the config's reviewers are of, as this computer runs it (Agents), signed in
    // in the environment a review runs it in
    let reviewer = Context(
      root: ctx.root, scripts: ctx.scripts, callerDirectory: ctx.callerDirectory, environment: Review.environment(ctx),
    )
    let needs =
      "or name what its sign-in needs, such as its config folder, in DEV_FLOW_REVIEWER_ENV in \(ctx.vaultFile)"
    var reviews: [String] = []
    let config = (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))) ?? .null
    let reviewed = Dictionary(grouping: config["families"].fields.keys.sorted()) {
      TaskState.family(of: config["families"][$0]["reviewer"]["model"].string ?? "", in: config) ?? ""
    }
    for (family, sessions) in reviewed.sorted(by: { $0.key < $1.key }) where family.isEmpty == false {
      let whose = "it reviews \(sessions.joined(separator: " and ")) sessions' work"
      switch Agents.review(of: family, ctx: ctx) {
      case nil:
        reviews.append(
          "No command on this computer reviews as the \(family) family's models, and \(whose): set \(Agents.key("REVIEW", family))=<command> in \(ctx.vaultFile)"
        )

      case "codex":
        tools.append(
          (
            ["codex", "login", "status"],
            "codex isn't installed or signed in where a reviewer runs, and \(whose): codex login, \(needs)", reviewer,
          )
        )

      case "claude":
        tools.append(
          (
            ["claude", "auth", "status"],
            "claude isn't installed or signed in where a reviewer runs, and \(whose): claude auth login, \(needs)",
            reviewer,
          )
        )

      case let command?:
        if let why = Agents.unavailable(command, ctx: ctx) {
          reviews.append("\(why), and \(whose): see \(Agents.key("REVIEW", family)) in \(ctx.vaultFile)")
        }
      }
    }
    var warnings = tools.filter { tool in
      let result = tool.ctx.capture(tool.command, errorOutput: .discard)
      // claude's status is JSON, whose loggedIn says it whatever the exit status
      let json =
        tool.command[0] == "claude" ? try? JSONDecoder().decode(JSON.self, from: Data(result.stdout.utf8)) : nil
      return result.succeeded == false || json.map { $0["loggedIn"].bool != true } == true
    }
    .map(\.fix)
    warnings += reviews
    if let vault = ctx.vault {
      if ctx.directoryExists(vault) == false {
        warnings.append(
          "The vault folder \(vault) doesn't exist on this computer: check DEV_FLOW_VAULT in \(ctx.vaultFile)"
        )
      }
    } else {
      warnings.append(ctx.vaultUnset)
    }
    if let folder = ctx.project.vault, folder.isEmpty == false {
      warnings.append(
        "\(Project.configFile)'s project.vault, \(folder), is each clone's to set now: write DEV_FLOW_VAULT=<the folder of the project's notes, from / or ~/> in \(ctx.vaultFile), which git ignores, and remove it from the config"
      )
    }
    if StartGates.usesXcode(ctx), let main = try? WorktreeCommand.mainCheckout(ctx) {
      let folders = StartGates.xcodeStatus(ctx).flatMap(StartGates.permittedFolders)
      if folders.map({ StartGates.permits($0, main) }) != true {
        warnings.append(
          "\(folders == nil ? "Xcode's MCP server status couldn't be read" : "Xcode doesn't permit \(main)"), so its MCP server won't serve the previews. Install Xcode, and permit the main checkout: sudo xcrun mcp-server allow-folder \(main) --always"
        )
      }
    }
    return warnings + MacPermission.warnings(ctx)
  }

  /// The folders git doesn't ignore that it must, as git check-ignore reads them: the worktrees', which git add -A in
  /// the main checkout would add as embedded repositories, and the thin package's build. Install writes no ignores
  static func ignoreProblems(_ ctx: Context) -> [String] {
    let folders =
      [".worktrees/"] + (ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") ? ["Scripts/Tool/.build/"] : [])
    return folders.filter { ctx.gitOutput(["check-ignore", "-q", $0]).succeeded == false }.map {
      "git doesn't ignore \($0): add it to .gitignore"
    }
  }

  /// How the project's GitHub repository merges otherwise than the flow, which squashes a PR into one commit of its
  /// title and description and deletes its branch. Nil when it matches, or gh can't read it, which the gh warning names
  static func mergeSettings(_ ctx: Context) -> String? {
    let read = ctx.capture(["gh", "api", "repos/{owner}/{repo}"], in: ctx.root, errorOutput: .discard)
    guard read.succeeded, let repo = try? JSONDecoder().decode(JSON.self, from: Data(read.stdout.utf8)) else {
      return nil
    }

    let flow = [
      ("allow_merge_commit", "false", "merge commits"), ("allow_rebase_merge", "false", "rebase merges"),
      ("allow_squash_merge", "true", "no squash merges"),
      ("squash_merge_commit_title", "PR_TITLE", "a squash commit's title other than the PR's"),
      ("squash_merge_commit_message", "PR_BODY", "a squash commit's message other than the PR's description"),
      ("delete_branch_on_merge", "true", "a merged PR's branch kept"),
    ]
    // GitHub gives only an admin the settings, so a setting it leaves out is none to name
    let off = flow.filter { key, value, _ in
      repo[key] != .null && (repo[key].string ?? repo[key].bool.map { "\($0)" }) != value
    }
    guard off.isEmpty == false else {
      return nil
    }

    // The repository read, by its name and its host, so the command changes it whichever remote gh would take
    let host = repo["html_url"].string.flatMap { URL(string: $0)?.host }.map {
      $0 == "github.com" ? "" : "--hostname \($0) "
    }
    let fields = flow.map { "-F \($0.0)=\($0.1)" }
    return
      "GitHub allows \(off.map(\.2).joined(separator: ", ")) in this repository, where the flow squashes each PR into one commit of its title and description, and deletes its branch. They're the developer's to decide: ask them, and on their yes run ./Scripts/approved.sh --reason \"<their words>\" -- gh api \(host ?? "")-X PATCH repos/\(repo["full_name"].string ?? "{owner}/{repo}") \(fields.joined(separator: " "))"
  }

  /// What .dev/config.json lacks for the flow to run
  static func configProblems(_ ctx: Context) -> [String] {
    let json: JSON
    do {
      json = try JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
    } catch {
      return ["\(Project.configFile) can't be read: \(error)"]
    }
    let families = json["families"].object ?? [:]
    let stages = json["checklists"]["ticket"].array ?? []
    let required: [(String, Bool)] = [
      ("project.name, a name", json["project"]["name"].string.map { $0.isEmpty == false } ?? false),
      ("project.skills, a list of skill sets", json["project"]["skills"].array != nil),
      (
        "families, each with its modelPrefix, its efforts, and its reviewer's model and effort",
        families.isEmpty == false
          && families.values.allSatisfy {
            $0["modelPrefix"].string != nil && ($0["efforts"].array ?? []).isEmpty == false
              && $0["reviewer"]["model"].string != nil && $0["reviewer"]["effort"].string != nil
          },
      ),
      ("steps.check, a list of checks each with its name and command", (try? Steps.checks(json)) != nil),
      (
        "checklists.ticket, its stages each with id, title and an owner of session, reviewer or developer",
        stages.isEmpty == false
          && stages.allSatisfy {
            $0["id"].string != nil && $0["title"].string != nil
              && ["session", "reviewer", "developer"].contains($0["owner"].string ?? "")
          },
      ),
    ]
    var problems = required.filter { $0.1 == false }.map { "\(Project.configFile) lacks \($0.0)" }
    // A reviewer is a model of another family, or of its own with its reason, at an effort that family lists, as the
    // engine resolves it when a task starts
    for (name, family) in families.sorted(by: { $0.key < $1.key }) {
      guard let model = family["reviewer"]["model"].string, let effort = family["reviewer"]["effort"].string else {
        continue
      }

      let reviewer = "\(Project.configFile)'s \(name) reviewer \(model)"
      guard let reviewers = families.first(where: { model.hasPrefix($0.value["modelPrefix"].string ?? "\u{0}") })
      else {
        problems.append("\(reviewer) is of no family: no modelPrefix starts it")
        continue
      }

      if reviewers.key == name, (family["reviewer"]["reason"].string ?? "").isEmpty {
        problems.append("\(reviewer) is of its own family: give its reason, or a reviewer of another family")
      }
      let efforts = reviewers.value["efforts"].array?.compactMap(\.string) ?? []
      if efforts.contains(effort) == false {
        problems.append("\(reviewer) at \(effort): \(reviewers.key) models have no \(effort) effort")
      }
    }
    // The other steps, as the stages resolve them: a command that can run, or a skip with its reason. A project
    // with platforms has screens, so it has verify-ui or skips it
    let platforms = json["project"]["platforms"].elements.isEmpty == false
    for check in (try? Steps.checks(json)) ?? [] {
      if let problem = commandProblem(check["command"].string ?? "", ctx) {
        problems.append("\(Project.configFile)'s steps.check \(check["name"].string ?? "") runs \(problem)")
      }
    }
    for name in Steps.names where name != "check" {
      switch Steps.resolve(name, config: json, ctx: ctx) {
      case .malformed(let what):
        problems.append("\(Project.configFile)'s steps.\(name) is \(what)")

      case .command(let command, let source) where source == "config":
        if let problem = commandProblem(command, ctx) {
          problems.append("\(Project.configFile)'s steps.\(name) runs \(problem)")
        }

      case .missing where name == "verify-ui" && platforms:
        problems.append(
          "\(Project.configFile) lists platforms but no verify-ui step: give steps.verify-ui, its command or {\"skip\": \"<why>\"}, or an executable Scripts/verify-ui.sh"
        )

      default:
        break
      }
    }
    // What a start would refuse besides, by its own validation, once nothing above is wrong
    return problems.isEmpty ? Setup.startRefusals(json).map { "A start refuses it: \($0)" } : problems
  }

  /// The UI-test schemes the config names that the workspace, or the Xcode project without one, doesn't have: only
  /// its listing's Schemes section counts, never a target or a configuration of the name. As the Apple commands
  /// choose what to build, which the engine can't import. Unchecked, with a note, when there's neither or no listing
  static func schemeProblems(_ ctx: Context) -> [String] {
    let named = [("uiTestScheme", ctx.project.uiTestScheme), ("watchUITestScheme", ctx.project.watchUITestScheme)]
      .compactMap { key, scheme in scheme.map { (key, $0) } }
    guard named.isEmpty == false else {
      return []
    }
    guard
      let container = [ctx.project.workspace, ctx.project.xcodeproj].first(where: {
        ctx.directoryExists("\(ctx.root)/\($0)")
      })
    else {
      Log.info(
        "The UI-test schemes aren't checked: neither \(ctx.project.workspace) nor \(ctx.project.xcodeproj) is here yet"
      )
      return []
    }

    let option = container.hasSuffix(".xcworkspace") ? "-workspace" : "-project"
    let listing = ctx.capture(["xcodebuild", option, container, "-list"], errorOutput: .discard)
    guard listing.succeeded else {
      Log.info("The UI-test schemes aren't checked: xcodebuild couldn't list \(container)'s")
      return []
    }

    let lines = listing.lines.map { $0.trimmingCharacters(in: .whitespaces) }
    let schemes = Set(lines.drop { $0 != "Schemes:" }.dropFirst().prefix { $0.isEmpty == false })
    return named.filter { schemes.contains($0.1) == false }.map {
      "\(Project.configFile)'s project.\($0.0), \($0.1), names no scheme of \(container)"
    }
  }

  /// What keeps a step's command from running: its program, a path under the root or one on PATH
  static func commandProblem(_ command: String, _ ctx: Context) -> String? {
    guard let program = program(of: command) else {
      return "nothing"
    }

    if program.hasPrefix("./") || program.hasPrefix("/") {
      let path = program.hasPrefix("/") ? program : "\(ctx.root)/\(program.dropFirst(2))"
      guard FileManager.default.fileExists(atPath: path) else {
        return "\(program), which is missing"
      }
      guard FileManager.default.isExecutableFile(atPath: path) else {
        return "\(program), which isn't executable"
      }

      return nil
    }
    return ctx.capture(["which", program], errorOutput: .discard).succeeded ? nil : "\(program), which isn't on PATH"
  }

  /// The program a command runs, as bash reads it: the first word past any leading NAME=value, quotes removed
  static func program(of command: String) -> String? {
    // An assignment's value may be quoted, with spaces inside the quotes
    let rest = command.replacing(/^(\s*[A-Za-z_][A-Za-z0-9_]*=(?:"[^"]*"|'[^']*'|[^\s"'])*\s+)*/, with: "")
    guard let match = rest.firstMatch(of: /^\s*(?:"([^"]*)"|'([^']*)'|(\S+))/) else {
      return nil
    }

    return (match.1 ?? match.2 ?? match.3).map(String.init)
  }
}

// MARK: - ConfigCommand

/// config.sh: a value of .dev/config.json for the skills, which carry no project values of their own
public enum ConfigCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    guard let key = arguments.first, Usage.asked(arguments) == false else {
      throw Usage.show(usage)
    }

    let json = try JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
    // The checks S5 runs, one line each, as the skills read them
    if key == "checks" {
      let lines = try Steps.checks(json).map { "\($0["name"].string ?? ""): \($0["command"].string ?? "")" }
      Log.write(lines.joined(separator: "\n"))
      return
    }
    // The build names print as the Apple commands use them: the config's, or Xcode's defaults
    if let name = Project(json: json).buildNames[key] {
      Log.write(name)
      return
    }

    var value = json["project"][key]
    // The vault is this clone's: DEV_FLOW_VAULT in the main checkout's .dev/.env, or a whole path the config names
    if key == "vault" {
      guard let vault = ctx.vault else {
        throw Failure(ctx.vaultUnset)
      }

      value = .string(vault)
    }
    // dev-flow's own vault is this computer's, in its settings file outside any project
    if key == "frameworkVault" {
      guard let vault = ctx.frameworkVault else {
        throw Failure(ctx.frameworkVaultUnset)
      }

      value = .string(vault)
    }
    if value == .null {
      value = key.split(separator: ".").reduce(json) { $0[String($1)] }
    }
    // The size rules, the files a worktree syncs, the platforms, the launch variables' prefix and the Kit layer
    // rules' file, as the engine reads them when the config leaves them out
    if value == .null {
      let project = Project(json: json)
      let defaults: [String: JSON] = [
        "size.target": .int(project.sizeTarget), "size.limit": .int(project.sizeLimit),
        "sync": .array(project.syncPaths.map(JSON.string)),
        "platforms": .array(project.platforms.sorted().map(JSON.string)),
        "environmentPrefix": .string(project.environmentPrefix), "kitDependencies": .string(project.kitRules),
      ]
      value = defaults[key] ?? .null
    }
    // A path the config starts with ~, such as the vault folder, prints whole, so a command can use it quoted
    let expanded = { (string: String) in
      string.hasPrefix("~/") ? NSString(string: string).expandingTildeInPath : string
    }
    switch value {
    case .null:
      throw Failure("\(Project.configFile) has no \(key)")
    case .string(let string):
      Log.write(expanded(string))
    case .array(let elements):
      try Log.write(elements.lazy.map { try $0.string.map(expanded) ?? $0.text() }.joined(separator: "\n"))
    default:
      try Log.write(value.text())
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: config.sh <key>

    Prints a value of .dev/config.json: a key of the project (name, bundleID, platforms, vault, skills...),
    or a path into the file (size.target). A list prints one value per line, and a path that starts with ~
    prints with the home folder in its place. checks prints the checks S5 runs, steps.check, one line of
    name: command each. scheme, configuration, testScheme and devBundleID print the build names the Apple
    commands use: the config's, or Xcode's defaults (the app's name, Debug, the scheme, and bundleID). The
    vault prints as this clone's folder: DEV_FLOW_VAULT in the main checkout's .dev/.env, or else a whole path
    the config names. frameworkVault prints dev-flow's own vault folder on this computer, where a run's review logs
    dev-flow's findings: DEV_FLOW_FRAMEWORK_VAULT in ~/.config/dev-flow/settings. A key the file leaves to the
    engine prints the engine's default: size.target, size.limit, sync, platforms, environmentPrefix and
    kitDependencies. Exits 1 for another key the file lacks, and for either vault when nothing sets it.
    """
}
