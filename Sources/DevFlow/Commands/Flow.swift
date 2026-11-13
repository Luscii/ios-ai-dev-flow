import Foundation
import TaskEngine

/// flow.sh: this worktree's task through its stages: each step that needs no one, the design and the candidate
/// handed to the task's reviewer, and a stop at the session's next turn or at what only the developer decides.
/// The session that owns the task runs it, and keeps its own model and effort for everything it does. See
/// "Task progress" in Docs/development-process.md. Tests: Scripts/tests/test-flow.sh
public enum FlowCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    var rest = arguments[...]
    let starting = rest.first == "start"
    if starting {
      rest.removeFirst()
    }
    var model = ""
    var effort = ""
    var coverage = ""
    var why = ""
    var context: [String] = []
    var ticket: String?
    var noTicket = false
    var noHook = false
    while let argument = rest.popFirst() {
      switch argument {
      case "--help",
        "-h":
        throw Usage.show(usage)

      case "--no-ticket":
        noTicket = true

      case "--no-hook":
        noHook = true

      case "--context",
        "--coverage",
        "--effort",
        "--model",
        "--reason",
        "--ticket":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        switch argument {
        case "--model":
          model = value
        case "--effort":
          effort = value
        case "--coverage":
          coverage = value
        case "--reason":
          why = value
        case "--ticket":
          ticket = ctx.absolute(value)
        default:
          let file = ctx.absolute(value)
          guard ctx.fileExists(file) else {
            throw Failure("--context needs a file's path: no file is at \(file)")
          }

          context.append(file)
        }

      default:
        throw Failure("Unknown option: \(argument)")
      }
    }
    if noHook, starting == false || why.isEmpty {
      throw Failure("--no-hook goes with flow.sh start, saying why no agents' hook sees it: --no-hook --reason <why>")
    }
    if coverage.isEmpty == false, ["targeted", "full"].contains(coverage) == false || why.isEmpty {
      throw Failure("Say what the recheck covers, and why: --coverage <targeted|full> --reason <why>")
    }

    try lock(ctx, as: "flow.sh")
    let task = try Task.current(ctx)
    if starting {
      // The ticket the task works, ready for an agent, or a chore's word that it has none, before anything is saved
      guard (ticket != nil) != noTicket else {
        throw Failure("Name the task's ticket: --ticket <note's path>, or --no-ticket for a chore that has none")
      }

      if let ticket {
        guard let text = try? String(contentsOfFile: ticket, encoding: .utf8) else {
          throw Failure("--ticket needs a note's path: no note is at \(ticket)")
        }

        let status = status(ofNote: text)
        guard status == "ready-for-agent" else {
          throw Failure(
            "The ticket's status is \(status ?? "missing"), not ready-for-agent, so no agent starts it: \(ticket)"
          )
        }

        // A ticket is sized before its task starts, so a split is made on its notes, not on a started task
        guard Merged.estimate(text.replacing("\r\n", with: "\n")) != nil else {
          throw Failure(
            "The ticket has no estimate, so it isn't sized yet: estimate it as the writing-tickets skill says, and write estimate: <counted lines> in its frontmatter: \(ticket)"
          )
        }
      } else if context.isEmpty {
        throw Failure(
          "Give the reviewers a chore's short note with its why and what done looks like: --context <file>"
        )
      }
      // The effort the session's CLI gives in its shell (Agents), so a start without --effort needn't remember it
      if effort.isEmpty {
        effort = Agents.effort(ctx: ctx) ?? ""
      }
      _ = try task.start(
        model: model, effort: effort, call: ["flow"] + arguments, noHook: noHook ? why : "", ticket: ticket ?? "",
      )
    } else if ticket != nil || noTicket {
      throw Failure("A task's ticket is the one it started with: --ticket and --no-ticket go with flow.sh start only")
    }
    // The context every review gets, kept with the task, with a copy of each file, before anything stops the run
    if context.isEmpty == false {
      try task.update { $0.addContext(context) }
      try task.keepContext(context)
    }
    var state = try task.load()
    let savedModel = state.json["session"]["model"].string ?? ""
    let savedEffort = state.json["session"]["effort"].string ?? ""
    // A stage change never changes the session's settings: only the developer does, and task.sh switch records it. An
    // effort the task started without is recorded once the session reads it.
    if model.isEmpty == false, model != savedModel {
      throw Failure(
        "This session works as \(model), but the task saved \(savedModel). Only the developer changes the model. Ask them, then: task.sh switch --model <id> [--effort <level>] --reason <what the developer asked>",
        code: 2,
      )
    }
    if effort.isEmpty == false, savedEffort.isEmpty {
      try task.update {
        try $0.switchSettings(model: savedModel, effort: effort, reason: "The session read its effort")
      }
    } else if effort.isEmpty == false, effort != savedEffort {
      throw Failure(
        "This session works at \(effort), but the task saved \(savedEffort). Only the developer changes the effort. Ask them, then: task.sh switch --model <id> --effort <level> --reason <what the developer asked>",
        code: 2,
      )
    }

    state = try task.load()
    // A PR opens within two days of the branch, so a task past them without one says so on every run
    let age = Date().timeIntervalSince1970 - (Timings.seconds(state.json["created"].string ?? "") ?? .infinity)
    if state.json["pr"] == .null, age > 2 * 24 * 3600 {
      Log.warning(
        "This task started \(Timings.minutes(age)) ago and has no PR. A PR opens within 2 days of the branch: land what's done behind a flag and go on in a new branch, or ask the developer"
      )
    }

    // What the stages need from this Mac, where the project's agents use Xcode's MCP server, beyond the reviewer's
    // command, which the start refused without. Previews or screenshots that can't be attached are reported, so the
    // session says which check stood in.
    if starting, StartGates.usesXcode(ctx) {
      if ctx.capture(["xcrun", "--find", "mcpbridge"], errorOutput: .discard).succeeded == false {
        Log.warning(
          "Xcode has no MCP bridge (xcrun mcpbridge), so no preview renders. Say so, and which simulator check stands in."
        )
      }
      for config in [".mcp.json", ".codex/config.toml"] {
        let text = (try? String(contentsOfFile: "\(ctx.root)/\(config)", encoding: .utf8)) ?? ""
        if text.contains("mcpbridge") == false {
          Log.warning("\(config) doesn't give its agent Xcode's MCP server, so previews don't render from that family")
        }
      }
      if ctx.capture(["gh", "pr", "create", "--help"], errorOutput: .merge).stdout.contains("--attach") == false {
        Log.warning("This gh can't attach screenshots to a PR, which publish.sh needs for a UI change: brew upgrade gh")
      }
    }

    // The checklist is shown when the task starts, and again after a run that advanced it
    if starting {
      Log.write(state.show())
    }
    var steps = 0
    var warned = false
    while true {
      // The ticket's note, outside its Comments, as the task took it, before every step: a change stops the run at
      // the session's turn, keeping what the steps before recorded, until it's taken
      if let stop = try checkTicket(task, warned: &warned) {
        if steps > 0 {
          Log.write("")
          try Log.write(task.load().show())
        }
        Log.write("")
        Log.warning(stop)
        return
      }
      state = try task.load()
      let next = try task.next(state, coverageGiven: coverage.isEmpty == false)
      let actor = next["actor"].string ?? ""
      let stage = next["stage"].string ?? ""
      let step = next["step"].string ?? ""
      if actor != "flow" {
        if steps > 0 {
          Log.write("")
          Log.write(state.show())
        }
        Log.write("")
        if stage.isEmpty == false {
          Log.write("Next: \(title(stage, state)) · \(who(actor, state))")
        }
        if actor == "developer" {
          Log.write("\(next["say"].string ?? "").")
          var waiting =
            "Waiting on the developer. Ask them in the chat, and let nothing that depends on their answer go ahead."
          // Their answer is waited on from here, unless the timings count the stage as theirs: blocked, or their
          // own. A wait already open is kept.
          let record = (try? state.stage(stage)) ?? .null
          if record != .null, record["status"].string != "blocked", record["owner"].string != "developer" {
            try task.update { saved in
              if saved.json["waiting"] == .null {
                try saved.wait("start", reason: next["say"].string ?? "")
              }
            }
            waiting += " The wait on them is recorded, and the command that records their answer ends it."
          }
          Log.warning(waiting)
          task.idle()
          throw Exit(2)
        }
        Log.write("\(next["say"].string ?? ""). Then run flow.sh again.")
        return
      }

      let before = Shell.sha256(of: task.statePath)
      var code: Int32 = 0
      let cleanup = Interrupts.shared.push {
        Log.error("Interrupted at \(stage). Run flow.sh again to continue.")
      }
      switch step {
      case "activate":
        do {
          try task.stage(stage, "active")
          Log.step("\(title(stage, state)) · \(role(stage, state))")
        } catch {
          report(error)
          code = 1
        }

      case "complete":
        do {
          try task.stage(stage, "completed")
          Log.success("\(title(stage, state)) completed")
        } catch {
          report(error)
          code = 1
        }

      case "check":
        do {
          _ = try task.check(next["checks"].elements.compactMap(\.string), state: task.load())
        } catch {
          report(error)
          code = 1
        }

      case "back":
        // The task returns to the stage and completes it on the commit the worktree holds, so the checks run again
        do {
          let reason = next["reason"].string ?? ""
          // The session's reason for no test still holds when the new commit touches no other Swift outside tests
          let current = try task.load()
          let tests = try current.stage(stage)["tests"]
          let sources = tests["sources"].elements.compactMap(\.string)
          let noTests = try Set(task.untestedSources(current)).isSubset(of: sources) ? tests["none"].string ?? "" : ""
          // And its reason for paths beside a risk's own PR, while those are all the paths outside it
          let shared = try current.stage(stage)["sharedPR"]
          let strays = try current.strays(
            detected: task.detectedRisks(current), changed: ChangedFiles(ctx)?.changedPaths() ?? [],
          )
          let covered = Set(strays.paths).isSubset(of: shared["paths"].elements.compactMap(\.string))
          // The flow's own return keeps the change the developer directed, and the wait the session opened
          try task.update { try $0.back(to: stage, reason: reason, fixes: [], by: "flow") }
          try task.stage(stage, "completed", noTests: noTests, sharedPR: covered ? shared["reason"].string ?? "" : "")
          Log.step(
            "\(title(stage, state)) again, since \(reason), and completed on the new commit: the checks run on it"
          )
        } catch {
          report(error)
          code = 1
        }

      case "review":
        let type = next["type"].string ?? ""

        var arguments: [String] = []
        if let resume = next["resume"].int {
          arguments = ["resume", String(resume)]
        } else {
          arguments = [type]
        }
        // The coverage given now, or the one an interrupted or failed run of this candidate's recheck saved
        let scope = coverage.isEmpty ? (next["coverage"]["scope"].string ?? "") : coverage
        let scopeWhy = why.isEmpty ? (next["coverage"]["reason"].string ?? "") : why
        if type == "code", scope.isEmpty == false {
          arguments += ["--coverage", scope, "--reason", scopeWhy]
        }
        Log.write("")
        var handing = "Handing \(title(stage, state)) to the \(role(stage, state))"
        if let resume = next["resume"].int {
          handing += ", in its review \(resume)"
        } else if let afresh = next["afresh"].string {
          handing += ", in a new review, since \(afresh)"
        }

        Log.step(handing)
        // The review exits 2 when it needs the developer, and blocks its stage, which the next step reports
        do {
          try ReviewCommand.run(arguments, ctx: ctx)
        } catch let exit as Exit {
          code = exit.code == 2 ? 0 : exit.code
        } catch {
          report(error)
          code = 1
        }

      default:
        throw Failure("The flow has no step \(step)")
      }
      Interrupts.shared.pop(cleanup)
      if code == 130 {
        throw Exit(130)
      }
      if code != 0 {
        throw Failure(
          "Stopped at \(title(stage, state)): its \(step) didn't succeed, so nothing after it ran. Fix or wait out what it says, then run flow.sh again."
        )
      }
      if Shell.sha256(of: task.statePath) == before {
        throw Failure("The \(step) of \(title(stage, state)) changed nothing, so flow.sh stops rather than repeat it")
      }
      steps += 1
    }
  }

  // MARK: Internal

  /// The worktrees whose lock this process holds
  nonisolated(unsafe) static var locked: Set<String> = []

  static let usage = """
    Usage: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket> [--context <file>]...
                         [--no-hook --reason <why>]
           flow.sh [--model <id>] [--effort <level>] [--context <file>]... [--coverage <targeted|full> --reason <why>]

    start saves the task with task.sh start, records its ticket, a note whose status is ready-for-agent and
    whose estimate: gives its counted lines, or --no-ticket for a chore with none, with its why and what done looks like in a --context file outside the worktree,
    keeps the ticket and the --context files (the spec, decisions) for every review, with a copy of each that a
    review reads once the file is gone, and checks the tools the stages need, never in the main checkout. It
    needs the agents' hook of this session's CLI to have stamped its call, or --no-hook to say
    why none did: a CLI without hooks, or the developer's own start. Then, and on every later run, it takes each step
    that needs no one: it activates the next stage, runs the checks that haven't passed on this commit,
    completes a stage whose gate passes, and has the reviewer review the design at S3 and the
    candidate at S7, or continues a review that was interrupted. It stops at the session's turn, such as
    the implementation, the candidate, publishing, or a change of the ticket's note, which it compares with the one
    the task took before every step, and at what only the developer decides, and says what's next.
    --model and --effort, when given, have to be the settings the task saved. The effort is given when the
    session can read it, Codex from its config. Claude Code sets CLAUDE_EFFORT, which start reads when
    --effort isn't given. A later run records one the task started without. A fix's recheck covers what the
    fix changed, of the paths the candidates' own diffs touch: targeted when it changes only files the
    findings name and what the size leaves out, or is the commit the last review covered, and full otherwise, unless
    --coverage says what it covers, as review.sh takes it. It never merges, and never publishes. The checklist is shown on start, and after
    a run that advanced the task; otherwise only what's next. A stop for the developer's answer records the wait on
    them (task.sh wait), unless its stage is blocked or their own, S9 and S10, which the timings count already,
    and the command that records their answer ends it. A task two days old without a PR is warned of.

    Exits 0 at the session's turn, 2 at the developer's, 130 when interrupted, and 1 on failure.

    Options:
      -h, --help    Show this help message
    """

  /// One runner per worktree at a time, flow.sh or a review.sh run as its own command, from before a task starts, so
  /// only the session edits the worktree, a review runs on a candidate nobody moves, and no second start overwrites
  /// the saved state. The lock is an flock on the file, which the system releases however the runner ends, and once
  /// per process, as flow.sh's own review takes it. The file names the runner holding it.
  static func lock(_ ctx: Context, as runner: String) throws {
    guard locked.contains(ctx.root) == false else {
      return
    }

    try FileManager.default.createDirectory(atPath: "\(ctx.root)/\(Task.folder)", withIntermediateDirectories: true)
    let lockPath = "\(ctx.root)/\(Task.folder)/flow.lock"
    let lock = open(lockPath, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    guard lock >= 0 else {
      throw Failure("Couldn't open \(ctx.relative(lockPath))")
    }

    if flock(lock, LOCK_EX | LOCK_NB) != 0 {
      let holder = ((try? String(contentsOfFile: lockPath, encoding: .utf8)) ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      throw Failure("\(holder) is already advancing this worktree's task. One runs at a time.")
    }
    _ = fcntl(lock, F_SETFD, FD_CLOEXEC)
    ftruncate(lock, 0)
    _ = "\(runner) (process \(getpid()))\n".withCString { write(lock, $0, strlen($0)) }
    locked.insert(ctx.root)
  }

  /// A step's error, as the engine printed it when it ran as its own process
  /// The stop when the ticket's note changed since the task took it, with its diff and the commands that take it,
  /// recording the stop once per change, from the version the task took. A note gone from its path is warned of once
  /// per run, with the command that points the task at it
  static func checkTicket(_ task: Task, warned: inout Bool) throws -> String? {
    let state = try task.load()
    guard let path = state.ticket, path.isEmpty == false, let recorded = state.json["ticketSha"].string else {
      return nil
    }
    guard let scope = task.ticketScope(state) else {
      if warned == false {
        Log.warning(
          "The ticket's note isn't at \(path) any more, so this run can't tell whether it changed since the task recorded it. A note moved or renamed in the vault is pointed at with task.sh ticket --path <note> --reason <why>"
        )
      }
      warned = true
      return nil
    }

    let sha = Shell.sha256(of: Data(scope.utf8))
    guard sha != recorded else {
      return nil
    }

    let stopped = state.json["events"].elements.last {
      $0["event"] == "ticket-stop" && $0["sha"].string == sha && $0["from"].string == recorded
    }
    let diff = try stopped?["diff"].string ?? task.ticketDiff(from: recorded, to: scope)
    try task.update { $0.recordTicketStop(sha: sha, diff: diff) }
    // A return to S2 needs a later stage's result, which S3 has once the design is handed to it
    let what =
      state.currentStage == "S1"
      ? "Classify the task from it as it is now, which records it: task.sh classify <routine|design> [--risk <kind>]... --reason <why>"
      : "A change of the task's scope goes back to classify it again, task.sh back S1 --reason <what changed>"
        + (state.isDesignTask && state.stageStatus("S3") != "pending"
          ? ", or to design it, task.sh back S2 --reason <what changed>" : "")
        + ". One that keeps the scope, such as a typo, is recorded with task.sh ticket --reason <why it keeps the task's scope>, which the reviewer reads"
    let text = (try? String(contentsOfFile: diff, encoding: .utf8)) ?? ""
    return "The ticket's note changed since the task recorded it: \(path)\n\(text)\n\(what). Then run flow.sh again."
  }

  static func report(_ error: Error) {
    switch error {
    case let failure as Failure:
      if failure.message.isEmpty == false {
        Log.error(failure.message)
      }

    case let taskError as TaskError:
      Log.error(taskError.message)

    case is Exit:
      break

    default:
      Log.error("\(error)")
    }
  }

  /// The status: of a note's frontmatter, the lines between a first `---` and the next, or nil without one
  static func status(ofNote text: String) -> String? {
    // A note saved with "\r\n" line endings reads as one saved with "\n"
    let lines = text.replacing("\r\n", with: "\n").components(separatedBy: "\n")
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
      return nil
    }

    for line in lines.dropFirst() {
      if line.trimmingCharacters(in: .whitespaces) == "---" {
        return nil
      }
      if line.hasPrefix("status:") {
        return line.dropFirst("status:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
      }
    }
    return nil
  }

  /// Who that is, and for the session, the settings any work it delegates runs with
  static func who(_ actor: String, _ state: TaskState) -> String {
    switch actor {
    case "developer":
      return "developer"

    case "reviewer":
      return "reviewer: \(Settings(state.json["reviewer"])?.at ?? "")"

    default:
      let at = Settings(state.json["session"])?.at ?? ""
      return "session: \(at). Anything it delegates, UI validation included, runs as \(at) too"
    }
  }

  /// Who works the stage
  static func role(_ stage: String, _ state: TaskState) -> String {
    who((try? state.stage(stage))?["owner"].string ?? "", state)
  }

  static func title(_ stage: String, _ state: TaskState) -> String {
    let record = (try? state.stage(stage)) ?? .null
    return "\(record["id"].string ?? stage) \(record["title"].string ?? "")"
  }
}
