import Foundation
import TaskEngine

/// What `task start` refuses to start a task without, every problem at once with its fix: a model of the family
/// whose shell runs the session and, for a ticket, a branch named `<type>/<kebab-slug>` on a worktree fresh from
/// origin/main, with the files the config syncs, and Xcode's permission for the main checkout when the project's
/// agents use Xcode's MCP server. `wt new` makes such a worktree. See "Handoffs" in Docs/development-process.md.
enum StartGates {
  // MARK: Internal

  /// The types a branch's name starts with
  static let types = ["feat", "fix", "chore", "refactor", "docs", "test"]

  /// The problems with starting a task here, the ticket's on its branch or a release's with none, and whether one
  /// of them needs the developer
  static func problems(model: String, branch: String?, config: JSON, ctx: Context) -> (
    problems: [String], developer: Bool,
  ) {
    let prefix = config["families"]["claude"]["modelPrefix"].string ?? "claude-"
    let claudeCode = ctx.environment["CLAUDECODE"].map { $0.isEmpty == false } ?? false
    var problems = [familyProblem(model: model, claudeCode: claudeCode, prefix: prefix)]
    guard let branch else {
      return (problems.compactMap(\.self), false)
    }

    if branchParts(branch) == nil {
      problems.append(
        "The branch \(branch) isn't <type>/<kebab-slug>, with a type of \(types.joined(separator: ", ")): make the worktree with ./Scripts/wt.sh new <type>/<slug>"
      )
    }
    let xcode = xcodeProblem(ctx)
    problems += [baseProblem(ctx), syncProblem(ctx), xcode]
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

  /// Why the model can't be the session's, from whether Claude Code runs the shell, which sets CLAUDECODE
  static func familyProblem(model: String, claudeCode: Bool, prefix: String) -> String? {
    switch (model.hasPrefix(prefix), claudeCode) {
    case (true, false):
      "CLAUDECODE isn't set, so Claude Code doesn't run this session, but \(model) is a Claude model: start with the session's own model"
    case (false, true):
      "CLAUDECODE is set, so Claude Code runs this session, but \(model) isn't a Claude model: start with the session's own model"
    default:
      nil
    }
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

  // MARK: Private

  /// HEAD isn't origin/main's head, fetched now, or the fetch failed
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

    return
      "HEAD is \(head.prefix(7)), not origin/main's head \(main.prefix(7)): a task starts on a worktree fresh from origin/main, before any commit of its own (./Scripts/wt.sh new <type>/<slug>). A worktree only behind it catches up with git merge --ff-only origin/main"
  }

  /// The files the config syncs that the main checkout has and this worktree doesn't
  private static func syncProblem(_ ctx: Context) -> String? {
    guard ctx.isLinkedWorktree, let main = try? WorktreeCommand.mainCheckout(ctx) else {
      return nil
    }

    let missing = SyncWorktreesCommand.paths(ctx)
      .flatMap { SyncWorktreesCommand.glob($0, in: main) }
      .filter { SyncWorktreesCommand.exists("\(ctx.root)/\($0)") == false }
    guard missing.isEmpty == false else {
      return nil
    }

    return
      "The worktree misses files the config syncs from the main checkout: \(missing.joined(separator: ", ")). Copy them in: ./Scripts/sync-worktrees.sh \((ctx.root as NSString).lastPathComponent)"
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
