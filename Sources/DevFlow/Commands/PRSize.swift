import Foundation
import TaskEngine

// MARK: - CountedFiles

/// Which changed files count toward a PR's size: logic and infrastructure, written by hand, the development
/// process included. The rest doesn't count (tests, demo fixtures, generated files, frozen model snapshots,
/// localizations, other docs, assets, and other resources), and mark-viewed ticks it as viewed on the PR, so
/// the files ticked are always exactly the ones the size leaves out. See "Size limit" in
/// Docs/development-process.md. Tests: Scripts/tests/test-pr-size.sh and test-mark-viewed.sh
public enum CountedFiles {
  // MARK: Public

  public static func isCounted(_ path: String, project: Project) -> Bool {
    let name = (path as NSString).lastPathComponent
    if isTest(path, project: project) {
      return false
    }
    // What the project leaves out, such as demo fixtures: the Dev datasets, the demo history, the previews'
    // sample data, by a prefix or a pattern
    if project.uncounted.contains(where: { path.hasPrefix($0) })
      || project.uncountedPatterns.contains(where: { matches(path, $0) })
    {
      return false
    }
    // Generated: Sourcery mocks and SwiftGen strings
    if ("/" + path).contains("/Generated/") {
      return false
    }
    // Frozen model snapshots, kept for a schema migration: the paths the config's size.snapshots matches
    if matches(path, project.snapshots) {
      return false
    }
    if countedExtensions.contains((name as NSString).pathExtension) || countedNames.contains(name) {
      return true
    }
    // The scripts' other files, such as the git hooks, and the project's config and Kit layer rules in .dev/
    if path.hasPrefix("Scripts/") || path.hasPrefix("\(Project.folder)/") {
      return true
    }
    // The development process: the agents' guidance, skills, and settings, and the PR template
    if path == "AGENTS.md" || path.hasPrefix(".agents/") || path.hasPrefix(".claude/") || path.hasPrefix(".github/") {
      return true
    }
    // What counts whatever its kind, the paths size.counted matches, such as the prompts a package ships with
    return matches(path, project.counted)
  }

  /// Tests, and the helpers only tests use: what the size leaves out as tests, and what S4's gate takes for them
  public static func isTest(_ path: String, project: Project) -> Bool {
    ("/" + path).range(of: testsFolder, options: .regularExpression) != nil || matches(path, project.tests)
  }

  // MARK: Internal

  /// Folders of tests: Tests or tests, or one named like KitTests
  static let testsFolder = #"/(tests|[A-Za-z]*Tests)/"#
  static let countedExtensions = [
    // Logic, scripts, and Sourcery's templates
    "swift", "sh", "py", "stencil",
    // Build and tool config
    "yml", "yaml", "toml", "plist", "entitlements", "xcconfig",
  ]
  static let countedNames = [".swiftformat", "swift-format.json", ".gitignore", ".env.example"]

  /// Whether a size pattern of the config matches a path from the root: one the config leaves out matches none
  static func matches(_ path: String, _ pattern: String?) -> Bool {
    pattern.map { path.range(of: $0, options: .regularExpression) != nil } ?? false
  }
}

// MARK: - PRSizeCommand

