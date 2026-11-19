import Foundation
import TaskEngine

/// What `task start` refuses to start a task without, every problem at once with its fix: a model of the family
/// whose CLI runs the session's shell, and, for a ticket, a reviewer this computer can run, a linked worktree whose
/// branch is named `<type>/<kebab-slug>`, fresh from origin/main, with the files the config syncs, and Xcode's
/// permission for the main checkout when the project's agents use Xcode's MCP server. `wt new` makes such a
/// worktree. A release's runs in the main checkout, at origin/main. See "What the start refuses" in
/// Docs/development-process.md.
enum StartGates {
  // MARK: Internal

  /// The types a branch's name starts with
  static let types = ["feat", "fix", "chore", "refactor", "docs", "test"]

  /// The problems with starting a task here, the ticket's on its branch or a release's with none, and whether one
  /// of them needs the developer
  static func problems(model: String, branch: String?, config: JSON, ctx: Context) -> (
    problems: [String], developer: Bool,
  ) {
    var problems = [familyProblem(model: model, config: config, ctx: ctx)]
    guard let branch else {
      return ((problems + [releaseProblem(ctx)]).compactMap(\.self), false)
    }

    // merged.sh records a merge in its worktree only, which it removes
    if ctx.isLinkedWorktree == false {
      problems.append(
        "This is the main checkout, where a ticket's merge can't be recorded: a ticket's task runs in its own worktree. Make it with ./Scripts/dev wt new <type>/<slug>, and start there"
      )
    }
    if branchParts(branch) == nil {
      problems.append(
        "The branch \(branch) isn't <type>/<kebab-slug>, with a type of \(types.joined(separator: ", ")): make the worktree with ./Scripts/dev wt new <type>/<slug>"
      )
    }
    let xcode = xcodeProblem(ctx)
    problems += [reviewProblem(model: model, config: config, ctx: ctx), baseProblem(ctx), syncProblem(ctx), xcode]
    return (problems.compactMap(\.self), xcode != nil)
  }

  /// The type and slug of a branch named `<type>/<kebab-slug>`, or nil
  static func branchParts(_ branch: String) -> (type: String, slug: String)? {
    let parts = branch.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, types.contains(parts[0]), parts[1].wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil else {
      return nil
    }

    return (parts[0], parts[1])
  }

  /// Why the model can't be the session's, from the variables the families' CLIs set in the shell, as this computer
  /// names them (Agents): no other family's may be set, and the model's own family's has to be, so this computer
  /// names one. A model of no family is the engine's to name.
  static func familyProblem(model: String, config: JSON, ctx: Context) -> String? {
    guard let family = TaskState.family(of: model, in: config) else {
      return nil
    }

    let running = Agents.running(config, ctx: ctx)
    if let other = running.first(where: { $0.family != family }) {
      return
        "\(other.variable) is set, so the \(other.family) family's CLI runs this session, but \(model) is a \(family) model: give the session's own model"
    }
    guard let own = Agents.shell(of: family, ctx: ctx) else {
      return
        "This computer names no variable the \(family) family's CLI sets in its shell, so nothing shows it runs this session: set \(Agents.key("SHELL", family))=<variable> in \(ctx.vaultFile)"
    }

    if running.isEmpty {
      return
        "\(own) isn't set, so the \(family) family's CLI doesn't run this session, but \(model) is a \(family) model: give the session's own model"
    }
    return nil
  }

  /// Why the reviewer the config gives the model's family can't review here: this computer has no review command
  /// for its family, or one that can't run. A config the engine can't resolve is the engine's to name.
  static func reviewProblem(model: String, config: JSON, ctx: Context) -> String? {
    guard let reviewer = try? TaskState.resolve(model: model, effort: nil, in: config).reviewer else {
      return nil
    }
    guard let command = Agents.review(of: reviewer.family, ctx: ctx) else {
      return
        "No command reviews as \(reviewer.model) on this computer: set \(Agents.key("REVIEW", reviewer.family))=<command> in \(ctx.vaultFile)"
    }

    return Agents.unavailable(command, ctx: ctx).map { "\($0), so no \(reviewer.model) review can run at S3 or S7" }
  }

  /// The folders Xcode's MCP server status permits, or nil when it isn't the shape Xcode answered on 2026-11-04:
  /// `permission.permittedFolders`, each entry with its `subtreeRoot`. An empty list permits nothing.
  static func permittedFolders(_ status: JSON) -> [String]? {
    guard let entries = status["permission"]["permittedFolders"].array else {
      return nil
    }

    let folders = entries.compactMap { $0["subtreeRoot"].string }
    return folders.count == entries.count ? folders : nil
  }

  /// Whether the project's agents use Xcode's MCP server: its .mcp.json or .codex/config.toml names mcpbridge
  static func usesXcode(_ ctx: Context) -> Bool {
    [".mcp.json", ".codex/config.toml"].contains {
      ((try? String(contentsOfFile: "\(ctx.root)/\($0)", encoding: .utf8)) ?? "").contains("mcpbridge")
    }
  }

