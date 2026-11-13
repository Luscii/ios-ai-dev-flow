import Foundation

/// mark-viewed.sh: a PR's files that don't count toward its size, ticked as viewed on GitHub, so its Files
/// changed tab leaves only the logic and infrastructure pr-size counts. The Viewed checkbox is per person, and
/// gh acts as the developer, so the files show as viewed to them. GitHub unticks a file whenever a push changes it,
/// so this runs again after every push. See "Viewed files" in Docs/development-process.md.
/// Tests: Scripts/tests/test-mark-viewed.sh
public enum MarkViewedCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard let pr = arguments.first, pr.isEmpty == false, pr.allSatisfy(\.isNumber) else {
      throw Failure("Give the PR number: mark-viewed.sh <PR number>")
    }

    // GitHub ticks a file as of the PR's head, and unticks it once a later head changes it, so wait until the
    // PR has this worktree's last commit: GitHub takes a few seconds to take in a push
    let headSha = ctx.headCommit ?? ""
    // The size's rules, so the files ticked are exactly the ones the size leaves out
    let project = try PRSizeCommand.sizeProject(ctx)
    let interval = Double(ctx.environment["DEV_FLOW_POLL_INTERVAL"] ?? "") ?? 2
    var prHead = ""
    for _ in 1...15 {
      let view = github(["gh", "pr", "view", pr, "--json", "headRefOid", "--jq", ".headRefOid"], ctx, interval)
      guard view.succeeded else {
        throw Exit(view.status)
      }

      prHead = view.text
      if prHead == headSha {
        break
      }
      Thread.sleep(forTimeInterval: interval)
    }
    guard prHead == headSha else {
      throw Failure(
        "PR #\(pr) is at \(prHead.prefix(7)), but this worktree is at \(headSha.prefix(7)), and GitHub didn't show the push while this waited. Run this again once it does; a commit that isn't pushed yet goes through ./Scripts/publish.sh first, from the PR's worktree."
      )
    }

    // The PR's files, one "<PR id><TAB><viewed state><TAB><path>" line each
    let files = github(
      [
        "gh", "api", "graphql", "--paginate", "-F", "owner={owner}", "-F", "repo={repo}", "-F", "number=\(pr)", "-f",
        "query=\(filesQuery)", "--jq",
        ".data.repository.pullRequest | .id as $id | .files.nodes[] | [$id, .viewerViewedState, .path] | @tsv",
      ], ctx, interval,
    )
    guard files.succeeded else {
      throw Exit(files.status)
    }

    var id = ""
    var unviewed: [String] = []
    var counted = 0
    for line in files.lines {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count >= 3, fields[2].isEmpty == false else {
        continue
      }

      id = fields[0]
      if CountedFiles.isCounted(fields[2], project: project) {
        counted += 1
      } else if fields[1] != "VIEWED" {
        unviewed.append(fields[2])
      }
    }
    // Every file in one call, which marks each by a mutation of its own
    if unviewed.isEmpty == false {
      let paths = unviewed.indices.map { "p\($0)" }
      let marks = paths.enumerated().map {
        "f\($0): markFileAsViewed(input: {pullRequestId: $id, path: $\($1)}) { clientMutationId }"
      }
      let query = "mutation($id: ID!\(paths.map { ", $\($0): String!" }.joined())) { \(marks.joined(separator: " ")) }"
      let fields = zip(paths, unviewed).flatMap { ["-f", "\($0)=\($1)"] }
      let mark = github(["gh", "api", "graphql", "-f", "query=\(query)", "-f", "id=\(id)"] + fields, ctx, interval)
      guard mark.succeeded else {
        throw Failure("Couldn't tick \(unviewed.joined(separator: ", ")) as viewed on PR #\(pr).")
      }

      unviewed.forEach { Log.debug("Ticked \($0)") }
    }
    Log.success(
      "PR #\(pr): ticked \(unviewed.count) files as viewed, leaving \(counted) of logic and infrastructure to review."
    )
  }

  // MARK: Internal

  static let usage = """
    Usage: mark-viewed.sh <PR number>

    Tick the PR's files that pr-size.sh doesn't count as viewed on GitHub: tests,
    demo fixtures, generated files, localizations, other docs, assets, and other
    resources. Run it from the PR's worktree once the PR is open, and again after
    every push, since GitHub unticks a file whenever a push changes it. It waits
    until GitHub has this worktree's last commit, and never unticks a file. A call
    GitHub answers with a 502, 503 or 504 is tried again, up to three times in all.

    Options:
      -h, --help    Show this help message

    Environment:
      DEBUG=1                 List each file it ticks
      DEV_FLOW_POLL_INTERVAL=<s> Seconds between its checks that GitHub has the last commit (2)
    """

  static let filesQuery = """
    query($owner: String!, $repo: String!, $number: Int!, $endCursor: String) {
      repository(owner: $owner, name: $repo) {
        pullRequest(number: $number) {
          id
          files(first: 100, after: $endCursor) {
            nodes { path viewerViewedState }
            pageInfo { hasNextPage endCursor }
          }
        }
      }
    }
    """

  /// A gh call, tried again, up to three times in all, after one of GitHub's passing 5xx answers, such as the
  /// 502 a files query got once. Any other failure shows as gh printed it
  static func github(_ arguments: [String], _ ctx: Context, _ interval: Double) -> Output {
    var output = ctx.capture(arguments)
    var tries = 1
    while output.succeeded == false, tries < 3,
      output.stderr.range(of: "HTTP 50[234]", options: .regularExpression) != nil
    {
      Log.warning("GitHub answered \(output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)); trying again")
      Thread.sleep(forTimeInterval: interval)
      output = ctx.capture(arguments)
      tries += 1
    }
    if output.succeeded == false {
      Log.write(output.stderr.trimmingCharacters(in: .newlines), to: .stderr)
    }
    return output
  }
}
