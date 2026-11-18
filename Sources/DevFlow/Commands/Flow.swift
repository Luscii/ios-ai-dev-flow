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

          // A note of the session's in the worktree, which git neither tracks nor ignores, would go into the PR
          if ctx.isUntracked(file) {
            throw Failure(
              "--context's \(file) is in the worktree, which git neither tracks nor ignores, so it would go into the PR: keep it outside the worktree, as in the session's scratchpad"
            )
          }

          context.append(file)
        }

      default:
        throw Failure("Unknown option: \(argument)")
      }
    }
    if noHook, starting == false || why.isEmpty {
      throw Failure(
        "--no-hook goes with flow.sh start, saying why no agents' hook sees it: flow.sh start … --no-hook --reason <what the developer said>"
      )
    }
    if coverage.isEmpty == false, ["targeted", "full"].contains(coverage) == false || why.isEmpty || noHook {
      throw Failure(
        "Say what the recheck covers, and why, on any run before it: flow.sh --coverage <targeted|full> --reason <why>"
      )
    }
    // A reason is the one of --coverage or --no-hook, never a run's own
    if why.isEmpty == false, coverage.isEmpty, noHook == false {
      throw Failure(
        "--reason says why of --coverage or --no-hook: flow.sh --coverage <targeted|full> --reason <why>, or flow.sh start … --no-hook --reason <what the developer said>"
      )
    }

    try lock(ctx, as: "flow.sh")
    let task = try Task.current(ctx)
    if starting {
      // The ticket the task works, ready for an agent, or a chore's word that it has none, before anything is saved
      guard (ticket != nil) != noTicket else {
        throw Failure(
          "Name the task's ticket: flow.sh start … --ticket <note's path>, or --no-ticket for a chore that has none"
        )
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
        guard let estimate = Merged.estimate(text.replacing("\r\n", with: "\n")) else {
          throw Failure(
            "The ticket has no estimate, so it isn't sized yet: estimate it as the writing-tickets skill says, and write estimate: <counted lines> in its frontmatter: \(ticket)"
          )
        }

        // The target of the config the task starts with, HEAD's, which an uncommitted edit doesn't change
        let target = try Project(json: task.startConfig(warn: false)).sizeTarget
        guard estimate <= target else {
          throw Failure(
            "The ticket's estimate, \(estimate) counted lines, is over the size target of \(target), so it's more than one PR: propose its split to the developer as the writing-tickets skill's Size says, each part up to \(target), and start one part's note once they approve: \(ticket)"
          )
        }

        if let holder = holder(of: ticket, ctx) {
          throw Failure(
            "The task in \(holder) works this ticket already: go on there, or abandon that task there on the developer's word, task.sh abandon --reason <their words>, before starting it here: \(ticket)"
          )
        }
      } else if context.isEmpty {
        throw Failure(
          "Give the reviewers a chore's short note with its why and what done looks like: flow.sh start … --no-ticket --context <file>"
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
    // What the next recheck covers, kept on the task for the code review's run that takes it, so a run that stops
    // before it, as at S6 for the candidate, doesn't drop it
    if coverage.isEmpty == false {
      try task.update { $0.giveCoverage(coverage, reason: why) }
    }
    var state = try task.load()
    let savedModel = state.json["session"]["model"].string ?? ""
    let savedEffort = state.json["session"]["effort"].string ?? ""
    // A stage change never changes the session's settings: only the developer does, and task.sh switch records it,
    // so the stop waits on them and runs the idle step as flow.sh's other stops do. An effort the task started
    // without is recorded once the session reads it.
    if model.isEmpty == false, model != savedModel {
      let say =
        "\(settingsStop)as \(model), but the task saved \(savedModel). Only the developer changes the model. Ask them, then: task.sh switch --model <id> [--effort <level>] --reason <what the developer asked>"
      try waitOn(task, say, at: state)
      task.idle()
      throw Failure(say, code: 2)
    }
    if effort.isEmpty == false, savedEffort.isEmpty {
      try task.update {
        try $0.switchSettings(model: savedModel, effort: effort, reason: "The session read its effort")
      }
    } else if effort.isEmpty == false, effort != savedEffort {
      let say =
        "\(settingsStop)at \(effort), but the task saved \(savedEffort). Only the developer changes the effort. Ask them, then: task.sh switch --model <id> --effort <level> --reason <what the developer asked>"
      try waitOn(task, say, at: state)
      task.idle()
      throw Failure(say, code: 2)
    } else if effort.isEmpty, savedEffort.isEmpty == false, let turn = Agents.effort(ctx: ctx), turn != savedEffort {
      // Claude Code raises the effort for a turn, as on ultrathink, so a turn's own effort only warns
      Log.warning(
        "This turn runs at \(turn), but the task saved \(savedEffort). When the developer changed the session's effort, record it: task.sh switch --model <id> --effort <level> --reason <what the developer asked>"
      )
    }
    // The wait a stop above opened, as on a mistyped --model, ends on a run that gives the setting it stopped on, whose
    // other value threw above, and every other run stops on it again, until then or task.sh switch
    if let open = state.json["waiting"]["reason"].string, open.hasPrefix(settingsStop) {
      guard open.hasPrefix("\(settingsStop)as ") ? model.isEmpty == false : effort.isEmpty == false else {
        task.idle()
        throw Failure(open, code: 2)
      }

      try task.update { try $0.wait("end", reason: "") }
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
      let next = try task.next(state)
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
          Log.write("Next: \(title(stage, state)) · \(who(actor, at: stage, state))")
        }
        if actor == "developer" {
          Log.write("\(next["say"].string ?? "").")
          var waiting =
            "Waiting on the developer: ask them in the chat, and start nothing that depends on their answer."
          if try waitOn(task, next["say"].string ?? "", at: state, stage: stage) {
            waiting += " The wait on them is recorded, and the command that records their answer ends it."
          }
          Log.warning(waiting)
          task.idle()
          throw Exit(2)
        }
        // A step that ends with an option's ellipsis takes no period of its own
        let say = next["say"].string ?? ""
        Log.write("\(say)\(say.hasSuffix(".") ? "" : ".") Then run flow.sh again.")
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
          // A reviewer's stage is named by its review's first line, which follows
          if (try? state.stage(stage))?["owner"] != "reviewer" {
            Log.step(title(stage, state))
          }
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
          // And its changelog's and pages' reasons, which S4's gates refuse once they no longer apply
          let changes = try current.stage(stage)
          // The flow's own return keeps the change the developer directed, and the wait the session opened
          try task.update { try $0.back(to: stage, reason: reason, fixes: [], by: "flow") }
          try task.stage(
            stage, "completed", noTests: noTests, sharedPR: covered ? shared["reason"].string ?? "" : "",
            changelog: changes["changelog"]["reason"].string ?? "", pages: changes["pages"]["reason"].string ?? "",
          )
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
        // The coverage the task holds for the recheck: the session's, kept until a recheck's run takes it, or one an
        // interrupted or failed run of this candidate's recheck saved, or the flow's own
        let scope = next["coverage"]["scope"].string ?? ""
        let scopeWhy = next["coverage"]["reason"].string ?? ""
        if type == "code", scope.isEmpty == false {
          arguments += ["--coverage", scope, "--reason", scopeWhy]
        }
        // The review's own line names the stage and the reviewer, with why it starts afresh
        if let afresh = next["afresh"].string {
          arguments += ["--afresh", afresh]
        }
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
                         [--no-hook --reason <what the developer said>]
           flow.sh [--model <id>] [--effort <level>] [--context <file>]... [--coverage <targeted|full> --reason <why>]

    Starts the ticket's task (start), and advances it: it takes each step that needs no one, and stops at the turn of
    whoever is next, naming the step. Its rules are in Docs/development-process.md's Task progress.

    Options:
      --model <id>                               The session's exact model: start saves it, and a later run must match it
      --effort <level>                           The session's effort, when it can read it; start: or else Claude Code's CLAUDE_EFFORT
      --ticket <note's path>                     start: the ticket's note, ready-for-agent, with its estimate:
      --no-ticket                                start: a chore with no ticket, whose --context file gives its why and what done looks like
      --context <file>                           A file outside the worktree that every review reads, such as the spec
      --no-hook --reason <what the developer said>  start: why no agents' hook saw it, as in a CLI without hooks
      --coverage <targeted|full> --reason <why>  What a fix's next recheck covers, when you know better than the flow
      -h, --help                                 Show this help message

    Exits 0 at the session's turn, 2 at the developer's, 130 when interrupted, and 1 on failure.
    """

  /// How a stop on settings the task didn't save starts, which tells its wait from the others
  static let settingsStop = "This session works "

  /// Records the wait on the developer's answer at a stop of flow.sh's, at the stage given or the current one, unless
  /// the timings count the stage as theirs already, blocked or their own, or a wait is open, which is kept. Returns
  /// whether a wait is recorded
  @discardableResult
  static func waitOn(_ task: Task, _ say: String, at state: TaskState, stage: String? = nil) throws -> Bool {
    let record = (try? state.stage(stage ?? state.currentStage)) ?? .null
    guard record != .null, record["status"].string != "blocked", record["owner"].string != "developer" else {
      return false
    }

    try task.update { saved in
      if saved.json["waiting"] == .null {
        try saved.wait("start", reason: say)
      }
    }
    return true
  }

  /// The other worktree whose saved task works the ticket, or nil, so no two tasks work one ticket
  static func holder(of ticket: String, _ ctx: Context) -> String? {
    let note = WorktreeCommand.physical(ticket)
    let worktrees = ctx.gitOutput(["worktree", "list", "--porcelain"]).lines.compactMap {
      $0.wholeMatch(of: /worktree (.+)/).map { String($0.1) }
    }
    return worktrees.first { worktree in
      let tasks = "\(worktree)/\(Task.folder)"
      return WorktreeCommand.physical(worktree) != WorktreeCommand.physical(ctx.root)
        && ((try? FileManager.default.contentsOfDirectory(atPath: tasks)) ?? []).contains { file in
          file.hasSuffix(".json")
            && (try? JSON.read(file: URL(fileURLWithPath: "\(tasks)/\(file)")))?["ticket"]
              .string
              .map(WorktreeCommand.physical) == note
        }
    }
  }

  /// One runner per worktree at a time, flow.sh or a review.sh or task.sh check run as its own command, from before a
  /// task starts, so only the session edits the worktree, a review runs on a candidate nobody moves, two checks never
  /// share a log, and no second start overwrites the saved state. The lock is an flock on the file, which the system
  /// releases however the runner ends, and once per process, as flow.sh's own review takes it. The file names the
  /// runner holding it.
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
    // At S7's round cap, a return waits for the developer's decision
    let rescope =
      state.capped
      ? "S7's round cap holds, so a change of the task's scope waits for the developer's decision: \(TaskState.roundCap). Then it goes back to classify the task again, task.sh back S1 --reason <what changed>"
      : "A change of the task's scope goes back to classify it again, task.sh back S1 --reason <what changed>"
    // A return to S2 needs a later stage's result, which S3 has once the design is handed to it
    let what =
      state.currentStage == "S1"
      ? "Classify the task from it as it is now, which records it: task.sh classify <routine|design> [--risk <kind>]... --reason <why>"
      : rescope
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

  /// Who that is, and at S4 and S6, where the session delegates work, such as UI validation, the settings it runs with
  static func who(_ actor: String, at stage: String, _ state: TaskState) -> String {
    guard actor != "developer" else {
      return "developer"
    }
    guard ["S4", "S6"].contains(stage) else {
      return "session"
    }

    return "session, \(Settings(state.json["session"])?.at ?? ""), as is all work it delegates, UI validation included"
  }

  static func title(_ stage: String, _ state: TaskState) -> String {
    let record = (try? state.stage(stage)) ?? .null
    return "\(record["id"].string ?? stage) \(record["title"].string ?? "")"
  }
}
