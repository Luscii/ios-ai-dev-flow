import Foundation
import TaskEngine

// MARK: - Framework

/// The framework a checkout runs on: its version, its tags, and the tag its own merges make
enum Framework {
  /// The name a thin package pins the framework's package by, which names its checkout
  static let name = "dev-flow-work"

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
    return resolved["pins"].array?.first { $0["identity"].string == name }
  }

  /// The thin package's manifest as SwiftPM evaluates it, whatever DEV_FLOW_PATH says, or why it doesn't evaluate
  static func manifest(_ ctx: Context) -> (json: JSON?, error: String) {
    let dump = ctx.with(["DEV_FLOW_PATH": nil]).capture(
      ["swift", "package", "dump-package", "--package-path", "\(ctx.root)/Scripts/Tool"]
    )
    return (
      dump.succeeded ? try? JSONDecoder().decode(JSON.self, from: Data(dump.stdout.utf8)) : nil,
      dump.stderr.trimmingCharacters(in: .whitespacesAndNewlines),
    )
  }

  /// The requirement an evaluated manifest gives the framework, whatever else it depends on
  static func requirement(in manifest: JSON) -> JSON? {
    let pinned = manifest["dependencies"].elements.lazy.map { $0["sourceControl"][0] }
    return pinned.first { $0["identity"].string == name }?["requirement"]
  }

  /// What's wrong with a manifest that pins the framework any way but by an exact version, the only pin with a
  /// version to name and a Migration to follow. Nil for a manifest that doesn't pin it
  static func pinProblem(_ manifest: JSON) -> String? {
    guard let requirement = requirement(in: manifest), requirement["exact"][0].string == nil else {
      return nil
    }

    let how =
      requirement["revision"] != .null
      ? "a commit" : requirement["branch"] != .null ? "a branch" : "a range of versions"
    return
      "Scripts/Tool/Package.swift pins \(name) by \(how), not an exact version: pin a version, as exact: \"<version>\", then run ./Scripts/dev install"
  }

  /// What's wrong with the thin package's pin, or with the pinned checkout against it: a bump can run a binary
  /// another checkout built while this checkout's is the version before, until install resolves it. The manifest is
  /// read first, so a pin that isn't exact is named with or without a last resolve
  static func staleCheckout(_ ctx: Context) -> String? {
    let manifest = manifest(ctx)
    guard let json = manifest.json else {
      return "Scripts/Tool/Package.swift doesn't evaluate: \(manifest.error)"
    }

    if let problem = pinProblem(json) {
      return problem
    }
    // The resolve that wrote Package.resolved may be of the version before
    guard let pin = pin(ctx), let revision = pin["state"]["revision"].string else {
      return nil
    }

    let version = pin["state"]["version"].string
    if let pinned = requirement(in: json)?["exact"][0].string, pinned != version {
      return
        "Scripts/Tool/Package.swift pins \(name) \(pinned), but the last resolve was of \(version ?? "another version"): run ./Scripts/dev install"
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
        "PR #\(number)'s merge names \(version), but holds \(waiting.joined(separator: ", ")), which it didn't gather, so \(version) isn't tagged. CHANGELOG.md keeps \(version) with no tag, and Templates/Tool/Package.swift pins it, which no project can fetch, and the next changes.sh release gathers them as the version after it. Ask the developer whether to release that version now, or to leave \(version) untagged until the next release"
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
/// .codex/config.toml, which run the main checkout's tool, and for the Apple set Xcode's MCP server in .mcp.json and
/// in that block. In the framework's own checkout, only what derives from its sources: the shims, the skills linked
/// from its own Skills/, the block of AGENTS.md, and the agents' hooks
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
    // No shim for deploy, whose Scripts/deploy.sh a project keeps as the step its config names, or for the hooks'
    // commands, nor in a
    // project for changes, since only the framework's own checkout keeps changelog files
    let unshimmed = ["deploy", "pre-commit", "pre-push", "pre-tool-use"] + (isFramework ? [] : ["changes"])
    let commands = Tool.registered.filter { unshimmed.contains($0.name) == false }
    // The framework's own checkout has its sources in their place: the bootstrap, the git hooks and the doc
    var items: [Item] = [.file(".dev/.gitignore", content: "tasks/\nreview/\nframework\n.env\napproved.log\n")]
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
      let flow = items.map(\.path).filter { $0.hasPrefix("Scripts/hooks/") }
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
    // The private layer: no PR template, and no shim over a script git tracks, which stays the team's. flow.sh and
    // task.sh are never left out, since the agents' hook stamps a start by their names: tracked() refuses those
    var left: [String] = []
    if isPrivate {
      let shims = commands.map(\.name).filter { ["flow", "task"].contains($0) == false }.map { "Scripts/\($0).sh" }
      left = Self.tracked(shims, ctx)
      items.removeAll { left.contains($0.path) || $0.path == ".github/pull_request_template.md" }
    }
    kept = left
    self.items = items
    let servers = apple ? try read("Templates/mcp-apple.json") : "{}"
    mcpServers = try JSONDecoder().decode(JSON.self, from: Data(servers.utf8))["mcpServers"].fields
    codexXcode = apple ? try read("Templates/codex-apple.toml") : ""
    codexHook = try read("Templates/codex-config.toml")
    // A command whose shim was left as the team's script is named by the bootstrap, and each call is padded past the
    // longest, so every # has a space before it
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
    // The rules name a left shim's command by the bootstrap too, as approved.sh takes a size approval there, before
    // the checks go in, which run what the config gives
    let template = commands.map(\.name).filter { left.contains("Scripts/\($0).sh") }.reduce(
      try read("Templates/AGENTS.md").replacing("{{apple}}\n", with: appleRules)
    ) { $0.replacing("./Scripts/\($1).sh", with: "./Scripts/dev \($1)") }
    // Who marks a returned PR ready, and where a PR review's findings go, follow the options (Docs/options.md)
    let ready =
      ctx.project.prDraft
      ? "Only the developer marks it ready: with the config's `pr.draft`, `publish.sh` marks none ready."
      : "`publish.sh` marks it ready with the next candidate, as it does every PR it updates."
    let findings =
      ctx.project.prNoTrace
      ? "give the developer your findings in the chat, since the config's `pr.noTrace` keeps them off the PR"
      : "post your findings as one review with the `COMMENT` event"
    let rules =
      template
      .replacing("{{commands}}", with: table.joined(separator: "\n"))
      .replacing("{{checks}}", with: checks.joined(separator: ", "))
      .replacing("{{ready}}", with: ready)
      .replacing("{{findings}}", with: findings)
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
  /// The folder of the flow's git hooks, which core.hooksPath names
  static let hooks = "Scripts/hooks"
  static let mcpFile = ".mcp.json"
  static let codexFile = ".codex/config.toml"
  /// The line every chain hook carries, which tells one install generated from the framework's own and a project's
  static let chainMarker = "# dev-flow chains this hook with the project's own: install.hooks in .dev/config.json"
  /// The agents' guardrails, as Claude Code runs them before each shell command, Monitor command and file tool call,
  /// in every checkout: the main checkout's tool, the common git folder's parent's, built from main, so a branch's
  /// edits, or a build of its own that fails, never decide its own session's guard
  static let guardCommand =
    "\"$(git -C \"$CLAUDE_PROJECT_DIR\" rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev\" pre-tool-use"
  /// What tells a shim install wrote: its exec line, of any version
  static let shimMark = #"exec "$(dirname "$0")/dev""#
  /// The tools the guardrails read: shell commands, Monitor's, and the file tools, which never write a task's records
  static let guardedTools = ["Bash", "Monitor", "Write", "Edit", "MultiEdit", "NotebookEdit"]

  let ctx: Context
  let framework: String
  let version: String
  /// Whether the checkout is the framework's own, whose bootstrap, git hooks, doc and templates are its sources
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

  /// The files install merges the flow's entries into
  var merges: [String] {
    [agentsFile, Self.settingsFile, Self.codexFile] + (mcpServers.isEmpty ? [] : [Self.mcpFile])
  }

  /// The block of .codex/config.toml, its markers AGENTS.md's inside a TOML comment
  var codexBlock: String {
    "# \(Self.opening) \(version) -->\n"
      + [codexXcode, codexHook].filter { $0.isEmpty == false }.joined(separator: "\n") + "# \(Self.closing)"
  }

  /// The settings with the guardrails' hook after the project's own, or nil when they run it already: a
  /// synchronous command hook with no `if` condition and a timeout of at least 600 seconds, under a matcher that
  /// covers each of the guarded tools. The guard's hook elsewhere, under another matcher or of the worktree's own
  /// tool, gives way to that one entry, so it runs once a call
  static func guarded(_ settings: JSON) -> JSON? {
    let entries = settings["hooks"]["PreToolUse"].array ?? []
    let isGuard = { (hook: JSON) in
      let command = hook["command"].string ?? ""
      return command.hasSuffix("/Scripts/dev pre-tool-use") || command.hasSuffix(#"/Scripts/dev" pre-tool-use"#)
    }
    let covered = entries.contains { entry in
      let matcher = entry["matcher"].string ?? ""
      let all =
        ["", "*"].contains(matcher)
        || (try? Regex(matcher)).map { regex in guardedTools.allSatisfy { $0.wholeMatch(of: regex) != nil } } == true
      return all
        && (entry["hooks"].array ?? []).contains {
          $0["type"].string == "command" && $0["async"].bool != true && $0["asyncRewake"].bool != true
            && $0["if"].isNull && $0["command"].string == guardCommand && $0["timeout"].int ?? 0 >= 600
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
          "hooks": [["type": "command", "command": .string(guardCommand), "timeout": 600]],
        ]
      ]
    )
    return guarded
  }

  /// Whether the checkout is a private layer's: install.private in the main checkout's config, never the framework's own
  static func isPrivate(_ ctx: Context) -> Bool {
    ctx.isFramework == false
      && Project.load(root: (try? WorktreeCommand.mainCheckout(ctx)) ?? ctx.root).installPrivate
  }

  /// Whether a private layer's team keeps its own script at a command's shim's path, one git tracks, which install
  /// leaves there, so the command runs by the bootstrap, as the commands table names it
  static func keepsOwn(_ command: String, _ ctx: Context) -> Bool {
    isPrivate(ctx) && tracked(["Scripts/\(command).sh"], ctx).isEmpty == false
  }

  /// The paths among these that git tracks, as a file or as a folder with tracked files, whatever their case, since
  /// a disk that ignores case would write over Scripts/Build.sh as Scripts/build.sh. When git can't say, each one
  /// counts as tracked, so nothing is written over it
  static func tracked(_ paths: [String], _ ctx: Context) -> [String] {
    guard paths.isEmpty == false else {
      return []
    }

    let output = ctx.gitOutput(["--icase-pathspecs", "ls-files", "-z", "--"] + paths)
    guard output.succeeded else {
      return paths
    }

    let listed = output.stdout.split(separator: "\0").map { $0.lowercased() }
    return paths.filter { path in
      listed.contains { $0 == path.lowercased() || $0.hasPrefix(path.lowercased() + "/") }
    }
  }

  /// Where a write to a path lands once the links among its folders are followed, and the path's own for a file
  /// written through it (leaf), as save(_:to:) writes it, a dangling link's target included: a tracked .codex that
  /// links to config/codex puts .codex/config.toml in config/codex, which git lists under that name alone. Nil when
  /// it lands on the path itself, or outside the checkout, where no file is this repository's
  static func landing(_ path: String, leaf: Bool, _ ctx: Context) -> String? {
    var folder =
      leaf ? target(of: "\(ctx.root)/\(path)") : "\(ctx.root)/\((path as NSString).deletingLastPathComponent)"
    var rest = leaf ? [] : [(path as NSString).lastPathComponent]
    // What isn't there yet is made under the deepest folder that is
    while folder != "/", FileManager.default.fileExists(atPath: folder) == false {
      rest.insert((folder as NSString).lastPathComponent, at: 0)
      folder = (folder as NSString).deletingLastPathComponent
    }
    let root = WorktreeCommand.physical(ctx.root)
    // The folder that's there has no link left, so a .. after it, as a link's target may spell one, is its parent
    let whole = rest.reduce(WorktreeCommand.physical(folder)) { folder, part in
      part == ".." ? (folder as NSString).deletingLastPathComponent : part == "." ? folder : "\(folder)/\(part)"
    }
    guard whole.hasPrefix(root + "/") else {
      return nil
    }

    let landing = String(whole.dropFirst(root.count + 1))
    return landing.lowercased() == path.lowercased() ? nil : landing
  }

  /// install.hooks' hooks: dev-flow-work's, each chained with the project's own of its name, and a pass-through for each
  /// other executable hook in the project's folder. The folder goes into a script, so it's a plain path from the
  /// root, and not the folder the chain hooks are in, which would run each one in a loop
  static func chained(_ flow: [String], folder: String, _ ctx: Context) throws -> [Item] {
    let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
    guard folder.wholeMatch(of: /[A-Za-z0-9._\/-]+/) != nil, folder.lowercased() != "scripts/hooks",
      parts.allSatisfy({ $0.isEmpty == false && $0 != "." && $0 != ".." })
    else {
      throw Failure(
        "\(Project.configFile)'s install.hooks, \(folder), isn't a folder from the root, of letters, digits, ., _, - and /, other than Scripts/hooks"
      )
    }

    let own = ((try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/\(folder)")) ?? []).filter {
      $0.wholeMatch(of: /[a-z0-9-]+/) != nil && flow.contains($0) == false
        && ctx.fileExists("\(ctx.root)/\(folder)/\($0)")
        && FileManager.default.isExecutableFile(atPath: "\(ctx.root)/\(folder)/\($0)")
    }
    return (flow + own.sorted()).map { name in
      .file(
        "Scripts/hooks/\(name)", content: chainHook(name, folder: folder, flow: flow.contains(name)), executable: true,
      )
    }
  }

  /// A chain hook: dev-flow-work's hook, the framework's own file, when it has one of the name, then the project's, whose
  /// status is the hook's. dev-flow-work's refusal stops it. Only pre-push reads its input, which both then get
  static func chainHook(_ name: String, folder: String, flow: Bool) -> String {
    let input = name == "pre-push" ? " <<< \"$input\"" : ""
    let lines =
      [
        "#!/bin/bash", chainMarker,
        "# \(name): \(flow ? "dev-flow-work's hook, then " : "")the project's own, \(folder)/\(name)",
        "root=\"$(git rev-parse --show-toplevel)\"",
      ] + (input.isEmpty ? [] : ["input=\"$(cat)\""])
      + (flow ? ["\"$root/.dev/framework/Scripts/hooks/\(name)\" \"$@\"\(input) || exit $?"] : [])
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

  /// Why install can't set core.hooksPath to the flow's git hooks: one set to another folder runs the project's own,
  /// which the flow's would stop, as git-lfs's pre-push or a linter's pre-commit, so it's the developer's to move.
  /// Not the folder install.hooks names, whose hooks the chain hooks go on running
  static func hooksPathProblem(_ ctx: Context) -> String? {
    guard let path = ctx.git(["config", "core.hooksPath"]), path.isEmpty == false, path != hooks,
      path != ctx.project.installHooks
    else {
      return nil
    }

    return
      "core.hooksPath is \(path), whose git hooks are the project's own, and the flow's in \(hooks) would stop them: ask the developer to move what they run, and to unset it, then install again. Nothing was changed"
  }

  /// The setup of the framework's files at that folder, once a pinned checkout is the pin's version: one behind its
  /// pin holds the version before's files, which may lack one this version reads, as 3.0.0's lacked the
  /// pre-merge-commit hook, so the checkout is the problem to name, with install, before anything reads them
  static func current(_ ctx: Context, framework: String) throws -> Setup {
    // A link install writes again: one to a folder that's gone, as a removed .build or a moved project leaves it,
    // and one a DEV_FLOW_PATH left, whose files aren't the pin's, read with the override unset
    if ctx.directoryExists(framework) == false {
      throw Failure(
        "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which doesn't exist: run ./Scripts/dev install"
      )
    }
    if ctx.frameworkOverride == nil, ctx.isFramework == false, same(framework, ctx.frameworkCheckout) == false {
      throw Failure(
        "\(ctx.relative(ctx.frameworkLink)) links to \(framework), which DEV_FLOW_PATH named, not the pin's checkout: run ./Scripts/dev install with DEV_FLOW_PATH unset"
      )
    }
    if same(framework, ctx.frameworkCheckout), let stale = Framework.staleCheckout(ctx) {
      throw Failure(stale)
    }
    return try Setup(ctx, framework: framework)
  }

  /// What install would change in the checkout, which S5 refuses before its checks run: a config edit without
  /// install leaves the AGENTS.md block behind, and the next worktree's install would put the change in that
  /// ticket's PR. In the framework's own checkout, what install writes from its sources, so a command's changed
  /// summary is refused with its shim in seconds, not in the suites. A thin package with no framework linked was
  /// never set up, so it's refused. None in a checkout with neither, as the suites' stand-ins, nor in one that's the
  /// framework's by its Sources/DevFlow/Tool.swift alone, without the templates install reads, as theirs are. A
  /// project's is refused under DEV_FLOW_PATH, whose tool is built from the override and gives its own commands to
  /// the shims and the block, so no PR merges a setup the pin doesn't write, as the developer chose on 2026-11-19
  static func drift(_ ctx: Context) throws -> [String] {
    if let override = ctx.frameworkOverride {
      throw Failure(
        "DEV_FLOW_PATH names \(override), so this tool is built from it, and only the pinned tool tells the setup the pin writes: unset DEV_FLOW_PATH, then run this again"
      )
    }
    let setup: Setup
    if ctx.isFramework {
      guard ctx.fileExists("\(ctx.root)/Templates/AGENTS.md") else {
        return []
      }

      setup = try Setup(ctx, framework: ctx.root)
    } else if let framework = ctx.framework {
      setup = try current(ctx, framework: framework)
    } else if ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") {
      throw Failure(
        "No framework is linked at \(ctx.relative(ctx.frameworkLink)), so the setup can't be compared with what install writes: run ./Scripts/dev install"
      )
    } else {
      return []
    }
    let (fixable, refused) = setup.problems()
    return fixable + refused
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

  /// Why .dev/config.json can't be read as the project's: a missing file, one that doesn't parse, or one whose
  /// project.skills isn't a list reads as the defaults, with no skill sets, and install would remove every skill link.
  /// An option of the wrong type or a key no reader knows reads as left out, as install.private, which would have
  /// install write a team's tracked files: in a worktree, the main checkout's config is checked too, which gives
  /// install.private and the agents' hook pr.noTrace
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
    guard json["project"]["skills"].array?.allSatisfy({ $0.string != nil }) == true else {
      return
        "\(Project.configFile)'s project.skills isn't a list of skill sets, such as [\"process\"]. Fix it: nothing was changed"
    }

    do {
      try TaskState.validateOptions(json)
    } catch {
      return "\(error). Fix it: nothing was changed"
    }
    return mainOptionsProblem(ctx).map { "\($0): nothing was changed" }
  }

  /// In a worktree, an option of the main checkout's config its readers would take for left out, which a worktree's
  /// install reads install.private from, and the agents' hook pr.noTrace: install, doctor, S4, S5 and the start refuse
  /// it. Nil in the main checkout, or with no config there to read
  static func mainOptionsProblem(_ ctx: Context) -> String? {
    guard ctx.isLinkedWorktree, let main = try? WorktreeCommand.mainCheckout(ctx),
      let config = try? JSON.read(file: URL(fileURLWithPath: "\(main)/\(Project.configFile)"))
    else {
      return nil
    }

    do {
      try TaskState.validateOptions(config)
      return nil
    } catch {
      return
        "In the main checkout, \(main): \(error), and this worktree's install and the agents' hook read its options. Fix it there"
    }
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

  /// What git tracks where the private layer's install writes or removes: an item, a file it merges into, a link, a
  /// chain hook or a shim it would remove, and the thin package's folder, which resolving the pin writes in. None outside
  /// the private layer
  func tracked() -> [String] {
    guard isPrivate else {
      return []
    }

    let paths = items.map(\.path) + merges + staleSkills() + staleHooks() + staleShims() + ["Scripts/Tool"]
    // Where a link among a path's folders takes a write to it, and the path's own link for a file written through
    let written = Set(
      merges + ["Scripts/Tool"]
        + items.compactMap { item in
          if case .file = item {
            item.path
          } else {
            nil
          }
        }
    )
    return Self.tracked(paths + paths.compactMap { Self.landing($0, leaf: written.contains($0), ctx) }, ctx)
  }

  /// The private layer's paths that git doesn't ignore yet: the config's and the worktrees' folders and the thin
  /// package's whole, the items outside .dev, and the files it merges into
  func unignored() -> [String] {
    guard isPrivate else {
      return []
    }

    let paths =
      [".dev", ".worktrees", "Scripts/Tool"] + items.map(\.path).filter { $0.hasPrefix(".dev/") == false } + merges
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
    let listed = Set(existing.split(separator: "\n").map(String.init))
    let added = paths.map { "/\($0)" }.filter { listed.contains($0) == false }
    if added.isEmpty == false {
      try FileManager.default.createDirectory(
        atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
      )
      let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
      try (existing + separator + added.joined(separator: "\n") + "\n").write(
        toFile: file, atomically: true, encoding: .utf8,
      )
    }
    // A rule of the repository's ignore files that brings a path back, as !Scripts/*.sh, outranks the exclude file
    let visible = unignored()
    if visible.isEmpty == false {
      let rules = ctx.gitOutput(["check-ignore", "-v"] + visible).lines.filter { $0.isEmpty == false }
      throw Failure(
        "\(visible.joined(separator: ", ")) would still show in git status with .git/info/exclude naming each: a rule of the repository's ignore files outranks it\(rules.isEmpty ? "" : " (\(rules.joined(separator: "; ")))"). Nothing else was written"
      )
    }
    return ".git/info/exclude (\(added.count) of the private layer's paths)"
  }

  /// The chain hooks an earlier install generated that the config no longer asks for, by their marker: install.hooks
  /// removed or naming another folder, or a hook the project dropped
  func staleHooks() -> [String] {
    let current = Set(items.map(\.path))
    let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/Scripts/hooks")) ?? []
    return names.sorted().map { "Scripts/hooks/\($0)" }.filter { path in
      current.contains(path) == false
        && (try? String(contentsOfFile: "\(ctx.root)/\(path)", encoding: .utf8))?.contains(Self.chainMarker) == true
    }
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

  /// The project's .codex/config.toml with the flow's block, and whether that changed it. The flow's entries
  /// outside the block throw: TOML refuses a table defined twice, and the hook would run twice. A table the block
  /// doesn't define, as Xcode's without the Apple set, is the project's
  func codexConfig() throws -> (text: String, changed: Bool) {
    let merged = try merged(Self.codexFile, codexBlock, marker: "# ")
    let outside = merged.text.replacing(codexBlock, with: "")
    if (["pre-tool-use"] + (codexXcode.isEmpty ? [] : ["[mcp_servers.xcode]"])).contains(where: outside.contains) {
      throw Failure(
        "\(Self.codexFile) has the flow's entries outside its dev-flow-work block: remove them, or the file when nothing else in it is the project's, then install again"
      )
    }
    return merged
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
    let path = "\(ctx.root)/\(Self.settingsFile)"
    guard FileManager.default.fileExists(atPath: path) else {
      return [:]
    }
    guard let read = try? JSON.read(file: URL(fileURLWithPath: path)), read.object != nil,
      read["hooks"].isNull || read["hooks"].object != nil,
      read["hooks"]["PreToolUse"].isNull || read["hooks"]["PreToolUse"].array != nil
    else {
      throw Failure(
        "\(Self.settingsFile) isn't a JSON object with its hooks an object and their PreToolUse a list, so the agents' guardrails can't be added to it: fix it, then install again"
      )
    }

    if read["disableAllHooks"].bool == true {
      throw Failure(
        "\(Self.settingsFile) sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it, then install again"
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
    flow["autoMemoryEnabled"] = false
    return flow == settings ? ("", false) : try (flow.text() + "\n", true)
  }

  /// What install would change in the project's Claude settings, each entry's
  func settingsProblems() throws -> [String] {
    let settings = try claudeSettings()
    return [
      Self.guarded(settings).map { _ in
        "\(Self.settingsFile) doesn't run the main checkout's guardrails before each shell command, Monitor command and file tool call (dev pre-tool-use): run ./Scripts/dev install"
      },
      settings["autoMemoryEnabled"].bool == false
        ? nil
        : "\(Self.settingsFile) doesn't set autoMemoryEnabled to false, which keeps the flow's rules out of Claude's private memory: run ./Scripts/dev install",
    ].compactMap(\.self)
  }

  /// What's wrong with what install writes, as doctor and S5 check it: an item, a link to a skill no configured set
  /// holds, a shim of a command the tool no longer has, the AGENTS.md block, Claude's settings, the flow's entries in
  /// .mcp.json and .codex/config.toml, and core.hooksPath. Install fixes each, but those it refuses, which name their
  /// own fix: a project's own file where the flow's goes, a file it can't merge into, and a core.hooksPath of the
  /// project's own
  func problems() -> (fixable: [String], refused: [String]) {
    let owned = owned()
    let stale =
      staleSkills().map {
        "\($0) links to a skill no configured set has at \(version): ./Scripts/dev install removes it, and a "
          + "project that still uses the skill keeps a copy of its own there"
      }
      + staleShims().map { "\($0) runs a command version \(version) doesn't have: ./Scripts/dev install removes it" }
      + staleHooks().map {
        "\($0) is a chain hook the config's install.hooks no longer asks for: ./Scripts/dev install removes it"
      }
      + unignored().map {
        "\($0) isn't ignored, so the private layer would show in git status: run ./Scripts/dev install"
      }
    var fixable = items.filter { owned.contains($0.path) == false }.compactMap(problem) + stale
    var refused =
      owned.map { "\($0) is the project's own, where the framework's link, shim or git hook goes: move it" }
      + tracked().map { "\($0) is tracked by git, and the private layer never writes or removes a tracked file" }
    let checks: [() throws -> [String]] = [
      { try [blockProblem()].compactMap(\.self) },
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
    // The git hooks run only while core.hooksPath names the flow's folder, which install refuses to take from one of
    // the project's own
    if let hooksPath = Self.hooksPathProblem(ctx) {
      refused.append(hooksPath)
    } else if ctx.git(["config", "core.hooksPath"]) != Self.hooks {
      fixable.append("The git hooks aren't installed: core.hooksPath isn't \(Self.hooks)")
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
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if let refusal = Setup.subfolderProblem(ctx) ?? Setup.unreadableConfig(ctx) ?? Setup.hooksPathProblem(ctx) {
      throw Failure(refusal)
    }
    // The private layer's thin package is untracked: resolving the pin writes in its folder
    let package = ["Scripts/Tool"] + [Setup.landing("Scripts/Tool", leaf: true, ctx)].compactMap(\.self)
    if Setup.isPrivate(ctx), Setup.tracked(package, ctx).isEmpty == false {
      throw Failure(
        "git tracks files under Scripts/Tool, where the private layer resolves its pin, and it never writes a tracked file: untrack them. Nothing was resolved or written"
      )
    }
    let setup = try Setup(ctx, framework: framework(ctx))
    // Read before anything is written, so a file it can't merge into, or a project's own file where a link goes,
    // leaves the project as it was
    let settings = try setup.settings()
    let merges = try [(Setup.mcpFile, setup.mcp()), (Setup.codexFile, setup.codexConfig())]
    let agents = try setup.merged(setup.agentsFile, setup.block)
    // A private layer's tracked path first, as a team's task.sh is: a shim's path with a script of the project's own
    // reads as its own too, but the layer's reason, that it never writes a tracked file, says more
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
    for path in setup.staleHooks() {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(path)")
      written.append("\(path) removed: install.hooks no longer chains it")
    }
    if ctx.git(["config", "core.hooksPath"]) != Setup.hooks {
      guard ctx.gitOutput(["config", "core.hooksPath", Setup.hooks], errorOutput: .terminal).succeeded else {
        throw Failure("Couldn't set core.hooksPath to \(Setup.hooks)")
      }

      written.append("core.hooksPath = \(Setup.hooks)")
    }
    if agents.changed {
      try Setup.save(agents.text, to: "\(ctx.root)/\(setup.agentsFile)")
      written.append("\(setup.agentsFile) (the dev-flow-work \(setup.version) block)")
    }
    if settings.changed {
      try Setup.save(settings.text, to: "\(ctx.root)/\(Setup.settingsFile)")
      written.append("\(Setup.settingsFile) (the agents' guardrails, and Claude's auto memory off)")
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
    }
  }

  // MARK: Internal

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

    // Before the resolve, so a pin that isn't exact stops install with none of the project's files written. A
    // manifest that doesn't evaluate is the resolve's to report
    if let problem = Framework.manifest(ctx).json.flatMap(Framework.pinProblem) {
      throw Failure(problem)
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
    // What install fixes, then what it refuses, each naming its own fix, then what it doesn't touch
    let (fixable, own) = setup.problems()
    var refused = own
    // The settings Claude Code reads over the project's, which a worktree may have synced in
    let local = ".claude/settings.local.json"
    if (try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(local)")))?["disableAllHooks"].bool == true {
      refused.append(
        "\(local) sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it"
      )
    }
    let problems =
      fixable + refused + configProblems(ctx) + schemeProblems(ctx) + ignoreProblems(ctx) + templateProblems(ctx)
    computerWarnings(ctx).forEach { Log.warning($0) }
    if let repository = repository(ctx) {
      [mergeSettings(repository, ctx), draftsProblem(repository, ctx)].compactMap(\.self).forEach { Log.warning($0) }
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
        "Steps: \(Steps.names.lazy.map { Steps.describe($0, config: config) }.joined(separator: "; "))"
      )
      // An app's simulators stay booted after a task's check, holding the Mac's memory, unless its idle step
      // shuts them down. The step is optional, so this warns
      if ctx.project.skills.contains("apple"), Steps.entry("idle", in: config) == .absent {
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
  /// the main checkout would add as embedded repositories, and the thin package's build. Install writes no ignores
  static func ignoreProblems(_ ctx: Context) -> [String] {
    let folders =
      [".worktrees/"] + (ctx.fileExists("\(ctx.root)/Scripts/Tool/Package.swift") ? ["Scripts/Tool/.build/"] : [])
    return folders.filter { ctx.gitOutput(["check-ignore", "-q", $0]).succeeded == false }.map {
      "git doesn't ignore \($0): add it to .gitignore"
    }
  }

  /// With pr.report "local", each heading of the PR template that publish keeps for its own section: it drops what a
  /// body writes under it, so every publish misses the template's heading
  static func templateProblems(_ ctx: Context) -> [String] {
    guard ctx.project.prLocalReport, let template = try? PublishCommand.template(ctx) else {
      return []
    }

    let headings = [PublishCommand.localHeadings.screenshots, PublishCommand.localHeadings.followUps]
    return headings.filter { template.split(separator: "\n").contains(Substring($0)) }.map {
      "The PR template has the heading \($0), which pr.report \"local\" keeps for publish.sh's own section, so every publish fails: rename it"
    }
  }

  /// The repository as GitHub gives it, or nil when gh can't read it, as without a GitHub remote
  static func repository(_ ctx: Context) -> JSON? {
    let read = ctx.capture(["gh", "api", "repos/{owner}/{repo}"], in: ctx.root, errorOutput: .discard)
    return read.succeeded ? try? JSONDecoder().decode(JSON.self, from: Data(read.stdout.utf8)) : nil
  }

  /// How the project's GitHub repository merges otherwise than the flow, which squashes a PR into one commit of its
  /// title and description and deletes its branch. Nil when it matches, in a private layer, whose repository is
  /// its team's, or when gh can't read it, which the gh warning names
  static func mergeSettings(_ repo: JSON, _ ctx: Context) -> String? {
    guard Setup.isPrivate(ctx) == false else {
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

  /// That GitHub takes no draft PR in the repository, when doctor can tell: a private one on github.com, of a personal
  /// account or of an organization on the Free plan, which only its owners can read. A return after the PR opens
  /// then leaves the PR ready, in a private layer too
  static func draftsProblem(_ repo: JSON, _ ctx: Context) -> String? {
    guard repo["private"].bool == true, repo["html_url"].string?.hasPrefix("https://github.com/") == true,
      let owner = repo["owner"]["login"].string
    else {
      return nil
    }

    let plan =
      repo["owner"]["type"] == "User"
      ? "of a personal account"
      : ctx.capture(["gh", "api", "orgs/\(owner)", "--jq", ".plan.name"], in: ctx.root, errorOutput: .discard).text
        == "free" ? "of an organization on the Free plan" : nil
    return plan.map {
      "GitHub takes no draft PRs in \(repo["full_name"].string ?? owner), a private repository \($0): a return after the PR opens leaves it ready, so it can merge at what the task went back from until the next publish.sh"
    }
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
      guard let owner = TaskState.family(of: model, in: json), let reviewers = families[owner] else {
        problems.append("\(reviewer) is of no family: no modelPrefix starts it")
        continue
      }

      if owner == name, (family["reviewer"]["reason"].string ?? "").isEmpty {
        problems.append("\(reviewer) is of its own family: give its reason, or a reviewer of another family")
      }
      let efforts = reviewers["efforts"].array?.compactMap(\.string) ?? []
      if efforts.contains(effort) == false {
        problems.append("\(reviewer) at \(effort): \(owner) models have no \(effort) effort")
      }
    }
    // The other steps, as the stages resolve them: a command that can run, or a skip with its reason
    for check in (try? Steps.checks(json)) ?? [] {
      if let problem = commandProblem(check["command"].string ?? "", ctx) {
        problems.append("\(Project.configFile)'s steps.check \(check["name"].string ?? "") runs \(problem)")
      }
    }
    for name in Steps.names where name != "check" {
      switch Steps.entry(name, in: json) {
      case .malformed(let what):
        problems.append("\(Project.configFile)'s steps.\(name) is \(what)")

      case .command(let command):
        if let problem = commandProblem(command, ctx) {
          problems.append("\(Project.configFile)'s steps.\(name) runs \(problem)")
        }

      // A step left out is the start's refusal, below
      case .absent,
        .skipped:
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

  /// What keeps a step's command from running: its program, as the review commands read it, a path under the root or
  /// one bash finds. A builtin, such as export, and a keyword, such as {, are bash's own, and a command that starts
  /// with an operator, such as ( cd x && … ), isn't checked
  static func commandProblem(_ command: String, _ ctx: Context) -> String? {
    guard command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
      return "nothing"
    }

    let program = Agents.program(of: command, home: ctx.home)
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
    guard program.isEmpty == false else {
      return nil
    }

    let found = ctx.capture(["bash", "-c", #"type -t -- "$1""#, "bash", program], in: ctx.root, errorOutput: .discard)
    return found.succeeded ? nil : "\(program), which isn't on PATH"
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
    // The vault is this clone's: DEV_FLOW_VAULT in the main checkout's .dev/.env
    if key == "vault" {
      guard let vault = ctx.vault else {
        throw Failure(ctx.vaultUnset)
      }

      value = .string(vault)
    }
    // dev-flow-work's own vault, from the clone's .dev/.env or this computer's settings file outside any project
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
      frameworkVault                                  dev-flow-work's vault folder: DEV_FLOW_FRAMEWORK_VAULT in the main checkout's .dev/.env when it has the line, or else in ~/.config/dev-flow/settings
      scheme, configuration, testScheme, devBundleID  The build names the Apple commands use: the config's, or Xcode's defaults
      size.target, size.limit, sync, platforms, environmentPrefix, kitDependencies  The engine's default, when the file leaves one out
    """
}
