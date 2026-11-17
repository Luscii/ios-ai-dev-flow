import Foundation
import TaskEngine

// MARK: - Abandon

/// task.sh abandon: a started task the developer drops, whose PR will never merge. Its worktree and its local branch
/// go, as merged.sh removes a merged PR's, and the developer's words stay on the ticket's note, which keeps the
/// ticket ready to start again, or in the main checkout's log of approved steps for a task with no ticket. What the
/// task pushed is never its to remove: an open PR and a branch on origin refuse it, each with the developer's step
enum Abandon {
  // MARK: Internal

  static func run(_ task: Task, reason: String, _ ctx: Context) throws {
    guard reason.isEmpty == false else {
      throw Failure("Record what the developer said: task.sh abandon --reason <the developer's words>")
    }

    let state = try task.load()
    guard ctx.isLinkedWorktree, let branch = task.branch else {
      throw Failure(
        "This is the main checkout, so there's no worktree to remove: a ticket's task runs in the worktree ./Scripts/wt.sh new makes"
      )
    }

    let main = try WorktreeCommand.mainCheckout(ctx)
    let problems = pushed(state, branch: branch, ctx)
    guard problems.isEmpty else {
      throw Failure("Nothing was removed:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"))
    }

    // Counted against origin as it is now: a branch removed there, on GitHub or from another clone, leaves its ref
    // here, which would count its commits as kept
    if ctx.git(["remote", "get-url", "origin"]) != nil,
      ctx.gitOutput(["fetch", "--quiet", "--prune", "origin"], errorOutput: .terminal).succeeded == false
    {
      throw Failure(
        "Nothing was removed: origin couldn't be fetched, so the commits that go with the worktree can't be counted against it. Run task.sh abandon again once origin answers"
      )
    }
    // Said before they go, since nothing brings them back
    let commits = ctx.gitOutput(["rev-list", "--count", "HEAD", "--not", "--remotes=origin"]).text
    let changes = ctx.gitOutput(["status", "--porcelain", "--untracked-files=normal"]).lines
    let lost = changes.isEmpty ? "" : ", and the changes no commit holds: \(changes.joined(separator: ", "))"
    Log.info("With the worktree go \(commits) commit(s) that aren't on origin\(lost)")
    // The record first, since the task's own goes with the worktree
    try record(state, branch: branch, reason: reason, ctx)
    guard ctx.gitOutput(["worktree", "remove", "--force", ctx.root], in: main, errorOutput: .terminal).succeeded else {
      throw Failure("Couldn't remove the worktree \(ctx.root): once fixed, run task.sh abandon again")
    }

    let branchKept = ctx.gitOutput(["branch", "-D", branch], in: main, errorOutput: .terminal).succeeded == false
    Log.success(
      "The task is abandoned, and its worktree\(branchKept ? " is" : " and branch are") removed. The worktree's folder is gone: go on from \(main)."
    )
    if branchKept {
      Log.warning("Its branch is left, as git didn't delete it: git -C \(main) branch -D \(branch)")
    }
  }

  /// The note with the abandon's comment under its Comments, the template's last section, added when the note has
  /// none, unless the note holds that comment already, as a run after one whose removal failed finds it. Each line of
  /// the developer's words is quoted, so none reads as the note's structure
  static func commented(_ note: String, branch: String, stage: String, reason: String, date: String) -> String {
    let lines = note.components(separatedBy: "\n")
    let heading = "### \(date) — Task abandoned on \(branch)"
    guard lines.contains(heading) == false else {
      return note
    }

    var text = note + (note.hasSuffix("\n") ? "" : "\n")
    text += lines.contains("## Comments") ? "" : "\n## Comments\n"
    let words = reason.components(separatedBy: "\n").lazy.map { "> \($0)" }.joined(separator: "\n")
    return text
      + "\n\(heading)\n\nThe developer dropped the task at \(stage). Its worktree and local branch were removed, and the ticket stays ready to start again. Their words:\n\n\(words)\n"
  }

  // MARK: Private

  /// Why what the task pushed stops the abandon: a PR that's open, or merged, which merged.sh records, and the
  /// branch on origin. Each is the developer's to remove, and one that can't be read stops it too
  private static func pushed(_ state: TaskState, branch: String, _ ctx: Context) -> [String] {
    var problems: [String] = []
    if let number = state.json["pr"]["number"].int {
      let view = ctx.capture(["gh", "pr", "view", "\(number)", "--json", "state"], errorOutput: .merge)
      let pr = (try? JSONDecoder().decode(JSON.self, from: Data(view.stdout.utf8))) ?? .null
      switch pr["state"].string {
      case "OPEN":
        problems.append(
          "PR #\(number) is open: closing it is the developer's, on GitHub. Ask them, and run task.sh abandon again once it's closed"
        )

      case "MERGED":
        problems.append("PR #\(number) is merged, so its task isn't abandoned: ./Scripts/merged.sh records it")

      case nil:
        problems.append(
          "Couldn't read PR #\(number)'s state (\(view.text)), so whether it's open isn't known: run task.sh abandon again once gh answers"
        )

      default:
        break
      }
    }
    guard ctx.git(["remote", "get-url", "origin"]) != nil else {
      return problems
    }

    // Exit 2 is git's for a branch origin doesn't have
    let remote = ctx.gitOutput(["ls-remote", "--exit-code", "--heads", "origin", "refs/heads/\(branch)"])
    if remote.succeeded {
      problems.append(
        "The branch \(branch) is on origin: its removal is the developer's. Ask them, and on their yes run ./Scripts/approved.sh --reason \"<their words>\" -- git push origin --delete \(branch)"
      )
    } else if remote.status != 2 {
      problems.append(
        "Couldn't read origin's branches, so whether \(branch) is there isn't known: run task.sh abandon again once origin answers. \(remote.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }
    return problems
  }

  /// The developer's words on the ticket's note, or in the main checkout's log for a task that has none
  private static func record(_ state: TaskState, branch: String, reason: String, _ ctx: Context) throws {
    let stage = state.currentStage
    guard let note = state.ticket, note.isEmpty == false else {
      try ApprovedCommand.log(
        ["event": "abandon", "branch": .string(branch), "stage": .string(stage), "reason": .string(reason)], ctx,
      )
      return
    }

    let now = Shell.now()
    do {
      let text = try String(contentsOfFile: note, encoding: .utf8)
      try commented(
        text, branch: branch, stage: stage, reason: reason, date: Merged.date(now) ?? String(now.prefix(10)),
      )
      .write(toFile: note, atomically: true, encoding: .utf8)
    } catch {
      throw Failure("Couldn't record the abandon on the ticket's note \(note), so nothing was removed: \(error)")
    }
  }
}
