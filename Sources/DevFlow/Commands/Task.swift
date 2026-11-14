import Foundation
import TaskEngine

// MARK: - Task

/// A task as the commands find it: this worktree's branch, or a release, with where its state is saved:
/// .dev/tasks/ of the worktree, which git ignores. Each load stamps the state with the time of the command, as every
/// record it writes is stamped.
public struct Task {
  // MARK: Lifecycle

  init(ctx: Context, kind: String, name: String, branch: String?, configPath: String) {
    self.ctx = ctx
    self.kind = kind
    self.name = name
    self.branch = branch
    self.configPath = configPath
    statePath = "\(ctx.root)/\(Task.folder)/\(name).json"
    directory = "\(ctx.root)/\(Task.folder)/\(name)"
  }

  // MARK: Public

  /// Where a checkout's tasks are saved, which git ignores
  public static let folder = "\(Project.folder)/tasks"

  public let ctx: Context
  public let kind: String
  public let name: String
  public let branch: String?
  public let statePath: String
  public let directory: String
  public let configPath: String

  public var exists: Bool {
    FileManager.default.fileExists(atPath: statePath)
  }

  /// The ticket of the worktree's branch, or the release given
  public static func current(release: String? = nil, _ ctx: Context) throws -> Task {
    let configPath = "\(ctx.root)/\(Project.configFile)"
    if let release, release.isEmpty == false {
      guard release.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
        throw Failure("Give the release as a version, like 1.23.0")
      }

      return Task(ctx: ctx, kind: "release", name: "release-\(release)", branch: nil, configPath: configPath)
    }
    guard let branch = ctx.currentBranch else {
      throw Failure("This worktree is on a detached HEAD. A ticket's task is its branch.")
    }

