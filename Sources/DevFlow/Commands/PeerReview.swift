import Foundation
import TaskEngine

// MARK: - PeerReviewCommand

/// peer-review.sh: the two commands of reviewing a peer's PR (reviewing-pr skill), which runs no task. start makes
/// the PR's worktree, detached at its head, and says what a recheck reads. post posts the comments the developer
/// picked as one review with the COMMENT event, the one way an agent's words reach a PR under pr.noTrace, and keeps
/// them in the main checkout's .dev/peer-reviews/<PR>/
public enum PeerReviewCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    switch arguments.first {
    case "start":
      try start(Array(arguments.dropFirst()), ctx)

    case "post":
      try post(Array(arguments.dropFirst()), ctx)

    default:
      throw Failure("peer-review.sh takes start or post. See --help for what each takes")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: peer-review.sh start <PR>
           peer-review.sh post <PR> --comments <file>

    Reviewing a peer's PR (reviewing-pr skill), which runs no task.

    Commands:
      start <PR>                   Make the PR's worktree, .worktrees/pr-<PR>, detached at its head and set up as wt.sh new sets one up, or bring it to the head as it is now, and say whether ui.detect matches its changes and which commits were pushed since the last review posted
      post <PR> --comments <file>  Post the file's comments as one review with the COMMENT event, on the commit the worktree is at, and keep them in the main checkout's .dev/peer-reviews/<PR>/: never an approval or a request for changes, and nothing when a text matches the config's pr.attribution

