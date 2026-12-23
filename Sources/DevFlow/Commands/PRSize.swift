import Foundation
import TaskEngine

// MARK: - PRSizeCommand

/// pr-size.sh: a branch's added lines, every file's, against the PR size target and limit, size.target and size.limit
/// in .dev/config.json: tickets are estimated at the target at most, and a PR can land bigger, up to the limit. Past
/// it, the check fails unless the developer approved the count, in a size check run on their yes with --up-to and what
/// they said, which the worktree's task records for its later checks and pushes, up to that count.
public enum PRSizeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    // The count the developer approves, with room for the local review's fixes, and what they said, which go together
    var words = arguments
    var given: [String: String] = [:]
    for option in ["--up-to", "--reason"] {
      if let index = words.firstIndex(of: option) {
        guard let value = words.dropFirst(index + 1).first, value.isEmpty == false else {
          throw Failure("\(option) needs a value: pr-size.sh --up-to <count> --reason <what they said>")
        }

        given[option] = value
        words.removeSubrange(index...(index + 1))
      }
    }
    if given.isEmpty == false, given.count < 2 {
      throw Failure(
        "A size past the limit is the developer's to approve, with the count and what they said: pr-size.sh --up-to <count> --reason <what they said>"
      )
    }
    let count = given["--up-to"].flatMap { Int($0) }
    if given.isEmpty == false, (count ?? 0) <= 0 {
      throw Failure("--up-to takes the count the developer approves, a whole number of lines")
    }
    // An option it doesn't take, wherever it stands, and a word past the commit, before the fetch
    try Usage.takeOne(words, usage)
    // Counted against main as it is, as the candidate and publish count it
    ctx.fetchMain()
    try check(ctx, commit: words.first ?? "", approving: count.map { ($0, given["--reason"] ?? "") })
  }

  /// The count against the target and the limit, for publish's Size too. Past the limit it passes only up to the
  /// count of the developer's approval the worktree's task recorded
  @discardableResult
  public static func check(_ ctx: Context, commit: String) throws -> Int {
    try check(ctx, commit: commit, approving: nil)
  }

  /// The added lines since the branch left origin/main, or the base given: of the commit, or of the whole working
  /// tree when it's empty. publish writes it in the Size of a body it keeps, and merged counts a merged PR from its
  /// merge's first parent. A project whose config gives size.command is counted by it: the command, run from the
  /// root with the commit in DEV_FLOW_SIZE_COMMIT, empty for the working tree, and the base in DEV_FLOW_SIZE_BASE,
  /// prints the count alone. One that fails or prints anything else counts nothing
  public static func count(_ ctx: Context, commit: String, base: String = "origin/main") throws -> Int {
    guard let command = try sizeProject(ctx).sizeCommand else {
      return try counted(ctx, commit: commit, base: base).reduce(0) { $0 + $1.added }
    }

    let output = ctx.with(["DEV_FLOW_SIZE_COMMIT": commit, "DEV_FLOW_SIZE_BASE": base])
      .capture(["bash", "-c", command], in: ctx.root, errorOutput: .terminal)
    let text = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    guard output.succeeded, text.allSatisfy({ ("0"..."9").contains($0) }), let total = Int(text) else {
      throw Failure(
        "size.command (\(command)) \(output.succeeded ? "printed \"\(text)\", not the count alone" : "exited with \(output.status)"), so the PR size can't be counted."
      )
    }

    return total
  }

  /// Each file the branch changed since it left the base, with its added lines, which count sums: of the commit, or
  /// of the whole working tree when it's empty. Every file counts, tests and docs included, and a moved file counts
  /// only its changed lines, by git's rename detection. A binary file, whose lines git doesn't count, counts nothing
  public static func counted(
    _ ctx: Context, commit: String, base: String = "origin/main",
  ) throws -> [(added: Int, path: String)] {
    guard ctx.git(["rev-parse", "--verify", "--quiet", base]) != nil else {
      throw Failure("\(base) not found. Run 'git fetch origin' first.")
    }
    guard let base = ctx.git(["merge-base", base, commit.isEmpty ? "HEAD" : commit]) else {
      throw Failure(
        commit.isEmpty
          ? "HEAD has no common commit with \(base). Run 'git fetch origin' first."
          : "'\(commit)' isn't a commit of this repository, or has no common commit with \(base)."
      )
    }

    let numstat: Output? =
      if commit.isEmpty == false {
        ctx.gitOutput(["diff", "--numstat", "-z", "-M", base, commit])
      } else {
        // The whole working tree, untracked files included, in a throwaway copy of the index, so rename detection
        // also sees moves that aren't staged yet. The real index is never touched.
        ctx.withSnapshotIndex { variables in
          ctx.gitOutput(["diff", "--cached", "--numstat", "-z", "-M", base], variables: variables)
        }
      }
    guard let numstat, numstat.succeeded else {
      throw Failure("git diff failed, so the PR size can't be counted.")
    }

    return parse(numstat.stdout).map { added, _, path in
      Log.debug("\(added)\t\(path)")
      return (added, path)
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: pr-size.sh [--up-to <count> --reason <what they said>] [<commit>]

    Counts the lines the branch adds since it left origin/main, every file's, tests and docs included, against
    size.target, and fails above size.limit unless the developer approved the count. A moved file counts only its
    changed lines. See Docs/development-process.md's Size limit.

    Options:
      <commit>                   Count that commit, rather than the working tree with its uncommitted and untracked files
      --up-to <count>            The count past the limit the developer approves, which later checks and pushes pass up to
      --reason <what they said>  Their answer, which the task records with the count and the PR's report shows
      -h, --help                 Show this help message

    Environment:
      DEBUG=1  List the count per file
    """

  /// The check, with the count the developer approves and what they said, when given: the count they named, which
  /// the local review's fixes can reach without asking them again. One past the limit is recorded whatever the size
  /// is now, and one within it records nothing. A count below the one measured approves nothing, and fails the check
  /// wherever the size is
  @discardableResult
  static func check(_ ctx: Context, commit: String, approving given: (count: Int, reason: String)?) throws -> Int {
    let total = try count(ctx, commit: commit)
    let project = try sizeProject(ctx)
    let target = project.sizeTarget
    let limit = project.sizeLimit
    let summary = "\(total) / \(target) \(project.sizeCommand == nil ? "added lines" : "lines counted by size.command")"
    // The worktree's task, which keeps the developer's approval: one that can't be read has none, which fails closed
    let task = (try? Task.current(ctx)).flatMap { $0.exists ? $0 : nil }
    let approval = task.flatMap { try? $0.load() }.map(\.sizeApproval)
    let approved = approval?["count"].int ?? 0
    // The checkout's own target and limit follow the result, and decide nothing
    let note = task == nil ? nil : checkoutNote(ctx, task: project)
    defer { note.map { Log.info($0) } }
    let reason = given?.reason
    // The count the developer approves in this run, which fails the check below the size, within the limit too
    let approving = given?.count
    let short = approving.map { total > $0 } == true
    // Recorded once, so the same check run again doesn't record it twice
    if let reason, let approving, short == false, approving > limit, let task, let approval,
      approving > approved || approval["reason"].string != reason
    {
      let head = commit.isEmpty ? "HEAD" : commit
      try task.update {
        $0.approveSize(
          reason: reason, count: approving, limit: limit, commit: ctx.git(["rev-parse", head]) ?? head,
          base: ctx.git(["merge-base", "origin/main", head]) ?? "",
        )
      }
      Log.success(
        "The worktree's task records the developer's approval: its size checks and pushes pass up to \(approving) lines, and a count past it needs their approval again"
      )
    } else if let approving, short == false, approving <= limit {
      Log.info(
        "Nothing is recorded: \(approving) lines are within the \(limit)-line limit, which passes without the developer's approval"
      )
    }
    if total <= target, short == false {
      Log.success("PR size: \(summary)")
    } else if total <= limit, short == false {
      Log.success("PR size: \(summary), over the target but within the \(limit)-line limit")
    } else if let reason, short == false {
      Log.warning("PR size: \(summary), over the \(limit)-line limit, approved by the developer: \(reason)")
    } else if reason == nil, total <= approved {
      Log.warning(
        "PR size: \(summary), over the \(limit)-line limit, within the \(approved) lines the developer approved: \(approval?["reason"].string ?? "")"
      )
    } else {
      let past = approving ?? approved
      let over =
        (total > limit ? ["over the \(limit)-line limit"] : [])
        + (past > 0 ? ["past the \(past) lines the developer approved"] : [])
      Log.error("PR size: \(summary), \(over.joined(separator: " and "))")
      Log.info(
        "Split the work into more PRs, or ask the developer to approve a count, with room for the local review's fixes. On their yes, run the size check with that count and what they said, which the worktree's task records for its later checks and pushes:"
      )
      Log.info(#"  ./Scripts/pr-size.sh --up-to <count> --reason "<what they said>""#)
      Log.info("Run 'DEBUG=1 ./Scripts/pr-size.sh' to see the count per file.")
      throw Exit(1)
    }
    return total
  }

  /// Each file's added lines since the merge base given, as git's diff without renames counts them, so a moved file
  /// counts every line at its new path: of the commit, or of the whole working tree when it's empty. The detector
  /// of a substantial change across Kits reads them per package
  static func wholeLines(_ ctx: Context, commit: String, base: String) throws -> [String: Int] {
    let numstat: Output? =
      if commit.isEmpty == false {
        ctx.gitOutput(["diff", "--numstat", "-z", "--no-renames", base, commit])
      } else {
        ctx.withSnapshotIndex { variables in
          ctx.gitOutput(["diff", "--cached", "--numstat", "-z", "--no-renames", base], variables: variables)
        }
      }
    guard let numstat, numstat.succeeded else {
      throw Failure("git diff failed, so the PR size can't be counted.")
    }

    return Dictionary(parse(numstat.stdout).map { ($0.path, $0.added) }) { $1 }
  }

  /// The project whose size target and limit count: the config the worktree's task started with, as every gate reads
  /// it, so a branch's own edit of them applies from its next task on. The checkout's where there's no task, and
  /// a task whose state can't be read refuses, rather than count by rules the branch may have changed
  static func sizeProject(_ ctx: Context) throws -> Project {
    guard let task = try? Task.current(ctx), task.exists else {
      return ctx.project
    }

    return try Project(json: task.load().config)
  }

  /// The checkout's own size target and limit, for a worktree whose task counts against the ones it started with:
  /// nil when they're the same, and said when the checkout's config can't be read, which Project.load would take for
  /// the defaults
  static func checkoutNote(_ ctx: Context, task project: Project) -> String? {
    let checkout: Project
    do {
      checkout = try Project(json: JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)")))
    } catch {
      return
        "The checkout's .dev/config.json can't be read (\(error.localizedDescription)), so its own size target and limit aren't shown"
    }
    guard sizeRulesDiffer(checkout, project) else {
      return nil
    }

    return
      "Counted against the size target and limit this task started with. The checkout's .dev/config.json gives \(checkout.sizeTarget) / \(checkout.sizeLimit), which apply from its next task on"
  }

  /// Whether two projects count a PR's size against different numbers
  static func sizeRulesDiffer(_ one: Project, _ other: Project) -> Bool {
    one.sizeTarget != other.sizeTarget || one.sizeLimit != other.sizeLimit
  }

  /// Added lines per changed file, from git's -z numstat, with a moved file's old path: a rename is
  /// "added<TAB>deleted<TAB>" followed by the old and new paths as separate fields, so moved files count only their
  /// changed lines. Binary files are left out.
  static func parse(_ output: String) -> [(added: Int, old: String?, path: String)] {
    var counts: [(Int, String?, String)] = []
    let records = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
    var index = 0
    while index < records.count {
      let fields = records[index].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
      index += 1
      guard fields.count >= 2 else {
        continue
      }

      var path = fields.count > 2 ? String(fields[2]) : ""
      var old: String?
      if path.isEmpty, index + 1 < records.count {
        old = records[index]
        path = records[index + 1]
        index += 2
      }
      if let added = Int(fields[0]), path.isEmpty == false {
        counts.append((added, old, path))
      }
    }
    return counts
  }
}

// MARK: - PrePushCommand

/// The pre-push hook: it refuses any push to a protected branch, which changes only through a merged PR, and a
/// branch push publish.sh didn't make, then checks the PR size limit. git gives it one "local ref, local sha,
/// remote ref, remote sha" line per ref on stdin.
public enum PrePushCommand {
  // MARK: Public

  public static func run(_: [String], ctx: Context) throws {
    // dev-flow-work's own checkout runs no guard: only the projects on the flow are held to it
    if ctx.isFramework {
      return
    }
    while let line = readLine() {
      let fields = line.split(separator: " ").map(String.init)
      guard fields.count >= 4 else {
        continue
      }

      let localSha = fields[1]
      let remoteRef = fields[2]
      guard remoteRef.hasPrefix("refs/heads/") else {
        continue
      }

      let branch = String(remoteRef.dropFirst("refs/heads/".count))
      if protected.contains(branch) {
        Log.write(
          "ERROR: A push to '\(branch)' is blocked by the pre-push hook: \(branch) changes only through a merged PR."
        )
        Log.write(
          "--no-verify is the developer's way around this hook, for a push of their own: an agent stops here and tells them."
        )
        throw Exit(1)
      }
      // A deletion pushes nothing. A push of a branch with a started task is publish's, which sets the marker, and
      // the size limit is its gate. Without a task, the branch is off the flow, and its push is the team's hooks' alone
      guard localSha != zero else {
        continue
      }
      guard let published = ctx.environment[marker], published.isEmpty == false else {
        guard sources(of: fields[0], ctx: ctx, to: branch).contains(where: { Task.started(on: $0, in: ctx.root) })
        else {
          continue
        }

        Log.write(
          "ERROR: A branch push goes through ./Scripts/publish.sh, which pushes the candidate S8 passed and opens or updates its PR."
        )
        Log.write(
          "--no-verify is the developer's way around this hook, for a push of their own: an agent stops here and tells them."
        )
        throw Exit(1)
      }

      try PRSizeCommand.run([localSha], ctx: ctx)
    }
  }

  // MARK: Internal

  static let zero: String = .init(repeating: "0", count: 40)
  /// The branches that change only through a merged PR
  static let protected = ["main", "master"]
  /// What publish.sh sets for its push, the one push of a ticket's branch the hook lets through
  static let marker = "DEV_FLOW_PUBLISH"

  // MARK: Private

  /// The branches a push may be of, whose task holds it: the one it writes, and the local one it reads, which a push
  /// under another name gives, HEAD's being the checkout's
  private static func sources(of localRef: String, ctx: Context, to branch: String) -> [String] {
    let prefix = "refs/heads/"
    let local = localRef.hasPrefix(prefix) ? String(localRef.dropFirst(prefix.count)) : nil
    return [branch, localRef == "HEAD" ? ctx.currentBranch : local].compactMap(\.self)
  }
}