    return Task(
      ctx: ctx, kind: "ticket", name: branch.replacing("/", with: "-"), branch: branch,
      configPath: configPath,
    )
  }

  public func load() throws -> TaskState {
    guard exists else {
      throw Failure(
        kind == "release"
          ? "No task is saved for \(name). Start it with: task.sh start --release <version> --model <id> [--effort <level>]"
          : "No task is saved for \(name). Start it with: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
      )
    }

    do {
      var state = try TaskState(json: JSON.read(file: URL(fileURLWithPath: statePath)), now: Shell.now())
      // The stages' titles are display text, which a started task shows from the config as it is now
      if let current = try? loadConfig() {
        state.retitle(from: current["checklists"][state.kind])
      }
      return state
    } catch {
      throw Failure("The saved task \(statePath) can't be read: \(error)")
    }
  }

  public func save(_ state: TaskState) throws {
    do {
      try FileManager.default.createDirectory(atPath: "\(ctx.root)/\(Task.folder)", withIntermediateDirectories: true)
      try state.json.text().write(toFile: statePath, atomically: true, encoding: .utf8)
    } catch {
      throw Failure("The task's state couldn't be saved: \(error)")
    }
  }

  /// Applies a change to the state as it is saved now, and saves it, as a jq update did, holding the task's lock
  public func update(_ change: (inout TaskState) throws -> Void) throws {
    try updated(change)
  }

  public func loadConfig() throws -> JSON {
    do {
      return try JSON.read(file: URL(fileURLWithPath: configPath))
    } catch {
      throw Failure("\(ctx.relative(configPath)) can't be read: \(error)")
    }
  }

  /// The commit the worktree holds, or "dirty" when it has changes, untracked files included
  public func headCommit() -> String {
    if ctx.isDirty {
      return "dirty"
    }
    return ctx.headCommit ?? "dirty"
  }

  /// The tree of the worktree as it is: HEAD's when it has no changes, and with them, the one a commit of them all,
  /// untracked files included, would have
  public func currentTree() throws -> String {
    guard let tree = ctx.isDirty ? ctx.snapshotTree() : ctx.git(["rev-parse", "HEAD^{tree}"]) else {
      throw Failure("The worktree's tree can't be read, so what S4's rules saw can't be recorded: see git status")
    }

    return tree
  }

  /// The content hash of the file the last design was recorded from, or of the copy the task keeps once the file is
  /// gone from its path, or "missing"
  public func designSha(_ state: TaskState) -> String {
    guard let file = state.design["file"].string,
      let sha = Shell.sha256(
        of: FileManager.default.fileExists(atPath: file) ? file : state.design["copy"].string ?? ""
      )
    else {
      return "missing"
    }

    return sha
  }

  /// The risks of the task's configuration that its changes since origin/main show, by any of a risk's detectors.
  /// A risk's pattern, its detect or a "pattern" beside its detectors, reads the paths changed, and the lines changed
  /// in Swift sources outside tests. Its detectors read the counted lines in each package's Sources/, whether a hunk
  /// falls inside a public protocol there, and whether one changes a public declaration as the base has it.
  public func detectedRisks(_ state: TaskState) throws -> [String] {
    let changes = try changes()
    return try state.config["risks"].fields.keys.sorted().filter { risk in
      let detect = state.config["risks"][risk]["detect"]
      if let pattern = detect.string ?? detect["pattern"].string,
        let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
        regex.firstMatch(in: changes, range: NSRange(changes.startIndex..., in: changes)) != nil
      {
        return true
      }
      if let kits = detect["kits"].int, let lines = detect["lines"].int,
        try kitLines(state).values.count(where: { $0 > lines }) >= kits
      {
        return true
      }
      let changed = ChangedFiles(ctx)
      let project = Project(json: state.config)
      return detect["publicProtocols"].bool == true
        && changed?.touchesPublic(project: project, ChangedFiles.protocolChange) == true
        || detect["publicAPI"].bool == true && changed?.touchesPublic(project: project, ChangedFiles.apiChange) == true
    }
  }

  /// The lines of the changes that ui.detect matches, each once, or none when the task's configuration has no
  /// ui.detect: what tells the gate a screen may show the changes. Files under Scripts/ and .dev/ are the flow's
  /// tooling, which no screen shows, so it reads the changes outside them, where a deleted line still counts
  public func detectedUI(_ state: TaskState) throws -> [String] {
    guard let pattern = state.config["ui"]["detect"].string, pattern.isEmpty == false,
      let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    else {
      return []
    }

    let changes = try changes(outside: ["Scripts/", ".dev/"]) as NSString
    var lines: [String] = []
    for match in regex.matches(in: changes as String, range: NSRange(location: 0, length: changes.length)) {
      let line = changes.substring(with: changes.lineRange(for: NSRange(location: match.range.location, length: 0)))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if line.isEmpty == false, lines.contains(line) == false {
        lines.append(line)
      }
    }
    return lines
  }

  /// The Swift files outside tests that the changes since origin/main touch, deletions included, when no test was
  /// added or changed with them, untracked files included: none once a test was. A deleted test covers nothing.
  /// Tests are what the task's saved config takes for them, so a branch's own edit of size.tests can't loosen S4.
  public func untestedSources(_ state: TaskState) throws -> [String] {
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    // Each status, then its path
    let statuses = ctx.paths(["diff", "--name-status", "--no-renames", "-z", base])
    var changed = stride(from: 0, to: statuses.count - 1, by: 2).map {
      (path: statuses[$0 + 1], deleted: statuses[$0] == "D")
    }
    changed += ctx.paths(["ls-files", "-z", "-o", "--exclude-standard"]).map { (path: $0, deleted: false) }
    let project = Project(json: state.config)
    if changed.contains(where: { $0.deleted == false && CountedFiles.isTest($0.path, project: project) }) {
      return []
    }
    return changed.filter { $0.path.hasSuffix(".swift") && CountedFiles.isTest($0.path, project: project) == false }
      .map(\.path)
  }

  /// The hashes of the last candidate's diff and captures as they are now, for S8 to compare with S6's
  public func material(_ state: TaskState) -> [String] {
    let candidate = state.lastCandidate
    guard candidate != .null else {
      return []
    }

    let files = [candidate["diff"].string ?? ""] + candidate["ui"]["captures"].elements.compactMap { $0["copy"].string }
    return files.map { Shell.sha256(of: $0) ?? "missing" }
  }

  /// Saves a new task: the session's settings, the reviewer's with the command this computer reviews as its family
  /// with, the configuration as it is, and the checklist. Its call, as the start got it, is the one the agents' hook
  /// stamped in this session, or `noHook` says why no hook saw it
  public func start(model: String, effort: String, call: [String], noHook: String) throws -> TaskState {
    try start(model: model, effort: effort, call: call, noHook: noHook, ticket: nil)
  }

  /// Sets a stage's status, as `task.sh stage <id> <status>` does, from the flow and a review too. S4's
  /// completion records the risks detected in the worktree, and the Swift changed with no test, which needs the
  /// session's reason (`noTests`), and reads the paths changed, of which those a risk's own PR may not touch need
  /// the session's reason too (`sharedPR`); S8's completion and PR's activation the candidate's diff and captures
  /// as they are now, which the gate compares with what S6 recorded. S4's and S5's completion read the worktree's
  /// tree, which S4 records and S5 compares with it.
  public func stage(
    _ id: String, _ status: String, reason: String = "", noTests: String = "", sharedPR: String = "",
  ) throws {
    try update { state in
      let completesS4 = state.isTicket && id == "S4" && status == "completed"
      if completesS4 {
        try checkSetup()
      }
      let detected = completesS4 ? try detectedRisks(state) : []
      let untested = completesS4 ? try untestedSources(state) : []
      let changed = completesS4 ? ChangedFiles(ctx)?.changedPaths() ?? [] : []
      let tree = state.isTicket && status == "completed" && (id == "S4" || id == "S5") ? try currentTree() : ""
      let hashes =
        state.isTicket && ((id == "S8" && status == "completed") || (id == "PR" && status == "active"))
        ? material(state) : []
      try state.setStage(
        id, status, reason: reason, designSha: designSha(state), detected: detected, head: headCommit(),
        material: hashes, tree: tree, untested: untested, noTests: noTests, changed: changed, sharedPR: sharedPR,
      )
    }
  }

  /// Returns to an earlier stage, as `task.sh back <id> --reason <why>` does from a review
  public func back(to id: String, reason: String) throws {
    try update { try $0.back(to: id, reason: reason, fixes: [], by: "") }
  }

  /// Runs the checks named, or every configured one, on the commit the worktree holds, recording each result
  /// with that commit and its log, for S5. Fails on the first check that doesn't pass, and in a project before
  /// any runs on a commit install would change.
  public func check(_ names: [String], state initial: TaskState) throws -> TaskState {
    var state = initial
    if headCommit() == "dirty" {
      throw Failure("Commit the changes first: checks run on a commit, so the candidate is exactly what they checked")
    }
    try checkSetup()
    let commit = ctx.headCommit ?? ""
    let configured = try Steps.checks(state.config)
    let names = names.isEmpty ? configured.compactMap { $0["name"].string } : names
    for name in names {
      guard let runCommand = configured.first(where: { $0["name"].string == name })?["command"].string else {
        throw Failure("No check \(name). Use: \(configured.compactMap { $0["name"].string }.joined(separator: ", "))")
      }

      let log = "\(directory)/checks/\(state.json["checks"].elements.count + 1)-\(name).log"
      let relativeLog = ctx.relative(log)
      try? FileManager.default.createDirectory(atPath: "\(directory)/checks", withIntermediateDirectories: true)
      Log.step("\(name) on \(commit.prefix(7)): \(runCommand)")
      let started = Shell.now()
      let code = Shell.logged(runCommand, in: ctx.root, environment: ctx.environment, to: log)
      // A check that changes the sources, as formatting and generated files can, checked a commit that's no
      // longer the one to review
      let result: String
      let why: String?
      if ctx.headCommit != commit {
        (result, why) = ("failed", "The commit changed while it ran")
      } else if headCommit() == "dirty" {
        (result, why) = (
          "changed-sources",
          "The worktree changed while it ran, by the check or by another edit. Commit the changes if they're right, and check the new commit",
        )
      } else if code != 0 {
        (result, why) = ("failed", "It exited with \(code)")
      } else {
        (result, why) = ("passed", nil)
      }
      // On the state as the check left it: a size check the developer's PR_SIZE_OVERRIDE reaches records their
      // approval there, and another command may have recorded something meanwhile
      state = try updated {
        $0.recordCheck(
          name: name, command: runCommand, commit: commit, status: result, reason: why, log: log, started: started,
        )
      }
      if result != "passed" {
        let lines =
          (try? String(contentsOfFile: log, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false)
          ?? []
        Log.write(lines.suffix(20).joined(separator: "\n"))
        throw Failure("\(name) on \(commit.prefix(7)): \(result). \(why ?? ""). Its log: \(relativeLog)")
      }
      Log.success("\(name) passed")
    }
    return state
  }

  /// Runs the step a stage needs, as the project supplies it, and records it on the state as it is once the step ran:
  /// a command's outcome and log, or a skip and its reason. A step the project lacks is a refusal naming the fix.
  public func step(_ name: String, at stage: String) throws {
    let state = try load()
    let resolution = Steps.resolve(name, config: state.config, ctx: ctx)
    switch resolution {
    case .skipped(let reason):
      try update {
        $0.recordStep(
          name: name, stage: stage, source: "skip", command: nil, reason: reason, status: "skipped", exit: nil,
          log: nil, started: nil,
        )
      }
      Log.info("\(name) skipped: \(reason)")

    case .command(let command, let source):
      let log = "\(directory)/steps/\(state.json["steps"].elements.count + 1)-\(name).log"
      Log.step("\(name) at \(stage): \(command) (\(source)). The log is in \(ctx.relative(log)).")
      let started = Shell.now()
      let code = Steps.run(command, environment: ctx.environment, log: log, ctx: ctx)
      try update {
        $0.recordStep(
          name: name, stage: stage, source: source, command: command, reason: nil,
          status: code == 0 ? "passed" : "failed", exit: code, log: log, started: started,
        )
      }
      guard code == 0 else {
        Log.write(Steps.tail(log))
        throw Failure("\(name) at \(stage) exited with \(code). Its log: \(ctx.relative(log))")
      }

      Log.success("\(name) passed")

    case .malformed,
      .missing:
      throw Failure(Steps.fix(name, resolution, saved: true))
    }
  }

  /// Runs the project's idle step, when it has one, as the task stops using what it holds: its candidate recorded,
  /// or a stop of flow.sh for the developer. Not a wait recorded in the chat, wait start, while a check the session
  /// or a subagent runs may still be using what the step frees, such as simulators, which it can't tell from idle
  /// ones (the developer, 2026-11-12). A project without the step, or that skips it, runs nothing. Never in the main
  /// checkout, the developer's own, where a release task waits. Nothing waits on the step: one that fails, or runs
  /// past its limit, warns and is recorded, for the run's review (the developer, 2026-11-11), on the state as it is
  /// once the step ran.
  public func idle() {
    guard ctx.isLinkedWorktree, let state = try? load() else {
      return
    }

    let resolution = Steps.resolve("idle", config: state.config, ctx: ctx)
    switch resolution {
    case .command(let command, let source):
      let log = "\(directory)/steps/\(state.json["steps"].elements.count + 1)-idle.log"
      Log.step("idle: \(command) (\(source)). The log is in \(ctx.relative(log)).")
      let started = Shell.now()
      let limit = Double(ctx.environment["DEV_FLOW_IDLE_TIMEOUT"] ?? "") ?? 120
      let (code, timedOut) = Steps.run(command, environment: ctx.environment, log: log, limit: limit, ctx: ctx)
      // One stopped at its limit failed, whatever it exited with: a command that handles the TERM can exit with 0
      let failed = timedOut || code != 0
      let why = timedOut ? "ran past its limit of \(Int(limit)) seconds" : "exited with \(code)"
      try? update {
        $0.recordStep(
          name: "idle", stage: $0.currentStage, source: source, command: command, reason: failed ? why : nil,
          status: failed ? "failed" : "passed", exit: code, log: log, started: started,
        )
      }
      if failed {
        Log.write(Steps.tail(log))
        Log.warning("idle \(why), and nothing waits on it. Its log: \(ctx.relative(log))")
      }

    case .malformed:
      Log.warning(Steps.fix("idle", resolution, saved: true))

    case .missing,
      .skipped:
      break
    }
  }

  // MARK: Internal

  /// The task's locks this process holds, each with how many times it took it
  nonisolated(unsafe) static var locks: [String: (file: Int32, depth: Int)] = [:]

  /// The run's log beside the task's state, which task.sh and the agents' hook only append to, so no command saving
  /// a copy of the state it loaded earlier writes over it: the notes, the hook's denials and the review's outcome
  var runLogPath: String {
    "\(directory)/run.jsonl"
  }

  /// At S4's completion and S5: a config every reader takes for the defaults, or one a ticket's or a release's start
  /// refuses, which would refuse every later start, the one of its fix included, and a project's setup other than
  /// what install writes from its config and framework, or the next worktree's install would put the difference in
  /// another ticket's PR
  func checkSetup() throws {
    if let refusal = Setup.unreadableConfig(ctx) {
      throw Failure(refusal)
    }
    let refusals = try Setup.startRefusals(loadConfig())
    guard refusals.isEmpty else {
      throw Failure(
        "\(Project.configFile) would refuse every later start, the next one of this project's included:\n"
          + refusals.lazy.map { "- \($0)" }.joined(separator: "\n") + "\nFix it, then commit the fix"
      )
    }

    let drift = try Setup.drift(ctx)
    guard drift.isEmpty else {
      throw Failure(
        "The commit doesn't hold what install writes from its config and framework:\n"
          + drift.lazy.map { "- \($0)" }.joined(separator: "\n")
          + "\nRun ./Scripts/dev install, then commit what it changes"
      )
    }
  }

  /// Takes the task's lock, which every write of its state holds from its load to its save, so two commands at once
  /// each keep their records: an flock on a file beside the state, which the system releases however the command
  /// ends. A process holding it takes it again at once, and lets it go when its first taking does
  func lock() throws {
    if Task.locks[statePath] == nil {
      try FileManager.default.createDirectory(atPath: "\(ctx.root)/\(Task.folder)", withIntermediateDirectories: true)
      let file = open("\(ctx.root)/\(Task.folder)/\(name).lock", O_WRONLY | O_CREAT | O_CLOEXEC, 0o644)
      guard file >= 0, flock(file, LOCK_EX) == 0 else {
        throw Failure("Couldn't lock the task's state, \(ctx.relative(statePath))")
      }

      Task.locks[statePath] = (file, 0)
    }
    Task.locks[statePath]?.depth += 1
  }

  func unlock() {
    Task.locks[statePath]?.depth -= 1
    if let held = Task.locks[statePath], held.depth <= 0 {
      close(held.file)
      Task.locks[statePath] = nil
    }
  }

  /// update(_:), giving the state it saved
  @discardableResult
  func updated(_ change: (inout TaskState) throws -> Void) throws -> TaskState {
    try lock()
    defer { unlock() }
    var state = try load()
    try change(&state)
    try save(state)
    return state
  }

  /// The run's log as it is now, an entry per line, each read on its own, passing over blank lines and any that
  /// doesn't read, as one a write cut short leaves, even in the middle of a character
  func runLog() -> RunLog {
    let bytes = FileManager.default.contents(atPath: runLogPath) ?? Data()
    return RunLog(
      entries: bytes.split(separator: UInt8(ascii: "\n")).compactMap {
        try? JSONDecoder().decode(JSON.self, from: Data($0))
      }
    )
  }

  /// Appends the entry made from the log as it is, under the log's lock, so no other append comes between its check
  /// and its write: one write at the file's end, framed by newlines, so a fragment before it stays a line of its own
  func log(_ entry: (RunLog) throws -> JSON) throws {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let file = open(runLogPath, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    guard file >= 0 else {
      throw Failure("Couldn't open \(ctx.relative(runLogPath))")
    }

    defer { close(file) }
    guard flock(file, LOCK_EX) == 0 else {
      throw Failure("Couldn't lock \(ctx.relative(runLogPath))")
    }

    let line = try Array("\n\(TaskCommand.compact(entry(runLog())))\n".utf8)
    guard line.withUnsafeBytes({ write(file, $0.baseAddress, $0.count) }) == line.count else {
      throw Failure("Couldn't write \(ctx.relative(runLogPath))")
    }
  }

  /// The run's notes and anomalies, oldest first, and its review's outcome, for the run's review, with how to record
  /// the outcome while the task's record stays to take it
  func reportRun(recordable: Bool) throws {
    let log = runLog()
    let record = try load().runRecord(log)
    Log.info(record.isEmpty ? "The run has no notes or anomalies" : "The run's notes and anomalies, oldest first:")
    record.forEach { Log.write("- \($0)") }
    Log.info("The run's review: \(log.outcome)")
    if recordable, log.reviewed == false {
      Log.write(
        "Record it once reviewed: task.sh run-review --logged <ticket note>, once for each note, or --nothing-to-log --reason <what it looked at>"
      )
    }
  }

  /// Saves a new task as start(model:effort:call:noHook:) does, with its ticket, a note's path or "" for a chore
  /// with none, which every review gets, in the same write, so an interrupt can't leave the task without it
  func start(model: String, effort: String, call: [String], noHook: String, ticket: String?) throws -> TaskState {
    try lock()
    defer { unlock() }
    let hooked = HookStamp.take(call, ctx: ctx)
    if hooked, noHook.isEmpty == false {
      throw Failure("The agents' hook saw this start, so it starts without --no-hook: leave it out")
    }
    if exists {
      let created = (try? JSON.read(file: URL(fileURLWithPath: statePath)))?["created"].string ?? ""
      throw Failure("\(name) already started on \(created), and keeps its saved settings. See: task.sh status")
    }
    if model.isEmpty {
      throw Failure(
        "Give the session's exact model: --model <id>, and its effort with --effort <level> when the session can read it. Claude in the desktop app reads both from get_session self, and Codex from its config. Never guess them from a settings file."
      )
    }
    // The session and the worktree are as a task needs them, every problem at once, before anything is saved
    let config = try startConfig()
    var gates = StartGates.problems(model: model, branch: branch, config: config, ctx: ctx)
    // A config the start refuses refuses every start, its fix's included, so only the developer gets it out
    do {
      _ = try TaskState.validate(config: config, kind: kind)
    } catch {
      gates.problems.append(
        "\(error). It's HEAD's \(Project.configFile), which every start reads, so no task can start to fix it: the developer fixes it on a branch of their own, pushes it with git push --no-verify, since the pre-push hook passes only publish's pushes, and merges its PR. Then start again"
      )
      gates.developer = true
    }
    // Nothing shows the session's CLI runs the guardrails unless its hook stamped this start, so it's the developer's
    if hooked == false, noHook.isEmpty {
      gates.problems.append(
        "No agents' hook saw this call of the start in this session: either this session's CLI runs no hook (dev pre-tool-use), or the hook didn't read the call, as with a start a script or bash -c runs. Run the start again by its script's path, with its options as plain words. If that's refused too, ask the developer: Codex runs the hook once they trust it with /hooks, and a CLI without hooks, or a start they run themselves, starts with --no-hook --reason <what the developer said>"
      )
      gates.developer = true
    }
    if gates.problems.isEmpty == false {
      throw Failure(
        "Nothing was started:\n" + gates.problems.lazy.map { "- \($0)" }.joined(separator: "\n"),
        code: gates.developer ? 2 : 1,
      )
    }
    var state = try TaskState.start(
      task: name, kind: kind, branch: branch, model: model, effort: effort, config: config, now: Shell.now(),
    )
    state.json["reviewCommand"] = reviewCommand(state)
    if noHook.isEmpty == false {
      state.json["hook"] = ["none": .string(noHook)]
    }
    if let ticket {
      state.recordTicket(ticket)
      if ticket.isEmpty == false {
        state.addContext([ticket])
        try keepContext([ticket])
      }
      // The note as the task starts from it, which each flow.sh run compares
      if let scope = ticketScope(state) {
        try takeTicket(scope, &state, change: nil)
      }
    }
    try save(state)
    return state
  }

  /// The command this computer reviews as the task's reviewer with, which the task keeps (Agents), or null
  func reviewCommand(_ state: TaskState) -> JSON {
    Agents.review(of: state.json["reviewer"]["family"].string ?? "", ctx: ctx).map { .string($0) } ?? .null
  }

  /// The config a task starts with, which it keeps: the one HEAD commits, when it commits one, so no edit a PR hasn't
  /// reviewed gates its own task. An uncommitted edit is warned of, and left in the worktree for the ticket's work
  func startConfig() throws -> JSON {
    let config = try loadConfig()
    let committed = ctx.gitOutput(["show", "HEAD:./\(Project.configFile)"])
    guard committed.succeeded, let head = try? JSONDecoder().decode(JSON.self, from: Data(committed.stdout.utf8)),
      head != config
    else {
      return config
    }

    Log.warning(
      "\(Project.configFile) has an edit HEAD doesn't commit, which a task doesn't take, so this one starts on HEAD's. Commit the edit as the ticket's work, and it reaches the tasks started after it merges"
    )
    return head
  }

  /// Where the task keeps its copy of a context file, which a review reads once the file is gone from its path: named
  /// as a review names its own copies, by a hash of the file's path, then its name
  func contextCopy(_ file: String) -> String {
    "\(directory)/context/\(Shell.sha256(of: Data(file.utf8)).prefix(8))-\((file as NSString).lastPathComponent)"
  }

  /// Copies each context file into the task's folder as it's added, so a scratchpad's cleanup or a renamed spec
  /// stops no review
  func keepContext(_ files: [String]) throws {
    try FileManager.default.createDirectory(atPath: "\(directory)/context", withIntermediateDirectories: true)
    for file in files {
      try? FileManager.default.removeItem(atPath: contextCopy(file))
      try FileManager.default.copyItem(atPath: file, toPath: contextCopy(file))
    }
  }

  /// The counted lines the changes add to each package's Sources/, uncommitted and untracked ones included, as
  /// pr-size.sh counts the worktree, by the task's saved config, which a branch's own edit doesn't change, but for a
  /// moved file, which counts every line in its new package
  func kitLines(_ state: TaskState) throws -> [String: Int] {
    var lines: [String: Int] = [:]
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    let project = Project(json: state.config)
    for (path, added) in try PRSizeCommand.wholeLines(ctx, commit: "", base: base)
    where CountedFiles.isCounted(path, project: project) {
      if let kit = ChangedFiles.package(of: path, ctx) {
        lines[kit, default: 0] += added
      }
    }
    return lines
  }

  /// What follows the merge once S10 records it, main having been at the commit before it. The framework's merge is
  /// a version a project pins: tagged before the cleanup, which a tag that fails stops. Then the project's
  /// after-merge step.
  func afterMerge(merge: String, before: String) throws {
    if ctx.isFramework {
      try Framework.tagMerge(self, merge: merge, before: before, ctx)
    }
    try step("after-merge", at: "S10")
  }

  /// The changes since origin/main as a pattern of the configuration reads them: the paths changed, untracked ones
  /// included, and the lines changed in Swift sources outside tests, each with its + or -, all outside the folders
  /// given, each a path from the root that ends in /. A moved or renamed file is its old path's deletion and its new
  /// one's addition, every line included
  func changes(outside folders: [String] = []) throws -> String {
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    // Pathspecs that only exclude leave out their folders from everything, as no pathspec would list it
    let excluded = folders.map { ":(exclude)\($0)" }
    let sources = ["*.swift", ":(exclude)*Tests/*"] + excluded
    var changes =
      ctx.paths(["diff", "--name-only", "-z", "--no-renames", base, "--"] + excluded).joined(separator: "\n") + "\n"
    changes +=
      ctx.paths(["ls-files", "-z", "-o", "--exclude-standard", "--"] + excluded).joined(separator: "\n") + "\n"
    let diff = ctx.git(["diff", "--no-ext-diff", "--no-renames", base, "--"] + sources) ?? ""
    // The changed lines, without the headers that name each file's two sides, quoted for a path git quotes
    let headers = ["+++ b/", "--- a/", "+++ \"b/", "--- \"a/", "+++ /dev/null", "--- /dev/null"]
    changes +=
      diff.split(separator: "\n")
      .filter { line in
        (line.hasPrefix("+") || line.hasPrefix("-")) && headers.contains { line.hasPrefix($0) } == false
      }
      .joined(separator: "\n") + "\n"
    for untracked in ctx.paths(["ls-files", "-z", "-o", "--exclude-standard", "--"] + sources) {
      if let content = try? String(contentsOfFile: "\(ctx.root)/\(untracked)", encoding: .utf8) {
        changes +=
          content.split(separator: "\n", omittingEmptySubsequences: false).lazy.map { "+" + $0 }.joined(separator: "\n")
          + "\n"
      }
    }
    return changes
  }

  /// The checklist's text with a stage's status set, for the commands that print it
  func show(_ state: TaskState) {
    Log.write(state.show())
  }

  /// What a command recorded, in one line. A ticket's task goes on with flow.sh, which prints the checklist once it
  /// advances the task, as task.sh status does
  func recorded(_ what: String, then next: String = "run flow.sh again") {
    Log.write(kind == "ticket" && next.isEmpty == false ? "\(what). Then \(next)." : "\(what).")
  }
}

// MARK: - TaskCommand

/// task.sh: a task's checklist, checks, candidate, findings and decisions, through the engine in TaskEngine.
/// Tests: Scripts/tests/test-task.sh, and the engine's own.
public enum TaskCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    // --release <version> before the command reads as it does after it
    if arguments.first == "--release", arguments.count > 2 {
      return try run(Array(arguments.dropFirst(2)) + arguments.prefix(2), ctx: ctx)
    }
    // Every command answers --help, with the risks a classification takes from .dev/config.json
    guard let command = arguments.first, arguments.contains("-h") == false, arguments.contains("--help") == false else {
      let config = try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
      let risks = (config?["risks"].fields ?? [:]).sorted { $0.key < $1.key }.map { risk in
        "  \(risk.key)\(String(repeating: " ", count: max(12 - risk.key.count, 1)))\(risk.value["title"].string ?? "")"
      }
      throw Usage.show(
        usage + (risks.isEmpty ? "" : "\nRisks, for classify --risk <kind>:\n" + risks.joined(separator: "\n"))
      )
    }

    var rest = arguments.dropFirst()[...]
    var release = ""
    var model = ""
    var effort = ""
    var reason = ""
    var by = ""
    var noUIReason = ""
    var noChangelogReason = ""
    var noPagesReason = ""
    var sharedPR = ""
    var notePath = ""
    var noUI = false
    var noPreview = false
    var noTests = false
    var noHook = false
    var amend = false
    var summary = false
    var nothingToLog = false
    var positional: [String] = []
    var risks: [String] = []
    var unchanged: [String] = []
    var fixes: [String] = []
    var logged: [String] = []
    while let argument = rest.popFirst() {
      switch argument {
      case "--by",
        "--effort",
        "--fix",
        "--logged",
        "--logic-unchanged",
        "--model",
        "--no-changelog-reason",
        "--no-pages-reason",
        "--no-ui-reason",
        "--path",
        "--reason",
        "--release",
        "--risk",
        "--shared-pr":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        switch argument {
        case "--release":
          release = value
        case "--model":
          model = value
        case "--effort":
          effort = value
        case "--reason":
          reason = value
        case "--risk":
          risks.append(value)
        case "--logic-unchanged":
          unchanged.append(value)
        case "--fix":
          fixes.append(value)
        case "--logged":
          logged.append(value)
        case "--no-ui-reason":
          noUIReason = value
        case "--no-changelog-reason":
          noChangelogReason = value
        case "--no-pages-reason":
          noPagesReason = value
        case "--shared-pr":
          sharedPR = value
        case "--path":
          notePath = value
        default:
          by = value
        }

      case "--no-ui":
        noUI = true

      case "--no-preview":
        noPreview = true

      case "--no-tests":
        noTests = true

      case "--no-hook":
        noHook = true

      case "--amend":
        amend = true

      case "--summary":
        summary = true

      case "--nothing-to-log":
        nothingToLog = true

      case _ where argument.hasPrefix("-"):
        throw Failure("Unknown option: \(argument)")

      default:
        positional.append(argument)
      }
    }

    if noHook, command != "start" || reason.isEmpty {
      throw Failure(
        "--no-hook starts a task, saying why no agents' hook sees the start: start --no-hook --reason <why>"
      )
    }
    if logged.isEmpty == false || nothingToLog, command != "run-review" {
      throw Failure(
        "--logged and --nothing-to-log record the run's review: run-review --logged <note>, once for each note, or run-review --nothing-to-log --reason <what it looked at>"
      )
    }
    // A note after another's --logged would go unrecorded, and the review is recorded once
    if command == "run-review", let stray = positional.first {
      throw Failure("Give each note its own --logged, which \(stray) lacks: run-review --logged <note> --logged <note>")
    }
    let task = try Task.current(release: release, ctx)
    // A command holds the task's lock from its load to its save. The checks, the candidate and a release's S11 take
    // it for each of their writes, since a step of theirs runs for minutes
    let long = command == "check" || command == "candidate" || command == "stage" && positional.first == "S11"
    if long == false {
      try task.lock()
    }
    defer {
      if long == false {
        task.unlock()
      }
    }

    switch command {
    case "start":
      // A ticket's task starts with flow.sh, which records its ticket
      guard task.kind == "release" else {
        throw Failure(
          "task.sh start starts a release's task: start --release <version> --model <id> [--effort <level>]. A ticket's starts with its ticket: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
        )
      }

      try task.show(task.start(model: model, effort: effort, call: ["task"] + arguments, noHook: noHook ? reason : ""))

    case "status":
      try task.show(task.load())

    case "stage":
      guard positional.count >= 2, ["active", "completed", "skipped", "blocked"].contains(positional[1]) else {
        throw Failure("Give a stage and its status: stage <id> <active|completed|skipped|blocked>")
      }

      let id = positional[0]
      let status = positional[1]
      // The merge, which completes S9 and S10, is recorded only by merged.sh, once it checks GitHub and origin/main
      if id == "S10" || (id == "S9" && status == "completed") {
        throw Failure(
          "The developer's merge completes S9 and S10, which only merged.sh records, once it checks the merge on GitHub and origin/main: ./Scripts/merged.sh"
        )
      }
      if ["skipped", "blocked"].contains(status), reason.isEmpty {
        throw Failure("Say why \(id) is \(status): --reason <why>")
      }
      if noTests, id != "S4" || status != "completed" || reason.isEmpty {
        throw Failure(
          "--no-tests completes S4, saying why the change needs no test: stage S4 completed --no-tests --reason <why>"
        )
      }
      if sharedPR.isEmpty == false, id != "S4" || status != "completed" {
        throw Failure(
          "--shared-pr completes S4, saying why a risk's own PR shares other paths: stage S4 completed --shared-pr <why>"
        )
      }
      // A release is validated before S11 completes, once nothing else keeps S11 from completing
      if id == "S11", status == "completed" {
        var trial = try task.load()
        try trial.setStage(id, status, reason: reason, designSha: "", detected: [], head: "", material: [])
        try task.step("validate-release", at: "S11")
      }
      try task.stage(id, status, reason: reason, noTests: noTests ? reason : "", sharedPR: sharedPR)
      task.recorded("\(id) \(status == "active" ? "is active" : status)\(reason.isEmpty ? "" : ": \(reason)")")
      // A release's run is reviewed once its last stage completes, from its record, which no worktree takes with it
      if task.kind == "release", id == "S12", status == "completed" {
        try task.reportRun(recordable: true)
      }

    case "classify" where amend:
      var state = try task.load()
      guard positional.isEmpty, risks.isEmpty, unchanged.isEmpty, reason.isEmpty == false else {
        throw Failure("Give the corrected reason alone: classify --amend --reason <why>")
      }

      try state.amendClassification(reason: reason)
      try task.save(state)
      task.recorded("The classification's reason is amended, keeping the one it replaces")

    case "wait":
      var state = try task.load()
      try state.wait(positional.first ?? "", reason: reason)
      try task.save(state)
      let waiting = state.json["waiting"] != .null
      task.recorded(
        "The wait on the developer's answer \(waiting ? "is recorded" : "ended")", then: waiting ? "ask them" : "",
      )

    case "classify":
      var state = try task.load()
      guard let kindGiven = positional.first, ["routine", "design"].contains(kindGiven), reason.isEmpty == false else {
        throw Failure("Classify the task and say why: classify <routine|design> [--risk <kind>]... --reason <why>")
      }

      let detected = state.isTicket ? try task.detectedRisks(state) : []
      // The classification reads the ticket's note as it is now, at S1
      _ = try task.takeTicketChange(&state, by: "classify", reason: reason)
      try state.classify(as: kindGiven, risks: risks, unchanged: unchanged, reason: reason, detected: detected)
      try task.save(state)
      let what = risks.isEmpty ? kindGiven : "\(kindGiven), for \(risks.joined(separator: ", "))"
      task.recorded("S1 completed: \(what)\(kindGiven == "routine" ? ", so S2 and S3 are skipped" : "")")

    case "design":
      var state = try task.load()
      // From the folder the script runs in, as the other scripts read a file
      guard let given = positional.first.map(ctx.absolute), FileManager.default.fileExists(atPath: given) else {
        throw Failure("Give the design's file: design <file>")
      }

      let file = URL(fileURLWithPath: given).standardizedFileURL.resolvingSymlinksInPath().path
      let version = state.json["designs"].elements.count + 1
      // The copy is what the reviewer reads, so a later edit to the file can't change a reviewed design
      let copy = "\(task.directory)/designs/v\(version).md"
      guard let sha = Shell.sha256(of: file) else {
        throw Failure("Give the design's file: design <file>")
      }

      _ = try state.recordDesign(file: file, copy: copy, sha: sha)
      try task.save(state)
      try FileManager.default.createDirectory(atPath: "\(task.directory)/designs", withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: copy) {
        try FileManager.default.removeItem(atPath: copy)
      }
      try FileManager.default.copyItem(atPath: file, toPath: copy)
      task.recorded("Design v\(version) recorded")

    case "approve":
      var state = try task.load()
      guard let risk = positional.first, reason.isEmpty == false else {
        throw Failure("Give the risk and what the developer approved, and where: approve <risk> --reason <why>")
      }

      try state.approve(risk: risk, reason: reason, designSha: task.designSha(state))
      try task.save(state)
      task.recorded("The developer's approval of \(risk) is recorded, for design v\(state.design["version"].int ?? 0)")

    case "back":
      var state = try task.load()
      guard let id = positional.first, reason.isEmpty == false else {
        throw Failure("Give the stage and why: back <id> --reason <why>")
      }

      if by.isEmpty == false, by != "developer" || fixes.isEmpty == false {
        throw Failure(
          "Only the developer directs a change, and it fixes no finding, since the reviewer rechecks a fix: back <id> --by developer --reason <what the developer asked>"
        )
      }
      try state.back(to: id, reason: reason, fixes: fixes, by: by)
      // A return to classify or design the task again takes the ticket's note as it is now
      if ["S1", "S2"].contains(id) {
        _ = try task.takeTicketChange(&state, by: "back \(id)", reason: reason)
      }
      try task.save(state)
      let fixing = fixes.isEmpty ? "" : ", fixing \(fixes.joined(separator: ", "))"
      task.recorded("Back at \(id)\(fixing): its results and every later stage's are invalidated")

    case "ticket":
      var state = try task.load()
      guard reason.isEmpty == false else {
        throw Failure(
          "Say why the change keeps the task's scope: ticket --reason <why>, or why the note moved: ticket --path <note> --reason <why>"
        )
      }
      guard let path = state.ticket, path.isEmpty == false else {
        throw Failure("This task has no ticket")
      }

      // A note moved or renamed in the vault: the task and its reviews read it at its new path, and the next flow.sh
      // compares its text with the one the task took
      if notePath.isEmpty == false {
        let note = ctx.absolute(notePath)
        guard FileManager.default.isReadableFile(atPath: note) else {
          throw Failure("No note is at \(note)")
        }

        state.moveTicket(to: note, reason: reason)
        try task.keepContext([note])
        try task.save(state)
        task.recorded("The ticket's note is now \(note)")
        return
      }
      guard state.json["ticketSha"] != .null else {
        throw Failure("This task started before the flow recorded its ticket's note, so it has nothing to compare")
      }
      guard task.ticketScope(state) != nil else {
        throw Failure("No note is at \(path)")
      }
      guard try task.takeTicketChange(&state, by: "task.sh ticket", reason: reason) else {
        throw Failure("The ticket's note is as the task recorded it")
      }

      // After S7's review, the task goes back to it, so the reviewer reads the change before the PR
      let reviewed = state.stageStatus("S7") == "completed"
      if reviewed {
        let why = "The ticket's note changed after the review, which reads it: \(reason)"
        do {
          try state.back(to: "S7", reason: why, fixes: [], by: "")
        } catch {
          try state.setStage(
            "S7", "active", reason: why, designSha: task.designSha(state), detected: [], head: task.headCommit(),
            material: task.material(state),
          )
        }
      }
      try task.save(state)
      task.recorded(
        "The ticket's change is taken\(reviewed ? ", and S7 is active again, so the reviewer reads it" : "")"
      )

    case "check":
      _ = try task.check(positional, state: task.load())
      task.recorded("The checks' results are recorded")

    case "candidate":
      var state = try task.load()
      if task.headCommit() == "dirty" {
        throw Failure("Commit the changes first: the candidate is a commit")
      }
      if noUI, reason.isEmpty, noUIReason.isEmpty {
        throw Failure("Say why nothing a screen shows changed: --no-ui --reason <why>")
      }
      if noUI == false, noUIReason.isEmpty == false {
        throw Failure(
          "--no-ui-reason says what keeps the screen the same for a candidate without UI: --no-ui --no-ui-reason <what>"
        )
      }
      if noPreview, noUI || reason.isEmpty {
        throw Failure(
          "--no-preview is for a visual candidate, and says why its previews can't show the change: --no-preview --reason <why>"
        )
      }
      // A candidate is of a branch that merges cleanly into origin/main as it is now
      try ctx.requireMergeable()
      guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
        throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
      }

      // In the framework's own checkout, the branch adds its changelog entry, which waits in Changes/ for the
      // release, or says why it needs none. A branch that adds it changes the pages that describe the flow too, or
      // says why neither describes what it changed
      if ctx.isFramework {
        try ChangesCommand.requireEntry(branch: task.branch ?? "", base: base, reason: noChangelogReason, ctx: ctx)
        try ChangesCommand.requirePages(branch: task.branch ?? "", base: base, reason: noPagesReason, ctx: ctx)
      } else if noChangelogReason.isEmpty == false {
        throw Failure("--no-changelog-reason is for a branch of dev-flow's own checkout, which keeps changelog files")
      } else if noPagesReason.isEmpty == false {
        throw Failure("--no-pages-reason is for a branch of dev-flow's own checkout, whose pages describe the flow")
      }

      let commit = ctx.headCommit ?? ""
      let tree = ctx.git(["rev-parse", "HEAD^{tree}"]) ?? ""
      let evidenceDir = "\(task.directory)/evidence"
      // The gates that don't read the captures pass before verify-ui takes any
      try state.requireCandidate(commit: commit, tree: tree)
      var step = JSON.null
      if noUI == false {
        step = try verifyUI(commit: commit, tree: tree, task: task, state: state, ctx: ctx)
      }
      // Recorded on the state as it is once verify-ui ran, holding the task's lock until it's saved
      try task.lock()
      state = try task.load()
      let id = state.json["candidates"].elements.count + 1
      let dir = "\(task.directory)/candidates/\(id)"
      // Only captures of this commit's source count, from evidence.sh: of exactly its tree, or of an earlier
      // one whose changes since touch none of the sources they name. Exploratory ones stay behind, and so do the
      // ones the session dropped, which the candidate records for the reviewer.
      var captures: [JSON] = []
      var dropped: [JSON] = []
      if noUI == false, let manifest = try? JSON.read(file: URL(fileURLWithPath: "\(evidenceDir)/evidence.json")) {
        let shown = manifest.elements.filter { EvidenceCommand.shows($0, tree: tree, ctx: ctx) }
        captures = shown.filter { $0["dropped"] == .null }
        dropped = shown.filter { $0["dropped"] != .null }
      }
      // One an earlier version kept without a caption, or in a format a browser doesn't show, which the captures'
      // page couldn't show, refuses the candidate until the session keeps it again or drops it
      let unshowable = captures.filter {
        EvidenceCommand.unshown([$0["file"].string ?? ""]).isEmpty == false || ($0["caption"].string ?? "").isEmpty
      }
      if unshowable.isEmpty == false {
        let named = unshowable.lazy.map { "\($0["id"].int ?? 0) (\($0["file"].string ?? ""))" }.joined(separator: ", ")
        throw Failure(
          "The captures' page can't show capture \(named) of this commit, which an earlier version kept without a caption or in a format a browser doesn't show. Keep it again if the candidate needs it, as PNG, JPEG, GIF or WebP with --caption <what it shows>, then drop it: evidence.sh drop <id>... --reason <why>"
        )
      }
      if noUI == false, captures.isEmpty {
        throw Failure(
          "No UI capture shows \(commit.prefix(7)). Take this commit's previews and screenshots, and keep them: evidence.sh add <preview|simulator> <image>... --caption <what it shows>. If nothing a screen shows changed: --no-ui --reason <why>"
        )
      }
      // The reviewer reads copies, written before S6 completes, and review.sh checks they still have the hashes
      // recorded here, so neither a later commit nor a later capture changes what it reviews
      try? FileManager.default.removeItem(atPath: dir)
      try FileManager.default.createDirectory(atPath: "\(dir)/evidence", withIntermediateDirectories: true)
      let diff = ctx.gitOutput(["diff", "--no-ext-diff", base, commit], errorOutput: .discard).stdout
      try diff.write(toFile: "\(dir)/changes.diff", atomically: true, encoding: .utf8)
      let diffSha = Shell.sha256(of: "\(dir)/changes.diff") ?? "missing"
      let copied = try captures.map { capture -> JSON in
        let file = capture["file"].string ?? ""
        let copy = "\(dir)/evidence/\(file)"
        try FileManager.default.copyItem(atPath: "\(evidenceDir)/\(file)", toPath: copy)
        var capture = capture
        capture.merge(["copy": .string(copy), "sha": .string(Shell.sha256(of: copy) ?? "missing")])
        return capture
      }
      // Each Swift file changed since the base, still there, whose previews could show the change: one with a line
      // that starts with #Preview, since a mention in a string or a comment declares none
      let previewed = ctx.paths(["diff", "--name-only", "-z", "--diff-filter=d", base, commit, "--", "*.swift"])
        .filter {
          (try? String(contentsOfFile: "\(ctx.root)/\($0)", encoding: .utf8))?
            .contains(/^[ \t]*#Preview\b/.anchorsMatchLineEndings()) == true
        }
      try state.recordCandidate(
        id: id, commit: commit, base: base, tree: tree, diff: "\(dir)/changes.diff", diffSha: diffSha, captures: copied,
        noUI: noUI, reason: reason.isEmpty ? noUIReason : reason, step: step,
        detected: noUI ? task.detectedUI(state) : [], override: noUIReason, previewed: noUI ? [] : previewed,
        noPreview: noPreview ? reason : "", dropped: dropped, changelog: noChangelogReason,
      )
      state.recordPagesReason(noPagesReason)
      try task.save(state)
      task.unlock()
      task.recorded(
        "Candidate \(id) recorded: \(commit.prefix(7)), \(noUI ? "without UI" : "with \(copied.count) capture(s)")"
      )
      task.idle()

    case "decide":
      var state = try task.load()
      let id = positional.first ?? ""
      // decide extend alone is a fix beyond the ticket that no finding's id names
      let beyond = positional == ["extend"]
      let decision = id == "round" || beyond ? id : (positional.count > 1 ? positional[1] : "")
      let isFinding =
        id.range(of: #"^F[0-9]+$"#, options: .regularExpression) != nil
        && ["accept", "reject", "extend"].contains(decision)
      guard isFinding || id == "round" || beyond, reason.isEmpty == false else {
        throw Failure(
          "Record what the developer decided: decide <id> <accept|reject|extend> --reason <what the developer decided>, decide extend --reason <what the developer decided> for a fix beyond the ticket that no finding names, or decide round --reason <what the developer decided>"
        )
      }

      try state.decide(beyond ? "" : id, kind: decision, reason: reason)
      try task.save(state)
      task.recorded(
        id == "round"
          ? "Another round of fixes is recorded, on the developer's word"
          : beyond
            ? "The fix beyond the ticket is recorded, on the developer's word"
            : "The developer's decision on \(id) is recorded: \(decision)"
      )

    case "answer":
      var state = try task.load()
      guard positional.count == 1, let review = Int(positional[0]), reason.isEmpty == false else {
        throw Failure(
          "Record the developer's answer to a review's questions: answer <review id> --reason <what the developer answered>"
        )
      }

      let id = try state.answer(review: review, reason: reason)
      try task.save(state)
      try task.stage(id, "active", reason: "")
      task.recorded("The developer's answer to review \(review) is recorded, and \(id) is active again")

    case "rootcause":
      var state = try task.load()
      guard let id = positional.first, id.range(of: #"^F[0-9]+$"#, options: .regularExpression) != nil,
        reason.isEmpty == false
      else {
        throw Failure(
          "Give the finding and what investigating its root cause found: rootcause <id> --reason <what you found>"
        )
      }

      try state.rootCause(id, reason: reason)
      try task.save(state)
      task.recorded("\(id)'s root cause is recorded")

    case "switch":
      var state = try task.load()
      if model.isEmpty || reason.isEmpty {
        throw Failure(
          "Give the new settings and what the developer asked, or that the session read its effort: switch --model <id> [--effort <level>] --reason <why>"
        )
      }
      try state.switchSettings(model: model, effort: effort, reason: reason)
      // The reviewer's command is read again with the reviewer, which is how a task takes a changed one
      state.json["reviewCommand"] = task.reviewCommand(state)
      // The developer's answer, which flow.sh's own record of an effort the session read isn't
      state.answered()
      try task.save(state)
      task.recorded(
        "The session runs as \(Settings(state.json["session"])?.at ?? "") from \(state.currentStage) on, and the reviewer is \(Settings(state.json["reviewer"])?.at ?? "")"
      )

    case "next":
      // Internal, for the flow command. next covered: the session decided what a recheck covers.
      let state = try task.load()
      let next = try task.next(state, coverageGiven: positional.first == "covered")
      Log.write(compact(next))

    case "path":
      _ = try task.load()
      Log.write(task.statePath)

    case "reviewer":
      let state = try task.load()
      try Log.write(compact(state.savedReviewer()))

    case "timings":
      let state = try task.load()
      Log.write(state.timingsText(end: Date().timeIntervalSince1970, summary: summary))

    case "note":
      let state = try task.load()
      try task.log { _ in try RunLog.note(positional.joined(separator: " "), stage: state.currentStage, at: state.now) }
      Log.success("Noted at \(state.currentStage), for the run's review")

    case "run-review" where logged.isEmpty && nothingToLog == false:
      try task.reportRun(recordable: true)

    case "run-review":
      _ = try task.load()
      if nothingToLog, reason.isEmpty {
        throw Failure("Say what the run's review looked at: run-review --nothing-to-log --reason <what it looked at>")
      }
      let notes = logged.map(ctx.absolute)
      if let missing = notes.first(where: { FileManager.default.isReadableFile(atPath: $0) == false }) {
        throw Failure(
          "No ticket note can be read at \(missing): --logged names the note each logged finding was written to"
        )
      }
      try task.log { try $0.review(logged: notes, nothing: nothingToLog ? reason : "", at: Shell.now()) }
      Log.success("The run's review is recorded: \(task.runLog().outcome)")

    default:
      throw Failure("Unknown command: \(command). See: task.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: task.sh <command> [--release <version>] [options]

    Commands:
      start --release <version> --model <id> [--effort <level>] [--no-hook --reason <why>]
                                               Start a release's S11–S12, saving the session's settings, the
                                               reviewer's, and the checklist; a ticket's task starts with flow.sh
                                               start. The effort is left out when the session has no way to read it.
                                               The agents' hook stamps the start it sees, with its session; --no-hook
                                               says why none did, for a CLI without hooks or the developer's start
      status                                   Show the checklist
      classify <routine|design> [--risk <kind>]... [--logic-unchanged <kind>]... --reason <why>
                                               Complete S1: a design task goes through S2–S3, a routine one skips them.
                                               A task with any of the risks below needs a design. --logic-unchanged
                                               names a risk whose paths the changes touch without changing their
                                               logic, such as a formatter's pass, for the reviewer to check
      classify --amend --reason <why>          Correct the classification's reason while S4 is active, keeping the
                                               one it replaces. Changing the kind or the risks goes back to S1
      design <file>                            Record the next version of the design, while S2 is active
      approve <risk> --reason <what the developer approved, and where>
                                               Record the developer's approval of the current design, as its risk needs
      stage <id> <active|completed|skipped|blocked> [--reason <why>]
                                               Set a stage's status, in order; skipped and blocked need a reason.
                                               Only S7 is skipped, by the developer's decision, and only merged.sh
                                               records S9's completion and S10.
                                               S4 completes with a test for a change to Swift outside tests,
                                               or with --no-tests --reason <why the change needs none>, and
                                               with changes only on the paths a risk the changes show may
                                               touch in its own PR (ownPR), or --shared-pr <why the others land>
      back <id> --reason <why> [--fix <id>]... Return to an earlier stage, invalidating the later results. A fix
                                               addresses every finding that needs action, and the Low ones named
      back <S4|S5|S6> --by developer --reason <what the developer asked>
                                               Return for a change the developer asked for on the PR, exactly as asked,
                                               whose candidate passes S7 without the independent review
      ticket --reason <why the change keeps the task's scope>
                                               Take a change of the ticket's note, outside its Comments, that keeps
                                               the task's scope, such as a typo, which flow.sh stopped on. The
                                               reviewer reads it and its diff; after S7, the task goes back to S7.
                                               A change of scope goes back instead: back S1 or back S2, which take it
      ticket --path <note> --reason <why>      Point the task and its reviews at its note, moved or renamed in the
                                               vault, recording the move; the next flow.sh compares the note's text
      check [<name>]...                    Run the checks on this commit, each or the ones named, and record
                                               whether they passed, for S5
      candidate [--no-ui --reason <why>] [--no-ui-reason <what>] [--no-preview --reason <why>]
                [--no-changelog-reason <why>] [--no-pages-reason <why>]
                                               Complete S6: record this commit as the review candidate, with its
                                               diff, its checks, and the UI captures that show it, once the branch
                                               merges cleanly into origin/main, fetched. --no-ui-reason says what
                                               keeps every screen the same when the changes match ui.detect. A
                                               visual candidate has a preview capture naming each changed Swift
                                               file with a line starting with #Preview as a source, or --no-preview
                                               says why it can't. In dev-flow's own checkout, the branch adds its
                                               changelog entry, Changes/<branch>.md, or --no-changelog-reason says
                                               why it needs none. A branch that adds it changes README.md or
                                               Docs/development-flow.html, or --no-pages-reason says why neither
                                               describes what it changed
      decide <id> <accept|reject|extend> --reason <what the developer decided>
                                               Record the developer's decision on a finding: accept a Medium one's risk,
                                               reject it as wrong, or extend the ticket to fix it. Only they decide.
      decide extend --reason <what the developer decided>
                                               Record the developer's word on a fix beyond the ticket that no
                                               finding names, or beyond an in-scope finding's own fix
      decide round --reason <what the developer decided>
                                               Record the developer granting a round past the two allowed, of fixes
                                               at S7 or of the design's revisions at S3, which lifts the cap's block
      answer <review id> --reason <what the developer answered>
                                               Record the developer's answer to a review's questions, which every
                                               later review reads, and set the stage they blocked active again
      rootcause <id> --reason <what you found> Record the root cause of a finding that survived two fixes
      wait start --reason <what's asked>       Record asking the developer in the chat, until they answer: wait end. The
      wait end                                 timings count it as waiting on them. flow.sh records its own stops
                                               for their answer, and the command that records it ends the wait
      switch --model <id> [--effort <level>] --reason <why>
                                               Record a change of the session's model or effort in the middle of a
                                               task, at once: the developer's own change, or one after a usage limit
                                               they said to go on from. The stage the task is at runs on the new
                                               settings, and the stages done keep theirs. Or record the effort once
                                               the session reads it
      timings [--summary]                      Where the task's time went: each stage, the reviews, the checks, and
                                               waiting on the developer, replayed from its events. --summary is one line
      note "<what happened>"                   Note at once what broke or needed a workaround, for the run's review
      run-review [--logged <note> [--logged <note>]... | --nothing-to-log --reason <what it looked at>]
                                               List the run's notes and anomalies, or record its review once: the
                                               tickets it logged, a --logged for each note, or none. merged.sh writes
                                               it in the ticket's note
      path                                     Print where the task's state is saved
      reviewer                                 Print the reviewer the saved settings choose, for review.sh

    The task is this worktree's branch, or with --release <version>, that release's S11–S12 checklist.
    Its state is saved in .dev/tasks/ of this worktree, which git ignores.

    Options:
      -h, --help    Show this help message
    """

  /// The project's verify-ui step on a visual candidate: run with the commit and a folder for its captures, which
  /// go into the evidence once the source is still exactly the commit's, since a script that moved HEAD or changed
  /// the worktree captured something else. A skip leaves the agent's own captures as the candidate's.
  static func verifyUI(commit: String, tree _: String, task: Task, state: TaskState, ctx: Context) throws -> JSON {
    let resolution = Steps.resolve("verify-ui", config: state.config, ctx: ctx)
    switch resolution {
    case .skipped(let reason):
      try task.update {
        $0.recordStep(
          name: "verify-ui", stage: "S6", source: "skip", command: nil, reason: reason, status: "skipped", exit: nil,
          log: nil, started: nil,
        )
      }
      Log.info("verify-ui skipped: \(reason). The candidate's captures are the ones kept with evidence.sh add")
      return ["source": "skip", "reason": .string(reason), "status": "skipped"]

    case .command(let command, let source):
      let number = state.json["steps"].elements.count + 1
      let captures = "\(task.directory)/evidence/verify-ui/\(number)"
      let log = "\(task.directory)/steps/\(number)-verify-ui.log"
      try? FileManager.default.removeItem(atPath: captures)
      for kind in ["previews", "simulator"] {
        try FileManager.default.createDirectory(atPath: "\(captures)/\(kind)", withIntermediateDirectories: true)
      }
      Log.step(
        "verify-ui on \(commit.prefix(7)): \(command) (\(source)). Its captures go to \(ctx.relative(captures)), and the log is in \(ctx.relative(log))."
      )
      let started = Shell.now()
      var environment = ctx.environment
      environment["DEV_FLOW_CANDIDATE"] = commit
      environment["DEV_FLOW_CAPTURES"] = captures
      let code = Steps.run(command, environment: environment, log: log, ctx: ctx)
      let recorded = try task.updated {
        $0.recordStep(
          name: "verify-ui", stage: "S6", source: source, command: command, reason: nil,
          status: code == 0 ? "passed" : "failed", exit: code, log: log, started: started,
        )
      }
      guard code == 0 else {
        Log.write(Steps.tail(log))
        throw Failure(
          "verify-ui on \(commit.prefix(7)) exited with \(code), so no capture was taken in. Its log: \(ctx.relative(log))"
        )
      }
      guard ctx.headCommit == commit else {
        throw Failure(
          "verify-ui moved HEAD from \(commit.prefix(7)) to \((ctx.headCommit ?? "nothing").prefix(7)), so its captures show another commit: none was taken in"
        )
      }
      guard task.headCommit() != "dirty" else {
        throw Failure(
          "verify-ui changed the worktree, so its captures show another source than \(commit.prefix(7)): none was taken in. Revert its changes, or commit them and check the new commit"
        )
      }

      let taken = try EvidenceCommand.take(from: captures, ctx: ctx)
      Log.success("verify-ui passed on \(commit.prefix(7)): \(taken) capture(s) taken in")
      return recorded.json["steps"].elements.last ?? .null

    case .malformed,
      .missing:
      throw Failure(Steps.fix("verify-ui", resolution, saved: true))
    }
  }

  static func compact(_ json: JSON) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: (try? encoder.encode(json)) ?? Data("null".utf8), as: UTF8.self)
  }
}

extension Task {
  /// What the task needs next, and who does it, for the flow: the files a fix changed since the last candidate
  /// reviewed decide what its recheck covers, of those the two candidates' own diffs touch, with the ones the size
  /// leaves out apart
  public func next(_ state: TaskState, coverageGiven: Bool) throws -> JSON {
    var changed: [String] = []
    let candidates = state.json["candidates"].elements
    if let lastReviewed = state.json["reviewed"].elements.last?.int,
      let reviewed = candidates.first(where: { $0["id"].int == lastReviewed }),
      let reviewedCommit = reviewed["commit"].string,
      let nextCommit = candidates.last?["commit"].string, reviewedCommit != nextCommit
    {
      changed = ctx.paths(
        ["diff", "--name-only", "-z", reviewedCommit, nextCommit, "--"]
          + ownPaths([reviewed, candidates.last ?? .null])
      )
    }
    let project = Project(json: state.config)
    let head = headCommit()
    return try state.next(
      designSha: designSha(state), head: head, tree: head == "dirty" ? "" : currentTree(), coverageGiven: coverageGiven,
      changed: changed, uncounted: changed.filter { CountedFiles.isCounted($0, project: project) == false },
    )
  }

  /// The paths either candidate's own diff touches, from where its branch left origin/main: what a recheck reads as
  /// the fix, leaving out what a merge with origin/main brought in
  func ownPaths(_ candidates: [JSON]) -> [String] {
    let paths = candidates.flatMap { candidate in
      ctx.paths(["diff", "--name-only", "-z", candidate["base"].string ?? "", candidate["commit"].string ?? ""])
    }
    return Array(Set(paths)).sorted()
  }
}