    The comments' file, JSON, with the review's own text, its comments, or both:
      {"body": "<text>", "comments": [{"path": "<file>", "line": <line>, "body": "<text>"}]}
      A comment on a line the PR deletes adds "side": "LEFT"
    """

  /// The events a review can have beside COMMENT, by the options that would ask for one
  static let verdicts = ["--approve", "-a", "--request-changes", "-r", "--event"]

  /// peer-review.sh start <PR>: the PR's worktree at its head, made or moved there, and what the session reads
  static func start(_ arguments: [String], _ ctx: Context) throws {
    let number = try number(arguments, usage: "peer-review.sh start 123")
    let main = try WorktreeCommand.mainCheckout(ctx)
    let path = worktree(of: number, in: main)
    // A folder that isn't a worktree's own top would have git act on the main checkout
    let exists = FileManager.default.fileExists(atPath: path)
    guard exists == false || ctx.git(["rev-parse", "--show-toplevel"], in: path).map(WorktreeCommand.physical) == path
    else {
      throw Failure("\(path) exists already and isn't a worktree: remove it, since PR #\(number)'s goes there")
    }

    try ctx.requireCommand("gh")
    let view = ctx.capture(["gh", "pr", "view", "\(number)", "--json", "baseRefName,title"], errorOutput: .terminal)
    guard view.succeeded, let pull = try? JSONDecoder().decode(JSON.self, from: Data(view.stdout.utf8)),
      let base = pull["baseRefName"].string
    else {
      throw Failure("Couldn't read PR #\(number) from GitHub, so no worktree was made")
    }

    // GitHub keeps every PR's head, a fork's too, at refs/pull/<PR>/head
    let fetched = { (ref: String) -> String? in
      ctx.gitOutput(["fetch", "--quiet", "origin", ref], in: main, errorOutput: .terminal).succeeded
        ? ctx.git(["rev-parse", "FETCH_HEAD"], in: main) : nil
    }
    guard let target = fetched(base), let head = fetched("pull/\(number)/head") else {
      throw Failure("Couldn't fetch PR #\(number)'s head and its base, \(base), from origin")
    }

    var moved = true
    if exists {
      moved = ctx.git(["rev-parse", "HEAD"], in: path) != head
      guard
        moved == false
          || ctx.gitOutput(["checkout", "--quiet", "--detach", head], in: path, errorOutput: .terminal).succeeded
      else {
        throw Failure(
          "Couldn't bring \(path) to the PR's head: a peer's review changes nothing there, so put back what changed"
        )
      }
    } else {
      guard
        ctx.gitOutput(["worktree", "add", "--quiet", "--detach", path, head], in: main, errorOutput: .terminal)
          .succeeded
      else {
        throw Failure("Couldn't add the worktree \(path) at PR #\(number)'s head")
      }
    }
    let worktree = moved ? try WorktreeCommand.setUp(path, main: main, ctx) : WorktreeCommand.context(of: path, ctx)

    let short = { (commit: String) in String(commit.prefix(7)) }
    Log.success("PR #\(number), \(pull["title"].string ?? ""): \(path), detached at \(short(head))")
    // What the PR changes is read from where it left its base, as GitHub shows it
    if let fork = ctx.git(["merge-base", target, head], in: main) {
      Log.write("It left \(base) at \(short(fork)): git diff \(short(fork)) HEAD")
      let config = (try? JSON.read(file: URL(fileURLWithPath: "\(main)/\(Project.configFile)"))) ?? .null
      if let pattern = config["ui"]["detect"].string, pattern.isEmpty == false {
        let changes = Task.changedLines(since: fork, outside: Task.tooling, worktree).map { $0.text + "\n" }.joined()
        let lines = Task.detectedUI(pattern, in: changes)
        Log.write(
          lines.isEmpty
            ? "ui.detect matches none of its changes, so no screen needs a check"
            : "ui.detect matches \(lines.count) of its changed lines, so check each screen it changes in the simulator:"
        )
        for line in lines.prefix(10) {
          Log.write("  \(line)")
        }
        if lines.count > 10 {
          Log.write("  and \(lines.count - 10) more")
        }
      }
    }
    // A recheck reads what was posted, and only the commits pushed since
    if let last = records(of: number, in: main).last, let posted = last.json["commit"].string {
      let comments = last.json["comments"].elements.count
      Log.write("A review of \(comments) comment(s) was posted on \(short(posted)): \(last.path)")
      if posted == head {
        Log.write("No commit was pushed since")
      } else if ctx.gitOutput(["merge-base", "--is-ancestor", posted, head], in: main).succeeded {
        let log = ctx.git(["log", "--oneline", "--reverse", "\(posted)..\(head)"], in: main) ?? ""
        let commits = log.split(separator: "\n")
        Log.write("\(commits.count) commit(s) were pushed since: git diff \(short(posted)) HEAD")
        for commit in commits {
          Log.write("  \(commit)")
        }
      } else {
        Log.write("Its branch was rewritten since, and \(short(posted)) is no longer in it: read its changes whole")
      }
    }
    Log.write(path)
  }

  /// peer-review.sh post <PR> --comments <file>: the comments as one COMMENT review on the worktree's commit, kept
  /// once GitHub has them
  static func post(_ arguments: [String], _ ctx: Context) throws {
    // The verdict stays the developer's, whatever asks for one: an option, or the file's own event
    let refusal =
      "A peer's review is posted as comments only: approving a PR or requesting changes is the developer's alone"
    guard arguments.contains(where: { verdicts.contains(String($0.prefix { $0 != "=" })) }) == false else {
      throw Failure(refusal)
    }
    guard arguments.count == 3, arguments[1] == "--comments" else {
      throw Failure("Give the PR and the comments' file: peer-review.sh post 123 --comments <file>")
    }

    let number = try number(Array(arguments.prefix(1)), usage: "peer-review.sh post 123 --comments <file>")
    let file = ctx.absolute(arguments[2])
    guard let review = try? JSON.read(file: URL(fileURLWithPath: file)), case .object = review else {
      throw Failure("\(file) isn't a JSON object: {\"body\": …, \"comments\": [{\"path\", \"line\", \"body\"}]}")
    }
    guard review["event"].isNull || review["event"].string == "COMMENT" else {
      throw Failure(refusal)
    }

    let body = (review["body"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var comments: [JSON] = []
    var problems: [String] = []
    for (index, comment) in review["comments"].elements.enumerated() {
      let side = comment["side"].string ?? "RIGHT"
      guard let path = comment["path"].string, path.isEmpty == false, let line = comment["line"].int, line >= 1,
        let text = comment["body"].string?.trimmingCharacters(in: .whitespacesAndNewlines), text.isEmpty == false,
        ["LEFT", "RIGHT"].contains(side)
      else {
        problems.append(
          "Comment \(index + 1) needs a path, a line from 1 and a body, and a side that's LEFT or RIGHT when it has one"
        )
        continue
      }

      comments.append(["path": .string(path), "line": .int(line), "side": .string(side), "body": .string(text)])
    }
    if body.isEmpty, comments.isEmpty, problems.isEmpty {
      problems.append("\(file) has no comment and no text of the review's own, so there's nothing to post")
    }
    // The project's attribution patterns, the main checkout's, over each text a colleague would read
    let main = try WorktreeCommand.mainCheckout(ctx)
    let patterns = Project.load(root: main).prAttribution
    let texts =
      [(body, "The review's text")]
      + comments.map { ($0["body"].string ?? "", "The comment on \($0["path"].string ?? ""):\($0["line"].int ?? 0)") }
    for problem in texts.flatMap({ PublishCommand.attribution($0.0, patterns: patterns, what: $0.1) })
    where problems.contains(problem) == false {
      problems.append(problem)
    }
    guard problems.isEmpty else {
      throw Failure(
        "Nothing was posted on PR #\(number):\n" + problems.lazy.map { "  - \($0)" }.joined(separator: "\n")
      )
    }

    // The commit the session read, which the comments' lines are of
    let path = worktree(of: number, in: main)
    guard ctx.directoryExists(path), let commit = ctx.git(["rev-parse", "HEAD"], in: path) else {
      throw Failure("PR #\(number) has no worktree at \(path): make it with peer-review.sh start \(number)")
    }

    try ctx.requireCommand("gh")
    let folder = "\(main)/\(Project.folder)/peer-reviews/\(number)"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let payload: JSON = [
      "commit_id": .string(commit), "event": "COMMENT", "body": .string(body), "comments": .array(comments),
    ]
    let input = "\(folder)/posting.json"
    try payload.text().write(toFile: input, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: input) }
    let sent = ctx.capture(
      ["gh", "api", "--method", "POST", "repos/{owner}/{repo}/pulls/\(number)/reviews", "--input", input],
      in: main, errorOutput: .merge,
    )
    guard sent.succeeded else {
      throw Failure(
        "GitHub didn't take the review, so nothing was posted. A comment's line must be one the PR's diff shows at \(commit.prefix(7)):\n\(sent.text)"
      )
    }

    let url = (try? JSONDecoder().decode(JSON.self, from: Data(sent.stdout.utf8)))?["html_url"].string ?? ""
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    let record: JSON = [
      "commit": .string(commit), "posted": .string(formatter.string(from: Date())), "url": .string(url),
      "body": .string(body), "comments": .array(comments),
    ]
    let kept = "\(folder)/\(records(of: number, in: main).count + 1).json"
    Log.success("Posted \(comments.count) comment(s) on PR #\(number) as one review, on \(commit.prefix(7)): \(url)")
    do {
      try record.text().write(toFile: kept, atomically: true, encoding: .utf8)
    } catch {
      throw Failure("The review is posted, but its record couldn't be written, so a recheck won't know of it: \(kept)")
    }
    Log.write("Kept in \(kept)")
  }

  /// A PR's worktree in the main checkout
  static func worktree(of number: Int, in main: String) -> String {
    "\(main)/.worktrees/pr-\(number)"
  }

  /// The reviews posted on a PR, oldest first: each one's file in the main checkout's .dev/peer-reviews/<PR>/
  static func records(of number: Int, in main: String) -> [(path: String, json: JSON)] {
    let folder = "\(main)/\(Project.folder)/peer-reviews/\(number)"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return names.compactMap { name in Int((name as NSString).deletingPathExtension).map { ($0, name) } }
      .sorted { $0.0 < $1.0 }
      .compactMap { _, name in
        (try? JSON.read(file: URL(fileURLWithPath: "\(folder)/\(name)"))).map { ("\(folder)/\(name)", $0) }
      }
  }

  // MARK: Private

  /// The PR's number, a command's one argument
  private static func number(_ arguments: [String], usage: String) throws -> Int {
    guard arguments.count == 1, let number = Int(arguments[0]), number >= 1 else {
      throw Failure("Name the PR by its number: \(usage)")
    }

    return number
  }
}