/// pr-size.sh: a branch's added lines of logic and infrastructure against the PR size target and limit, size.target
/// and size.limit in .dev/config.json: tickets are estimated at the target at most, and a PR can land bigger, up to
/// the limit. Past it, the check fails unless the developer approved the count, in a size check run with
/// PR_SIZE_OVERRIDE through approved.sh, which the worktree's task records for its later checks and pushes, up to the
/// count the developer gave with --up-to.
public enum PRSizeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    // The count the developer approves, with room for the local review's fixes, which only their approval takes
    var words = arguments
    var ceiling: Int?
    if let index = words.firstIndex(of: "--up-to") {
      guard let count = words.dropFirst(index + 1).first.flatMap({ Int($0) }), count > 0 else {
        throw Failure("--up-to takes the count the developer approves, a whole number of lines")
      }
      guard ctx.environment["PR_SIZE_OVERRIDE"]?.isEmpty == false else {
        throw Failure(
          "--up-to is the count of the developer's approval, which runs with PR_SIZE_OVERRIDE through approved.sh"
        )
      }

      ceiling = count
      words.removeSubrange(index...(index + 1))
    }
    // Counted against main as it is, as the candidate and publish count it
    ctx.fetchMain()
    try check(ctx, commit: words.first ?? "", ceiling: ceiling)
  }

  /// The count against the target and the limit, for publish's Size too. Past the limit it passes only with the
  /// developer's approval: PR_SIZE_OVERRIDE in a run of theirs, which the worktree's task records with the count, or
  /// the approval the task recorded, up to its count
  @discardableResult
  public static func check(_ ctx: Context, commit: String) throws -> Int {
    try check(ctx, commit: commit, ceiling: nil)
  }

  /// The added lines of logic and infrastructure since the branch left origin/main, or the base given: of the
  /// commit, or of the whole working tree when it's empty. publish checks the body's Size against it, and merged
  /// counts a merged PR from its merge's first parent. A project whose config gives size.command is counted by it:
  /// the command, run from the root with the commit in DEV_FLOW_SIZE_COMMIT, empty for the working tree, and the
  /// base in DEV_FLOW_SIZE_BASE, prints the count alone. One that fails or prints anything else counts nothing
  public static func count(
    _ ctx: Context, commit: String, base: String = "origin/main", project: Project? = nil,
  ) throws -> Int {
    let project = try project ?? sizeProject(ctx)
    guard let command = project.sizeCommand else {
      return try counted(ctx, commit: commit, base: base, project: project).reduce(0) { $0 + $1.added }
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

  /// Each counted file the branch changed since it left the base, with its added lines, which count sums: of the
  /// commit, or of the whole working tree when it's empty. A file moved between two counted paths counts its changed
  /// lines, and one moved into a counted path from one the size leaves out, such as a test made a source, every line.
  /// A project given counts by its own rules, in place of those the size reads (sizeProject).
  public static func counted(
    _ ctx: Context, commit: String, base: String = "origin/main", project: Project? = nil,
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

    var files: [(added: Int, path: String)] = []
    let project = try project ?? sizeProject(ctx)
    let counts = { (path: String) in CountedFiles.isCounted(path, project: project) }
    let changes = parse(numstat.stdout)
    // A move into what counts from what doesn't counts every line, as the diff without renames counts it
    var whole: [String: Int] = [:]
    if changes.contains(where: { $0.old.map(counts) == false && counts($0.path) }) {
      whole = try wholeLines(ctx, commit: commit, base: base)
    }
    for (added, old, path) in changes where counts(path) {
      let count = old.map(counts) == false ? whole[path] ?? added : added
      Log.debug("\(count)\t\(path)")
      files.append((count, path))
    }
    return files
  }

  // MARK: Internal

  static let usage = """
    Usage: pr-size.sh [--up-to <count>] [<commit>]

    Counts the added lines of logic and infrastructure since the branch left origin/main against size.target, and fails
    above size.limit unless the developer approved the count. What counts is in Docs/development-process.md's Size limit.

    Options:
      <commit>         Count that commit, rather than the working tree with its uncommitted and untracked files
      --up-to <count>  With PR_SIZE_OVERRIDE, the count the developer approves, which later checks pass up to
      -h, --help       Show this help message

    Environment:
      PR_SIZE_OVERRIDE="<reason>"  The developer's approval of the --up-to count, in their words, through approved.sh
      DEBUG=1                      List the count per file
    """

  /// The check, with the count the developer approves when PR_SIZE_OVERRIDE gives their approval: the ceiling they
  /// named, which the local review's fixes can reach without asking them again, and without which the approval is
  /// refused before anything is counted or recorded. One past the limit is recorded whatever the size is now, and
  /// one within it records nothing. A ceiling below the count measured approves nothing, and fails the check wherever
  /// the size is
  @discardableResult
  static func check(_ ctx: Context, commit: String, ceiling: Int?) throws -> Int {
    if ctx.environment["PR_SIZE_OVERRIDE"]?.isEmpty == false, ceiling == nil {
      throw Failure("PR_SIZE_OVERRIDE approves a count, with room for the local review's fixes: \(approvalStep(ctx))")
    }
    // The worktree's task, which keeps the developer's approval: one that can't be read has none, which fails closed
    let task = (try? Task.current(ctx)).flatMap { $0.exists ? $0 : nil }
    let approval = task.flatMap { try? $0.load() }.map(\.sizeApproval)
    // A yes that no task records would pass this check alone, and no later one
    if ctx.environment["PR_SIZE_OVERRIDE"]?.isEmpty == false, approval == nil {
      throw Failure(
        "PR_SIZE_OVERRIDE approves a count the worktree's task records, and \(ctx.root) has no task to record it, so nothing would keep the developer's yes: run it in the task's worktree, \(approvalStep(ctx))"
      )
    }
    let total = try count(ctx, commit: commit)
    let project = try sizeProject(ctx)
    let target = project.sizeTarget
    let limit = project.sizeLimit
    let counts =
      project.sizeCommand == nil ? "added lines of logic and infrastructure" : "lines counted by size.command"
    let summary = "\(total) / \(target) \(counts)"
    let approved = approval?["count"].int ?? 0
    // What the checkout's own rules count follows the result, and decides nothing
    let note = task == nil ? nil : checkoutNote(ctx, commit: commit, task: project)
    defer { note.map { Log.info($0) } }
    let reason = ctx.environment["PR_SIZE_OVERRIDE"].flatMap { $0.isEmpty ? nil : $0 }
    // The count the developer approves in this run, which fails the check below the size, within the limit too
    let approving = reason == nil ? nil : ceiling
    let short = approving.map { total > $0 } == true
    // Recorded once, so the same approval run again doesn't record it again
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
      Log.warning("PR size: \(summary), over the \(limit)-line limit with PR_SIZE_OVERRIDE: \(reason)")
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
        "Split the work into more PRs, or ask the developer to approve a count, with room for the local review's fixes. On their yes, run the size check with their words and that count, which the worktree's task records for its later checks and pushes:"
      )
      Log.info("  \(approvalStep(ctx))")
      Log.info("Run 'DEBUG=1 ./Scripts/pr-size.sh' to see the count per file.")
      throw Exit(1)
    }
    return total
  }

  /// The developer's approval of a count, by the bootstrap where a private layer's team keeps its own pr-size.sh
  static func approvalStep(_ ctx: Context) -> String {
    let call = Setup.keepsOwn("pr-size", ctx) ? "./Scripts/dev pr-size" : "./Scripts/pr-size.sh"
    return #"./Scripts/approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" "#
      + "\(call) --up-to <count>"
  }

  /// Each file's added lines since the merge base given, as git's diff without renames counts them, so a moved file
  /// counts every line at its new path: of the commit, or of the whole working tree when it's empty. The detector
  /// of a substantial change across Kits reads them per Kit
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

  /// The project whose size rules count: the config the worktree's task started with, as every gate reads it, so a
  /// branch's own edit of its size rules applies from its next task on. The checkout's where there's no task, and
  /// a task whose state can't be read refuses, rather than count by rules the branch may have changed
  static func sizeProject(_ ctx: Context) throws -> Project {
    guard let task = try? Task.current(ctx), task.exists else {
      return ctx.project
    }

    return try Project(json: task.load().config)
  }

  /// What the checkout's own size rules count, for a worktree whose task counts by the rules it started with: nil
  /// when they're the same, and said when the checkout's config can't be read, which Project.load would take for
  /// the defaults
  static func checkoutNote(_ ctx: Context, commit: String, task project: Project) -> String? {
    let checkout: Project
    do {
      checkout = try Project(json: JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)")))
    } catch {
      return
        "The checkout's .dev/config.json can't be read (\(error.localizedDescription)), so what its own size rules count isn't shown"
    }
    guard sizeRulesDiffer(checkout, project), let total = try? count(ctx, commit: commit, project: checkout) else {
      return nil
    }

    return
      "Counted by the size rules this task started with. The checkout's .dev/config.json has others, which apply from its next task on: by them, \(total) / \(checkout.sizeTarget) added lines of logic and infrastructure"
  }

  /// Whether two projects count a PR's size by different rules
  static func sizeRulesDiffer(_ one: Project, _ other: Project) -> Bool {
    one.uncounted != other.uncounted || one.uncountedPatterns != other.uncountedPatterns || one.tests != other.tests
      || one.counted != other.counted || one.snapshots != other.snapshots || one.sizeTarget != other.sizeTarget
      || one.sizeLimit != other.sizeLimit || one.sizeCommand != other.sizeCommand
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
      // A deletion pushes nothing; any other branch push is publish's, which sets the marker
      guard localSha != zero else {
        continue
      }
      guard let published = ctx.environment[marker], published.isEmpty == false else {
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
  /// What publish.sh sets for its push, the one branch push the hook lets through
  static let marker = "DEV_FLOW_PUBLISH"
}
