import Foundation
import TaskEngine

// MARK: - MergedCommand

/// merged.sh: what follows Javier's merge of the task's PR, as one command in its worktree. It checks the merge on
/// GitHub and origin/main, the branch, the ticket's records and Xcode before anything changes, then records S10,
/// marks the ticket done in the vault with the PR's counted size against its estimate, and removes the worktree
/// and its branch. One run at a time per repository. See "After the merge" in Docs/development-process.md.
/// Tests: Scripts/tests/test-merged.sh
public enum MergedCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) || arguments.isEmpty == false {
      throw Usage.show(usage)
    }
    let main = try WorktreeCommand.mainCheckout(ctx)
    let lock = try hold(ctx)
    defer { close(lock) }
    let task = try Task.current(ctx)
    let state = try task.load()
    guard let number = state.json["pr"]["number"].int, let branch = task.branch else {
      throw Failure("This task has no PR, so there's no merge to record")
    }

    // Every problem at once, before anything changes
    let view = ctx.capture(
      ["gh", "pr", "view", "\(number)", "--json", "state,mergeCommit,mergedAt,headRefOid"], errorOutput: .merge,
    )
    let pr = (try? JSONDecoder().decode(JSON.self, from: Data(view.stdout.utf8))) ?? .null
    let merge = pr["mergeCommit"]["oid"].string ?? ""
    let head = pr["headRefOid"].string ?? ""
    let date = pr["mergedAt"].string.flatMap { Merged.date($0) }
    let isMerged = pr["state"].string == "MERGED" && merge.isEmpty == false && head.isEmpty == false && date != nil
    var problems: [String] = []
    if isMerged == false {
      problems.append(
        "PR #\(number) isn't merged on GitHub (\(pr["state"].string ?? view.text)): run merged.sh once Javier merges it"
      )
    } else if ctx.gitOutput(["fetch", "--quiet", "origin", "main"]).succeeded == false
      || ctx.gitOutput(["merge-base", "--is-ancestor", merge, "origin/main"]).succeeded == false
    {
      problems.append(
        "PR #\(number)'s merge \(merge.prefix(7)) isn't on origin/main as fetched now: run merged.sh again once it fetches"
      )
    }
    if isMerged, let current = ctx.headCommit, current != head {
      problems.append(
        "The branch is at \(current.prefix(7)), but PR #\(number) merged \(head.prefix(7)): its commits after that are in no PR, so merged keeps the branch. Ask Javier what becomes of them"
      )
    }
    if ctx.isDirty {
      let status = ctx.gitOutput(["status", "--porcelain"]).lines.joined(separator: ", ")
      problems.append("The worktree has changes no commit holds, which removing it would lose: \(status)")
    }
    if ctx.isLinkedWorktree == false {
      problems.append(
        "This is the main checkout, so there's no worktree to remove: a ticket's task runs in the worktree ./Scripts/wt.sh new makes"
      )
    }
    let note = state.ticket.flatMap { $0.isEmpty ? nil : $0 }
    let backlog = Merged.backlog(ctx.project.vault)
    if let note {
      problems += ticketProblems(note, backlog: backlog)
    }
    problems += xcodeProblems(ctx)
    guard problems.isEmpty, let date else {
      throw Failure(
        "Nothing was recorded:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"), code: isMerged ? 1 : 2,
      )
    }

    try task.stage("S10", "completed")
    try task.afterMerge()
    if let note, let backlog {
      let size = try PRSizeCommand.count(ctx, commit: head, base: "\(merge)^1")
      try markDone(note, backlog: backlog, pr: number, merge: merge, date: date, size: size)
    } else {
      Log.info("No ticket to mark done: the task started without one")
    }
    guard ctx.gitOutput(["worktree", "remove", ctx.root], in: main, errorOutput: .terminal).succeeded else {
      throw Failure("Couldn't remove the worktree \(ctx.root): once fixed, run merged.sh again")
    }
    guard ctx.gitOutput(["branch", "-D", branch], in: main, errorOutput: .terminal).succeeded else {
      throw Failure("The worktree is removed, but not its branch: git -C \(main) branch -D \(branch)")
    }

    Log.success(
      "PR #\(number)'s merge is recorded\(note == nil ? "" : ", its ticket is done"), and its worktree and branch are removed. The worktree's folder is gone: go on from \(main)."
    )
    Log.write("End your reply by asking Javier to run /compact, so the next ticket starts from a short context.")
  }

  // MARK: Internal

  static let usage = """
    Usage: merged.sh

    Once Javier merged this worktree's PR, records the merge and cleans up after it. It first checks, changing
    nothing and naming every problem at once, that GitHub shows the PR merged with its merge commit on
    origin/main, that the branch holds exactly the PR's head with no change uncommitted, that the ticket's task
    line is in the vault's backlog, and that Xcode doesn't have the worktree's workspace open. Then it records
    S10, which tags the framework's version in its own repository and runs the project's after-merge step, ticks
    the ticket's task line with the merge date, sets its note's status to done with the PR's counted size against
    its estimate in its Comments, removes the worktree and its branch from the main checkout, and reminds you to
    ask Javier to run /compact. One run at a time per repository: another waits for it.
    """

  // MARK: Private

  /// The repository's merged lock, in the git folder every worktree shares, held to the end of the run: a run in
  /// another worktree waits for it, so the vault's backlog is read and written by one run at a time
  private static func hold(_ ctx: Context) throws -> Int32 {
    guard let common = ctx.git(["rev-parse", "--git-common-dir"]) else {
      throw Failure("Not a git repository: \(ctx.root)")
    }

    let path = "\(common.hasPrefix("/") ? common : "\(ctx.root)/\(common)")/dev-flow-merged.lock"
    let lock = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    guard lock >= 0 else {
      throw Failure("Couldn't open \(path)")
    }

    _ = fcntl(lock, F_SETFD, FD_CLOEXEC)
    if flock(lock, LOCK_EX | LOCK_NB) != 0 {
      let holder = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      Log.info("Waiting for merged in another worktree (process \(holder)) to finish…")
      guard flock(lock, LOCK_EX) == 0 else {
        throw Failure("Couldn't lock \(path)")
      }
    }
    ftruncate(lock, 0)
    _ = "\(getpid())\n".withCString { write(lock, $0, strlen($0)) }
    return lock
  }

  /// Why the ticket can't be marked done: a note or backlog that can't be read, no vault, or no task line linking
  /// the note
  private static func ticketProblems(_ note: String, backlog: String?) -> [String] {
    var problems: [String] = []
    if FileManager.default.isReadableFile(atPath: note) == false {
      problems.append("The ticket's note can't be read: \(note)")
    }
    guard let backlog else {
      return problems + ["\(Project.configFile) names no project.vault, so the ticket's task line can't be found"]
    }
    guard let tasks = try? String(contentsOfFile: backlog, encoding: .utf8) else {
      return problems + ["The vault's backlog can't be read: \(backlog)"]
    }

    if Merged.taskLine(tasks.components(separatedBy: "\n"), note: Merged.name(note)) == nil {
      problems.append(
        "No task line in \(backlog) links [[\(Merged.name(note))]], so the ticket can't be ticked: add the one the writing-tickets skill writes"
      )
    }
    return problems
  }

  /// Xcode's open workspaces in the worktree, when the project's agents use Xcode's MCP server. A status that
  /// can't be read is a warning, as Javier decided on 2026-11-04: refusing would stop every merge's cleanup
  /// whenever Xcode changes its output.
  private static func xcodeProblems(_ ctx: Context) -> [String] {
    guard StartGates.usesXcode(ctx) else {
      return []
    }
    guard let open = StartGates.xcodeStatus(ctx).flatMap(Merged.openWorkspaces) else {
      Log.warning(
        "Xcode's MCP server status couldn't be read, so whether it has the worktree's workspace open wasn't checked. Close it with XcodeCloseWorkspace if it does."
      )
      return []
    }

    return open.filter { StartGates.permits([ctx.root], $0) }.map {
      "Xcode has \($0) open, the worktree's workspace, and keeps its DerivedData in use: close it with XcodeCloseWorkspace, then run merged.sh again"
    }
  }

  /// The ticket done: its task line ticked with the merge date, its note's status done, and the PR's counted size
  /// against its estimate in its Comments, each file written whole and only when it changes
  private static func markDone(
    _ note: String, backlog: String, pr number: Int, merge: String, date: String, size: Int,
  ) throws {
    let tasks = try contents(of: backlog)
    try save(Merged.tick(tasks, note: Merged.name(note), date: date) ?? tasks, over: tasks, to: backlog)
    let text = try contents(of: note)
    let against =
      Merged.estimate(text).map { " against the estimate of \($0)." }
      ?? ". The ticket gives no estimate (`estimate:` in its frontmatter)."
    let marker = "PR #\(number), merged as"
    let comment = "### \(date) — Merged\n\n\(marker) `\(merge.prefix(7))`: \(size) counted lines\(against)"
    try save(Merged.done(text, comment: comment, marker: marker), over: text, to: note)
  }

  private static func contents(of path: String) throws -> String {
    do {
      return try String(contentsOfFile: path, encoding: .utf8)
    } catch {
      throw Failure("Couldn't read \(path): \(error)")
    }
  }

  private static func save(_ text: String, over old: String, to path: String) throws {
    guard text != old else {
      return
    }

    do {
      try text.write(toFile: path, atomically: true, encoding: .utf8)
    } catch {
      throw Failure("Couldn't write \(path): \(error). Once fixed, run merged.sh again")
    }
  }
}

