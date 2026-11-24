import Foundation
import TaskEngine

/// What `task start` refuses to start a task without, every problem at once with its fix: for a ticket, a linked
/// worktree, whose merge merged.sh records, the after-merge step, and a reviewer this computer can run, for the
/// review gate. A release's runs in the main checkout. How an agent starts a task, from a worktree `wt new` makes,
/// is the AGENTS.md block's rule. See "What the start refuses" in Docs/development-process.md.
enum StartGates {
  /// The reviewer the config gives the model's family, and the command this computer reviews as it with, or none
  typealias Reviewer = (settings: Settings, command: String?)

  /// The types a branch's name starts with
  static let types = ["feat", "fix", "chore", "refactor", "docs", "test"]

  /// The problems with starting a task here, the ticket's on its branch or a release's with none
  static func problems(branch: String?, config: JSON, reviewer: Reviewer?, ctx: Context) -> [String] {
    // A release's record is the main checkout's, past every worktree, which merged.sh removes with its record
    guard branch != nil else {
      return ctx.isLinkedWorktree
        ? [
          "This is a linked worktree, whose record merged.sh removes with it, on a branch S11 would validate: a release's task runs in the main checkout"
        ] : []
    }

    var problems: [String?] = []
    // merged.sh records a merge in its worktree only, which it removes
    if ctx.isLinkedWorktree == false {
      problems.append(
        "This is the main checkout, where a ticket's merge can't be recorded: a ticket's task runs in its own worktree. Make it with ./Scripts/wt.sh new <type>/<slug>, and start there"
      )
    }
    // Its merge runs the step, on the config the task keeps, once the worktree can take no fix
    if Steps.resolve("after-merge", config: config, ctx: ctx) == .missing {
      problems.append(Steps.fix("after-merge", .missing))
    }
    problems.append(reviewProblem(reviewer, ctx: ctx))
    return problems.compactMap(\.self)
  }

  /// The type and slug of a branch named `<type>/<kebab-slug>`, or nil
  static func branchParts(_ branch: String) -> (type: String, slug: String)? {
    let parts = branch.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, types.contains(parts[0]), parts[1].wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil else {
      return nil
    }

    return (parts[0], parts[1])
  }

  /// A start's one read of its reviewer and of the command for it, which it checks, asks and saves, so no edit of
  /// the main checkout's .dev/.env while it runs comes between them. Nil for a config the engine can't resolve,
  /// which is the engine's to name
  static func reviewer(model: String, config: JSON, ctx: Context) -> Reviewer? {
    (try? TaskState.resolve(model: model, effort: nil, in: config).reviewer).map {
      ($0, Agents.review(of: $0.family, ctx: ctx))
    }
  }

  /// Why the reviewer the config gives the model's family can't review here: this computer has no review command
  /// for its family, or one that can't run
  static func reviewProblem(_ reviewer: Reviewer?, ctx: Context) -> String? {
    guard let reviewer else {
      return nil
    }
    guard let command = reviewer.command else {
      return
        "No command reviews as \(reviewer.settings.model) on this computer: set \(Agents.key("REVIEW", reviewer.settings.family))=<command> in \(ctx.vaultFile)"
    }

    return Agents.unavailable(command, ctx: ctx).map {
      "\($0), so no \(reviewer.settings.model) review can run at S3 or S7"
    }
  }

  /// Why the reviewer can't answer here: asked for one word through its review command, with the model and effort
  /// its reviews run on and in a reviewer's own environment, it fails, says nothing in two minutes, or gives no
  /// answer as a review reads one. Codex did for a model its account couldn't run, which a task met only at S7, as
  /// the developer decided on 2026-11-18 a start meets. Nil when it answers. The command is the one the start read
  /// for the task to save, so the one asked is the one kept
  static func answerProblem(_ cli: String, reviewer: Settings, ctx: Context) -> String? {
    let level = reviewer.effort ?? ""

    let folder = "\(NSTemporaryDirectory())dev-flow-reviewer-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let schema =
      #"{"type": "object", "properties": {"answer": {"type": "string"}}, "required": ["answer"], "additionalProperties": false}"#
    let environment = Review.environment(ctx)
    var failure = "it said nothing in two minutes, and was stopped"
    do {
      try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
      try schema.write(toFile: "\(folder)/schema.json", atomically: true, encoding: .utf8)
      let arguments = try Review.command(
        cli: cli, prompt: "Answer with the one word OK.", model: reviewer.model, effort: level,
        schema: "\(folder)/schema.json", resultPath: "\(folder)/answer.json",
        // Claude's first run names its session, and a script reads a session given as one to resume
        sessionRef: cli == "claude" ? UUID().uuidString.lowercased() : "", run: 1, environment: environment, ctx,
      )
      let (answer, timedOut) = Shell.capture(
        arguments, in: ctx.root, environment: environment, timeout: min(Review.timeout(ctx), 120),
      )
      if answer.succeeded, timedOut == false {
        // Its answer, as a review reads one: Claude's in its envelope, which says whether it failed and which
        // model it ran on, and any other's in the result file
        let envelope = (try? JSONDecoder().decode(JSON.self, from: Data(answer.stdout.utf8))) ?? .null
        let models = envelope["modelUsage"].fields.keys.sorted()
        let said =
          cli == "claude"
          ? envelope["structured_output"]
          : (try? JSON.read(file: URL(fileURLWithPath: "\(folder)/answer.json"))) ?? .null
        if cli == "claude", envelope["is_error"].bool != false {
          failure = "claude reported an error\(envelope["result"].string.map { ": \($0)" } ?? "")"
        } else if cli == "claude", models.contains(where: { Review.ran(on: $0, as: reviewer.model) }) == false {
          failure = "it didn't run on \(reviewer.model): \(models.joined(separator: ", "))"
        } else if said["answer"].string?.split(whereSeparator: \.isWhitespace).count == 1 {
          return nil
        } else {
          failure = "it exited with 0 and gave no one word in the schema asked for"
        }
      } else if timedOut == false {
        // Codex gives its error as an event on stdout, and any other CLI as its last line
        let lines = "\(answer.stdout)\n\(answer.stderr)".split(whereSeparator: \.isNewline)
        let events = lines.compactMap { try? JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }
        let said = events.last { $0["type"].string == "error" }?["message"].string
        failure = said ?? lines.last.map(String.init) ?? "it exited with \(answer.status)"
      }
    } catch {
      failure = "\(error)"
    }
    return
      "The reviewer, \(reviewer.model) at \(level), can't answer here, asked for one word through \(Agents.program(of: cli, home: ctx.home)): \(failure). No review could run at S3 or S7, and only the developer can give this computer's account that model, or name another reviewer in \(Project.configFile)"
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
}
