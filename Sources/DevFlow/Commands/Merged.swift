import Foundation
import TaskEngine

// MARK: - MergedCommand

/// merged.sh: what follows the developer's merge of a task's PR, as one command in its worktree. It checks the merge on
/// GitHub and origin/main, the branch, the ticket's records and Xcode before anything changes, then records S10,
/// marks the ticket done in the vault with the PR's counted size against its estimate, removes the worktree and its
/// branch, and pulls the main checkout, which installs after a bump of the thin package's pin. One run at a time per
/// repository. See "After the merge" in Docs/development-process.md.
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
    var before: String?
    if isMerged == false {
      problems.append(
        "PR #\(number) isn't merged on GitHub (\(pr["state"].string ?? view.text)): run dev merged once the developer merges it"
      )
    } else if ctx.gitOutput(["fetch", "--quiet", "origin", "main"]).succeeded == false
      || ctx.gitOutput(["merge-base", "--is-ancestor", merge, "origin/main"]).succeeded == false
    {
      problems.append(
        "PR #\(number)'s merge \(merge.prefix(7)) isn't on origin/main as fetched now: run dev merged again once it fetches"
      )
    } else {
      before = mainBefore(merge, head: head, pr: number, ctx)
    }
    // A branch behind the PR's head, as when the developer added commits on GitHub, holds nothing the PR lacks.
    // GitHub keeps every PR's head as pull/<n>/head, which a squash merge leaves off main
    if isMerged, let current = ctx.headCommit, current != head {
      if ctx.gitOutput(["fetch", "--quiet", "origin", "pull/\(number)/head"]).succeeded == false {
        problems.append(
          "PR #\(number)'s head \(head.prefix(7)) isn't the branch's \(current.prefix(7)), and couldn't be fetched to compare them (pull/\(number)/head): run dev merged again once it fetches"
        )
      } else if ctx.gitOutput(["merge-base", "--is-ancestor", current, head]).succeeded == false,
        // A head GitHub rebased ("Update with rebase") holds the branch's commits as copies of them
        holds(current, in: head, ctx) == false
      {
        // reset --keep moves the branch keeping the changes no commit holds, and refuses one it would overwrite
        let root = Shell.quoted(ctx.root)
        problems.append(
          "The branch is at \(current.prefix(7)), with commits PR #\(number)'s head \(head.prefix(7)) doesn't hold: they're in no PR, so merged keeps the branch. Ask the developer whether to keep them on a branch of their own, git -C \(root) branch <type>/<kebab-slug> && git -C \(root) reset --keep \(head), or to drop them, git -C \(root) reset --keep \(head), and run dev merged again. Either keeps the changes no commit holds"
        )
      }
    }
    if ctx.isDirty {
      let status = ctx.gitOutput(["status", "--porcelain", "--untracked-files=normal"]).lines.joined(separator: ", ")
      problems.append("The worktree has changes no commit holds, which removing it would lose: \(status)")
    }
    if ctx.isLinkedWorktree == false {
      problems.append(
        "This is the main checkout, so there's no worktree to remove: a ticket's task runs in the worktree ./Scripts/dev wt new makes"
      )
    }
    let note = state.ticket.flatMap { $0.isEmpty ? nil : $0 }
    let backlog = Merged.backlog(ctx.vault)
    if let note {
      problems += ticketProblems(note, backlog: backlog, unset: ctx.vaultUnset)
    } else if let before, let backlog, let version = releases(merge, before: before, ctx) {
      problems += releaseProblems(version, backlog: backlog)
    }
    problems += xcodeProblems(ctx, rerun: "dev merged")
    guard problems.isEmpty, let date, let before else {
      throw Failure(
        "Nothing was recorded:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"), code: isMerged ? 1 : 2,
      )
    }

    // A rerun, after a step below failed, records S10 and runs the after-merge step once
    if state.stageStatus("S10") != "completed" {
      try task.stage("S10", "completed")
    }
    try task.afterMerge(merge: merge, before: before)
    // The run's record goes with the worktree, so its review goes in the ticket's note, read once the step is done
    try task.reportRun(recordable: false)
    let log = task.runLog()
    let review = try Merged.review(log, record: task.load().runRecord(log))
    // A merge tagged with its changelog's version releases it, which its task line says, read before the worktree
    // is gone
    let released = released(ctx, merge: merge, date: date, pr: number)
    if let note, let backlog {
      let size = try PRSizeCommand.count(ctx, commit: head, base: "\(merge)^1")
      // A report kept off the PR goes in the note, built from the task's state, which the worktree's removal deletes
      let report =
        Project(json: state.config).prLocalReport ? try PublishCommand.report(task.load(), images: "", size: size) : []
      try markDone(
        note, backlog: backlog, pr: number, merge: merge, date: date, size: size, release: released?.note,
        review: review, report: report,
      )
    } else {
      if let released, let backlog {
        try markReleased(released.version, note: released.note, backlog: backlog, date: date, review: review)
      } else {
        Log.info("No ticket to mark done: the task started without one")
      }
      // No note keeps a task's review without a ticket, so the main checkout's log does, as it keeps an abandon's
      // words: a rerun after a step below failed writes it again
      try ApprovedCommand.log(
        ["event": "merged", "branch": .string(branch), "pr": .int(number), "review": .string(review)], ctx,
      )
    }
    guard ctx.gitOutput(["worktree", "remove", ctx.root], in: main, errorOutput: .terminal).succeeded else {
      throw Failure("Couldn't remove the worktree \(ctx.root): once fixed, run dev merged again")
    }

    // A branch git doesn't delete is left, and the main checkout is pulled and set up all the same, since the
    // worktree that would run merged.sh again is gone
    let branchKept = ctx.gitOutput(["branch", "-D", branch], in: main, errorOutput: .terminal).succeeded == false
    pull(main, merge: merge, before: before, ctx)
    Log.success(
      "PR #\(number)'s merge is recorded\(note == nil ? "" : ", its ticket is done"), and its worktree\(branchKept ? " is" : " and branch are") removed. The worktree's folder is gone: go on from \(main)."
    )
    if branchKept {
      Log.warning("Its branch is left, as git didn't delete it: git -C \(main) branch -D \(branch)")
    }
    Log.write("End your reply by asking the developer to run /compact, so the next ticket starts from a short context.")
    if branchKept {
      throw Exit(1)
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: dev merged

    Records this worktree's PR once the developer merged it: S10, its ticket done in the vault, the worktree and its
    branch removed, and the main checkout's main pulled. Its rules are in Docs/development-process.md's Task progress
    ("Recording a merge").
    """

  /// Whether the head holds everything the branch has past their merge base. GitHub's rebase ("Update with rebase")
  /// copies the branch's commits onto a newer main in their order, each its commit replayed on the copy before it, so
  /// the head's commits match the branch's in that order, each by the tree its commit's replay on the copy's parent
  /// gives. The branch's commits past the last match are replayed on the head in memory, one by one, each as its
  /// change from its first parent, which leaves the head's tree as it is when the head holds them. A commit the head
  /// dropped, one that restores what it deleted, or one that re-applies a commit it reverted changes the tree, though
  /// a merge of the two would cancel a restoring one, and git cherry take a re-applying one for the head's copy of the
  /// commit it repeats. A git that fails, or a replay that conflicts, holds nothing
  static func holds(_ branch: String, in head: String, _ ctx: Context) -> Bool {
    guard let original = ctx.git(["rev-parse", "\(head)^{tree}"]),
      let commits = ctx.git(["rev-list", "--reverse", "--first-parent", branch, "--not", head]),
      let copies = ctx.git(["rev-list", "--reverse", "--first-parent", head, "--not", branch])
    else {
      return false
    }

    // A commit replayed on a tree, as its change from its first parent, or nil when it conflicts
    let replay = { (commit: Substring, tree: String) -> String? in
      let replayed = ctx.gitOutput(["merge-tree", "--write-tree", "--merge-base=\(commit)^", tree, String(commit)])
      return replayed.succeeded ? replayed.lines.first : nil
    }
    var rest = commits.split(separator: "\n")[...]
    var matching = false
    for copy in copies.split(separator: "\n") {
      guard let next = rest.first, let parent = ctx.git(["rev-parse", "\(copy)^^{tree}"]) else {
        break
      }

      if let replayed = replay(next, parent), replayed == ctx.git(["rev-parse", "\(copy)^{tree}"]) {
        rest = rest.dropFirst()
        matching = true
      } else if matching {
        break
      }
    }
    var tree = original
    for commit in rest {
      guard let next = replay(commit, tree) else {
        return false
      }

      tree = next
    }
    return tree == original
  }

  /// The commit main was at before the PR's: its merge's first parent, past the PR's commits a rebase copied onto
  /// main, which git cherry marks "-" as patches the head holds. A merge that isn't a squash, which is the flow's
  /// method, is said, and recorded all the same, but for a private layer's, whose method is its team's
  /// (Docs/options.md)
  static func mainBefore(_ merge: String, head: String, pr number: Int, _ ctx: Context) -> String {
    let copies = Set(
      ctx.gitOutput(["cherry", head, merge]).lines.filter { $0.hasPrefix("- ") }.map { $0.dropFirst(2) }
    )
    var before = merge
    var steps = 0
    repeat {
      before = ctx.git(["rev-parse", "--verify", "--quiet", "\(before)^1"]) ?? ""
      steps += 1
    } while copies.contains(Substring(before))
    let method =
      ctx.git(["rev-parse", "--verify", "--quiet", "\(merge)^2"]) != nil
      ? "with a merge commit" : steps > 1 ? "by a rebase of its commits" : nil
    if let method, Setup.isPrivate(ctx) == false {
      Log.warning(
        "PR #\(number) was merged \(method), not squashed as the flow merges: its merge is recorded all the same. The repository's GitHub settings allow it: ./Scripts/dev doctor names the ones to change, with the command that changes them"
      )
    }
    return before
  }

  /// Xcode's open workspaces in the worktree, when the project's agents use Xcode's MCP server, each with the command
  /// to run again once it's closed. A status that can't be read is a warning, as the developer decided on 2026-11-04:
  /// refusing would stop every merge's cleanup whenever Xcode changes its output.
  static func xcodeProblems(_ ctx: Context, rerun: String) -> [String] {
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
      "Xcode has \($0) open, the worktree's workspace, and keeps its DerivedData in use: close it with XcodeCloseWorkspace, then run \(rerun) again"
    }
  }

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
  private static func ticketProblems(_ note: String, backlog: String?, unset: String) -> [String] {
    var problems: [String] = []
    if FileManager.default.isReadableFile(atPath: note) == false {
      problems.append(
        "The ticket's note can't be read: \(note). A note moved or renamed in the vault is pointed at with ./Scripts/dev task ticket --path <note> --reason <why>"
      )
    }
    guard let backlog else {
      return problems + [unset]
    }
    guard let tasks = try? String(contentsOfFile: backlog, encoding: .utf8) else {
      return problems + ["The vault's backlog can't be read: \(backlog)"]
    }

    let title = (try? String(contentsOfFile: note, encoding: .utf8)).flatMap {
      Merged.title($0.replacing("\r\n", with: "\n"))
    }
    if Merged.taskLine(tasks.components(separatedBy: "\n"), note: Merged.name(note), title: title) == nil {
      problems.append(
        "No task line in \(backlog) has [[\(Merged.name(note))]] as its first link, so the ticket can't be ticked: add the one the writing-tickets skill writes"
      )
    }
    return problems
  }

  /// The ticket done: its task line ticked with the merge date, its note's status done, and the PR's counted size
  /// against its estimate in its Comments, with the run's review, each file written whole and only when it changes.
  /// A note saved with "\r\n" line endings reads as one saved with "\n", and keeps its own
  private static func markDone(
    _ note: String, backlog: String, pr number: Int, merge: String, date: String, size: Int, release: String?,
    review: String, report: [String],
  ) throws {
    let saved = try contents(of: note)
    let text = saved.replacing("\r\n", with: "\n")
    let tasks = try contents(of: backlog)
    let ticked = Merged.tick(tasks, note: Merged.name(note), title: Merged.title(text), date: date, release: release)
    try save(ticked ?? tasks, over: tasks, to: backlog)
    let against =
      Merged.estimate(text).map { " against the estimate of \($0)." }
      ?? ". The ticket gives no estimate (`estimate:` in its frontmatter)."
    let marker = "PR #\(number), merged as"
    let comment =
      "### \(date) — Merged\n\n\(marker) `\(merge.prefix(7))`: \(size) counted lines\(against)" + Merged.quoted(report)
    let done = Merged.done(text, comment: comment, marker: marker, review: review)
    try save(saved.contains("\r\n") ? done.replacing("\n", with: "\r\n") : done, over: saved, to: note)
  }

  /// The version the framework's merge brings in, which its changelog names and main's before it didn't, as the
  /// merge's tag reads it: nil in a project, or for a merge that releases nothing
  private static func releases(_ merge: String, before: String, _ ctx: Context) -> String? {
    guard ctx.isFramework, let version = try? Framework.version(of: merge, ctx),
      (try? Framework.version(of: before, ctx)) != version
    else {
      return nil
    }

    return version
  }

  /// Why a release's merge can't be written on the backlog: no "Release: <version>" line, or a backlog that can't
  /// be read, named before anything changes, as a ticket's missing task line is
  private static func releaseProblems(_ version: String, backlog: String) -> [String] {
    guard let tasks = try? String(contentsOfFile: backlog, encoding: .utf8) else {
      return ["The vault's backlog can't be read: \(backlog)"]
    }
    guard Merged.tickRelease(tasks, version: version, date: "", release: "") == nil else {
      return []
    }

    return [
      "No task line in \(backlog) is Release: \(version), the version the merge releases, so the release can't be written on the backlog: add one, as the roadmap skill's release line"
    ]
  }

  /// The version a framework's merge releases, which its own changelog names and tags it, with its release note:
  /// released as X.Y.Z (tagged <date> as `<sha>`, PR #N). Nil when that version's tag is another commit's, as when
  /// the PR releases nothing
  private static func released(_ ctx: Context, merge: String, date: String, pr number: Int)
    -> (version: String, note: String)?
  {
    guard let version = try? Framework.version(of: merge, ctx),
      ctx.git(["rev-parse", "--verify", "--quiet", "refs/tags/\(version)^{commit}"]) == merge
    else {
      return nil
    }

    return (version, "released as \(version) (tagged \(date) as `\(merge.prefix(7))`, PR #\(number))")
  }

  /// A release's PR, which has no ticket, released: the backlog's "Release: <version>" line ticked with its note, and
  /// the run's review under it, written whole and only when it changes. The checks before anything changed found
  /// the line
  private static func markReleased(_ version: String, note: String, backlog: String, date: String, review: String)
    throws
  {
    let tasks = try contents(of: backlog)
    guard let ticked = Merged.tickRelease(tasks, version: version, date: date, release: note, review: review) else {
      return
    }

    try save(ticked, over: tasks, to: backlog)
    Log.success("Ticked the backlog's Release: \(version) line, \(note)")
  }

  /// The main checkout's main brought to origin/main, which the next worktree starts from, when the checkout has
  /// main checked out, whatever upstream it configures, and set up again by its bootstrap's install when the merge
  /// changed the thin package's pin from main's before it, as a rebase merge's earlier copy may: the pull alone would
  /// run the bump's tool, which another checkout built, on the version before's skills and doc. Anything else is
  /// warned of as a question for the developer, with the commands to run on their yes: the merge is recorded either
  /// way
  private static func pull(_ main: String, merge: String, before: String, _ ctx: Context) {
    let branch = ctx.git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: main) ?? "a detached HEAD"
    let dev = "\(main)/Scripts/dev"
    let install = "\(dev) install"
    let bumped =
      ctx.gitOutput(["diff", "--quiet", before, merge, "--", "Scripts/Tool/Package.swift"], in: main)
      .succeeded == false
    let command = "git -C \(main) pull --ff-only origin main" + (bumped ? " && \(install)" : "")
    if branch != "main" {
      Log.warning(
        "The main checkout has \(branch) checked out, not main, so it wasn't pulled: ask the developer whether to switch it to main, and on their yes run git -C \(main) switch main && \(command)"
      )
    } else if ctx.gitOutput(["pull", "--ff-only", "--quiet", "origin", "main"], in: main, errorOutput: .terminal)
      .succeeded == false
    {
      Log.warning(
        "The main checkout's main didn't fast-forward to origin/main, which commits or changes of its own stop: ask the developer how to bring it there, then run \(command)"
      )
    } else if bumped {
      Log.step(
        "The merge changed Scripts/Tool/Package.swift, so the main checkout is set up again on its pin: \(install)"
      )
      // As wt.sh new runs a worktree's: on the main checkout's own scripts, root and pin
      if ctx.with(["DEV_FLOW_ROOT": nil, "DEV_FLOW_SCRIPTS": nil]).run([dev, "install"], in: main) != 0 {
        Log.warning("The main checkout's install didn't finish: once fixed, run \(install)")
      }
    }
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
      throw Failure("Couldn't write \(path): \(error). Once fixed, run dev merged again")
    }
  }
}

// MARK: - Merged

/// What merged reads and writes without git or GitHub: Xcode's open workspaces, the merge's date, and the
/// ticket's records in the vault as the writing-tickets skill writes them
enum Merged {
  /// What leads the run's review in the merge's comment
  static let reviewLead = "The run's review:"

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

  /// The ticket's task line, open or ticked: among the lines whose first link is the note, [[name]] or
  /// [[name|alias]], as the writing-tickets skill writes it after the title, the first whose title, after its prefix,
  /// is the note's, or the first. A line that links the note after another, such as a developer's to-do whose
  /// answer links it, is another's, and so is one that links it first with another title, such as another task the
  /// ticket closes
  static func taskLine(_ lines: [String], note: String, title: String? = nil) -> Int? {
    let linked = lines.indices.filter {
      lines[$0].firstMatch(of: /^\s*- \[[ x]\][ ]/) != nil
        && lines[$0].firstMatch(of: /\[\[([^\]|]*)/)?.1 == Substring(note)
    }
    // The title is the text before the first link, after the line's prefix, up to its first ": ", and before a
    // release's note
    let titled = title.flatMap { title in
      linked.first { index in
        let line = lines[index]
        guard let box = line.firstMatch(of: /^\s*- \[[ x]\][ ]/), let link = line.range(of: "[[") else {
          return false
        }

        let field = line[box.range.upperBound..<link.lowerBound]
        let text = field[..<(field.range(of: ", released as ")?.lowerBound ?? field.endIndex)]
          .trimmingCharacters(in: .whitespaces)
        return text == title || text.firstRange(of: ": ").map { String(text[$0.upperBound...]) == title } == true
      }
    }
    return titled ?? linked.first
  }

  /// A note's title: its first "# " line after its frontmatter
  static func title(_ note: String) -> String? {
    let lines = note.components(separatedBy: "\n")
    let body = lines[(frontmatter(lines).map { $0.upperBound + 1 } ?? 0)...]
    return body.first { $0.hasPrefix("# ") }.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
  }

  /// The backlog with that line ticked and the date stamped at its end, where the Tasks plugin reads it, and a
  /// release's note after its title, or as it is when the line is ticked already; nil when no task line links the
  /// note
  static func tick(_ backlog: String, note: String, title: String? = nil, date: String, release: String? = nil)
    -> String?
  {
    var lines = backlog.components(separatedBy: "\n")
    guard let index = taskLine(lines, note: note, title: title) else {
      return nil
    }

    if let line = lines[index].wholeMatch(of: /(\s*)- \[ \] (.*?)\s*/) {
      var text = String(line.2)
      // A release's note goes after the title, before the link, unless the line has one
      if let release, text.contains("released as") == false, let link = text.range(of: " [[\(note)") {
        text.insert(contentsOf: ", \(release)", at: link.lowerBound)
      }
      lines[index] = "\(line.1)- [x] \(text) ✅ \(date)"
    }
    return lines.joined(separator: "\n")
  }

  /// The backlog with its "Release: <version>" task line ticked, dated at its end, and the release's note before its
  /// first signifier, which the Tasks plugin reads from the line's end, unless the line has one, or as it is when the
  /// line is ticked already, with the run's review in bullets under it either way; nil when no line is the version's
  static func tickRelease(_ backlog: String, version: String, date: String, release: String, review: String = "")
    -> String?
  {
    var lines = backlog.components(separatedBy: "\n")
    let prefix = "Release: \(version)"
    guard
      let index = lines.firstIndex(where: { line in
        guard let text = line.firstMatch(of: /^\s*- \[[ x]\] (.*)/)?.1, text.hasPrefix(prefix) else {
          return false
        }

        return text.dropFirst(prefix.count).first.map { " ,:".contains($0) } ?? true
      })
    else {
      return nil
    }

    if let line = lines[index].wholeMatch(of: /(\s*)- \[ \] (.*?)\s*/) {
      var text = String(line.2)
      if text.contains("released as") == false {
        let signifier = text.firstRange(of: /\ [🔺⏫🔼🔽⏬📅⏳🛫➕🆔⛔🔁]/)?.lowerBound ?? text.endIndex
        text.insert(contentsOf: ", \(release)", at: signifier)
      }
      lines[index] = "\(line.1)- [x] \(text) ✅ \(date)"
    }
    // A release's PR has no ticket's note to keep its run's review, which each run writes again under the line, so a
    // run after one that stopped leaves the latest
    let indent = String(lines[index].prefix { $0 == " " || $0 == "\t" })
    var end = index + 1
    if lines.indices.contains(end), lines[end].hasPrefix("\(indent)    - \(reviewLead)") {
      end += 1
      while lines.indices.contains(end), lines[end].hasPrefix("\(indent)        - ") {
        end += 1
      }
    }
    lines.replaceSubrange(
      (index + 1)..<end,
      with: review.split(separator: "\n").map { "\(indent)\($0.hasPrefix("- ") ? "        " : "    - ")\($0)" },
    )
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
  /// last section, added when the note has none, unless the note holds the marker already. The run's review follows
  /// the comment, a block from its lead to the next comment or the note's end, which each run writes again, so a run
  /// after one that stopped leaves the latest
  static func done(_ note: String, comment: String, marker: String, review: String) -> String {
    var lines = note.components(separatedBy: "\n")
    if let range = frontmatter(lines), let status = lines[range].firstIndex(where: { $0.hasPrefix("status:") }) {
      lines[status] = "status: done"
    }
    guard let merged = lines.firstIndex(where: { $0.contains(marker) }) else {
      var text = lines.joined(separator: "\n")
      text += text.hasSuffix("\n") ? "" : "\n"
      text += lines.contains("## Comments") ? "" : "\n## Comments\n"
      return text + "\n\(comment)\n\n\(review)\n"
    }

    let end = lines[(merged + 1)...].firstIndex { $0.hasPrefix("### ") } ?? lines.count
    let block = review.components(separatedBy: "\n") + [""]
    if let start = lines[(merged + 1)..<end].firstIndex(where: { $0.hasPrefix(reviewLead) }) {
      lines.replaceSubrange(start..<end, with: block)
    } else {
      lines.insert(contentsOf: [""] + block.dropLast(), at: merged + 1)
    }
    return lines.joined(separator: "\n")
  }

  /// The local review's report for the merge's comment, without its heading, every line quoted, so none of the
  /// review's words it holds reads as the note's structure, a comment's heading or the run's review. Empty for none
  static func quoted(_ report: [String]) -> String {
    let lines = report.dropFirst(2).flatMap { $0.components(separatedBy: "\n") }
    return report.isEmpty
      ? ""
      : "\n\nThe local review's report, kept off the PR:\n\n"
        + lines.lazy.map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
  }

  /// The run's review in the merge's comment: its outcome, and an unreviewed run's notes and anomalies, which the
  /// worktree's removal would delete
  static func review(_ log: RunLog, record: [String]) -> String {
    let lines = log.reviewed ? [] : record
    return "\(reviewLead) \(log.outcome)."
      + (lines.isEmpty ? "" : " Its notes and anomalies:\n\n" + lines.lazy.map { "- \($0)" }.joined(separator: "\n"))
  }

  /// The lines of the frontmatter that opens a note, between its --- lines
  static func frontmatter(_ lines: [String]) -> Range<Int>? {
    guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
      return nil
    }

    return 1..<end
  }
}
