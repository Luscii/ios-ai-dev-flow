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
      // The main checkout starts no ticket's task, so there it's a release's command without its version, or a
      // ticket's run from the wrong folder
      throw Failure(
        kind == "release"
          ? "No task is saved for \(name). A release's task runs in the main checkout: task.sh start --release <version> --model <id> [--effort <level>]"
          : ctx.isLinkedWorktree
            ? "No task is saved for \(name). Start it with: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
            : "No task is saved for \(name), and this is the main checkout: a ticket's task is its worktree's, so run this there, by its path, and a release's is task.sh <command> --release <version>"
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

  /// The risks of the task's configuration that its changes since origin/main show, each with what the first of its
  /// detectors to fire found, for a refusal to name. A risk's pattern, its detect or a "pattern" beside its
  /// detectors, reads the paths changed, and the lines changed in Swift sources outside tests, and finds the line
  /// its match starts on, and the one it ends on when that's another. Its detectors read the counted lines in each
  /// package's Sources/, and find the Kits past the number; whether a hunk falls inside a public protocol there; and
  /// whether one changes a public declaration as the base has it, each of which finds the file and the declaration.
  public func foundRisks(_ state: TaskState) throws -> [String: String] {
    let lines = try changedLines()
    let changes = lines.map { $0.text + "\n" }.joined()
    let changed = ChangedFiles(ctx)
    let project = Project(json: state.config)
    var found: [String: String] = [:]
    for risk in state.config["risks"].fields.keys {
      let detect = state.config["risks"][risk]["detect"]
      if let pattern = detect.string ?? detect["pattern"].string,
        let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
        let match = regex.firstMatch(in: changes, range: NSRange(changes.startIndex..., in: changes))
      {
        found[risk] = Self.matched(match.range, in: lines)
        continue
      }
      if let kits = detect["kits"].int, let limit = detect["lines"].int {
        let past = try kitLines().filter { $0.value > limit }.sorted { $0.key < $1.key }
        if past.count >= kits {
          found[risk] = past.lazy.map { "\($0.key) (\($0.value) lines)" }.joined(separator: ", ")
          continue
        }
      }
      if detect["publicProtocols"].bool == true {
        found[risk] = changed?.publicChange(project: project, ChangedFiles.protocolChange)
      }
      if found[risk] == nil, detect["publicAPI"].bool == true {
        found[risk] = changed?.publicChange(project: project, ChangedFiles.apiChange)
      }
    }
    return found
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
  /// Tests are what the task's saved config takes for them, by its tests key, so a branch's own edit of it can't
  /// loosen S4.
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
    if changed.contains(where: { $0.deleted == false && project.isTest($0.path) }) {
      return []
    }
    return changed.filter { $0.path.hasSuffix(".swift") && project.isTest($0.path) == false }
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
  /// with, the configuration as it is, and the checklist
  public func start(model: String, effort: String) throws -> TaskState {
    try start(model: model, effort: effort, ticket: nil)
  }

  /// Sets a stage's status, as `task.sh stage <id> <status>` does, from the flow and a review too. S4's
  /// completion records the risks detected in the worktree and the paths changed, and the Swift changed with no test,
  /// which needs the session's reason (`noTests`); S8's completion and PR's activation the candidate's diff and
  /// captures as they are now, which the gate compares with what was recorded. S4's and S5's completion read the
  /// worktree's tree, which S4 records and S5 compares with it.
  public func stage(_ id: String, _ status: String, reason: String = "", noTests: String = "") throws {
    // S4's rules read the changes since the branch left main as it is now, fetched before the state's lock
    if id == "S4", status == "completed" {
      ctx.fetchMain()
    }
    try set(id, status, reason: reason, noTests: noTests)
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
      // On the state as the check left it, since another command may have recorded something meanwhile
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
  /// or a stop of flow.sh for the developer. Not a question asked in the chat, while a check the session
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

  /// What a pattern's match shows of the changes: the line it starts on, and the line it ends on when that's
  /// another, as a match across two paths does. A path's line is the path, and a changed line comes after its
  /// file's. The match's range counts in UTF-16, as its lines' lengths do here, each with its newline
  static func matched(_ range: NSRange, in lines: [(text: String, path: String)]) -> String {
    var shown: [String] = []
    var start = 0
    let last = max(range.location, range.location + range.length - 1)
    for line in lines {
      let end = start + line.text.utf16.count + 1
      if (start..<end).contains(range.location) || (start..<end).contains(last) {
        shown.append(line.path.isEmpty || line.path == line.text ? line.text : "\(line.path): \(line.text)")
      }
      start = end
    }
    return shown.joined(separator: " and ")
  }

  /// A merged PR's refusal, which a return and publish.sh both give: what's left is the merge's record
  static func merged(_ number: Int, _ nothing: String) -> String {
    "PR #\(number) is merged, so \(nothing): review the run, then record the merge with ./Scripts/merged.sh"
  }

  /// flow.sh's own return to S4 after a late commit, completed on the commit the worktree holds. What S4's
  /// completion refuses before it reads the changes, the setup, is checked once, after the fetch and before the return
  /// is saved, so a refusal leaves the task where it was, with the reason the return keeps. What S4's own gate refuses
  /// after it leaves the return saved, for the session
  func returnToS4(reason: String) throws {
    ctx.fetchMain()
    var carried = JSON.null
    try update {
      try checkSetup()
      carried = try $0.stage("S4")
      // The flow's own return keeps the change the developer directed, and the wait open
      try $0.back(to: "S4", reason: reason, fixes: [], by: "flow")
    }
    try set("S4", "completed", reason: "", noTests: "", carried: carried)
  }

  /// Marks the task's PR a draft before a return invalidates what it shows, so GitHub refuses its merge until
  /// publish.sh marks it ready with the next candidate. `before` is the state the return started from. A PR may show
  /// a candidate once a publish started, which saves the PR stage's start before it changes anything on GitHub, and
  /// a return since then left the PR a draft. So nothing is called for a task already back, whose last of the two is
  /// a return, or with no PR recorded. The stage's status doesn't tell them apart: a return to the PR stage leaves it
  /// active too. Called after the engine took the return and before its state is saved, under the task's lock, which
  /// publish.sh holds too while it marks a PR ready. Throws when GitHub doesn't mark the draft, so the return is
  /// refused
  func holdPR(_ before: TaskState) throws {
    let last = before.json["events"].elements.last {
      $0["event"] == "back" || ($0["event"] == "stage" && $0["stage"] == "PR" && $0["status"] == "active")
    }
    guard last?["event"] == "stage", let number = before.json["pr"]["number"].int else {
      return
    }

    let held = ctx.capture(["gh", "pr", "ready", "\(number)", "--undo"], errorOutput: .merge)
    guard held.succeeded else {
      // gh says closed of a merged PR too, and a merged one has nothing to go back to
      let state = prState(number)
      if state == "CLOSED" {
        throw Failure(
          "PR #\(number) is closed, and GitHub marks no closed PR a draft, so the task stays where it is. Ask the developer to reopen it, then run this again."
        )
      }
      throw Failure(
        state == "MERGED"
          ? Self.merged(number, "the task has nothing to go back to")
          : "GitHub didn't mark PR #\(number) a draft, so it still shows ready at the candidate this return would invalidate, and the task stays where it is: \(held.text). Run this again once GitHub takes it."
      )
    }

    Log.info("PR #\(number) is a draft until the next publish.sh, so it can't merge at what the task went back from")
  }

  /// A PR's state as GitHub gives it, OPEN, CLOSED or MERGED, or nothing when gh's lookup failed, whatever it printed
  func prState(_ number: Int) -> String {
    let state = ctx.capture(
      ["gh", "pr", "view", "\(number)", "--json", "state", "--jq", ".state"], errorOutput: .discard,
    )
    return state.succeeded ? state.text : ""
  }

  /// At S4's completion and S5: a config every reader takes for the defaults, or one a ticket's or a release's start
  /// refuses, which would refuse every later start, the one of its fix included, and a setup other than what install
  /// writes, from a project's config and framework or from the framework's own sources, or the next worktree's
  /// install would put the difference in another ticket's PR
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

    let (fixable, refused) = try Setup.drift(ctx)
    guard fixable.isEmpty, refused.isEmpty else {
      // As doctor words them: install named only for what it fixes, and what it refuses by its own fix
      let install =
        refused.isEmpty
        ? "Run ./Scripts/dev install, then commit what it changes"
        : fixable.isEmpty
          ? "Fix each as it says, then commit the fix"
          : "Run ./Scripts/dev install, which fixes the first \(fixable.count), fix the rest as each says, then commit what changed"
      throw Failure(
        "The commit doesn't hold what install writes from its config and framework:\n"
          + (fixable + refused).lazy.map { "- \($0)" }.joined(separator: "\n") + "\n\(install)"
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
    let state = try load()
    let record = state.runRecord(log)
    Log.info(record.isEmpty ? "The run has no notes or anomalies" : "The run's notes and anomalies, oldest first:")
    record.forEach { Log.write("- \($0)") }
    let left = state.leftFindings()
    if left.isEmpty == false {
      Log.info("The findings the run leaves, each accepted one and each Low to offer the developer to log:")
      left.forEach { Log.write("- \($0)") }
    }
    Log.info("The run's review: \(log.outcome)")
    if recordable, log.reviewed == false {
      let review = "task.sh run-review\(kind == "release" ? " --release \(name.replacing("release-", with: ""))" : "")"
      Log.write(
        "Record it once reviewed: \(review) --logged <ticket note>, once for each note, or \(review) --nothing-to-log --reason <what it looked at>"
      )
    }
  }

  /// Saves a new task as start(model:effort:) does, with its ticket, a note's path or "" for a chore with none,
  /// which every review gets, in the same write, so an interrupt can't leave the task without it
  func start(model: String, effort: String, ticket: String?) throws -> TaskState {
    try lock()
    defer { unlock() }
    if exists {
      let created = (try? JSON.read(file: URL(fileURLWithPath: statePath)))?["created"].string ?? ""
      throw Failure("\(name) already started on \(created), and keeps its saved settings. See: task.sh status")
    }
    if model.isEmpty {
      throw Failure(
        "Give the session's exact model, and its effort when the session can read it: \(kind == "release" ? "task.sh start --release <version>" : "flow.sh start") --model <id> [--effort <level>] …. Claude in the desktop app reads both from get_session self, and Codex from its config. Never guess them from a settings file."
      )
    }
    // The effort the session's CLI gives in its shell (Agents), so a start without --effort needn't remember it
    let shell = effort.isEmpty ? Agents.builtInRunning(ctx: ctx)?.effort : nil
    let effort = shell.flatMap { ctx.environment[$0] } ?? effort
    // The session and the worktree are as a task needs them, every problem at once, before anything is saved
    let config = try startConfig()
    // The reviewer and its command, read once: the start checks, asks and saves the same one
    let reviewer = StartGates.reviewer(model: model, config: config, ctx: ctx)
    var problems = StartGates.problems(branch: branch, config: config, reviewer: reviewer, ctx: ctx)
    // A config the start refuses refuses every start, its fix's included, so only the developer gets it out
    var developer = false
    do {
      _ = try TaskState.validate(config: config, kind: kind)
    } catch {
      problems.append(
        "\(error). It's HEAD's \(Project.configFile), which every start reads, so no task can start to fix it: ask the developer to fix it on a branch they push themselves, since the pre-push hook passes only publish's pushes, and to merge its PR. Then start again"
      )
      developer = true
    }
    if problems.isEmpty == false {
      throw Failure(
        "Nothing was started:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"), code: developer ? 2 : 1,
      )
    }
    var state: TaskState
    do {
      state = try TaskState.start(
        task: name, kind: kind, branch: branch, model: model, effort: effort, config: config, now: Shell.now(),
      )
    } catch let error as TaskError where shell != nil && error.description.contains("no \(effort) effort") {
      // The level is the shell's, which the start read for want of --effort
      throw Failure(
        "\(error). The start read \(effort) from \(shell ?? ""), with no --effort given: pass --effort <level>"
      )
    }
    // The reviewer is asked last, of a start nothing else refuses, the engine's refusals included, as of an effort
    // the session's family lacks, and before anything is written, since it costs the reviewer a call
    if branch != nil, let reviewer, let command = reviewer.command {
      if let silent = StartGates.answerProblem(command, reviewer: reviewer.settings, ctx: ctx) {
        throw Failure("Nothing was started:\n- \(silent)", code: 2)
      }
      Log.success("The reviewer answers here, asked for one word with the model and effort it reviews on")
    }
    state.json["reviewCommand"] = (reviewer?.command).map { .string($0) } ?? .null
    if let ticket {
      state.recordTicket(ticket)
      if ticket.isEmpty == false {
        state.addContext([ticket])
        try keepContext([ticket])
      }
      // The note as the task starts from it
      if let note = ticketText(state) {
        try takeTicket(note, &state, change: nil)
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
    let committed = ctx.gitOutput(["show", "HEAD:./\(Project.configFile)"])
    let head = try? JSONDecoder().decode(JSON.self, from: Data(committed.stdout.utf8))
    // One HEAD commits that doesn't parse refuses every start, its fix's included, whatever the worktree's edit says
    if committed.succeeded, head == nil {
      throw Failure(
        "HEAD's \(Project.configFile) doesn't parse, and every start reads it, so no task can start to fix it: ask the developer to fix it on a branch they push themselves, since the pre-push hook passes only publish's pushes, and to merge its PR. Then start again",
        code: 2,
      )
    }
    let config = try loadConfig()
    guard let head, head != config else {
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

  /// The copy a review reads for a context file gone from its path. The ticket's note is the whole note kept with the
  /// revision the task recorded, never the path's copy, which may hold a revision the task didn't record. Any other
  /// file, and the note of a task that took no revision, as one whose note the start couldn't read, is the copy kept
  /// when it was added
  func kept(_ file: String, _ state: TaskState) -> String {
    guard file == state.ticket, let sha = state.json["ticketSha"].string else {
      return contextCopy(file)
    }

    // Without it, the recorded revision is missing, which the review says: the path's copy isn't it
    return ticketNote(sha)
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

  /// The lines the changes add to each package's Sources/, uncommitted and untracked ones included, every file's as
  /// pr-size.sh counts the worktree, but for a moved file, which counts every line in its new package. A path outside
  /// a package's Sources/, such as its tests, belongs to no package here
  func kitLines() throws -> [String: Int] {
    var lines: [String: Int] = [:]
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    for (path, added) in try PRSizeCommand.wholeLines(ctx, commit: "", base: base) {
      if let kit = ChangedFiles.package(of: path, ctx) {
        lines[kit, default: 0] += added
      }
    }
    return lines
  }

  /// What follows the merge once S10 records it: the project's after-merge step
  func afterMerge() throws {
    // Once: a rerun of merged.sh runs it again only when it failed
    if try load().json["steps"].elements.contains(where: { $0["name"] == "after-merge" && $0["status"] != "failed" }) {
      return
    }
    try step("after-merge", at: "S10")
  }

  /// The changes since origin/main as a pattern of the configuration reads them: the paths changed, untracked ones
  /// included, and the lines changed in Swift sources outside tests, each with its + or -, all outside the folders
  /// given, each a path from the root that ends in /. A moved or renamed file is its old path's deletion and its new
  /// one's addition, every line included
  func changes(outside folders: [String] = []) throws -> String {
    try changedLines(outside: folders).map { $0.text + "\n" }.joined()
  }

  /// The lines of changes(outside:), each with the file it's of: a path's line is its own file, and a changed line
  /// is of the file its diff's headers name, as git writes it, in quotes when git quotes it, or of its untracked
  /// file. A part with nothing in it is one empty line of no file, as the text has it
  func changedLines(outside folders: [String] = []) throws -> [(text: String, path: String)] {
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    // Pathspecs that only exclude leave out their folders from everything, as no pathspec would list it
    let excluded = folders.map { ":(exclude)\($0)" }
    let sources = ["*.swift", ":(exclude)*Tests/*"] + excluded
    let empty = [(text: "", path: "")]
    let tracked = ctx.paths(["diff", "--name-only", "-z", "--no-renames", base, "--"] + excluded)
    let others = ctx.paths(["ls-files", "-z", "-o", "--exclude-standard", "--"] + excluded)
    var changes =
      (tracked.isEmpty ? empty : tracked.map { ($0, $0) }) + (others.isEmpty ? empty : others.map { ($0, $0) })
    let diff = ctx.git(["diff", "--no-ext-diff", "--no-renames", base, "--"] + sources) ?? ""
    // The changed lines, without the headers that name each file's two sides, quoted for a path git quotes. A
    // file's headers come between its diff line and its first hunk, and name the file its lines are of: the side
    // that isn't /dev/null, without the tab git ends a path with a space on
    let headers = ["+++ b/", "--- a/", "+++ \"b/", "--- \"a/", "+++ /dev/null", "--- /dev/null"]
    var file = ""
    var heading = false
    var lines: [(text: String, path: String)] = []
    for line in diff.split(separator: "\n") {
      heading = line.hasPrefix("diff --git ") || (heading && line.hasPrefix("@@") == false)
      let header = headers.first { line.hasPrefix($0) }
      if heading, let header, header.hasSuffix("/") {
        let name = line.dropFirst(header.count).trimmingCharacters(in: ["\t"])
        file = header.contains("\"") ? "\"" + name : name
      }
      if line.hasPrefix("+") || line.hasPrefix("-"), header == nil {
        lines.append((String(line), file))
      }
    }
    changes += lines.isEmpty ? empty : lines
    for untracked in ctx.paths(["ls-files", "-z", "-o", "--exclude-standard", "--"] + sources) {
      if let content = try? String(contentsOfFile: "\(ctx.root)/\(untracked)", encoding: .utf8) {
        changes += content.split(separator: "\n", omittingEmptySubsequences: false).map { ("+" + $0, untracked) }
      }
    }
    return changes
  }

  /// The checklist's text with a stage's status set, for the commands that print it
  func show(_ state: TaskState) {
    Log.write(state.show())
  }

  /// A release's next command, which its checklist and each change of a stage end with, as flow.sh names a ticket's
  /// step: nothing for a ticket, or once S12 completed and the run is reviewed
  func releaseNext() throws {
    guard kind == "release" else {
      return
    }

    let state = try load()
    let id = state.currentStage
    let status = state.stageStatus(id)
    let ended = ["completed", "skipped"].contains(status)
    guard ended == false || runLog().reviewed == false else {
      return
    }

    let version = name.replacing("release-", with: "")
    let what = id == "S11" ? "which runs validate-release first" : "on the developer's word that the release is out"
    let next = [
      "pending": "start \(id): task.sh stage \(id) active --release \(version)",
      "active": "complete \(id), \(what): task.sh stage \(id) completed --release \(version)",
    ]
    let review = "review the run (run-review skill): task.sh run-review --release \(version)"
    Log.write("Next: \(ended ? review : next[status] ?? "")")
  }

  /// What a command recorded, in one line. A ticket's task goes on with flow.sh, which prints the checklist once it
  /// advances the task, as task.sh status does
  func recorded(_ what: String, then next: String = "run flow.sh again") {
    Log.write(kind == "ticket" && next.isEmpty == false ? "\(what). Then \(next)." : "\(what).")
  }

  // MARK: Private

  /// A stage's status set through its gate, with what S4's completion reads of the worktree. `carried` is S4's result
  /// before flow.sh's own return, whose caller ran S4's setup check itself. The reason for no test it completed with
  /// holds on while no other Swift outside tests changed
  private func set(_ id: String, _ status: String, reason: String, noTests: String, carried: JSON? = nil) throws {
    try update { state in
      let completesS4 = state.isTicket && id == "S4" && status == "completed"
      if completesS4 {
        if carried == nil {
          try checkSetup()
        }
        state.found = try foundRisks(state)
      }
      let detected = state.found.keys.sorted()
      let untested = completesS4 ? try untestedSources(state) : []
      var noTests = noTests
      if let carried {
        let sources = carried["tests"]["sources"].elements.compactMap(\.string)
        let needed = untested.isEmpty == false && Set(untested).isSubset(of: sources)
        noTests = needed ? carried["tests"]["none"].string ?? "" : ""
      }
      let tree = state.isTicket && status == "completed" && (id == "S4" || id == "S5") ? try currentTree() : ""
      let hashes =
        state.isTicket && ((id == "S8" && status == "completed") || (id == "PR" && status == "active"))
        ? material(state) : []
      try state.setStage(
        id, status, reason: reason, designSha: designSha(state), detected: detected, head: headCommit(),
        material: hashes, tree: tree, untested: untested, noTests: noTests,
      )
    }
  }
}

// MARK: - TaskCommand

/// task.sh: a task's checklist, checks, candidate, findings and decisions, through the engine in TaskEngine.
/// Tests: Scripts/tests/test-task.sh, and the engine's own.
public enum TaskCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    // --release <version> before the command reads as it does after it
    let arguments = released(arguments)
    // Every command answers --help, with the risks a classification takes from .dev/config.json
    guard let command = arguments.first, asksUsage(arguments) == false else {
      let config = try? JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
      let risks = (config?["risks"].fields ?? [:]).sorted { $0.key < $1.key }.map { risk in
        "  \(risk.key)\(String(repeating: " ", count: max(12 - risk.key.count, 1)))\(risk.value["title"].string ?? "")"
      }
      throw Usage.show(
        usage + (risks.isEmpty ? "" : "\n\nRisks, for classify --risk <kind>:\n" + risks.joined(separator: "\n"))
      )
    }

    var rest = arguments.dropFirst()[...]
    var release = ""
    var model = ""
    var effort = ""
    var reason = ""
    var by = ""
    var noUIReason = ""
    var notePath = ""
    var noUI = false
    var noTests = false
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
      case _ where valued.contains(argument):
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
        case "--path":
          notePath = value
        default:
          by = value
        }

      case "--no-ui":
        noUI = true

      case "--no-tests":
        noTests = true

      case "--amend":
        amend = true

      case "--summary":
        summary = true

      case "--nothing-to-log":
        nothingToLog = true

      // -- ends the options, as in POSIX tools: what follows is text, as a note that starts with a dash
      case "--":
        positional += rest
        rest = []

      case _ where argument.hasPrefix("-"):
        throw Failure(
          "Unknown option: \(argument). A text that starts with a dash goes after --: task.sh note -- \"<text>\""
        )

      default:
        positional.append(argument)
      }
    }

    if logged.isEmpty == false || nothingToLog, command != "run-review" {
      throw Failure(
        "--logged and --nothing-to-log record the run's review: task.sh run-review --logged <note>, once for each note, or task.sh run-review --nothing-to-log --reason <what it looked at>"
      )
    }
    // A note after another's --logged would go unrecorded, and the review is recorded once
    if command == "run-review", let stray = positional.first {
      throw Failure(
        "Give each note its own --logged, which \(stray) lacks: task.sh run-review --logged <note> --logged <note>"
      )
    }
    // An unknown command is refused before the task's lock makes its file
    guard commands.contains(command) else {
      throw Failure(
        command.hasPrefix("-")
          ? "Give a command with its options: task.sh <command> [--release <version>] [options]. See: task.sh --help"
          : "Unknown command: \(command). See: task.sh --help"
      )
    }

    let task = try Task.current(release: release, ctx)
    // A command holds the task's lock from its load to its save. The checks, the candidate and a release's S11 take
    // it for each of their writes, since a step of theirs runs for minutes
    let long = ["check", "candidate", "captures"].contains(command) || command == "stage" && positional.first == "S11"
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
          "task.sh start starts a release's task: task.sh start --release <version> --model <id> [--effort <level>]. A ticket's starts with its ticket: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
        )
      }

      try task.show(task.start(model: model, effort: effort))
      try task.releaseNext()

    case "status":
      try task.show(task.load())
      try task.releaseNext()

    case "stage":
      // A stage is blocked only on a review's questions
      if positional.count >= 2, positional[1] == "blocked" {
        throw Failure(
          "A stage is blocked only on a review's questions, which review.sh records. Ask the developer anything else in the chat"
        )
      }
      guard positional.count >= 2, ["active", "completed", "skipped"].contains(positional[1]) else {
        throw Failure("Give a stage and its status: task.sh stage <id> <active|completed|skipped>")
      }

      let id = positional[0]
      let status = positional[1]
      // The merge, which completes S9 and S10, is recorded only by merged.sh, once it checks GitHub and origin/main
      if id == "S10" || (id == "S9" && status == "completed") {
        throw Failure(
          "The developer's merge completes S9 and S10, which only merged.sh records, once it checks the merge on GitHub and origin/main: ./Scripts/merged.sh"
        )
      }
      if status == "skipped", reason.isEmpty {
        throw Failure(
          "Give the developer's decision: task.sh stage \(id) skipped --reason <what they said>\(task.kind == "release" ? " --release <version>" : "")"
        )
      }
      if noTests, id != "S4" || status != "completed" || reason.isEmpty {
        throw Failure(
          "--no-tests completes S4, saying why the change needs no test: task.sh stage S4 completed --no-tests --reason <why>"
        )
      }
      // A release is validated before S11 completes, once nothing else keeps S11 from completing
      if id == "S11", status == "completed" {
        var trial = try task.load()
        try trial.setStage(id, status, reason: reason, designSha: "", detected: [], head: "", material: [])
        try task.step("validate-release", at: "S11")
      }
      try task.stage(id, status, reason: reason, noTests: noTests ? reason : "")
      task.recorded("\(id) \(status == "active" ? "is active" : status)\(reason.isEmpty ? "" : ": \(reason)")")
      // A release's run is reviewed once its last stage completes, from its record, which no worktree takes with it
      if task.kind == "release", id == "S12", status == "completed" {
        try task.reportRun(recordable: true)
      } else {
        try task.releaseNext()
      }

    case "classify" where amend:
      var state = try task.load()
      guard positional.isEmpty, risks.isEmpty, unchanged.isEmpty, reason.isEmpty == false else {
        throw Failure("Give the corrected reason alone: task.sh classify --amend --reason <why>")
      }

      try state.amendClassification(reason: reason)
      try task.save(state)
      task.recorded("The classification's reason is amended, keeping the one it replaces")

    case "classify":
      var state = try task.load()
      guard let kindGiven = positional.first, ["routine", "design"].contains(kindGiven), reason.isEmpty == false else {
        throw Failure(
          "Classify the task and say why: task.sh classify <routine|design> [--risk <kind>]... --reason <why>"
        )
      }

      state.found = state.isTicket ? try task.foundRisks(state) : [:]
      // The classification reads the ticket's note as it is now, at S1
      _ = try task.takeTicketChange(&state, by: "classify", reason: reason)
      try state.classify(
        as: kindGiven, risks: risks, unchanged: unchanged, reason: reason, detected: state.found.keys.sorted(),
      )
      try task.save(state)
      let what = risks.isEmpty ? kindGiven : "\(kindGiven), for \(risks.joined(separator: ", "))"
      task.recorded("S1 completed: \(what)\(kindGiven == "routine" ? ", so S2 and S3 are skipped" : "")")

    case "design":
      var state = try task.load()
      // From the folder the script runs in, as the other scripts read a file
      guard let given = positional.first.map(ctx.absolute), FileManager.default.fileExists(atPath: given) else {
        throw Failure("Give the design's file: task.sh design <file>")
      }

      try FlowCommand.refuseUntracked(given, as: "The design's file", ctx)
      // The path as given, which the checklist shows: Foundation's other readings drop a leading /private
      let file = URL(fileURLWithPath: given).standardized.path
      let version = state.json["designs"].elements.count + 1
      // The copy is what the reviewer reads, so a later edit to the file can't change a reviewed design
      let copy = "\(task.directory)/designs/v\(version).md"
      guard let sha = Shell.sha256(of: file) else {
        throw Failure("Give the design's file: task.sh design <file>")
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
        throw Failure("Give the risk and what the developer approved, and where: task.sh approve <risk> --reason <why>")
      }

      try state.approve(risk: risk, reason: reason, designSha: task.designSha(state))
      try task.save(state)
      task.recorded("The developer's approval of \(risk) is recorded, for design v\(state.design["version"].int ?? 0)")

    case "back":
      var state = try task.load()
      guard let id = positional.first, reason.isEmpty == false else {
        throw Failure("Give the stage and why: task.sh back <id> --reason <why>")
      }

      if by.isEmpty == false, by != "developer" || fixes.isEmpty == false {
        throw Failure(
          "Only the developer directs a change, and it fixes no finding, since the reviewer rechecks a fix: task.sh back <id> --by developer --reason <what they said>"
        )
      }
      let before = state
      try state.back(to: id, reason: reason, fixes: fixes, by: by)
      // A return to classify or design the task again takes the ticket's note as it is now
      if ["S1", "S2"].contains(id) {
        _ = try task.takeTicketChange(&state, by: "back \(id)", reason: reason)
      }
      try task.holdPR(before)
      try task.save(state)
      // A second request of the developer's at the stage the first returned to moved no stage
      if state.json["stages"] == before.json["stages"] {
        task.recorded(
          "The developer's request is recorded with the one before it, for the candidate under way", then: "",
        )
        return
      }
      // Every finding the return fixes: those that need action, with the Low ones named
      let fixed =
        state.isTicket && ["S7", "S8", "PR"].contains(id) == false
        ? try state.addressed(named: fixes).compactMap { $0["id"].string } : fixes
      let fixing = fixed.isEmpty ? "" : ", fixing \(fixed.joined(separator: ", "))"
      task.recorded("Back at \(id)\(fixing): its results and every later stage's are invalidated")
      if let kept = state.keptCoverage {
        Log.info(
          "The task still holds a coverage for the next recheck: \(kept). Give another when it isn't this fix's: flow.sh --coverage <targeted|full> --reason <why>"
        )
      } else if by.isEmpty, state.json["pr"] != .null, ["S4", "S5", "S6"].contains(id) {
        Log.info(
          "A fix of a PR review's findings takes a targeted recheck, where the flow's own is full: flow.sh --coverage targeted --reason <why>"
        )
      }

    case "ticket":
      var state = try task.load()
      guard notePath.isEmpty == false else {
        throw Failure(
          "Point the task at its ticket's note, moved or renamed in the vault: task.sh ticket --path <note>"
        )
      }
      guard state.ticket.isEmpty == false else {
        throw Failure("This task has no ticket")
      }

      // A note moved or renamed in the vault: the task and its reviews read it at its new path
      let note = ctx.absolute(notePath)
      guard FileManager.default.isReadableFile(atPath: note) else {
        throw Failure("No note is at \(note)")
      }

      state.moveTicket(to: note)
      try task.keepContext([note])
      try task.save(state)
      task.recorded("The ticket's note is now \(note)")

    case "check":
      // One runner per worktree, as review.sh: a check run beside flow.sh's S5 would write to its log
      try FlowCommand.lock(ctx, as: "task.sh check")
      _ = try task.check(positional, state: task.load())
      task.recorded("The checks' results are recorded")

    case "candidate":
      var state = try task.load()
      if task.headCommit() == "dirty" {
        throw Failure("Commit the changes first: the candidate is a commit")
      }
      if noUI, reason.isEmpty, noUIReason.isEmpty {
        throw Failure("Say why nothing a screen shows changed: task.sh candidate --no-ui --reason <why>")
      }
      if noUI == false, noUIReason.isEmpty == false {
        throw Failure(
          "--no-ui-reason says what keeps the screen the same for a candidate without UI: task.sh candidate --no-ui --reason <why> --no-ui-reason <what>"
        )
      }
      // A candidate is of a branch that merges cleanly into origin/main as it is now
      try ctx.requireMergeable()
      guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
        throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
      }

      let commit = ctx.headCommit ?? ""
      let tree = ctx.git(["rev-parse", "HEAD^{tree}"]) ?? ""
      // The gates pass before any of the candidate's files is written
      try state.requireCandidate(commit: commit, tree: tree)
      // Recorded on the state as it is now, holding the task's lock until it's saved
      try task.lock()
      state = try task.load()
      let id = state.json["candidates"].elements.count + 1
      let dir = "\(task.directory)/candidates/\(id)"
      // The reviewer reads a copy, written before S6 completes, and review.sh checks it still has the hash recorded
      // here, so no later commit changes what it reviews
      try? FileManager.default.removeItem(atPath: dir)
      try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      let diff = ctx.gitOutput(["diff", "--no-ext-diff", base, commit], errorOutput: .discard).stdout
      try diff.write(toFile: "\(dir)/changes.diff", atomically: true, encoding: .utf8)
      let diffSha = Shell.sha256(of: "\(dir)/changes.diff") ?? "missing"
      try state.recordCandidate(
        id: id, commit: commit, base: base, tree: tree, diff: "\(dir)/changes.diff", diffSha: diffSha, noUI: noUI,
        reason: reason.isEmpty ? noUIReason : reason, detected: noUI ? task.detectedUI(state) : [],
        override: noUIReason,
      )
      try task.save(state)
      task.unlock()
      task.recorded(
        "Candidate \(id) recorded: \(commit.prefix(7)), \(noUI ? "without UI" : "whose captures follow its code review")"
      )
      task.idle()

    case "captures":
      var state = try task.load()
      // The gates that don't read the captures pass before any of their copies is written
      try state.requireCaptures()
      try task.lock()
      state = try task.load()
      let candidate = state.lastCandidate
      let id = candidate["id"].int ?? 0
      let commit = candidate["commit"].string ?? ""
      let base = candidate["base"].string ?? ""
      let evidenceDir = "\(task.directory)/evidence"
      let dir = "\(task.directory)/candidates/\(id)/evidence"
      // Only captures of the candidate's source count, from evidence.sh: of exactly its tree, or of an earlier one
      // whose changes since touch none of the sources they name. Exploratory ones stay behind, and so do the ones the
      // session dropped, which the candidate records for the reviewer.
      var captures: [JSON] = []
      var dropped: [JSON] = []
      if let manifest = try? JSON.read(file: URL(fileURLWithPath: "\(evidenceDir)/evidence.json")) {
        let shown = manifest.elements.filter {
          EvidenceCommand.shows($0, tree: candidate["tree"].string ?? "", ctx: ctx)
        }
        captures = shown.filter { $0["dropped"] == .null }
        dropped = shown.filter { $0["dropped"] != .null }
      }
      if captures.isEmpty {
        throw Failure(
          "No UI capture shows \(commit.prefix(7)). Take this commit's previews and screenshots, and keep them: evidence.sh add <preview|simulator> <image>... --caption <what it shows>. If nothing a screen shows changed, the candidate is recorded again without UI: task.sh back S6 --reason <why>, then task.sh candidate --no-ui --reason <why>"
        )
      }
      // The reviewer reads copies, and review.sh and S8 check they still have the hashes recorded here, so no later
      // capture changes what it reviews
      try? FileManager.default.removeItem(atPath: dir)
      try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      let copied = try captures.map { capture -> JSON in
        let file = capture["file"].string ?? ""
        let copy = "\(dir)/\(file)"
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
      try state.recordCaptures(copied, previewed: previewed, dropped: dropped)
      try task.save(state)
      task.unlock()
      task.recorded(
        "Candidate \(id)'s captures are recorded: \(copied.count) capture(s)",
        then: "run flow.sh again, which has its UI reviewed",
      )
      task.idle()

    case "decide":
      var state = try task.load()
      let id = positional.first ?? ""
      let decision = id == "round" ? id : (positional.count > 1 ? positional[1] : "")
      let isFinding =
        id.range(of: #"^F[0-9]+$"#, options: .regularExpression) != nil && ["accept", "reject"].contains(decision)
      guard isFinding || id == "round", reason.isEmpty == false else {
        throw Failure(
          "Record what the developer decided: task.sh decide <id> <accept|reject> --reason <what they said>, reject for a finding that is wrong and accept for one that is right but not fixed here, or task.sh decide round --reason <what they said>"
        )
      }

      try state.decide(id, kind: decision, reason: reason)
      try task.save(state)
      task.recorded(
        id == "round"
          ? "Another round of fixes is recorded, on the developer's word"
          : "The developer's decision on \(id) is recorded: \(decision)"
      )

    case "answer":
      var state = try task.load()
      guard positional.count == 1, let review = Int(positional[0]), reason.isEmpty == false else {
        throw Failure(
          "Record the developer's answer to a review's questions: task.sh answer <review id> --reason <what they said>"
        )
      }

      let id = try state.answer(review: review, reason: reason)
      try task.save(state)
      try task.stage(id, "active", reason: "")
      task.recorded("The developer's answer to review \(review) is recorded, and \(id) is active again")

    case "switch":
      var state = try task.load()
      if model.isEmpty || reason.isEmpty {
        throw Failure(
          "Give the new settings and what the developer asked: task.sh switch --model <id> [--effort <level>] --reason <what the developer asked>\(task.kind == "release" ? "" : ". The session's own read of an effort the task started without is flow.sh --effort <level>")"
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
      // Internal, for the flow command
      let state = try task.load()
      let next = try task.next(state)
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
        throw Failure(
          "Say what the run's review looked at: task.sh run-review --nothing-to-log --reason <what it looked at>"
        )
      }
      let notes = logged.map(ctx.absolute)
      if let missing = notes.first(where: { FileManager.default.isReadableFile(atPath: $0) == false }) {
        throw Failure(
          "No ticket note can be read at \(missing): --logged names the note each logged finding was written to"
        )
      }
      // Each by the file it names, however its path is spelled
      let files = notes.map(WorktreeCommand.physical)
      if let again = notes.indices.first(where: { files[..<$0].contains(files[$0]) }) {
        throw Failure("\(notes[again]) is given twice: --logged names each note once")
      }
      let own = try task.load().ticket
      if own.isEmpty == false, files.contains(WorktreeCommand.physical(ctx.absolute(own))) {
        throw Failure(
          "\(own) is the task's own ticket, which merged.sh marks done: --logged names the notes the run's review wrote"
        )
      }
      try task.log { try $0.review(logged: notes, nothing: nothingToLog ? reason : "", at: Shell.now()) }
      Log.success("The run's review is recorded: \(task.runLog().outcome)")

    default:
      break
    }
  }

  // MARK: Internal

  /// The commands task.sh takes, each a case of run's
  static let commands: Set = [
    "start", "status", "stage", "classify", "design", "approve", "back", "ticket", "check", "candidate", "captures",
    "decide", "answer", "switch", "next", "path", "reviewer", "timings", "note", "run-review",
  ]

  /// The options that take a value
  static let valued: Set = [
    "--by", "--effort", "--fix", "--logged", "--logic-unchanged", "--model", "--no-ui-reason", "--path", "--reason",
    "--release", "--risk",
  ]

  static let usage = """
    Usage: task.sh <command> [--release <version>] [options]

    This worktree's task, or with --release <version> a release's S11–S12, saved in .dev/tasks/, which git ignores.
    Each command's rules are in Docs/development-process.md's Task progress.

    Commands:
      start --release <version> --model <id>    Start a release's task; a ticket's starts with flow.sh start
        --effort <level>                        The session's effort, when it can read it; or else Claude Code's CLAUDE_EFFORT
      status                                    Show the checklist
      classify <routine|design> --reason <why>  Complete S1: a design task goes through S2–S3, a routine one skips them
        --risk <kind>                           Each risk the task has, of those below
        --logic-unchanged <kind>                Each risk whose paths the changes touch without changing their logic
      classify --amend --reason <why>           Correct the classification's reason while S4 is active
      design <file>                             Record the design's next version: while S2 is active, and its revision after S3 until S4 completes
      approve <risk> --reason <what the developer approved, and where>  Record the developer's approval of the design
      stage <id> <active|completed> [--reason <why>]  Set a stage's status, in order
      stage S7 skipped --reason <what they said>  Skip the independent review, on the developer's decision
      stage S12 skipped --release <version> --reason <what they said>  Skip a release's S12, on their word that it isn't deployed
        --no-tests --reason <why>               Complete S4 with no test, saying why the change needs none
      back <id> --reason <why>                  Return to an earlier stage, invalidating the later results
        --fix <id>                              Each Low finding the fix addresses too
        --by developer --reason <what they said>  To S4, S5 or S6, for a change the developer asked for on the PR, exactly as asked
      ticket --path <note>                      Point the task at its note, moved or renamed in the vault
      check [<name>]...                         Run S5's checks on this commit, or the ones named
      candidate                                 Complete S6: record this commit as the review candidate, whose captures follow its code review
        --no-ui --reason <why>                  Nothing a screen shows changed
        --no-ui-reason <what>                   What keeps every screen the same, when the changes match ui.detect
      captures                                  Record the candidate's captures, once its code review is answered, for its UI review
      decide <id> <accept|reject> --reason <what they said>  Record the developer's decision on a finding: reject when it's wrong, accept when it's right but not fixed here
      decide round --reason <what they said>    Record the developer granting a round of fixes past the two allowed
      answer <review id> --reason <what they said>  Record the developer's answer to a review's questions
      switch --model <id> [--effort <level>] --reason <why>  Record at once a change of the session's model or effort: the developer's, or after a usage limit
      timings                                   Show where the task's time went
        --summary                               In one line
      note [--] "<what happened>"               Note at once what broke, needed a workaround or showed a skill gap, for the run's review
      run-review                                List the run's notes and anomalies; a release's after its S12, completed or skipped
        --logged <note>                         Record the run's review: each ticket it logged
        --nothing-to-log --reason <what it looked at>  Record the run's review: nothing to log
      path                                      Print where the task's state is saved
      reviewer                                  Print the reviewer the saved settings choose

    Options:
      --release <version>  A release's task, in the main checkout
      --                   End the options: what follows is text, as a note that starts with a dash
      -h, --help           Show this help message
    """

  /// A call's arguments with each leading --release <version> right after the command, where it reads as it does
  /// before it, among the options a -- ends
  static func released(_ arguments: [String]) -> [String] {
    var lead = 0
    while lead + 2 < arguments.count, arguments[lead] == "--release" {
      lead += 2
    }
    return lead == 0 ? arguments : [arguments[lead]] + arguments[..<lead] + arguments[(lead + 1)...]
  }

  /// Whether a call only asks for the usage: -h or --help where the parser reads an option, before the -- that ends
  /// them. An option's value isn't one, nor a word after a note's first, which is its text: the parser refuses that
  /// one, naming --
  static func asksUsage(_ arguments: [String]) -> Bool {
    var words = 0
    var value = false
    for argument in arguments.prefix(while: { $0 != "--" }) {
      if value {
        value = false
      } else if argument == "-h" || argument == "--help" {
        return arguments.first != "note" || words < 2
      } else {
        value = valued.contains(argument)
        words += argument.hasPrefix("-") ? 0 : 1
      }
    }
    return false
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
  public func next(_ state: TaskState) throws -> JSON {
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
      designSha: designSha(state), head: head, tree: head == "dirty" ? "" : currentTree(), changed: changed,
      tests: changed.filter(project.isTest),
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
