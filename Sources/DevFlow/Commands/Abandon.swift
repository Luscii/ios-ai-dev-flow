import Foundation
import TaskEngine

// MARK: - Abandon

/// task.sh abandon: a started task the developer drops, whose PR will never merge, or a worktree whose start was
/// refused, which saved no task. Its worktree and its local branch go, as merged.sh removes a merged PR's, after the
/// after-merge step, the config HEAD commits' for a worktree with no task, and the developer's words stay on the ticket's note, which keeps the ticket ready to start
/// again, or in the main checkout's log of approved steps for a task with no ticket. What the task pushed is never its
/// to remove: an open PR and a branch on origin refuse it, each with the developer's step
enum Abandon {
  // MARK: Internal

  static func run(_ task: Task, reason: String, _ ctx: Context) throws {
    guard reason.isEmpty == false else {
      throw Failure("Record what the developer said: dev task abandon --reason <the developer's words>")
    }

    // A refused start saves no task, and leaves the hook's stamp and the locks in .dev/tasks/, which the worktree's
    // removal takes with it
    let state = task.exists ? try task.load() : nil
    guard ctx.isLinkedWorktree, let branch = task.branch else {
      throw Failure(
        "This is the main checkout, so there's no worktree to remove: a ticket's task runs in the worktree ./Scripts/dev wt new makes"
      )
    }

    // No flow.sh, review or check runs in the worktree while its cleanup runs and it goes
    try FlowCommand.lock(ctx, as: "dev task abandon")
    let main = try WorktreeCommand.mainCheckout(ctx)
    // As merged's: Xcode with the worktree's workspace open keeps its DerivedData in use, past the step's cleanup.
    // The ticket's note takes the developer's words, replaced whole in its folder, so a note or a folder that can't
    // be written stops it before the step runs, and so does a worktree with no task whose HEAD commits no config to
    // read its step from
    let note = state?.ticket ?? ""
    let writable = [note, (note as NSString).deletingLastPathComponent].allSatisfy {
      FileManager.default.isWritableFile(atPath: $0)
    }
    let problems =
      pushed(state?.json["pr"]["number"].int, branch: branch, ctx)
      + MergedCommand.xcodeProblems(ctx, rerun: "dev task abandon")
      + (note.isEmpty || writable
        ? []
        : [
          "The ticket's note can't be written: \(note). A note moved or renamed in the vault is pointed at with ./Scripts/dev task ticket --path <note> --reason <why>"
        ])
      + (state != nil || task.committedConfig() != nil
        ? []
        : [
          "HEAD commits no \(Project.configFile) that parses, so the after-merge step a worktree with no task runs from it can't run: ask the developer"
        ])
    guard problems.isEmpty else {
      throw Failure("Nothing was removed:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"))
    }

    // Counted against origin as it is now: a branch removed there, on GitHub or from another clone, leaves its ref
    // here, which would count its commits as kept
    if ctx.git(["remote", "get-url", "origin"]) != nil,
      ctx.gitOutput(["fetch", "--quiet", "--prune", "origin"], errorOutput: .terminal).succeeded == false
    {
      throw Failure(
        "Nothing was removed: origin couldn't be fetched, so the commits that go with the worktree can't be counted against it. Run dev task abandon again once origin answers"
      )
    }
    // Before anything goes, once: a step that fails stops here, keeping what it did, and a rerun at the same stage
    // runs it again only then. A worktree with no saved task runs the step of the config HEAD commits
    do {
      try task.afterMergeStep(at: state?.currentStage)
    } catch let failure as Failure {
      throw Failure(
        "\(failure.message). Nothing was removed, and what the step did stays: dev task abandon runs it again"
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
      throw Failure("Couldn't remove the worktree \(ctx.root): once fixed, run dev task abandon again")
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
  /// none. Every abandon adds its own, so a ticket started again and dropped again the same day keeps both reasons,
  /// and a run after one whose removal failed says it twice. Each line of the developer's words is quoted, so none
  /// reads as the note's structure
  static func commented(_ note: String, branch: String, stage: String, reason: String, date: String) -> String {
    var text = note + (note.hasSuffix("\n") ? "" : "\n")
    text += note.components(separatedBy: "\n").contains("## Comments") ? "" : "\n## Comments\n"
    let words = reason.components(separatedBy: "\n").lazy.map { "> \($0)" }.joined(separator: "\n")
    return text
      + "\n### \(date) — Task abandoned on \(branch)\n\nThe developer dropped the task at \(stage). Its worktree and local branch were removed, and the ticket stays ready to start again. Their words:\n\n\(words)\n"
  }

  // MARK: Private

  /// Why what the task pushed stops the abandon: a PR that's open, or merged, which merged.sh records, and the
  /// branch on origin, which a worktree with no saved task, and so no PR recorded, is refused on alone, since GitHub
  /// closes a PR whose branch goes. Each is the developer's to remove, and one that can't be read stops it too
  private static func pushed(_ number: Int?, branch: String, _ ctx: Context) -> [String] {
    var problems: [String] = []
    if let number {
      let view = ctx.capture(["gh", "pr", "view", "\(number)", "--json", "state"], errorOutput: .merge)
      let pr = (try? JSONDecoder().decode(JSON.self, from: Data(view.stdout.utf8))) ?? .null
      switch pr["state"].string {
      case "OPEN":
        problems.append(
          "PR #\(number) is open: closing it is the developer's, on GitHub. Ask them, and run dev task abandon again once it's closed"
        )

      case "MERGED":
        problems.append("PR #\(number) is merged, so its task isn't abandoned: ./Scripts/dev merged records it")

      case nil:
        problems.append(
          "Couldn't read PR #\(number)'s state (\(view.text)), so whether it's open isn't known: run dev task abandon again once gh answers"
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
        "The branch \(branch) is on origin: its removal is the developer's. Ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- git push origin --delete \(branch)"
      )
    } else if remote.status != 2 {
      problems.append(
        "Couldn't read origin's branches, so whether \(branch) is there isn't known: run dev task abandon again once origin answers. \(remote.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }
    return problems
  }

  /// The developer's words on the ticket's note, or in the main checkout's log for a task that has none, or a worktree
  /// with no saved task, whose stage is null
  private static func record(_ state: TaskState?, branch: String, reason: String, _ ctx: Context) throws {
    guard let state, let note = state.ticket, note.isEmpty == false else {
      try ApprovedCommand.log(
        [
          "event": "abandon", "branch": .string(branch), "stage": state.map { .string($0.currentStage) } ?? .null,
          "reason": .string(reason),
        ], ctx,
      )
      return
    }

    let stage = state.currentStage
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