// MARK: - Merged

/// What merged reads and writes without git or GitHub: Xcode's open workspaces, the merge's date, and the
/// ticket's records in the vault as the writing-tickets skill writes them
enum Merged {
  /// The paths of the workspaces Xcode's MCP server status lists open, or nil when it can't tell. None while the
  /// server isn't running. Otherwise each entry of openWorkspaces is a WorkspaceStatus, as Xcode 27.2 declares it,
  /// with its absolute path, and an entry of any other shape leaves the status unreadable.
  static func openWorkspaces(_ status: JSON) -> [String]? {
    if status["running"].bool == false {
      return []
    }
    guard let entries = status["openWorkspaces"].array else {
      return nil
    }

    let paths = entries.compactMap { $0["path"].string }.filter { $0.hasPrefix("/") }
    return paths.count == entries.count ? paths : nil
  }

  /// The day GitHub's time of the merge falls on here, as yyyy-MM-dd: the date the Tasks plugin stamps
  static func date(_ mergedAt: String, in zone: TimeZone = .current) -> String? {
    guard let date = ISO8601DateFormatter().date(from: mergedAt) else {
      return nil
    }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
  }

  /// The vault's backlog: <vault>/<the vault folder's name>-tasks.md, with a leading ~ expanded
  static func backlog(_ vault: String?) -> String? {
    guard let vault, vault.isEmpty == false else {
      return nil
    }

    let folder = vault.hasPrefix("~/") ? NSString(string: vault).expandingTildeInPath : vault
    return "\(folder)/\((folder as NSString).lastPathComponent)-tasks.md"
  }

