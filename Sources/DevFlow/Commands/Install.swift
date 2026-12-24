import Foundation
import TaskEngine

// MARK: - Framework

/// The framework a checkout runs on: its version and its tags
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
    return resolved["pins"].array?.first { $0["identity"].string == "dev-flow-work" }
  }

  /// What's wrong with the pinned checkout against the pin: a bump can run a binary another checkout built
  /// while this checkout's is the version before, until install resolves it. With no resolve's pin to check it
  /// against, as clean.sh leaves a project that ignores Package.resolved, the checkout's own version stands in
  static func staleCheckout(_ ctx: Context) -> String? {
    let pin = pin(ctx)
    // The pin is the exact version the manifest gives dev-flow-work, as SwiftPM evaluates it, whatever else it
    // depends on: the resolve that wrote Package.resolved may be of the version before. Run in the checkout, as the
    // folder the command started in may be gone, as the worktree merged.sh removed before it reads the main checkout
    let dump = ctx.with(["DEV_FLOW_PATH": nil]).capture(
      ["swift", "package", "dump-package", "--package-path", "\(ctx.root)/Scripts/Tool"], in: ctx.root,
    )
    guard dump.succeeded, let manifest = try? JSONDecoder().decode(JSON.self, from: Data(dump.stdout.utf8)) else {
      return
        "Scripts/Tool/Package.swift doesn't evaluate: \(dump.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    let version = pin?["state"]["version"].string ?? (try? version(at: ctx.frameworkCheckout))
    let devFlow = manifest["dependencies"]
      .elements
      .lazy
      .map { $0["sourceControl"][0] }
      .first { $0["identity"].string == "dev-flow-work" }
    if let pinned = devFlow?["requirement"]["exact"][0].string, pinned != version {
      return
        "Scripts/Tool/Package.swift pins dev-flow-work \(pinned), but \(pin == nil ? "its pinned checkout is" : "the last resolve was of") \(version ?? "another version"): run ./Scripts/dev install"
    }
    guard let revision = pin?["state"]["revision"].string,
      let checkout = ctx.git(["rev-parse", "HEAD"], in: ctx.frameworkCheckout), checkout != revision
    else {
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
}

// MARK: - Setup

/// What `dev install` writes into a project and `dev doctor` checks, from the framework's files the checkout
/// runs on: the link to them, the bootstrap, the shims and the hooks as copies, the skills and the process doc as
/// links through that link, the PR template as a copy, the block of AGENTS.md, and the flow's entries among the
/// project's own in the agents' configs: the guardrails' hook in Claude's settings and in Codex's block of
/// .codex/config.toml, which run the main checkout's tool, and for the Apple set Xcode's MCP server in .mcp.json and
/// in that block. In the framework's own checkout, only what derives from its sources: the shims, the skills linked
/// from its own Skills/, and the agents' hooks
struct Setup {
  // MARK: Lifecycle

  init(_ ctx: Context, framework: String) throws {
    self.ctx = ctx
    self.framework = framework
    version = try Framework.version(at: framework)
    isFramework = ctx.isFramework
    isPrivate = Self.isPrivate(ctx)
    // The Apple set: the block's Apple rules, and Xcode's MCP server for both agents
    let apple = ctx.project.skills.contains("apple")
    let read = { (file: String) throws -> String in
      guard let content = try? String(contentsOfFile: "\(framework)/\(file)", encoding: .utf8) else {
        throw Failure("The framework at \(framework) has no \(file)")
      }

      return content
    }
    // No shim for the hooks' commands, nor in a project for changes, since only the framework's own checkout keeps
    // changelog files
    let unshimmed =
      ["pre-commit", "pre-push", "pre-tool-use", "user-prompt-submit", "switch"] + (isFramework ? [] : ["changes"])
    let commands = Tool.registered.filter { unshimmed.contains($0.name) == false }
    // The framework's own checkout has its sources in their place: the bootstrap, the git hooks and the doc
    var items: [Item] = [
      .file(".dev/.gitignore", content: "tasks/\nreview/\npeer-reviews/\nswitch\nframework\n.env\n")
    ]
    try items +=
      isFramework
      ? []
      : [
        .link(".dev/framework", target: framework),
        .file("Scripts/dev", content: read("Scripts/dev"), executable: true),
        .file("Scripts/hooks/pre-commit", content: read("Scripts/hooks/pre-commit"), executable: true),
        .file("Scripts/hooks/pre-push", content: read("Scripts/hooks/pre-push"), executable: true),
        .file(
          "Scripts/hooks/pre-merge-commit", content: read("Scripts/hooks/pre-merge-commit"), executable: true,
        ),
      ]
    // install.hooks: each of them chained with the project's own, and the project's others passed through
    if isFramework == false, let folder = ctx.project.installHooks {
      let flow = items.map(\.path).filter { $0.hasPrefix("\(Self.hooks)/") }
      items.removeAll { flow.contains($0.path) }
      items += try Self.chained(flow.map { ($0 as NSString).lastPathComponent }, folder: folder, ctx)
    }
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

      // install.skipSkills: a skill the project's own replaces is no link, so its folder there isn't refused
      let linked = skills.sorted().filter { ctx.project.installSkipSkills.contains($0) == false }
      for skill in linked where ctx.directoryExists("\(folder)/\(skill)") {
        for home in [".agents/skills", ".claude/skills"] {
          items.append(.link("\(home)/\(skill)", target: "\(Self.skillsTarget(isFramework))/\(set)/\(skill)"))
        }
      }
    }
    if isFramework == false {
      items.append(.link("Docs/development-process.md", target: "../.dev/framework/Docs/development-process.md"))
    }
    try items.append(.file(".github/pull_request_template.md", content: read("Templates/pull_request_template.md")))
    // The private layer: no PR template, and no shim over a script git tracks, which stays the team's
    let left = isPrivate ? Self.tracked(commands.map { "Scripts/\($0.name).sh" }, ctx) : []
    if isPrivate {
      items.removeAll { left.contains($0.path) || $0.path == ".github/pull_request_template.md" }
    }
    kept = left
    self.items = items
    let servers = apple ? try read("Templates/mcp-apple.json") : "{}"
    mcpServers = try JSONDecoder().decode(JSON.self, from: Data(servers.utf8))["mcpServers"].fields
    codexXcode = apple ? try read("Templates/codex-apple.toml") : ""
    codexHook = try read("Templates/codex-config.toml")
    // Each command by its shim, or by the bootstrap where a private layer left the team's script of that name, and
    // each call padded past the longest, so every # has a space before it
    let calls = commands.map {
      left.contains("Scripts/\($0.name).sh") ? "./Scripts/dev \($0.name)" : "./Scripts/\($0.name).sh"
    }
    let width = calls.map(\.count).max() ?? 0
    let table = zip(calls, commands).map {
      $0.padding(toLength: width + 1, withPad: " ", startingAt: 0) + "# \($1.summary)"
    }
    // The Apple rules go to a project with the Apple set; the checks are the project's own
    let appleRules = apple ? try read("Templates/AGENTS-apple.md") : ""
    let config = (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))) ?? .null
    // Each by its name, which task.sh check takes, with its command
    let checks = ((try? Steps.checks(config)) ?? []).compactMap { check in
      check["command"].string.map { "\(check["name"].string ?? "") (`\($0)`)" }
    }
    // Where a developer's rule goes, and who marks a returned PR ready, follow the options (Docs/options.md)
    let place =
      isPrivate
      ? "the main checkout's `AGENTS.local.md` outside this block, or a note in its `.dev/skills/`, which git doesn't track here, so a worktree's copy goes with it"
      : "the repository (AGENTS.md, a skill or a script)"
    let ready =
      ctx.project.prDraft
      ? "Only the developer marks it ready: with the config's `pr.draft`, `publish.sh` opens a PR as a draft and marks none ready."
      : "`publish.sh` marks it ready with the next candidate, as it does every PR it updates."
    let rules = try read("Templates/AGENTS.md")
      .replacing("{{commands}}", with: table.joined(separator: "\n"))
      .replacing("{{apple}}\n", with: appleRules)
      .replacing("{{checks}}", with: checks.joined(separator: ", "))
      .replacing("{{rules}}", with: place)
      .replacing("{{ready}}", with: ready)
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
  /// The folder of the flow's git hooks, which core.hooksPath names
  static let hooks = "Scripts/hooks"
  static let mcpFile = ".mcp.json"
  static let codexFile = ".codex/config.toml"
  /// The line every chain hook carries, which tells one install generated from the framework's own and a project's
  static let chainMarker = "# dev-flow chains this hook with the project's own: install.hooks in .dev/config.json"
  /// The agents' guardrails, as Claude Code runs them before each command and file edit, in every checkout: the main checkout's tool, the common git folder's parent's, built from main, so a branch's
  /// edits, or a build of its own that fails, never decide its own session's guard
  static let guardCommand =
    "\"$(git -C \"$CLAUDE_PROJECT_DIR\" rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev\" pre-tool-use"
  /// What tells a shim install wrote: its exec line, of any version
  static let shimMark = #"exec "$(dirname "$0")/dev""#
  /// The hook on each prompt, which takes the developer's devflow on, off or status: the main checkout's tool too
  static let promptCommand = guardCommand.replacing("pre-tool-use", with: "user-prompt-submit")
  /// The tools the guardrails read: shell commands, Monitor's, and the file tools, which could write the developer's
  /// switch
  static let guardedTools = ["Bash", "Monitor", "Edit", "Write", "NotebookEdit"]

  let ctx: Context
  let framework: String
  let version: String
  /// Whether the checkout is the framework's own, whose bootstrap, git hooks, doc, templates and AGENTS.md are its
  /// sources
  let isFramework: Bool
  /// install.private in the main checkout's config, which decides it for every worktree of the clone: install
  /// writes and removes no file git tracks, and keeps what it writes out of git status
  let isPrivate: Bool
  /// The team's own scripts a private layer leaves where a command's shim goes, since git tracks them
  let kept: [String]
  let items: [Item]
  /// The block of AGENTS.md, markers included: the hard rules and the commands table of this version
  let block: String
  /// The servers .mcp.json gets among the project's own: Xcode's for the Apple set, and none otherwise
  let mcpServers: [String: JSON]
  /// Codex's block, in two pieces: Xcode's tables for the Apple set, empty otherwise, and the guardrails' hook
  let codexXcode: String
  let codexHook: String

  /// The file the flow's block goes in: AGENTS.md, or the private layer's AGENTS.local.md, which git doesn't track
  var agentsFile: String {
    if isPrivate {
      "AGENTS.local.md"
    } else {
      "AGENTS.md"
    }
  }

  /// The Claude settings install merges the flow's entries into: the project's .claude/settings.json, or the private
  /// layer's .claude/settings.local.json, which git doesn't track, beside the permissions Claude Code saves there
  var settingsFile: String {
    if isPrivate {
      ".claude/settings.local.json"
    } else {
      ".claude/settings.json"
    }
  }

  /// The files install merges the flow's entries into
  var merges: [String] {
    (isFramework ? [] : [agentsFile]) + [settingsFile, Self.codexFile] + (mcpServers.isEmpty ? [] : [Self.mcpFile])
  }

  /// The block of .codex/config.toml, its markers AGENTS.md's inside a TOML comment
  var codexBlock: String {
    "# \(Self.opening) \(version) -->\n"
      + [codexXcode, codexHook].filter { $0.isEmpty == false }.joined(separator: "\n") + "# \(Self.closing)"
  }

  /// The settings with the guardrails' hook after the project's own, or nil when they run it already: a
  /// synchronous command hook with no `if` condition and a timeout of at least 600 seconds, under the matcher of
  /// the guarded tools. The guard's hook elsewhere, as an earlier version's entry under another matcher, a wider
  /// one included, gives way to that one entry, so it runs once a call, and only before the tools it reads
  static func guarded(_ settings: JSON) -> JSON? {
    let entries = settings["hooks"]["PreToolUse"].array ?? []
    let isGuard = { (hook: JSON) in (hook["command"].string ?? "").hasSuffix(#"/Scripts/dev" pre-tool-use"#) }
    let covered = entries.contains { entry in
      entry["matcher"].string == guardedTools.joined(separator: "|")
        && (entry["hooks"].array ?? []).contains {
          $0["type"].string == "command" && $0["async"].bool != true && $0["asyncRewake"].bool != true
            && $0["if"].isNull && $0["command"].string == guardCommand && $0["timeout"].int ?? 0 >= 600
        }
    }
    // Another guard's hook beside that entry, as a merge of two branches' settings leaves, runs a tool of its own too
    guard covered == false || entries.flatMap(\.["hooks"].elements).count(where: isGuard) > 1 else {
      return nil
    }

    let own = without(isGuard, entries)
    // Codex's default timeout, so a version's first call, which builds the tool, finishes the build
    var guarded = settings
    guarded["hooks"]["PreToolUse"] = .array(
      own + [
        [
          "matcher": .string(guardedTools.joined(separator: "|")),
          "hooks": [["type": "command", "command": .string(guardCommand), "timeout": 600]],
        ]
      ]
    )
    return guarded
  }

  /// The settings with the hook on each prompt after the project's own, or nil when they run it already, once
  static func prompted(_ settings: JSON) -> JSON? {
    let entries = settings["hooks"]["UserPromptSubmit"].array ?? []
    let isPrompt = { (hook: JSON) in (hook["command"].string ?? "").hasSuffix(#"/Scripts/dev" user-prompt-submit"#) }
    // The guard's timeout, so a version's first prompt, which builds the tool, finishes the build
    let entry: JSON = ["hooks": [["type": "command", "command": .string(promptCommand), "timeout": 600]]]
    guard entries.filter({ $0["hooks"].elements.contains(where: isPrompt) }) != [entry] else {
      return nil
    }

    var prompted = settings
    prompted["hooks"]["UserPromptSubmit"] = .array(without(isPrompt, entries) + [entry])
    return prompted
  }

  /// The project's own hook entries without the flow's hook, and none it leaves empty
  static func without(_ isFlows: (JSON) -> Bool, _ entries: [JSON]) -> [JSON] {
    entries.compactMap { entry in
      let hooks = entry["hooks"].elements
      guard hooks.contains(where: isFlows) else {
        return entry
      }

      let kept = hooks.filter { isFlows($0) == false }
      guard kept.isEmpty == false else {
        return nil
      }

      var mine = entry
      mine["hooks"] = .array(kept)
      return mine
    }
  }

  /// Whether the checkout is a private layer's: install.private in the main checkout's config, which a worktree has
  /// before its own is synced, and never the framework's own
  static func isPrivate(_ ctx: Context) -> Bool {
    ctx.isFramework == false
      && Project.load(root: (try? WorktreeCommand.mainCheckout(ctx)) ?? ctx.root).installPrivate
  }

  /// The paths among these that git tracks, as a file or as a folder with tracked files, whatever their case: on a
  /// disk that ignores case, as macOS's does by default, a tracked scripts/build.sh is the file Scripts/build.sh
  /// names. When git can't say, each one counts as tracked, so nothing is written over it
  static func tracked(_ paths: [String], _ ctx: Context) -> [String] {
    guard paths.isEmpty == false else {
      return []
    }

    let output = ctx.gitOutput(["ls-files", "-z", "--"] + paths.map { ":(icase)\($0)" })
    guard output.succeeded else {
      return paths
    }

    let listed = output.stdout.split(separator: "\0").map { $0.lowercased() }
    return paths.filter { path in
      let path = path.lowercased()
      return listed.contains { $0 == path || $0.hasPrefix("\(path)/") }
    }
  }

  /// install.hooks' hooks: the flow's, each chained with the project's own of its name, and a pass-through for each
  /// other executable hook in the project's folder. The folder goes into a script, so it's a plain path from the
  /// root, and not the folder the chain hooks are in, which would run each one in a loop
  static func chained(_ flow: [String], folder: String, _ ctx: Context) throws -> [Item] {
    let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
    guard folder.wholeMatch(of: /[A-Za-z0-9._\/-]+/) != nil, folder.lowercased() != hooks.lowercased(),
      parts.allSatisfy({ $0.isEmpty == false && $0 != "." && $0 != ".." })
    else {
      throw Failure(
        "\(Project.configFile)'s install.hooks, \(folder), isn't a folder from the root, of letters, digits, ., _, - and /, other than \(hooks)"
      )
    }

    let own = ((try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/\(folder)")) ?? []).filter {
      $0.wholeMatch(of: /[a-z0-9-]+/) != nil && flow.contains($0) == false
        && ctx.fileExists("\(ctx.root)/\(folder)/\($0)")
        && FileManager.default.isExecutableFile(atPath: "\(ctx.root)/\(folder)/\($0)")
    }
    return (flow + own.sorted()).map { name in
      .file("\(hooks)/\(name)", content: chainHook(name, folder: folder, flow: flow.contains(name)), executable: true)
    }
  }

  /// A chain hook: the flow's hook, the framework's own file, when it has one of the name, then the project's, whose
  /// status is the hook's. The flow's refusal stops it. Only pre-push reads its input, which both then get. The
  /// framework's file is read through the main checkout's link: git ignores .dev in a private layer, so a worktree
  /// wt.sh didn't make, as another tool's, has none
  static func chainHook(_ name: String, folder: String, flow: Bool) -> String {
    let input = name == "pre-push" ? " <<< \"$input\"" : ""
    let lines =
      [
        "#!/bin/bash", chainMarker,
        "# \(name): \(flow ? "the flow's hook, then " : "")the project's own, \(folder)/\(name)",
        "root=\"$(git rev-parse --show-toplevel)\"",
      ] + (input.isEmpty ? [] : ["input=\"$(cat)\""])
      + (flow
        ? [
          "main=\"$(git rev-parse --path-format=absolute --git-common-dir)/..\"",
          "\"$main/.dev/framework/\(hooks)/\(name)\" \"$@\"\(input) || exit $?",
        ] : [])
      + ["[ -x \"$root/\(folder)/\(name)\" ] || exit 0", "exec \"$root/\(folder)/\(name)\" \"$@\"\(input)"]
    return lines.joined(separator: "\n") + "\n"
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

  /// Whether a link's target is the one install writes: the same text, or for a whole path the same folder on disk,
  /// as a project reached through a symlinked folder names it
  static func same(_ existing: String, _ target: String) -> Bool {
    existing == target
      || target.hasPrefix("/") && WorktreeCommand.physical(existing) == WorktreeCommand.physical(target)
  }

  /// Where a write of a file lands: through each link at its path, as AGENTS.md linked to CLAUDE.md, a dangling
  /// one's included, which resolvingSymlinksInPath leaves as it is, so the link stays and its target takes the text
  static func target(of path: String) -> String {
    var file = path
    var seen = Set<String>()
    while seen.insert(file).inserted, let link = try? FileManager.default.destinationOfSymbolicLink(atPath: file) {
      file = link.hasPrefix("/") ? link : "\((file as NSString).deletingLastPathComponent)/\(link)"
    }
    return file
  }

  /// A file's text as install compares it, whatever its encoding, so one that isn't UTF-8, as a hook with a Latin-1
  /// comment, reads as what it holds rather than as missing. Nil when there's no file
  static func text(at path: String) -> String? {
    FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) }
  }

  /// Writes a file of the project's whole and at once, through a link to it (target(of:))
  static func save(_ text: String, to path: String) throws {
    let file = target(of: path)
    try FileManager.default.createDirectory(
      atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    try text.write(toFile: file, atomically: true, encoding: .utf8)
  }

  /// Why install can't set core.hooksPath to the flow's git hooks: other hooks run here, which
  /// the flow's would stop, as git-lfs's pre-push or a linter's pre-commit, so they're the developer's to move. One
  /// set to another folder, compared as the folders they are, is the project's own, or this computer's when its scope
  /// is past the repository's, where unsetting it would stop them in every other one. And an executable hook in the
  /// repository's own hooks folder, which is no sample of git's, runs until core.hooksPath names the flow's. Not the
  /// folder install.hooks names, as a team's own setup leaves it, whose hooks the chain hooks go on running
  static func hooksPathProblem(_ ctx: Context) -> String? {
    let set = (ctx.git(["config", "--show-scope", "core.hooksPath"]) ?? "").split(separator: "\t").map(String.init)
    let taken = [hooks] + [ctx.project.installHooks].compactMap(\.self)
    let flow = taken.map { WorktreeCommand.physical("\(ctx.root)/\($0)") }
    if set.count == 2,
      flow.contains(WorktreeCommand.physical(set[1].hasPrefix("/") ? set[1] : "\(ctx.root)/\(set[1])")) == false
    {
      return ["local", "worktree"].contains(set[0])
        ? "core.hooksPath is \(set[1]), whose git hooks are the project's own, and the flow's in \(hooks) would stop them: ask the developer to move what they run, and to unset it, then install again. Nothing was changed"
        : "core.hooksPath is \(set[1]) in git's \(set[0]) config, whose git hooks run in every repository on this computer, and the flow's in \(hooks) would stop them in this one: ask the developer to move what they run here, and to set this repository's own core.hooksPath to \(hooks), then install again. Nothing was changed"
    }
    let folder = (ctx.git(["rev-parse", "--path-format=absolute", "--git-common-dir"]) ?? ctx.root) + "/hooks"
    let own = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().filter {
      $0.hasSuffix(".sample") == false && ctx.directoryExists("\(folder)/\($0)") == false
        && FileManager.default.isExecutableFile(atPath: "\(folder)/\($0)")
    }
    return own.isEmpty
      ? nil
      : "\(folder) holds the project's own git hooks, \(own.joined(separator: ", ")), which git runs only until core.hooksPath names the flow's in \(hooks): ask the developer to move what they run, and to remove them, then install again. Nothing was changed"
  }

  /// The setup of the framework's files at that folder, once a pinned checkout is the pin's version: one behind its
  /// pin holds the version before's files, which may lack one this version reads, as 3.0.0's lacked the
  /// pre-merge-commit hook, so the checkout is the problem to name, with install, before anything reads them
  static func current(_ ctx: Context, framework: String) throws -> Setup {
    if let problem = behind(ctx, framework: framework) {
      throw Failure(problem)
    }
    return try Setup(ctx, framework: framework)
  }

  /// Why the checkout's link to the framework's files, or the pinned checkout it names, isn't its pin's, for install
  /// to mend, or nil. A link install writes again: one to a folder that's gone, as a removed .build or a moved
  /// project leaves it, and one an earlier DEV_FLOW_PATH left once it's unset, whose files aren't the pin's
  static func behind(_ ctx: Context, framework: String) -> String? {
    if ctx.directoryExists(framework) == false {
      return "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which doesn't exist: run ./Scripts/dev install"
    }
    if ctx.frameworkOverride == nil, ctx.isFramework == false, same(framework, ctx.frameworkCheckout) == false {
      return
        "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which an earlier DEV_FLOW_PATH left, and it's unset: run ./Scripts/dev install"
    }
    return same(framework, ctx.frameworkCheckout) ? Framework.staleCheckout(ctx) : nil
  }

  /// What install would change in the checkout, which S5 refuses before its checks run: a config edit without
  /// install leaves the AGENTS.md block behind, and the next worktree's install would put the change in that
  /// ticket's PR. In the framework's own checkout, what install writes from its sources, so a command's changed
  /// summary is refused with its shim in seconds, not in the suites. A thin package with no framework linked was
  /// never set up, so it's refused. None in a checkout with neither, as the suites' stand-ins, nor in one that's the
  /// framework's by its Sources/DevFlow/Tool.swift alone, without the templates install reads, as theirs are
  static func drift(_ ctx: Context) throws -> (fixable: [String], refused: [String]) {
    let setup: Setup
    if ctx.isFramework {
      guard ctx.fileExists("\(ctx.root)/Templates/AGENTS.md") else {
        return ([], [])
      }

      setup = try Setup(ctx, framework: ctx.root)
    } else if let framework = ctx.framework {
      setup = try current(ctx, framework: framework)
    } else if ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") {
      throw Failure(
        "No framework is linked at \(ctx.relative(ctx.frameworkLink)), so the setup can't be compared with what install writes: run ./Scripts/dev install"
      )
    } else {
      return ([], [])
    }
    return setup.problems()
  }

  /// Why the project can't be set up where it is: its .dev/config.json in a subfolder of its repository, whose git
  /// hooks git would run from the top, so never, as the developer decided on 2026-11-13; or its git folder apart
  /// from its checkout, where the hooks, which run the tool in the folder that holds the git folder, find none.
  /// Physical paths, so a checkout reached through a symlink isn't one
  static func placeProblem(_ ctx: Context) -> String? {
    guard let top = ctx.git(["rev-parse", "--show-toplevel"]) else {
      return nil
    }

    if WorktreeCommand.physical(top) != WorktreeCommand.physical(ctx.root) {
      return
        "\(ctx.root) is a subfolder of its repository, \(top), whose git hooks never run from there: keep .dev/ and Scripts/ at the repository's top. Nothing was changed"
    }
    // The repository's primary worktree, as it lists it: another folder than the one that holds its git folder, even
    // where that one is another repository's checkout
    guard let main = try? WorktreeCommand.mainCheckout(ctx),
      PreToolUseCommand.worktrees(in: ctx.root).first.map(WorktreeCommand.physical) != main
    else {
      return nil
    }

    // The folder the hooks read: the git folder's own parent, past a .git that is a symlink
    let common = ctx.git(["rev-parse", "--path-format=absolute", "--git-common-dir"]) ?? "\(main)/.git"
    let holder = WorktreeCommand.physical((common as NSString).deletingLastPathComponent)
    return
      "\(top)'s git folder is apart from its checkout, as git init --separate-git-dir or a submodule leaves it, and the hooks run the tool from the folder that holds it, \(holder), where there's none: keep .git/ at the repository's top. Nothing was changed"
  }

  /// Why .dev/config.json can't be read as the project's: a missing file, one that doesn't parse, or one whose
  /// project.skills isn't a list reads as the defaults, with no skill sets, and install would remove every skill link
  static func unreadableConfig(_ ctx: Context) -> String? {
    let path = "\(ctx.root)/\(Project.configFile)"
    guard FileManager.default.fileExists(atPath: path) else {
      return
        "No \(Project.configFile) here: copy dev-flow-work's Templates/config.json there and fill it in, as its README's \"Using dev-flow-work in a project\" says. Nothing was changed"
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

  /// What a start would refuse in a config, by the start's own validation, and a session's of
  /// each family, by the start's resolution of its settings and its reviewer's, for a model its prefix names. A start
  /// resolves only its own session's family
  static func startRefusals(_ config: JSON) -> [String] {
    let families = config["families"].fields.keys.sorted()
    let starts: [() throws -> Void] =
      [{ _ = try TaskState.validate(config: config) }]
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

  /// What git tracks where the private layer's install writes or removes: an item, a file it merges into, a link or
  /// a shim it would remove, and the thin package's folder, which resolving the pin writes in. None outside it
  func tracked() -> [String] {
    if isPrivate {
      Self.tracked(items.map(\.path) + merges + staleSkills() + staleShims() + ["Scripts/Tool"], ctx)
    } else {
      []
    }
  }

  /// The private layer's paths that git doesn't ignore yet: the config's and the worktrees' folders and the thin
  /// package's whole, the items outside .dev, and the files it merges into
  func unignored() -> [String] {
    guard isPrivate else {
      return []
    }

    let paths =
      [Project.folder, ".worktrees", "Scripts/Tool"]
      + items.map(\.path).filter { $0.hasPrefix("\(Project.folder)/") == false } + merges
    let ignored = ctx.gitOutput(["check-ignore"] + paths).lines
    return paths.filter { ignored.contains($0) == false }
  }

  /// Adds the private layer's paths git doesn't ignore yet to the clone's .git/info/exclude, which its worktrees
  /// share, each anchored at the root, and says so. Before anything is written, so nothing shows in git status
  func exclude() throws -> String? {
    let paths = unignored()
    guard paths.isEmpty == false else {
      return nil
    }
    guard let file = ctx.git(["rev-parse", "--path-format=absolute", "--git-path", "info/exclude"]) else {
      throw Failure("Not a git repository, so the private layer has no .git/info/exclude to keep its files out of")
    }

    let existing = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    try FileManager.default.createDirectory(
      atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
    )
    let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
    try (existing + separator + paths.map { "/\($0)\n" }.joined()).write(
      toFile: file, atomically: true, encoding: .utf8,
    )
    return ".git/info/exclude (\(paths.count) of the private layer's paths)"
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
      // Through a link to the file, whose target the project keeps
      let file = Self.target(of: path)
      let permissions = executable ? 0o755 : 0o644
      let attributes = try? FileManager.default.attributesOfItem(atPath: file)
      if Self.text(at: file) == content,
        (attributes?[.posixPermissions] as? Int ?? 0) & 0o777 == permissions
      {
        return nil
      }
      try Self.save(content, to: file)
      try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file)

    case .link(_, let target):
      if let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
        if Self.same(existing, target) {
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
      guard let existing = Self.text(at: path) else {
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

      if Self.same(existing, target) == false {
        return "\(item.path) links to \(existing), not \(target)"
      }
      return FileManager.default.fileExists(atPath: path) ? nil : "\(item.path) is a dangling link to \(target)"
    }
  }

  /// The paths where the framework's links, shims and git hooks go that hold a file or a folder of the project's own,
  /// which install doesn't replace
  func owned() -> [String] {
    items.compactMap { item in
      let path = "\(ctx.root)/\(item.path)"
      // A shim is told by its exec line, and a git hook by its call of the tool, as every version's makes it
      let mark =
        item.path.hasSuffix(".sh")
        ? Self.shimMark : item.path.hasPrefix("Scripts/hooks/") ? #"/Scripts/dev" pre-"# : nil
      // A chain hook an earlier install generated for install.hooks is the flow's too, by its marker
      if case .file = item, let mark, let existing = Self.text(at: path) {
        return existing.contains(mark) || existing.contains(Self.chainMarker) ? nil : item.path
      }
      guard case .link = item, FileManager.default.fileExists(atPath: path),
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil
      else {
        return nil
      }

      return item.path
    }
  }

  /// The framework's shims the project has of a command the tool no longer has, as a later version removed or renamed
  /// it, told by their exec line of their own name's command, so a script of the project's that runs the tool stays.
  /// Never a script a private layer keeps as its team's, which is no item either
  func staleShims() -> [String] {
    let current = Set(items.map(\.path) + kept)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/Scripts")) ?? []
    return names.sorted()
      .filter { name in
        let shim = "\(Self.shimMark) \(name.dropLast(3)) \"$@\""
        return name.hasSuffix(".sh") && current.contains("Scripts/\(name)") == false
          && (try? String(contentsOfFile: "\(ctx.root)/Scripts/\(name)", encoding: .utf8))?.contains(shim) == true
      }
      .map { "Scripts/\($0)" }
  }

  /// The files a version before 7.0.0 wrote that nothing reads any more, which the checkout still has: approved.sh's
  /// log, and the stamp the agents' hook left for a task's start
  func leftovers() -> [String] {
    ["\(Project.folder)/approved.log", "\(Project.folder)/tasks/hook-stamp.json"].filter {
      FileManager.default.fileExists(atPath: "\(ctx.root)/\($0)")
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
  /// whether that changed it: AGENTS.md's block, or Codex's, whose markers follow a TOML comment's `# `. A file that
  /// isn't UTF-8 throws: read as empty it would be replaced by the block alone, and read lossily (text(at:)) its
  /// other bytes would be written back as U+FFFD
  func merged(_ file: String, _ block: String, marker: String = "") throws -> (text: String, changed: Bool) {
    let bytes = FileManager.default.contents(atPath: "\(ctx.root)/\(file)") ?? Data()
    guard let existing = String(data: bytes, encoding: .utf8) else {
      throw Failure(
        "\(file) isn't UTF-8, so install can't merge the flow's block into it without losing its text: save it as UTF-8, then install again"
      )
    }

    // None of the markers, or one of each with the opening first: a lone one would make the block swallow the
    // project's own text between it and the next install's
    let openings = existing.ranges(of: marker + Self.opening).count
    let closings = existing.ranges(of: marker + Self.closing).count
    if openings + closings > 0, openings != 1 || closings != 1 || blockRange(in: existing, marker: marker) == nil {
      throw Failure(
        "\(file) has \(openings) opening and \(closings) closing dev-flow marker(s): leave one of each around the flow's block, or none, then install again"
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

  /// The project's .codex/config.toml with the flow's block, and whether that changed it. A table the block doesn't
  /// define, as Xcode's without the Apple set, is the project's
  func codexConfig() throws -> (text: String, changed: Bool) {
    try merged(Self.codexFile, codexBlock, marker: "# ")
  }

  /// What's wrong with the project's block, or nil. Markers install can't merge between throw, as install refuses them
  func blockProblem() throws -> String? {
    _ = try merged(agentsFile, block)
    let existing = (try? String(contentsOfFile: "\(ctx.root)/\(agentsFile)", encoding: .utf8)) ?? ""
    guard let range = blockRange(in: existing) else {
      return "\(agentsFile) has no dev-flow-work block (\(Self.opening) \(version) --> … \(Self.closing))"
    }

    let found = existing[range]
    if found == block {
      return nil
    }
    let marker = found.split(separator: "\n").first.map(String.init) ?? ""
    let other = marker.replacing("\(Self.opening) ", with: "").replacing(" -->", with: "")
    return other == version
      ? "\(agentsFile)'s dev-flow-work block differs from version \(version)'s"
      : "\(agentsFile)'s dev-flow-work block is version \(other), not \(version)"
  }

  /// The project's Claude settings as install merges the flow's entries into them, or none when the file is missing.
  /// Settings Claude Code couldn't read throw, since the hook can't be added to them, and so do settings that turn
  /// every hook off
  func claudeSettings() throws -> JSON {
    let path = "\(ctx.root)/\(settingsFile)"
    guard FileManager.default.fileExists(atPath: path) else {
      return [:]
    }
    guard let read = try? JSON.read(file: URL(fileURLWithPath: path)), read.object != nil,
      read["hooks"].isNull || read["hooks"].object != nil,
      ["PreToolUse", "UserPromptSubmit"].allSatisfy({
        read["hooks"][$0].isNull || read["hooks"][$0].array != nil
      })
    else {
      throw Failure(
        "\(settingsFile) isn't a JSON object with its hooks an object and their PreToolUse and UserPromptSubmit lists, so the agents' guardrails can't be added to it: fix it, then install again"
      )
    }

    if read["disableAllHooks"].bool == true {
      throw Failure(
        "\(settingsFile) sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it, then install again"
      )
    }
    return read
  }

  /// The project's Claude settings with the flow's entries, and whether that changed them: the guardrails' hook,
  /// and Claude's auto memory off
  func settings() throws -> (text: String, changed: Bool) {
    let settings = try claudeSettings()
    // Claude's auto memory off, so no agent keeps the flow's rules in its private memory, as the developer decided
    // on 2026-11-15, in every checkout
    var flow = Self.guarded(settings) ?? settings
    flow = Self.prompted(flow) ?? flow
    flow["autoMemoryEnabled"] = false
    return flow == settings ? ("", false) : try (flow.text() + "\n", true)
  }

  /// What install would change in the project's Claude settings, each entry's
  func settingsProblems() throws -> [String] {
    let settings = try claudeSettings()
    return [
      Self.guarded(settings).map { _ in
        "\(settingsFile) doesn't run the main checkout's guardrails alone before each shell command, Monitor command and file edit (dev pre-tool-use): run ./Scripts/dev install"
      },
      Self.prompted(settings).map { _ in
        "\(settingsFile) doesn't run the main checkout's hook on each prompt, which takes devflow on, off and status (dev user-prompt-submit): run ./Scripts/dev install"
      },
      settings["autoMemoryEnabled"].bool == false
        ? nil
        : "\(settingsFile) doesn't set autoMemoryEnabled to false, which keeps the flow's rules out of Claude's private memory: run ./Scripts/dev install",
    ].compactMap(\.self)
  }

  /// What's wrong with what install writes, as doctor and S5 check it: an item, a link to a skill no configured set
  /// holds, a shim of a command the tool no longer has, a file nothing reads any more, the AGENTS.md block outside
  /// the framework's own checkout, Claude's settings, and the flow's entries in .mcp.json and .codex/config.toml.
  /// Install fixes each, but those it refuses, which name their own fix: a project's own file where the flow's goes,
  /// and a file it can't merge into
  func problems() -> (fixable: [String], refused: [String]) {
    let owned = owned()
    let stale =
      staleSkills().map {
        "\($0) links to a skill no configured set has at \(version): ./Scripts/dev install removes it, and a "
          + "project that still uses the skill keeps a copy of its own there"
      }
      + staleShims().map { "\($0) runs a command version \(version) doesn't have: ./Scripts/dev install removes it" }
      + leftovers().map { "\($0) is a file nothing reads at \(version): ./Scripts/dev install removes it" }
      + unignored().map {
        "\($0) isn't ignored, so the private layer would show in git status: run ./Scripts/dev install"
      }
    var fixable = items.filter { owned.contains($0.path) == false }.compactMap(problem) + stale
    var refused =
      owned.map { "\($0) is the project's own, where the framework's link, shim or git hook goes: move it" }
      + tracked().map { "\($0) is tracked by git, and the private layer never writes or removes a tracked file" }
    let checks: [() throws -> [String]] = [
      { try isFramework ? [] : [blockProblem()].compactMap(\.self) },
      settingsProblems,
      {
        try mcp().changed
          ? [
            "\(Self.mcpFile) doesn't give the agents Xcode's MCP server, as version \(version) does for the apple set: run ./Scripts/dev install"
          ] : []
      },
      {
        try codexConfig().changed
          ? ["\(Self.codexFile) has no dev-flow-work block, or not version \(version)'s: run ./Scripts/dev install"]
          : []
      },
    ]
    for check in checks {
      do {
        fixable += try check()
      } catch {
        refused.append("\(error)")
      }
    }
    return (fixable, refused)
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
    try Usage.takeNone(arguments, usage)
    if let refusal = Setup.placeProblem(ctx) ?? Setup.unreadableConfig(ctx) ?? Setup.hooksPathProblem(ctx) {
      throw Failure(refusal)
    }
    // The private layer's thin package is untracked: resolving the pin writes in its folder
    if Setup.isPrivate(ctx), Setup.tracked(["Scripts/Tool"], ctx).isEmpty == false {
      throw Failure(
        "git tracks files under Scripts/Tool, where the private layer resolves its pin, and it never writes a tracked file: untrack them. Nothing was resolved or written"
      )
    }
    let setup = try Setup(ctx, framework: framework(ctx))
    // Read before anything is written, so a file it can't merge into, or a project's own file where a link goes,
    // leaves the project as it was
    let settings = try setup.settings()
    let merges = try [(Setup.mcpFile, setup.mcp()), (Setup.codexFile, setup.codexConfig())]
    // The framework's own AGENTS.md is hand-written
    let agents = setup.isFramework ? nil : try setup.merged(setup.agentsFile, setup.block)
    let tracked = setup.tracked()
    if tracked.isEmpty == false {
      throw Failure(
        "git tracks \(tracked.joined(separator: ", ")), and the private layer never writes or removes a tracked file: untrack or move each, then install again. Nothing was written"
      )
    }
    let owned = setup.owned()
    if let last = owned.last {
      let paths = owned.count == 1 ? last : owned.dropLast().joined(separator: ", ") + " and \(last)"
      throw Failure(
        owned.count == 1
          ? "\(paths) is the project's own, where the framework's link, shim or git hook goes. Move it, then install again: nothing was written"
          : "\(paths) are the project's own, where the framework's links, shims or git hooks go. Move each, then install again: nothing was written"
      )
    }
    var written: [String] = []
    if let excluded = try setup.exclude() {
      written.append(excluded)
    }
    for item in setup.items {
      if let path = try setup.write(item) {
        written.append(path)
      }
    }
    // Install made these links and shims, so a skill the sets no longer hold, or a command the tool no longer has,
    // leaves with its own
    for path in setup.staleSkills() {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(path)")
      written.append("\(path) removed: no configured set has it at \(setup.version)")
    }
    for path in setup.staleShims() {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(path)")
      written.append("\(path) removed: version \(setup.version) has no such command")
    }
    for path in setup.leftovers() {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(path)")
      written.append("\(path) removed: nothing reads it at \(setup.version)")
    }
    if ctx.git(["config", "core.hooksPath"]) != Setup.hooks {
      guard ctx.gitOutput(["config", "core.hooksPath", Setup.hooks], errorOutput: .terminal).succeeded else {
        throw Failure("Couldn't set core.hooksPath to \(Setup.hooks)")
      }

      written.append("core.hooksPath = \(Setup.hooks)")
    }
    if let agents, agents.changed {
      try Setup.save(agents.text, to: "\(ctx.root)/\(setup.agentsFile)")
      written.append("\(setup.agentsFile) (the dev-flow-work \(setup.version) block)")
    }
    if settings.changed {
      try Setup.save(settings.text, to: "\(ctx.root)/\(setup.settingsFile)")
      written.append("\(setup.settingsFile) (the agents' guardrails, and Claude's auto memory off)")
    }
    for (file, merge) in merges where merge.changed {
      try Setup.save(merge.text, to: "\(ctx.root)/\(file)")
      written.append("\(file) (the flow's entries)")
    }
    if written.isEmpty {
      Log.success("The project is set up for dev-flow-work \(setup.version); nothing to change")
    } else {
      for path in written {
        Log.write("  \(path)")
      }
      Log.success("Set up for dev-flow-work \(setup.version): \(written.count) changed")
      if ctx.isFramework == false {
        Log.write(switchHint)
      }
    }
  }

  // MARK: Internal

  /// What a developer who starts with the flow is told: how to switch it
  static let switchHint = """
    Switch DevFlow in Claude Code or Codex by sending one of these alone, as the whole message: devflow on, devflow off or devflow status
    With any other word in the message, nothing is switched. In Codex, trust its hooks first (/hooks)
    """

  static let usage = """
    Usage: install.sh

    Sets the project up on the framework its thin package pins: the shims, git hooks, .dev/.gitignore, skills, doc, PR
    template, AGENTS.md block, the agents' hooks, and Claude's auto memory off. Running it again changes nothing.

    Environment:
      DEV_FLOW_PATH=<folder>  Set it up on a folder of dev-flow-work's sources instead, to try a change before it's tagged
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
    try Usage.takeNone(arguments, usage)
    if let refusal = Setup.placeProblem(ctx) ?? Setup.unreadableConfig(ctx) {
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
    // What install fixes, then what it refuses, each naming its own fix, then what it doesn't touch
    var (fixable, refused) = setup.problems()
    if let hooksPath = Setup.hooksPathProblem(ctx) {
      refused.append(hooksPath)
    } else if ctx.git(["config", "core.hooksPath"]) != Setup.hooks {
      fixable.append("The git hooks aren't installed: core.hooksPath isn't \(Setup.hooks)")
    }
    // The settings Claude Code reads over the project's, which a worktree may have synced in. A private layer's are
    // the flow's own, which the setup's problems already check
    let local = ".claude/settings.local.json"
    let own =
      setup.settingsFile == local
      ? .null : (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(local)"))) ?? .null
    if own["disableAllHooks"].bool == true {
      refused.append(
        "\(local) sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it"
      )
    }
    if own["autoMemoryEnabled"].bool == true {
      refused.append(
        "\(local) sets autoMemoryEnabled, which turns Claude's private memory on over the project's settings: remove it"
      )
    }
    let problems = fixable + refused + configProblems(ctx) + schemeProblems(ctx) + ignoreProblems(ctx)
    (guardWarnings(ctx) + computerWarnings(ctx) + removedKeyWarnings(ctx)).forEach { Log.warning($0) }
    if let merges = mergeSettings(ctx) {
      Log.warning(merges)
    }
    // dev-flow-work's own vault is optional: without it, a run's review logs dev-flow-work's findings in the project's backlog
    if let vault = ctx.frameworkVault, ctx.directoryExists(vault) == false {
      Log.info(
        "The dev-flow-work vault folder \(vault) doesn't exist on this computer: check DEV_FLOW_FRAMEWORK_VAULT in \(ctx.frameworkVaultFile)"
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
      if ctx.project.skills.contains("apple"), Steps.resolve("idle", config: config, ctx: ctx) == .missing {
        Log.warning(
          "No idle step, so a task's simulators stay booted once its check ends: give steps.idle in \(Project.configFile), \"./Scripts/simulators.sh shutdown\" or {\"skip\": \"<why>\"}"
        )
      }
    }
    if let latest = Framework.latestTag(of: framework, ctx) {
      let note = latest == setup.version ? "the latest" : "the latest tag is \(latest)"
      Log.info("dev-flow-work \(setup.version), \(note)")
    } else {
      Log.info("dev-flow-work \(setup.version); the latest tag couldn't be read")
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

    Log.success("The project is set up for dev-flow-work \(setup.version)")
  }

  // MARK: Internal

  static let usage = """
    Usage: doctor.sh

    Checks the project's setup against the framework version it runs on, and exits 1 naming each problem, and install.sh
    for those it fixes. It also warns of what this computer lacks for the flow.
    """

  /// What makes the tool that guards every checkout, the main checkout's, another than origin/main's: its branch, its
  /// commit, fetched now, on either side of it, or an edit of the tool's sources no commit holds. wt.sh new and
  /// merged.sh bring it there
  static func guardWarnings(_ ctx: Context) -> [String] {
    guard let main = try? WorktreeCommand.mainCheckout(ctx) else {
      return []
    }

    let branch = ctx.git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: main) ?? "a detached HEAD"
    let apart =
      ctx.gitOutput(["fetch", "--quiet", "origin", "main"], in: main).succeeded
      && ctx.git(["rev-list", "--max-count=1", "HEAD...origin/main"], in: main)?.isEmpty == false
    let package = ctx.fileExists("\(main)/Scripts/Tool/Package.swift") ? "Scripts/Tool/" : ""
    let edits = ctx.gitOutput(
      ["status", "--porcelain", "--", "\(package)Package.swift", "\(package)Sources"], in: main,
    )
    return [
      branch == "main" ? nil : "has \(branch) checked out, not main",
      apart ? "is behind origin/main or has commits it lacks" : nil,
      edits.lines.isEmpty ? nil : "has changes to the tool's sources no commit holds",
    ]
    .compactMap(\.self)
    .map {
      "The main checkout, \(main), \($0), and every checkout's guard runs its tool, so it isn't origin/main's: ask the developer how to bring it to origin/main"
    }
  }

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
      "or name what else its sign-in needs, such as a token or a proxy, in DEV_FLOW_REVIEWER_ENV in \(ctx.vaultFile)"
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
  /// the main checkout would add as embedded repositories, and the thin package's build. Install writes no ignores,
  /// but a private layer's, in .git/info/exclude, which its own check covers (Setup.unignored)
  static func ignoreProblems(_ ctx: Context) -> [String] {
    guard Setup.isPrivate(ctx) == false else {
      return []
    }

    let folders =
      [".worktrees/"] + (ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") ? ["Scripts/Tool/.build/"] : [])
    return folders.filter { ctx.gitOutput(["check-ignore", "-q", $0]).succeeded == false }.map {
      "git doesn't ignore \($0): add it to .gitignore"
    }
  }

  /// How the project's GitHub repository merges otherwise than the flow, which squashes a PR into one commit of its
  /// title and description and deletes its branch. Nil when it matches, in a private layer, whose repository is its
  /// team's to set, or when gh can't read it, which the gh warning names
  static func mergeSettings(_ ctx: Context) -> String? {
    guard Setup.isPrivate(ctx) == false else {
      return nil
    }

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
      "GitHub allows \(off.map(\.2).joined(separator: ", ")) in this repository, where the flow squashes each PR into one commit of its title and description, and deletes its branch. They're the developer's to decide: ask them, and on their yes run gh api \(host ?? "")-X PATCH repos/\(repo["full_name"].string ?? "{owner}/{repo}") \(fields.joined(separator: " "))"
  }

  /// What .dev/config.json lacks for the flow to run
  /// The size keys 7.0.0 removed that the config still has, each with its fix: nothing reads them, so a tests pattern
  /// left in size.tests takes no helper for tests until it moves
  static func removedKeyWarnings(_ ctx: Context) -> [String] {
    let size = ((try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))) ?? .null)["size"]
    // A key the config still has, a null one included, as the template up to 7.0.0 shipped them
    let keys = Set(size.object.map { Array($0.keys) } ?? [])
    var warnings: [String] = []
    if keys.contains("tests") {
      warnings.append(
        "\(Project.configFile)'s size.tests is no longer read, so the tests gate takes none of its paths for tests: move it to a top-level tests"
      )
    }
    for key in ["counted", "uncounted", "snapshots"] where keys.contains(key) {
      warnings.append("\(Project.configFile)'s size.\(key) is no longer read, since every added line counts: delete it")
    }
    return warnings
  }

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
    let warnings = json["build"]["warnings"]
    if warnings != .null, warnings.string.flatMap(Project.BuildWarnings.init) == nil {
      let rules = Project.BuildWarnings.allCases.map(\.rawValue).joined(separator: ", ")
      problems.append(
        "\(Project.configFile)'s build.warnings is none of \(rules), so any warning fails a build, as with all"
      )
    }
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
    // The other steps, as the stages resolve them: a command that can run, or a skip with its reason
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

      // The one step every ticket's task runs, at its merge, where its fix would come too late
      case .missing where name == "after-merge":
        problems.append(Steps.fix(name, .missing))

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

    try Usage.takeNone(arguments.dropFirst(), usage)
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
    // dev-flow-work's own vault is this computer's, in its settings file outside any project, or the clone's own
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

    Prints a value of .dev/config.json, one per line for a list: a key of the project, such as name or platforms, or a
    path into the file, such as size.target. Exits 1 for a key the file lacks and the engine gives no default for.

    Keys besides the file's:
      checks                                          The checks S5 runs, one "name: command" per line
      vault                                           This clone's vault folder: DEV_FLOW_VAULT in the main checkout's .dev/.env
      frameworkVault                                  dev-flow-work's vault folder on this computer: DEV_FLOW_FRAMEWORK_VAULT in ~/.config/dev-flow/settings
      scheme, configuration, testScheme, devBundleID  The build names the Apple commands use: the config's, or Xcode's defaults
      size.target, size.limit, sync, platforms, environmentPrefix, kitDependencies  The engine's default, when the file leaves one out
    """
}
