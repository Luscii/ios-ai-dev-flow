import Foundation
import TaskEngine

/// The tool's commands, one per script in Scripts/, and how a run of one ends
public enum Tool {
  // MARK: Public

  public struct Command: Sendable {
    // MARK: Lifecycle

    public init(name: String, summary: String, run: @escaping @Sendable ([String], Context) throws -> Void) {
      self.name = name
      self.summary = summary
      self.run = run
    }

    // MARK: Public

    public let name: String
    public let summary: String
    public let run: @Sendable ([String], Context) throws -> Void
  }

  /// The engine's commands: the task's stages and reviews, the PR, the size, the hooks and the worktrees. A
  /// project adds the platform's and its own: Tool.main(arguments, commands: Tool.commands + Apple.commands)
  public static let commands: [Command] = [
    Command(
      name: "flow", summary: "Advance this worktree's task through its stages, with its reviews",
      run: FlowCommand.run,
    ),
    Command(
      name: "task", summary: "A task's checklist, checks, candidate, findings and decisions",
      run: TaskCommand.run,
    ),
    Command(
      name: "review", summary: "Have the task's reviewer check its design or candidate", run: ReviewCommand.run,
    ),
    Command(
      name: "evidence", summary: "Keep a task's preview and simulator captures with the source each shows",
      run: EvidenceCommand.run,
    ),
    Command(
      name: "publish", summary: "Open or update the PR once the final local gate passes", run: PublishCommand.run,
    ),
    Command(
      name: "peer-review",
      summary: "Review a peer's PR: its worktree at its head (start), and the picked comments as one review (post)",
      run: PeerReviewCommand.run,
    ),
    Command(
      name: "merged", summary: "Record a merged PR: S10, its ticket done in the vault, its worktree and branch removed",
      run: MergedCommand.run,
    ),
    Command(
      name: "changes",
      summary: "The changelog's entries waiting for a release, one file per PR (dev-flow-work's own checkout)",
      run: ChangesCommand.run,
    ),
    Command(
      name: "pr-size", summary: "Added lines, every file's, vs the size target (fails above the limit)",
      run: PRSizeCommand.run,
    ),
    hook("pre-commit", "The pre-commit hook: no commit on main", PreCommitCommand.run),
    hook(
      "pre-push", "The pre-push hook: no push to main, a branch pushed only by publish, the size limit",
      PrePushCommand.run,
    ),
    hook(
      "pre-tool-use", "The agents' hook before each shell command: the moves only the developer or publish makes",
      PreToolUseCommand.run,
    ),
    hook(
      "user-prompt-submit", "The agents' hook on each prompt: dev-flow on, off or status, and the state for the agent",
      UserPromptCommand.run,
    ),
    Command(
      name: "switch", summary: "Print whether DevFlow is on for this checkout's branch", run: SwitchCommand.run,
    ),
    Command(
      name: "suites", summary: "Run the process scripts' bash suites and the tool's Swift tests",
      run: SuitesCommand.run,
    ),
    Command(
      name: "wt", summary: "Make a ticket's worktree from origin/main (new), or pick one and start a session in it",
      run: WorktreeCommand.run,
    ),
    Command(
      name: "sync-worktrees", summary: "Copy the files git doesn't track into the worktrees (sync-worktrees skill)",
      run: SyncWorktreesCommand.run,
    ),
    Command(
      name: "install", summary: "Set a project up on the framework: shims, hooks, skills, doc, templates, AGENTS.md",
      run: InstallCommand.run,
    ),
    Command(
      name: "doctor", summary: "Check a project's setup against the framework version it runs on",
      run: DoctorCommand.run,
    ),
    Command(name: "config", summary: "Print a value of .dev/config.json: config <key>", run: ConfigCommand.run),
  ]

  /// The commands the running tool registered, which install writes a shim for
  public nonisolated(unsafe) static var registered: [Command] = []

  /// Runs a command from the project root, as every script did, and returns the exit code
  public static func main(_ arguments: [String], commands: [Command]) -> Int32 {
    setvbuf(stdout, nil, _IONBF, 0)
    registered = commands
    let ctx = Context.fromEnvironment()
    Log.debugging = ctx.debug
    Interrupts.shared.install()
    guard let name = arguments.first, name != "-h", name != "--help" else {
      Log.write(usage(commands))
      return 0
    }
    guard let command = commands.first(where: { $0.name == name }) else {
      Log.error("Unknown command: \(name). See: dev --help")
      return 1
    }

    // A list joined with newlines, as zsh passes an unquoted $list, reaches a script as one value: refused, since
    // format.sh formatted nothing and evidence.sh --sources read one path that way on 2026-10-28
    if let index = arguments.indices.dropFirst().first(where: { arguments[$0].contains("\n") }) {
      let joined = arguments[index]
      let first = joined.split(separator: "\n", omittingEmptySubsequences: true).first ?? ""
      // The option the value went with, which may take a file's path, as publish.sh --body does, a sentence, as
      // --reason does, or a list
      let option =
        joined.hasPrefix("--") && joined.contains("=")
        ? String(joined.prefix { $0 != "=" })
        : index > 1 && arguments[index - 1].hasPrefix("-") ? arguments[index - 1] : nil
      Log.error(
        "An argument holds several lines, starting \"\(first)\"\(option.map { " after \($0)" } ?? ""). Give a sentence, as --reason's, --caption's or a note's, on one line, a file by its path, and a list one value per argument: zsh doesn't split an unquoted $list, so give them one by one"
      )
      return 1
    }
    guard FileManager.default.changeCurrentDirectoryPath(ctx.root) else {
      Log.error("No project root at \(ctx.root)")
      return 1
    }

    Log.debug("Project root: \(ctx.root)")
    do {
      try command.run(Array(arguments.dropFirst()), ctx)
      return 0
    } catch let failure as Failure {
      if failure.message.isEmpty == false {
        Log.error(failure.message)
      }
      return failure.code
    } catch let exit as Exit {
      return exit.code
    } catch let error as TaskError {
      Log.error(error.message)
      return 1
    } catch {
      Log.error("\(error)")
      return 1
    }
  }

  // MARK: Internal

  /// A hook's command, which shows its usage for -h, as every command does, where it would go on to read its input
  static func hook(_ name: String, _ summary: String, _ run: @escaping @Sendable ([String], Context) throws -> Void)
    -> Command
  {
    Command(name: name, summary: summary) { arguments, ctx in
      if Usage.asked(arguments) {
        throw Usage.show("Usage: dev \(name)\n\n\(summary)")
      }
      try run(arguments, ctx)
    }
  }

  static func usage(_ commands: [Command]) -> String {
    let width = commands.map(\.name.count).max() ?? 0
    let listing = commands.map { "  \($0.name.padding(toLength: width + 2, withPad: " ", startingAt: 0))\($0.summary)" }
    return """
      Usage: dev <command> [options]

      The project's command-line tool: ./Scripts/<command>.sh is dev <command>. Each command takes -h for its
      options, and DEBUG=1 for verbose output.

      Commands:
      \(listing.joined(separator: "\n"))
      """
  }
}