  /// A note's name as a wikilink gives it: its file's name without .md
  static func name(_ note: String) -> String {
    ((note as NSString).lastPathComponent as NSString).deletingPathExtension
  }

  /// The first task line, open or ticked, that links the note: [[name]] or [[name|alias]]
  static func taskLine(_ lines: [String], note: String) -> Int? {
    lines.firstIndex {
      $0.firstMatch(of: /^\s*- \[[ x]\][ ]/) != nil && ($0.contains("[[\(note)]]") || $0.contains("[[\(note)|"))
    }
  }

  /// The backlog with that line ticked and the date stamped at its end, where the Tasks plugin reads it, or as it
  /// is when the line is ticked already; nil when no task line links the note
  static func tick(_ backlog: String, note: String, date: String) -> String? {
    var lines = backlog.components(separatedBy: "\n")
    guard let index = taskLine(lines, note: note) else {
      return nil
    }

    if let line = lines[index].wholeMatch(of: /(\s*)- \[ \] (.*?)\s*/) {
      lines[index] = "\(line.1)- [x] \(line.2) ✅ \(date)"
    }
    return lines.joined(separator: "\n")
  }

  /// The estimate the note's frontmatter gives: estimate: <counted lines>
  static func estimate(_ note: String) -> Int? {
    let lines = note.components(separatedBy: "\n")
    return frontmatter(lines).flatMap { range in
      lines[range].lazy.compactMap { $0.wholeMatch(of: /estimate: *([0-9]+) */).flatMap { Int($0.1) } }.first
    }
  }

  /// The note with its frontmatter's status done, and the comment appended under its Comments, the template's
  /// last section, added when the note has none, unless the note holds the marker already
  static func done(_ note: String, comment: String, marker: String) -> String {
    var lines = note.components(separatedBy: "\n")
    if let range = frontmatter(lines), let status = lines[range].firstIndex(where: { $0.hasPrefix("status:") }) {
      lines[status] = "status: done"
    }
    var text = lines.joined(separator: "\n")
    guard text.contains(marker) == false else {
      return text
    }

    text += text.hasSuffix("\n") ? "" : "\n"
    text += lines.contains("## Comments") ? "" : "\n## Comments\n"
    return text + "\n\(comment)\n"
  }

  /// The lines of the frontmatter that opens a note, between its --- lines
  static func frontmatter(_ lines: [String]) -> Range<Int>? {
    guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
      return nil
    }

    return 1..<end
  }
}
