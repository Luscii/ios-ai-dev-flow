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
          ? "No task is saved for \(name). Start it with: dev task start --release <version> --model <id> [--effort <level>]"
          : "No task is saved for \(name). Start it with: dev flow start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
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
    let changes = try changes(state)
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

    let changes = try changes(state, outside: ["Scripts/", ".dev/"]) as NSString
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
  /// tree, which S4 records and S5 compares with it. In the framework's own checkout, S4's completion runs the
  /// changelog's and the pages' gates, with the session's reasons for none (`changelog`, `pages`), which it records.
  /// A release's S11 is validated on a commit, which the checkout still holds, with no changes, once its step ran
  public func stage(
    _ id: String, _ status: String, reason: String = "", noTests: String = "", sharedPR: String = "",
    validated: String = "", changelog: String = "", pages: String = "",
  ) throws {
    // S4's rules read the changes since the branch left main as it is now, fetched before the state's lock
    if id == "S4", status == "completed" {
      ctx.fetchMain()
    }
    try update { state in
      let head = headCommit()
      if validated.isEmpty == false, head != validated {
        throw Failure(
          "The main checkout moved from \(validated.prefix(7)) to \(head == "dirty" ? "changes no commit holds" : String(head.prefix(7))) while validate-release ran, so S11 validated neither as the release ships it: complete S11 again, which validates what it holds then"
        )
      }
      let completesS4 = state.isTicket && id == "S4" && status == "completed"
      if completesS4 {
        try checkSetup("The worktree")
      }
      let detected = completesS4 ? try detectedRisks(state) : []
      let untested = completesS4 ? try untestedSources(state) : []
      let changed = completesS4 ? ChangedFiles(ctx)?.changedPaths() ?? [] : []
      let tree = state.isTicket && status == "completed" && (id == "S4" || id == "S5") ? try currentTree() : ""
      if completesS4, ctx.isFramework {
        try requireChanges(tree: tree, changelog: changelog, pages: pages)
      }
      let hashes =
        state.isTicket && ((id == "S8" && status == "completed") || (id == "PR" && status == "active"))
        ? material(state) : []
      try state.setStage(
        id, status, reason: reason, designSha: designSha(state), detected: detected, head: head,
        material: hashes, tree: tree, untested: untested, noTests: noTests, changed: changed, sharedPR: sharedPR,
        changelog: changelog, pages: pages,
      )
    }
  }

  /// Runs the checks named, or every configured one, on the commit the worktree holds, recording each result
  /// with that commit and its log, for S5. Fails on the first check that doesn't pass, and in a project before
  /// any runs on a commit install would change.
  public func check(_ names: [String], state initial: TaskState) throws -> TaskState {
    var state = initial
    if headCommit() == "dirty" {
      throw Failure("Commit the changes first: checks run on a commit, so the candidate is exactly what they checked")
    }
    try checkSetup("The commit")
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
      // DEV_FLOW_CHECK tells the command, and what it runs, that it runs as this check, whose output only its log shows
      let marked = ctx.with(["DEV_FLOW_CHECK": name]).environment
      let code = Shell.logged(runCommand, in: ctx.root, environment: marked, to: log)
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

  /// Runs the step a stage needs, as the task's config gives it, and records it on the state as it is once the step
  /// ran: a command's outcome and log, or a skip and its reason. A config with no such step, which a start refuses,
  /// is one a task started on before every step had to be given: it runs nothing, recorded as a skip, so the merge
  /// it follows still finishes (the developer, 2026-11-18)
  public func step(_ name: String, at stage: String) throws {
    try step(name, at: stage, state: load())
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

    let entry = Steps.entry("idle", in: state.config)
    switch entry {
    case .command(let command):
      let log = "\(directory)/steps/\(state.json["steps"].elements.count + 1)-idle.log"
      Log.step("idle: \(command). The log is in \(ctx.relative(log)).")
      let started = Shell.now()
      let limit = Double(ctx.environment["DEV_FLOW_IDLE_TIMEOUT"] ?? "") ?? 120
      let (code, timedOut) = Steps.run(command, environment: ctx.environment, log: log, limit: limit, ctx: ctx)
      // One stopped at its limit failed, whatever it exited with: a command that handles the TERM can exit with 0
      let failed = timedOut || code != 0
      let why = timedOut ? "ran past its limit of \(Int(limit)) seconds" : "exited with \(code)"
      try? update {
        $0.recordStep(
          name: "idle", stage: $0.currentStage, source: "config", command: command, reason: failed ? why : nil,
          status: failed ? "failed" : "passed", exit: code, log: log, started: started,
        )
      }
      if failed {
        Log.write(Steps.tail(log))
        Log.warning("idle \(why), and nothing waits on it. Its log: \(ctx.relative(log))")
      }

    case .malformed:
      Log.warning(Steps.fix("idle", entry))

    case .absent,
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

  /// The changelog's and the pages' gates on S4's tree, read as the commit it would be, so a release that changes.sh
  /// gathered before its commit is told as one. The commit is a snapshot no ref names, with HEAD as its parent
  func requireChanges(tree: String, changelog: String, pages: String) throws {
    let identity = ["-c", "user.name=dev-flow", "-c", "user.email=dev-flow@localhost"]
    let commit = ctx.isDirty ? ctx.git(identity + ["commit-tree", tree, "-p", "HEAD", "-m", "S4's snapshot"]) : "HEAD"
    guard let commit, let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("S4's snapshot can't be read against origin/main, so its changelog gates can't run: see git status")
    }

    try ChangesCommand.requireEntry(branch: branch ?? "", base: base, commit: commit, reason: changelog, ctx: ctx)
    try ChangesCommand.requirePages(branch: branch ?? "", base: base, commit: commit, reason: pages, ctx: ctx)
  }

  /// step(_:at:), or for a worktree with no saved task, as a refused start leaves, the step of the config HEAD
  /// commits, whatever the working copy holds, recorded nowhere
  func step(_ name: String, at stage: String, state: TaskState?) throws {
    guard let config = state?.config ?? committedConfig() else {
      throw Failure("HEAD commits no \(Project.configFile) that parses, so its \(name) step can't run")
    }

    let entry = Steps.entry(name, in: config)
    if case .malformed = entry {
      throw Failure(Steps.fix(name, entry))
    }
    guard case .command(let command) = entry else {
      let reason =
        if case .skipped(let reason) = entry {
          reason
        } else {
          "this task's config, from before every step had to be given, has none"
        }
      try state.map { _ in
        try update {
          $0.recordStep(
            name: name, stage: stage, source: "skip", command: nil, reason: reason, status: "skipped", exit: nil,
            log: nil, started: nil,
          )
        }
      }
      Log.info("\(name) skipped: \(reason)")
      return
    }

    let log = "\(directory)/steps/\((state?.json["steps"].elements.count ?? 0) + 1)-\(name).log"
    Log.step("\(name) at \(stage): \(command). The log is in \(ctx.relative(log)).")
    let started = Shell.now()
    let code = Steps.run(command, environment: ctx.environment, log: log, ctx: ctx)
    try state.map { _ in
      try update {
        $0.recordStep(
          name: name, stage: stage, source: "config", command: command, reason: nil,
          status: code == 0 ? "passed" : "failed", exit: code, log: log, started: started,
        )
      }
    }
    guard code == 0 else {
      Log.write(Steps.tail(log))
      throw Failure("\(name) at \(stage) exited with \(code). Its log: \(ctx.relative(log))")
    }

    Log.success("\(name) passed")
  }

  /// Marks the task's PR a draft before a return invalidates what it shows, so GitHub refuses its merge until
  /// publish.sh marks it ready with the next candidate. `before` is the state the return started from. A PR may show
  /// a candidate once a publish started, which saves the PR stage's start before it changes anything on GitHub, and
  /// a return since then left the PR a draft. So nothing is called for a task already back, whose last of the two is
  /// a return, or with no PR recorded. The stage's status doesn't tell them apart: a return to the PR stage leaves it
  /// active too. Called after the engine took the return and before its state is saved, under the task's lock, which
  /// publish.sh holds too while it marks a PR ready. Throws when GitHub can't be reached, or the PR is merged or
  /// closed, so the return is refused. An open PR GitHub answers for and doesn't mark, as on a plan without draft
  /// PRs, stays ready: the return goes on, and warns that it can merge until the next publish (the developer,
  /// 2026-11-18)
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
      let state = ctx.capture(
        ["gh", "pr", "view", "\(number)", "--json", "state", "--jq", ".state"], errorOutput: .discard,
      )
      switch state.succeeded ? state.text : "" {
      case "OPEN":
        Log.warning(
          "GitHub didn't mark PR #\(number) a draft: \(held.text). It takes none here, so the PR stays ready, and can merge at what the task went back from until the next dev publish: tell the developer not to merge it before then"
        )
        return

      case "MERGED":
        throw Failure(
          "PR #\(number) is merged, so the task has nothing to go back to: review the run, then record the merge with ./Scripts/dev merged"
        )

      case "CLOSED":
        throw Failure(
          "PR #\(number) is closed, so dev publish has no PR to show the next candidate on, and the task stays where it is: ask the developer whether to reopen it, then run this again"
        )

      default:
        throw Failure(
          "GitHub couldn't be reached to mark PR #\(number) a draft, so it still shows ready at the candidate this return would invalidate, and the task stays where it is: \(held.text). Run this again once GitHub answers."
        )
      }
    }

    Log.info("PR #\(number) is a draft until the next dev publish, so it can't merge at what the task went back from")
  }

  /// At S4's completion and S5: a config every reader takes for the defaults, or one a ticket's or a release's start
  /// refuses, which would refuse every later start, the one of its fix included, and a setup other than what install
  /// writes, from a project's config and framework or from the framework's own sources, or the next worktree's
  /// install would put the difference in another ticket's PR. It reads the files the worktree holds, which S4 names
  /// as the worktree, since they may hold changes no commit does, and S5 as the commit its checks run on
  func checkSetup(_ checked: String) throws {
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
        "\(checked) doesn't hold what install writes from its config and framework:\n"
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
      // A release's task is read by its version, which each command names
      let command = kind == "release" ? "dev task run-review --release <version>" : "dev task run-review"
      Log.write(
        "Record it once reviewed: \(command) --logged <ticket note>, once for each note, or \(command) --nothing-to-log --reason <what it looked at>"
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
      throw Failure("\(name) already started on \(created), and keeps its saved settings. See: dev task status")
    }
    if model.isEmpty {
      throw Failure(
        "Give the session's exact model, and its effort when the session can read it: \(kind == "release" ? "dev task start --release <version>" : "dev flow start") --model <id> [--effort <level>] …. Claude in the desktop app reads both from get_session self, and Codex from its config. Never guess them from a settings file."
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
        "\(error). It's HEAD's \(Project.configFile), which every start reads, so no task can start to fix it: ask the developer to fix it on a branch they push themselves, since the pre-push hook passes only publish's pushes, and to merge its PR. Then start again"
      )
      gates.developer = true
    }
    if let refusal = Setup.mainOptionsProblem(ctx) {
      gates.problems.append("\(refusal), then start again")
      gates.developer = true
    }
    // Nothing shows the session's CLI runs the guardrails unless its hook stamped this start, so it's the developer's
    if hooked == false, noHook.isEmpty {
      gates.problems.append(
        "No agents' hook saw this start. Run it again by its script's absolute path, \(ctx.root)/Scripts/\(kind == "release" ? "dev task start --release" : "dev flow start") …, with its options as plain words, not from a script or bash -c. If that's refused too, ask the developer: Codex runs the hook once they trust it with /hooks, and a CLI without hooks takes --no-hook --reason <what the developer said>"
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
  /// reviewed gates its own task. An uncommitted edit is warned of, unless `warn` is false, and left in the worktree for
  /// the ticket's work
  func startConfig(warn: Bool = true) throws -> JSON {
    let config = try loadConfig()
    guard let head = committedConfig(), head != config else {
      return config
    }
    guard warn else {
      return head
    }

    Log.warning(
      "\(Project.configFile) has an edit HEAD doesn't commit, which a task doesn't take, so this one starts on HEAD's. Commit the edit as the ticket's work, and it reaches the tasks started after it merges"
    )
    return head
  }

  /// The configuration HEAD commits, or nil when it commits none that parses
  func committedConfig() -> JSON? {
    let committed = ctx.gitOutput(["show", "HEAD:./\(Project.configFile)"])
    return committed.succeeded ? try? JSONDecoder().decode(JSON.self, from: Data(committed.stdout.utf8)) : nil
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
    try afterMergeStep(at: "S10")
  }

  /// The project's after-merge step, the cleanup before the worktree goes, by a merge at S10 or an abandon at the
  /// task's stage: once at that stage, so a rerun runs it again only when it failed, and a merge after an abandon that
  /// stopped short of the removal still cleans up what the task built since. With no stage, for a worktree with no
  /// saved task, it runs from HEAD's config every time, as nothing records it. A step that fails keeps what it did
  func afterMergeStep(at stage: String?) throws {
    guard let stage else {
      return try step("after-merge", at: "the abandon", state: nil)
    }

    if try load().json["steps"].elements.contains(where: {
      $0["name"] == "after-merge" && $0["stage"] == .string(stage) && $0["status"] != "failed"
    }) {
      return
    }
    try step("after-merge", at: stage)
  }

  /// The changes since origin/main as a pattern of the configuration reads them, outside tests as S4's rule tells
  /// them by the task's config: the paths changed, untracked ones included, and the lines changed in Swift sources,
  /// each with its + or -, all outside the folders given, each a path from the root that ends in /. A moved or
  /// renamed file is its old path's deletion and its new one's addition, every line included
  func changes(_ state: TaskState, outside folders: [String] = []) throws -> String {
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    // Pathspecs that only exclude leave out their folders from everything, as no pathspec would list it
    let excluded = folders.map { ":(exclude)\($0)" }
    let project = Project(json: state.config)
    let changed = ctx.paths(["diff", "--name-only", "-z", "--no-renames", base, "--"] + excluded)
      .filter { CountedFiles.isTest($0, project: project) == false }
    let untracked = ctx.paths(["ls-files", "-z", "-o", "--exclude-standard", "--"] + excluded)
      .filter { CountedFiles.isTest($0, project: project) == false }
    var changes = changed.joined(separator: "\n") + "\n" + untracked.joined(separator: "\n") + "\n"
    let sources = changed.filter { $0.hasSuffix(".swift") }.map { ":(literal)\($0)" }
    let diff = sources.isEmpty ? "" : ctx.git(["diff", "--no-ext-diff", "--no-renames", base, "--"] + sources) ?? ""
    // The changed lines, without the headers that name each file's two sides, quoted for a path git quotes
    let headers = ["+++ b/", "--- a/", "+++ \"b/", "--- \"a/", "+++ /dev/null", "--- /dev/null"]
    changes +=
      diff.split(separator: "\n")
      .filter { line in
        (line.hasPrefix("+") || line.hasPrefix("-")) && headers.contains { line.hasPrefix($0) } == false
      }
      .joined(separator: "\n") + "\n"
    for untracked in untracked where untracked.hasSuffix(".swift") {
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
  func recorded(_ what: String, then next: String = "run dev flow again") {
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
        case "--no-changelog-reason":
          noChangelogReason = value
        case "--no-pages-reason":
          noPagesReason = value
        case "--shared-pr":
          sharedPR = value
        default:
          notePath = value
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

      // -- ends the options, as in POSIX tools: what follows is text, as a note that starts with a dash
      case "--":
        positional += rest
        rest = []

      case _ where argument.hasPrefix("-"):
        throw Failure(
          "Unknown option: \(argument). A text that starts with a dash goes after --: dev task note -- \"<text>\""
        )

      default:
        positional.append(argument)
      }
    }

    if noHook, command != "start" || reason.isEmpty {
      throw Failure(
        "--no-hook starts a task, saying why no agents' hook sees the start: dev task start --no-hook --reason <what the developer said>"
      )
    }
    if logged.isEmpty == false || nothingToLog, command != "run-review" {
      throw Failure(
        "--logged and --nothing-to-log record the run's review: dev task run-review [--release <version>] --logged <note>, once for each note, or dev task run-review [--release <version>] --nothing-to-log --reason <what it looked at>"
      )
    }
    // The changelog's and the pages' escapes complete S4 in the framework's checkout, which records them for the
    // candidate's gates
    for (flag, given) in [("--no-changelog-reason", noChangelogReason), ("--no-pages-reason", noPagesReason)]
    where given.isEmpty == false {
      guard command == "stage", positional.starts(with: ["S4", "completed"]) else {
        throw Failure(
          "\(flag) completes S4, which records it for the candidate: dev task stage S4 completed \(flag) <why>"
        )
      }
      guard ctx.isFramework else {
        throw Failure("\(flag) is for a branch of dev-flow-work's own checkout, which keeps changelog files and pages")
      }
    }
    // A note after another's --logged would go unrecorded, and the review is recorded once
    if command == "run-review", let stray = positional.first {
      throw Failure(
        "Give each note its own --logged, which \(stray) lacks: dev task run-review [--release <version>] --logged <note> --logged <note>"
      )
    }
    let task = try Task.current(release: release, ctx)
    // A command holds the task's lock from its load to its save. The checks, the candidate, a release's S11 and an
    // abandon take it for each of their writes, since a step of theirs runs for minutes
    let long =
      ["check", "candidate", "abandon"].contains(command) || command == "stage" && positional.first == "S11"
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
          "dev task start starts a release's task: dev task start --release <version> --model <id> [--effort <level>]. A ticket's starts with its ticket: dev flow start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>"
        )
      }

      // The framework's own release is a chore's task, which merged.sh tags, as AGENTS.md says
      if ctx.isFramework {
        throw Failure(
          "dev-flow-work's release starts as a chore, not a release's task: ./Scripts/dev wt new chore/release-<x-y-z>, then ./Scripts/dev flow start --no-ticket --context <a file giving the version>, as its AGENTS.md says"
        )
      }
      // The effort the session's CLI gives in its shell, as flow.sh start reads it
      let effort = effort.isEmpty ? Agents.effort(ctx: ctx) ?? "" : effort
      try task.show(task.start(model: model, effort: effort, call: ["task"] + arguments, noHook: noHook ? reason : ""))

    case "status":
      try task.show(task.load())

    case "stage":
      // A stage is blocked only on a review's questions: a question asked in the chat is a wait
      if positional.count >= 2, positional[1] == "blocked" {
        throw Failure(
          "A stage is blocked only on a review's questions. To wait on the developer's answer in the chat: dev task wait start --reason <what's asked>, and dev task wait end once they answer"
        )
      }
      guard positional.count >= 2, ["active", "completed", "skipped"].contains(positional[1]) else {
        throw Failure("Give a stage and its status: dev task stage <id> <active|completed|skipped>")
      }

      let id = positional[0]
      let status = positional[1]
      // The merge, which completes S9 and S10, is recorded only by merged.sh, once it checks GitHub and origin/main
      if id == "S10" || (id == "S9" && status == "completed") {
        throw Failure(
          "The developer's merge completes S9 and S10, which only dev merged records, once it checks the merge on GitHub and origin/main: ./Scripts/dev merged"
        )
      }
      if status == "skipped", reason.isEmpty {
        throw Failure(
          "Give the developer's decision: dev task stage \(id) skipped --reason <the developer's words>"
        )
      }
      if noTests, id != "S4" || status != "completed" || reason.isEmpty {
        throw Failure(
          "--no-tests completes S4, saying why the change needs no test: dev task stage S4 completed --no-tests --reason <why>"
        )
      }
      if sharedPR.isEmpty == false, id != "S4" || status != "completed" {
        throw Failure(
          "--shared-pr completes S4, saying why a risk's own PR shares other paths: dev task stage S4 completed --shared-pr <why>"
        )
      }

      // A release is validated before S11 completes, once nothing else keeps S11 from completing, on the commit the
      // main checkout holds before the step runs, which S11 records only if the checkout holds it still
      let validated = id == "S11" && status == "completed" ? task.headCommit() : ""
      if validated.isEmpty == false {
        var trial = try task.load()
        try trial.setStage(id, status, reason: reason, designSha: "", detected: [], head: validated, material: [])
        try task.step("validate-release", at: "S11")
      }
      try task.stage(
        id, status, reason: reason, noTests: noTests ? reason : "", sharedPR: sharedPR, validated: validated,
        changelog: noChangelogReason, pages: noPagesReason,
      )
      task.recorded("\(id) \(status == "active" ? "is active" : status)\(reason.isEmpty ? "" : ": \(reason)")")
      // A release's run is reviewed once its last stage completes, from its record, which no worktree takes with it
      if task.kind == "release", id == "S12", status == "completed" {
        try task.reportRun(recordable: true)
      }

    case "classify" where amend:
      var state = try task.load()
      guard positional.isEmpty, risks.isEmpty, unchanged.isEmpty, reason.isEmpty == false else {
        throw Failure(
          "--amend corrects the classification's reason alone: dev task classify --amend --reason <why>. To change the classification or its risks, classify again: dev task back S1 --reason <why>"
        )
      }

      try state.amendClassification(reason: reason)
      try task.save(state)
      task.recorded("The classification's reason is amended, keeping the one it replaces")

    case "wait":
      var state = try task.load()
      let wasWaiting = state.json["waiting"] != .null
      try state.wait(positional.first ?? "", reason: reason)
      try task.save(state)
      let waiting = state.json["waiting"] != .null
      let what = waiting ? "is recorded" : wasWaiting ? "ended" : "ended already, with the command that recorded it"
      task.recorded("The wait on the developer's answer \(what)", then: waiting ? "ask them" : "")

    case "classify":
      var state = try task.load()
      guard let kindGiven = positional.first, ["routine", "design"].contains(kindGiven), reason.isEmpty == false else {
        throw Failure(
          "Classify the task and say why: dev task classify <routine|design> [--risk <kind>]... --reason <why>"
        )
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
        throw Failure("Give the design's file: dev task design <file>")
      }

      let file = URL(fileURLWithPath: given).standardizedFileURL.resolvingSymlinksInPath().path
      guard ctx.isUntracked(file) == false else {
        throw Failure(
          "The design's \(file) is in the worktree, which git neither tracks nor ignores, so it would go into the PR: keep it outside the worktree, as in the session's scratchpad"
        )
      }

      let version = state.json["designs"].elements.count + 1
      // The copy is what the reviewer reads, so a later edit to the file can't change a reviewed design
      let copy = "\(task.directory)/designs/v\(version).md"
      guard let sha = Shell.sha256(of: file) else {
        throw Failure("Give the design's file: dev task design <file>")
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
        throw Failure(
          "Give the risk and the developer's words: dev task approve <risk> --reason <the developer's words>"
        )
      }

      try state.approve(risk: risk, reason: reason, designSha: task.designSha(state))
      try task.save(state)
      task.recorded("The developer's approval of \(risk) is recorded, for design v\(state.design["version"].int ?? 0)")

    case "back":
      var state = try task.load()
      guard let id = positional.first, reason.isEmpty == false else {
        throw Failure("Give the stage and why: dev task back <id> --reason <why>")
      }

      let before = state
      try state.back(to: id, reason: reason, fixes: fixes, by: "")
      // A return to classify or design the task again takes the ticket's note as it is now
      if ["S1", "S2"].contains(id) {
        _ = try task.takeTicketChange(&state, by: "back \(id)", reason: reason)
      }
      try task.holdPR(before)
      try task.save(state)
      let fixing = fixes.isEmpty ? "" : ", fixing \(fixes.joined(separator: ", "))"
      task.recorded("Back at \(id)\(fixing): its results and every later stage's are invalidated")

    case "ticket":
      var state = try task.load()
      guard reason.isEmpty == false else {
        throw Failure(
          "Say why the change keeps the task's scope: dev task ticket --reason <why>, or why the note moved: dev task ticket --path <note> --reason <why>"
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
      guard task.ticketScope(state) != nil else {
        throw Failure("No note is at \(path)")
      }
      guard try task.takeTicketChange(&state, by: "dev task ticket", reason: reason) else {
        throw Failure("The ticket's note is as the task recorded it")
      }

      // After S7's review, the task goes back to it, so the reviewer reads the change before the PR
      let reviewed = state.stageStatus("S7") == "completed"
      if reviewed {
        let why = "The ticket's note changed after the review, which reads it: \(reason)"
        let before = state
        do {
          try state.back(to: "S7", reason: why, fixes: [], by: "")
        } catch {
          try state.setStage(
            "S7", "active", reason: why, designSha: task.designSha(state), detected: [], head: task.headCommit(),
            material: task.material(state),
          )
        }
        // After the catch, which takes the engine's refusal of the return, not GitHub's of the draft
        try task.holdPR(before)
      }
      try task.save(state)
      task.recorded(
        "The ticket's change is taken\(reviewed ? ", and S7 is active again, so the reviewer reads it" : "")"
      )

    case "check":
      // One runner per worktree, as review.sh: a check run beside flow.sh's S5 would write to its log
      try FlowCommand.lock(ctx, as: "dev task check")
      _ = try task.check(positional, state: task.load())
      task.recorded("The checks' results are recorded")

    case "candidate":
      var state = try task.load()
      if task.headCommit() == "dirty" {
        throw Failure("Commit the changes first: the candidate is a commit")
      }
      if noUI, reason.isEmpty, noUIReason.isEmpty {
        throw Failure("Say why nothing a screen shows changed: dev task candidate --no-ui --reason <why>")
      }
      if noUI == false, noUIReason.isEmpty == false {
        throw Failure(
          "--no-ui-reason says what keeps the screen the same for a candidate without UI: dev task candidate --no-ui --reason <why> --no-ui-reason <what>"
        )
      }
      if noPreview, noUI || reason.isEmpty {
        throw Failure(
          "--no-preview is for a visual candidate, and says why its previews can't show the change: dev task candidate --no-preview --reason <why>"
        )
      }
      // A candidate is of a branch that merges cleanly into origin/main as it is now
      try ctx.requireMergeable()
      guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
        throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
      }

      // In the framework's own checkout, the branch has its changelog entry, which waits in Changes/ for the
      // release, and changes the pages that describe the flow, or S4 recorded why not, which the gates read again
      // here, as origin/main may have moved. Their fixes and escapes are S4's, so a refusal names the return first
      let s4 = try state.stage("S4")
      let noChangelogReason = s4["changelog"]["reason"].string ?? ""
      let noPagesReason = s4["pages"]["reason"].string ?? ""
      if ctx.isFramework {
        let branch = task.branch ?? ""
        do {
          try ChangesCommand.requireEntry(
            branch: branch, base: base, commit: "HEAD", reason: noChangelogReason, ctx: ctx,
          )
          try ChangesCommand.requirePages(branch: branch, base: base, commit: "HEAD", reason: noPagesReason, ctx: ctx)
        } catch let failure as Failure {
          throw Failure(
            "S4's changelog gates, which the candidate runs again, refuse it. Return to S4 first, dev task back S4 --reason <why>, then: \(failure.message)"
          )
        }
      }

      let commit = ctx.headCommit ?? ""
      let tree = ctx.git(["rev-parse", "HEAD^{tree}"]) ?? ""
      let evidenceDir = "\(task.directory)/evidence"
      // The gates that don't read the captures pass before any of the candidate's files is written
      try state.requireCandidate(commit: commit, tree: tree)
      // Recorded on the state as it is now, holding the task's lock until it's saved
      try task.lock()
      state = try task.load()
      let id = state.json["candidates"].elements.count + 1
      let dir = "\(task.directory)/candidates/\(id)"
      // Only captures of this commit's source count, from evidence.sh: of exactly its tree, or of an earlier
      // one whose changes since touch none of the sources they name. Exploratory ones stay behind, and so do the
      // ones the session dropped, which the candidate records for the reviewer.
      var captures: [JSON] = []
      var dropped: [JSON] = []
      if let manifest = try? JSON.read(file: URL(fileURLWithPath: "\(evidenceDir)/evidence.json")) {
        let shown = manifest.elements.filter { EvidenceCommand.shows($0, tree: tree, ctx: ctx) }
        captures = shown.filter { $0["dropped"] == .null }
        dropped = shown.filter { $0["dropped"] != .null }
      }
      // A capture kept of this source shows a screen, which a candidate without UI would hide from the reviewer
      if noUI, captures.isEmpty == false {
        let ids = captures.lazy.map { "\($0["id"].int ?? 0)" }.joined(separator: ", ")
        throw Failure(
          "Capture \(ids) of this commit's source is kept, so a screen may show the change: record a visual candidate, dev task candidate, or drop each capture the candidate shouldn't have, dev evidence drop <id>... --reason <why>"
        )
      }
      if noUI == false, captures.isEmpty {
        throw Failure(
          "No UI capture shows \(commit.prefix(7)). Take this commit's previews and screenshots, and keep them: dev evidence add <preview|simulator> <image>... --caption <what it shows>. If nothing a screen shows changed: dev task candidate --no-ui --reason <why>"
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
        noUI: noUI, reason: reason.isEmpty ? noUIReason : reason,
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
          "Record what the developer decided: dev task decide <id> <accept|reject|extend> --reason <the developer's words>, dev task decide extend --reason <the developer's words> for a fix beyond the ticket that no finding names, or dev task decide round --reason <the developer's words>"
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
          "Record the developer's answer to a review's questions: dev task answer <review id> --reason <the developer's words>"
        )
      }

      let id = try state.answer(review: review, reason: reason)
      try task.save(state)
      try task.stage(id, "active", reason: "")
      task.recorded("The developer's answer to review \(review) is recorded, and \(id) is active again")

    case "abandon":
      try Abandon.run(task, reason: reason, ctx)

    case "switch":
      var state = try task.load()
      if model.isEmpty || reason.isEmpty {
        throw Failure(
          "Give the new settings and what the developer asked: dev task switch --model <id> [--effort <level>] --reason <what the developer asked>. The session's own read of an effort the task started without is dev flow --effort <level>"
        )
      }
      // The start's gates on the session's model and its reviewer, so a switch saves only what can go on
      let problems = [
        StartGates.familyProblem(model: model, config: state.config, ctx: ctx),
        StartGates.reviewProblem(model: model, config: state.config, ctx: ctx),
      ]
      .compactMap(\.self)
      if problems.isEmpty == false {
        throw Failure("Nothing was switched:\n" + problems.lazy.map { "- \($0)" }.joined(separator: "\n"))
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
          "Say what the run's review looked at: dev task run-review --nothing-to-log --reason <what it looked at>"
        )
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
      throw Failure("Unknown command: \(command). See: dev task --help")
    }
  }

  // MARK: Internal

  /// The options that take a value, which the agents' hook reads a call's words by too (DevelopersWords)
  static let valued: Set = [
    "--effort", "--fix", "--logged", "--logic-unchanged", "--model", "--no-changelog-reason",
    "--no-pages-reason", "--no-ui-reason", "--path", "--reason", "--release", "--risk", "--shared-pr",
  ]

  static let usage = """
    Usage: dev task <command> [--release <version>] [options]

    This worktree's task, or with --release <version> a release's S11–S12, saved in .dev/tasks/, which git ignores.
    Each command's rules are in Docs/development-process.md's Task progress.

    Commands:
      start --release <version> --model <id>    Start a release's task; a ticket's starts with dev flow start
        --effort <level>                        The session's effort, when it can read it
        --no-hook --reason <what the developer said>  Why no agents' hook saw the start: a CLI without hooks, or Codex before it's trusted
      status                                    Show the checklist
      classify <routine|design> --reason <why>  Complete S1: a design task goes through S2–S3, a routine one skips them
        --risk <kind>                           Each risk the task has, of those below
        --logic-unchanged <kind>                Each risk whose paths the changes touch without changing their logic
      classify --amend --reason <why>           Correct the classification's reason while S4 is active
      design <file>                             Record the design's next version, while S2 is active
      approve <risk> --reason <the developer's words>  Record the developer's approval of the design
      stage <id> <active|completed> [--reason <why>]  Set a stage's status, in order
      stage S7 skipped --reason <the developer's words>  Skip the independent review, on the developer's decision
      stage S12 completed --reason <the developer's words>  Complete a release's deploy and watch, on the developer's word
        --no-tests --reason <why>               Complete S4 with no test, saying why the change needs none
        --shared-pr <why>                       Complete S4 with paths a risk's own PR leaves out, saying why they land together
        --no-changelog-reason <why>             Complete S4 with no Changes/ entry of the branch's, in dev-flow-work's own checkout
        --no-pages-reason <why>                 Complete S4 with neither README.md nor the flow page changed, in dev-flow-work's own checkout
      back <id> --reason <why>                  Return to an earlier stage, invalidating the later results
        --fix <id>                              Each Low finding the fix addresses too
      ticket --reason <why the change keeps the task's scope>  Take a change of the ticket's note that dev flow stopped on
      ticket --path <note> --reason <why>       Point the task at its note, moved or renamed in the vault
      check [<name>]...                         Run S5's checks on this commit, or the ones named
      candidate                                 Complete S6: record this commit as the review candidate
        --no-ui --reason <why>                  Nothing a screen shows changed
        --no-ui-reason <what>                   What keeps every screen the same, when the changes match ui.detect
        --no-preview --reason <why>             Why a visual candidate's previews can't show the change
      decide <id> <accept|reject|extend> --reason <the developer's words>  Record the developer's decision on a finding
      decide extend --reason <the developer's words>  Record the developer's word on a fix beyond the ticket that no finding names
      decide round --reason <the developer's words>  Record the developer granting a round of fixes past the two allowed
      answer <review id> --reason <the developer's words>  Record the developer's answer to a review's questions
      abandon --reason <the developer's words>  Drop the task on the developer's word: its after-merge step runs, its worktree and local branch go, and their words stay on its ticket
      wait start --reason <what's asked>        Record asking the developer in the chat
      wait end                                  Record that they answered
      switch --model <id> [--effort <level>] --reason <why>  Record at once a change of the session's model or effort: the developer's, or after a usage limit
      timings                                   Show where the task's time went
        --summary                               In one line
      note [--] "<what happened>"               Note at once what broke or needed a workaround, or what a skill should have told you, for the run's review
      run-review                                List the run's notes and anomalies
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
  /// before it, among the options a -- ends. The agents' hook reads a call through it too (DevelopersWords), so both
  /// read the same command
  static func released(_ arguments: [String]) -> [String] {
    var lead = 0
    while lead + 2 < arguments.count, arguments[lead] == "--release" {
      lead += 2
    }
    return lead == 0 ? arguments : [arguments[lead]] + arguments[..<lead] + arguments[(lead + 1)...]
  }

  /// Whether a call only asks for the usage: -h or --help among its options, which a -- ends. The agents' hook reads
  /// a call through it too (DevelopersWords), so a call it takes for the usage is one task.sh runs nothing of
  static func asksUsage(_ arguments: [String]) -> Bool {
    arguments.prefix { $0 != "--" }.contains { $0 == "-h" || $0 == "--help" }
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
      uncounted: changed.filter { CountedFiles.isCounted($0, project: project) == false },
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