  /// Xcode's MCP server status, or nil when it can't be read
  static func xcodeStatus(_ ctx: Context) -> JSON? {
    let status = ctx.capture(["xcrun", "mcp-server", "status", "--format", "json"], errorOutput: .discard)
    guard status.succeeded else {
      return nil
    }

    return try? JSONDecoder().decode(JSON.self, from: Data(status.stdout.utf8))
  }

  /// Whether a folder is one of these, or under one of them by whole path components
  static func permits(_ folders: [String], _ folder: String) -> Bool {
    let target = "\(WorktreeCommand.physical(folder))/"
    return folders.contains {
      let root = WorktreeCommand.physical($0)
      return target.hasPrefix(root.hasSuffix("/") ? root : "\(root)/")
    }
  }

  /// Why a release can't start or deploy here: it validates and ships origin/main's head, on a record the main
  /// checkout keeps past every worktree, which merged.sh removes with its record
  static func releaseProblem(_ ctx: Context) -> String? {
    if ctx.isLinkedWorktree {
      return
        "This is a linked worktree, whose record dev merged removes with it, on a branch S11 would validate: a release's task and its deploy run in the main checkout, at origin/main"
    }
    let fetch = ctx.gitOutput(["fetch", "--quiet", "origin", "main"])
    guard fetch.succeeded else {
      return
        "Couldn't fetch origin/main, so the release's commit can't be checked: \(fetch.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    let head = ctx.headCommit ?? ""
    let main = ctx.git(["rev-parse", "origin/main"]) ?? ""
    return head == main
      ? nil
      : "HEAD is \(head.prefix(7)), not origin/main's head \(main.prefix(7)): a release validates and ships what origin/main holds, so bring the main checkout to it first, git merge --ff-only origin/main"
  }

  // MARK: Private

  /// HEAD isn't origin/main's head, fetched now, or the fetch failed. A HEAD only behind it gets the fast-forward, and
  /// one with commits of its own the way to start its branch, as the developer chose on 2026-11-11 over a command
  /// that adopts one
  private static func baseProblem(_ ctx: Context) -> String? {
    let fetch = ctx.gitOutput(["fetch", "--quiet", "origin", "main"])
    guard fetch.succeeded else {
      return
        "Couldn't fetch origin/main, so the task's base can't be checked: \(fetch.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    let head = ctx.headCommit ?? ""
    let main = ctx.git(["rev-parse", "origin/main"]) ?? ""
    guard head != main else {
      return nil
    }

    let fresh =
      "HEAD is \(head.prefix(7)), not origin/main's head \(main.prefix(7)): a task starts on a worktree fresh from origin/main, before any commit of its own (./Scripts/dev wt new <type>/<slug>). "
    guard ctx.gitOutput(["merge-base", "--is-ancestor", "HEAD", "origin/main"]).succeeded == false else {
      return fresh + "A worktree only behind it catches up with git merge --ff-only origin/main"
    }

    // The setup wt new gives a new worktree, as the commands to run in this one
    let sync = ctx.isLinkedWorktree ? ["./Scripts/dev sync-worktrees \(Shell.quoted(ctx.root))"] : []
    let setup = (sync + WorktreeCommand.setupSteps(ctx).map(\.command)).map { "\($0), " }.joined()
    // A branch already on origin takes its commits there in, so publish's push needs no force a ruleset may refuse
    let branch = ctx.currentBranch ?? "<branch>"
    return fresh
      + "A branch with commits of its own starts this way: git rebase origin/main, \(setup)git reset origin/main, which keeps the work uncommitted, the start again, and the work committed again at S4, then, when the branch is on origin, git merge -s ours origin/\(branch) before the candidate"
  }

  /// The files the config syncs that the main checkout has and this worktree doesn't
  private static func syncProblem(_ ctx: Context) -> String? {
    guard ctx.isLinkedWorktree, let main = try? WorktreeCommand.mainCheckout(ctx) else {
      return nil
    }

    let missing = SyncWorktreesCommand.paths(into: ctx.root, main: main)
      .flatMap { SyncWorktreesCommand.glob($0, in: main) }
      .filter { SyncWorktreesCommand.exists("\(ctx.root)/\($0)") == false }
    guard missing.isEmpty == false else {
      return nil
    }

    return
      "The worktree misses files the config syncs from the main checkout: \(missing.joined(separator: ", ")). Copy them in: ./Scripts/dev sync-worktrees \(Shell.quoted(ctx.root))"
  }

  /// Xcode's MCP server doesn't permit the main checkout, when the project's agents use that server. A status
  /// that can't be read is a warning, as the developer decided on 2026-11-04: refusing would stop every start whenever
  /// Xcode changes its output.
  private static func xcodeProblem(_ ctx: Context) -> String? {
    guard usesXcode(ctx), let main = try? WorktreeCommand.mainCheckout(ctx) else {
      return nil
    }
    guard let folders = xcodeStatus(ctx).flatMap(permittedFolders) else {
      Log.warning("Xcode's MCP server status couldn't be read, so whether it permits \(main) wasn't checked. Say so.")
      return nil
    }
    guard permits(folders, main) == false else {
      return nil
    }

    return
      "Xcode doesn't permit \(main), so its MCP server won't serve this worktree's workspace for the previews. Ask the developer to run: sudo xcrun mcp-server allow-folder \(main) --always"
  }
}
