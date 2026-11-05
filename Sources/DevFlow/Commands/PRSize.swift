import Foundation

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
    if isTest(path) {
      return false
    }
    // What the project leaves out, such as demo fixtures: the Dev datasets, the demo history, the previews'
    // sample data
    if project.uncounted.contains(where: { path.hasPrefix($0) }) {
      return false
    }
    // Generated: Sourcery mocks and SwiftGen strings
    if ("/" + path).contains("/Generated/") {
      return false
    }
    // Frozen model snapshots for a schema migration, per the swiftdata-models skill
    if let frozen = project.frozenSnapshots, path.hasPrefix(frozen),
      name.range(of: frozenSnapshot, options: .regularExpression) != nil,
      name.hasPrefix("Schema_") == false
    {
      return false
    }
    if countedExtensions.contains((name as NSString).pathExtension) || countedNames.contains(name) {
      return true
    }
    // The scripts' other files, such as the git hooks, and the project's config and Kit layer rules in .dev/
    if path.hasPrefix("Scripts/") || path.hasPrefix("\(Project.folder)/") {
      return true
    }
    // The development process: the agents' guidance, skills, and settings, and the PR template. Skills/ is where
    // the framework keeps the generic skills a project links into .agents/
    if path == "AGENTS.md" || path == "Docs/development-process.md" || path.hasPrefix(".agents/")
      || path.hasPrefix(".claude/") || path.hasPrefix(".github/") || path.hasPrefix("Skills/")
    {
      return true
    }
    // The prompts a Kit ships with
    if path.contains("/Sources/"), path.hasSuffix(".txt") {
      return true
    }
    return false
  }

  /// Tests, and the helpers only tests use: what the size leaves out as tests, and what S4's gate takes for them
  public static func isTest(_ path: String) -> Bool {
    ("/" + path).range(of: testsFolder, options: .regularExpression) != nil || path.hasPrefix("TestSupportKit/")
  }

  // MARK: Internal

  /// Folders of tests: Tests or tests, or one named like KitTests
  static let testsFolder = #"/(tests|[A-Za-z]*Tests)/"#
  static let frozenSnapshot = #"^[A-Za-z]+_[0-9]+_[0-9]+_[0-9]+\.swift$"#
  static let countedExtensions = [
    // Logic, scripts, and Sourcery's templates
    "swift", "sh", "py", "stencil",
    // Build and tool config
    "yml", "yaml", "toml", "plist", "entitlements", "xcconfig",
  ]
  static let countedNames = [".swiftformat", "swift-format.json", ".gitignore", ".env.example"]
}

// MARK: - PRSizeCommand

/// pr-size.sh: a branch's added lines of logic and infrastructure against the PR size target and limit:
/// tickets are estimated at 300 lines at most, and a PR can land bigger, up to 500. Above 500, the check fails
/// unless PR_SIZE_OVERRIDE carries the developer's approval.
public enum PRSizeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let total = try count(ctx, commit: arguments.first ?? "")
    let project = ctx.project
    let target = project.sizeTarget
    let limit = project.sizeLimit
    let summary = "\(total) / \(target) added lines of logic and infrastructure"
    if total <= target {
      Log.success("PR size: \(summary)")
    } else if total <= limit {
      Log.success("PR size: \(summary), over the target but within the \(limit)-line limit")
    } else if let override = ctx.environment["PR_SIZE_OVERRIDE"], override.isEmpty == false {
      Log.warning("PR size: \(summary), over the \(limit)-line limit with PR_SIZE_OVERRIDE: \(override)")
    } else {
      Log.error("PR size: \(summary), over the \(limit)-line limit")
      Log.info("Split the work into more PRs. Only the developer goes past the limit, in a push they run:")
      Log.info("  PR_SIZE_OVERRIDE=\"<reason>\" ./Scripts/publish.sh ...")
      Log.info("Run 'DEBUG=1 ./Scripts/pr-size.sh' to see the count per file.")
      throw Exit(1)
    }
  }

  /// The added lines of logic and infrastructure since the branch left origin/main, or the base given: of the
  /// commit, or of the whole working tree when it's empty. publish checks the body's Size against it, and merged
  /// counts a merged PR from its merge's first parent.
  public static func count(_ ctx: Context, commit: String, base: String = "origin/main") throws -> Int {
    try counted(ctx, commit: commit, base: base).reduce(0) { $0 + $1.added }
  }

  /// Each counted file the branch changed since it left the base, with its added lines, which count sums: of the
  /// commit, or of the whole working tree when it's empty. The detector of a substantial change across Kits reads
  /// them per Kit.
  public static func counted(_ ctx: Context, commit: String, base: String = "origin/main") throws -> [(
    added: Int, path: String,
  )] {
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
    let project = ctx.project
    for (added, path) in parse(numstat.stdout) where CountedFiles.isCounted(path, project: project) {
      Log.debug("\(added)\t\(path)")
      files.append((added, path))
    }
    return files
  }

  // MARK: Internal

  static let usage = """
    Usage: pr-size.sh [COMMIT]

    Count the added lines of logic and infrastructure since the branch left
    origin/main against the PR size target (300 unless the config says), and fail
    above the limit (500). Without COMMIT, counts the working tree, including uncommitted and
    untracked files.

    Counted: hand-written Swift, scripts, build and tool config, and the
    development process. Not counted: tests, demo fixtures, generated files,
    frozen model snapshots, localizations, other docs, assets, deleted lines, and
    unchanged lines of renamed or moved files.

    Options:
      -h, --help    Show this help message

    Environment:
      PR_SIZE_OVERRIDE="<reason>"  Allow going over the limit (the developer's, in a push they run)
      DEBUG=1                      List the count per file
    """

  /// Added lines per changed file, from git's -z numstat: a rename is "added<TAB>deleted<TAB>" followed by the
  /// old and new paths as separate fields, so moved files count only their changed lines. Binary files are
  /// left out.
  static func parse(_ output: String) -> [(added: Int, path: String)] {
    var counts: [(Int, String)] = []
    let records = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
    var index = 0
    while index < records.count {
      let fields = records[index].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
      index += 1
      guard fields.count >= 2 else {
        continue
      }

      var path = fields.count > 2 ? String(fields[2]) : ""
      if path.isEmpty, index + 1 < records.count {
        path = records[index + 1]
        index += 2
      }
      if let added = Int(fields[0]), path.isEmpty == false {
        counts.append((added, path))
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
        Log.write("If you really need to push to it, use --no-verify.")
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
        Log.write("If you really need to push without it, use --no-verify.")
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
