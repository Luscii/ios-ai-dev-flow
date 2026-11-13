import Foundation
import TaskEngine

// MARK: - ReviewCommand

/// review.sh: the reviewer's review of this task, with the settings the task saved: an architecture review of
/// its design, or a code review of its candidate. The reviewer runs locally, through this computer's review
/// command for its family (Agents): codex exec or claude -p, read-only, or a project's script, in this worktree,
/// and reads a handoff: the task, its checklist, and copies of each context file. Exit 0 means only that the
/// reviewer answered. Tests: Scripts/tests/test-review.sh
public enum ReviewCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    // Every review's kind answers -h and --help too, as task.sh's commands do
    guard let command = arguments.first, arguments.contains("-h") == false, arguments.contains("--help") == false else {
      throw Usage.show(usage)
    }

    var rest = arguments.dropFirst()[...]
    var reviewID: Int?
    if command == "resume" {
      guard let given = rest.popFirst(), given.isEmpty == false, given.allSatisfy(\.isNumber), let id = Int(given)
      else {
        throw Failure("Give the review to resume: review.sh resume <review id>")
      }

      reviewID = id
    } else if command != "architecture", command != "code" {
      throw Failure("Unknown review: \(command). See: review.sh --help")
    }
    var context: [String] = []
    var coverage = ""
    var why = ""
    while let argument = rest.popFirst() {
      switch argument {
      case "--coverage",
        "--reason":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        if argument == "--coverage" {
          coverage = value
        } else {
          why = value
        }

      case "--context":
        guard let value = rest.popFirst() else {
          throw Failure("--context needs a file: none given")
        }

        // From the folder the script runs in, as flow.sh, evidence.sh and publish.sh read theirs
        guard ctx.fileExists(ctx.absolute(value)) else {
          throw Failure("--context needs a file's path: no file is at \(ctx.absolute(value))")
        }

        context.append(ctx.absolute(value))

      default:
        throw Failure("Unknown option: \(argument)")
      }
    }
    // A review run as its own command holds the worktree's lock, as flow.sh's does, so no two review one candidate
    try FlowCommand.lock(ctx, as: "review.sh")
    var review = try Review(
      ctx: ctx, command: command, reviewID: reviewID, context: context, coverage: coverage, why: why,
    )
    throw try Exit(review.perform())
  }

  // MARK: Internal

  /// How many lines of the reviewer's answer come back to the session. The rest stays in the run's file.
  static let outputLines = 200

  static let usage = """
    Usage: review.sh <architecture|code> [--context <file>]... [--coverage <targeted|full> --reason <why>]
           review.sh resume <review id> [--context <file>]... [--coverage <targeted|full> --reason <why>]

    Starts the reviewer that this worktree's task saved, through the review command it saved for its
    family, in this worktree, and waits for its answer. The reviewer reads a handoff with the task, its
    checklist, and copies of the context the task saved, its ticket included, and of each --context file:
    the spec, decisions, earlier findings. It changes nothing.
    A code review covers the candidate that task.sh candidate recorded, while S7 is active, and the
    worktree has to hold exactly that commit.
    resume continues an interrupted review in the reviewer's own session, or rechecks it after fixes. It holds
    the worktree's lock, as flow.sh does, unless flow.sh runs it.
    A code review of a fix says what it covers, and why: targeted rechecks the earlier findings and the
    changes since the last candidate reviewed, for a limited fix, and full reviews the whole candidate again.

    Exits 0 when the reviewer answered, which doesn't mean the review passed: read its findings.
    Exits 2 when it needs something from the developer or the session, 130 when interrupted, and 1 on failure.

    Options:
      -h, --help    Show this help message
    """
}

// MARK: - Review

/// One run of a review: its preparation, the reviewer's run, and how it ended
struct Review {
  // MARK: Lifecycle

  init(ctx: Context, command: String, reviewID given: Int?, context: [String], coverage: String, why: String) throws {
    self.ctx = ctx
    task = try Task.current(ctx)
    var state = try task.load()
    // The task's saved settings choose the reviewer, not the shell this runs in
    reviewer = try state.savedReviewer()
    session = state.json["session"]
    let owner = session["family"].string
    if let other = Agents.running(state.config, ctx: ctx).first(where: { $0.family != owner }) {
      throw Failure(
        "\(other.variable) is set, so the \(other.family) family's CLI runs this session, but a \(session["model"].string ?? "") session owns this task. If the developer moved it, record that first: task.sh switch --model <id> --effort <level> --reason <why>"
      )
    }
    model = reviewer["model"].string ?? ""
    effort = reviewer["effort"].string ?? ""
    // The command the task saved at its start, or the built-in its family had for a task started before 2.1.0
    let family = reviewer["family"].string ?? ""
    guard let saved = state.json["reviewCommand"].string ?? Agents.builtIn[family]?.review else {
      throw Failure(
        "No command reviews as \(model) on this computer: set \(Agents.key("REVIEW", family))=<command> in \(ctx.vaultFile)"
      )
    }

    if let why = Agents.unavailable(saved, ctx: ctx) {
      throw Failure("\(why), so no \(model) review can run")
    }
    cli = saved

    var type = command
    var record = JSON.null
    if let given {
      record = state.review(given)
      guard record != .null else {
        throw Failure("This task has no review \(given)")
      }

      type = record["type"].string ?? ""
    }
    self.type = type
    // An architecture review examines the design S2 recorded last, while S3 is active, and returns its
    // findings in the shape of architecture-review.schema.json
    if type == "architecture" {
      design = state.design
      guard design != .null, state.stageStatus("S3") == "active" else {
        throw Failure(
          "An architecture review runs while S3 is active, on the design S2 recorded. See: task.sh design <file>"
        )
      }
    } else {
      design = .null
    }
    // A code review examines the candidate S6 recorded last, while S7 is active, in a worktree that holds
    // exactly that commit, and returns its findings in the shape of code-review.schema.json
    var coverage = coverage
    var why = why
    if type == "code" {
      let candidate = state.lastCandidate
      candidateRecord = candidate
      uiApplies = candidate["ui"]["applies"].bool ?? false
      guard candidate != .null, state.stageStatus("S7") == "active",
        (try? state.stage("S6"))?["candidate"] == candidate["commit"]
      else {
        throw Failure("A code review runs while S7 is active, on the candidate S6 recorded. See: task.sh candidate")
      }

      if ctx.headCommit != candidate["commit"].string || ctx.isDirty {
        throw Failure(
          "The worktree isn't candidate \(candidate["id"].int ?? 0) (\((candidate["commit"].string ?? "").prefix(7))) anymore, so the review wouldn't cover it. Check the change from S5 and record a new candidate: task.sh back S5 --reason <why>"
        )
      }
      // A fix is a new candidate, and the session decides how much of it the review covers
      let last = state.json["reviewed"].elements.last
      // A change of the ticket's note after this candidate's review has it rechecked, as a fix would be
      let ticketChanged = state.json["ticketPending"] != .null
      let earlier = state.json["candidates"].elements.first {
        $0["id"] == last && (last != candidate["id"] || ticketChanged)
      }
      reviewed = earlier ?? .null
      if reviewed != .null, ["targeted", "full"].contains(coverage) == false || why.isEmpty {
        throw Failure(
          "Candidate \(reviewed["id"].int ?? 0) was reviewed before this one. Say what the review covers, and why: --coverage targeted for a limited fix, or full when its impact is broader, --reason <why>"
        )
      }
      if reviewed == .null {
        coverage = ""
        why = ""
      }
    } else {
      candidateRecord = .null
      uiApplies = false
      reviewed = .null
      if coverage.isEmpty == false || why.isEmpty == false {
        throw Failure("--coverage and --reason belong to a code review, which rechecks an earlier candidate")
      }
    }
    self.coverage = coverage
    self.why = why
    // Every review gets the task's saved context, the ticket included, and any file given now, however it's run
    let savedContext =
      state.json["context"].elements.compactMap(\.string)
      + [state.ticket ?? ""].filter { $0.isEmpty == false }
    let named = context.map { $0.hasPrefix("/") ? $0 : "\(ctx.root)/\($0)" }
    var seen = Set<String>()
    let all = (savedContext + named).filter { seen.insert($0).inserted }
    // A file gone from its path is read from the copy the task kept when it was added
    for gone in all where ctx.fileExists(gone) == false {
      guard ctx.fileExists(task.contextCopy(gone)) else {
        throw Failure(
          "The task's context \(gone) is gone, so the reviewer wouldn't read it: restore it. A ticket's note moved or renamed in the vault is pointed at with task.sh ticket --path <note> --reason <why>"
        )
      }

      Log.warning(
        "The task's context \(gone) is gone, so the review reads the copy the task kept when it was added: \(ctx.relative(task.contextCopy(gone)))"
      )
    }
    self.context = all
    if given == nil, all.isEmpty {
      throw Failure(
        "Give the reviewer the ticket, with its acceptance criteria, and the decisions so far: --context <file>"
      )
    }

    if let given {
      resuming = true
      reviewID = given
      guard record["reviewer"] == reviewer else {
        throw Failure(
          "The task's reviewer changed since review \(given). Start a new review: review.sh \(record["type"].string ?? "")"
        )
      }

      // A session continues only in the command that started it
      guard record["cli"].string == cli else {
        throw Failure(
          "The review command changed since review \(given), from \(record["cli"].string ?? "") to \(cli). Start a new review: review.sh \(type)"
        )
      }
      guard let ref = record["session"].string, ref.isEmpty == false else {
        throw Failure(
          "Review \(given) never started a reviewer session to resume. Start a new review: review.sh \(type)"
        )
      }

      sessionRef = ref
    } else {
      resuming = false
      let id = state.reviews.count + 1
      // Claude takes a session id up front, so even an interrupted review can be resumed. Codex names its
      // session once it starts.
      let ref = cli == "claude" ? UUID().uuidString.lowercased() : ""
      let reviewerRecord = reviewer
      let tool = cli
      reviewID = id
      sessionRef = ref
      try task.update {
        $0.startReview(id: id, type: type, reviewer: reviewerRecord, cli: tool, session: ref.isEmpty ? nil : ref)
      }
      state = try task.load()
    }

    directory = "\(task.directory)/reviews/\(reviewID)"
    run = state.review(reviewID)["runs"].elements.count + 1
    let previous = state.review(reviewID)["runs"].elements.last ?? .null
    failure = previous["status"] == "failed" ? previous["reason"].string ?? "" : ""
    outPath = "\(directory)/run-\(run).out"
    logPath = "\(directory)/run-\(run).log"
    resultPath = "\(directory)/run-\(run).md"
    commit = ctx.headCommit ?? ""
    dirty = ctx.isDirty
  }

  // MARK: Internal

  let ctx: Context
  let task: Task
  let type: String
  let reviewID: Int
  let resuming: Bool
  let context: [String]
  let coverage: String
  let why: String
  let reviewer: JSON
  let session: JSON
  let cli: String
  let model: String
  let effort: String
  let design: JSON
  let candidateRecord: JSON
  let uiApplies: Bool
  let reviewed: JSON
  let sessionRef: String
  let directory: String
  let run: Int
  /// Why the review's last run failed, or empty
  let failure: String
  let outPath: String
  let logPath: String
  let resultPath: String
  let commit: String
  let dirty: Bool
  var designCopy = ""

  /// A fresh environment, as in a new terminal, so the reviewer never inherits the owning session's: HOME, PATH,
  /// USER, LOGNAME, SHELL, TMPDIR and LANG, and each variable DEV_FLOW_REVIEWER_ENV in the main checkout's .dev/.env
  /// names, by spaces or commas, with its value in this shell. The listing of Codex's MCP servers and doctor's
  /// sign-in checks run in it too, so they see the configuration the reviewer will
  static func environment(_ ctx: Context) -> [String: String] {
    let user = ctx.environment["USER"] ?? ctx.capture(["id", "-un"]).text
    var environment = [
      "HOME": ctx.home, "PATH": ctx.environment["PATH"] ?? "", "USER": user,
      "LOGNAME": ctx.environment["LOGNAME"] ?? user,
      "SHELL": ctx.environment["SHELL"] ?? "/bin/zsh", "TMPDIR": ctx.environment["TMPDIR"] ?? "/tmp",
      "LANG": ctx.environment["LANG"] ?? "en_US.UTF-8",
    ]
    // A name this shell doesn't set adds nothing, and keeps a default
    for name in (ctx.setting("DEV_FLOW_REVIEWER_ENV") ?? "").split(whereSeparator: { $0 == " " || $0 == "," }) {
      environment[String(name)] = ctx.environment[String(name)] ?? environment[String(name)]
    }
    return environment
  }

  /// Whether the answer is the review's result, in its schema's shape
  /// How long a reviewer's run may take, 30 minutes, which DEV_FLOW_REVIEW_TIMEOUT gives in seconds for the suites
  static func timeout(_ ctx: Context) -> TimeInterval {
    Double(ctx.environment["DEV_FLOW_REVIEW_TIMEOUT"] ?? "") ?? 30 * 60
  }

  /// The time limit in words
  static func limit(_ ctx: Context) -> String {
    let seconds = Int(timeout(ctx))
    return seconds % 60 == 0 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
  }

  /// Whether a Claude run's model is the one asked for: its whole id, or the id with the date suffix earlier
  /// models report for one given without it, as claude-sonnet-4-5-20250929 for claude-sonnet-4-5. An id that only
  /// starts with it, as claude-opus-5-5 does with claude-opus-5, is another model
  static func ran(on id: String, as model: String) -> Bool {
    id == model || id.hasPrefix(model) && id.dropFirst(model.count).wholeMatch(of: /-\d{8}/) != nil
  }

  /// The review, from the handoff to the reviewer's answer and what it decides; returns the exit code
  mutating func perform() throws -> Int32 {
    try FileManager.default.createDirectory(atPath: "\(directory)/context", withIntermediateDirectories: true)
    if design != .null {
      designCopy = "\(directory)/design-v\(design["version"].int ?? 0).md"
      try? FileManager.default.removeItem(atPath: designCopy)
      try FileManager.default.copyItem(atPath: design["copy"].string ?? "", toPath: designCopy)
      if Shell.sha256(of: designCopy) != design["sha"].string {
        throw Failure(
          "The saved copy of design v\(design["version"].int ?? 0) isn't what was recorded. Record the design again from S2."
        )
      }
    }
    // A newer copy of a file replaces the one an earlier run read. Each copy's name starts with a hash of the file's
    // path, so two files of one name keep a copy each
    for file in context {
      let source = file.hasPrefix("/") ? file : "\(ctx.root)/\(file)"
      let copy =
        "\(directory)/context/\(Shell.sha256(of: Data(source.utf8)).prefix(8))-\((file as NSString).lastPathComponent)"
      try? FileManager.default.removeItem(atPath: copy)
      try FileManager.default.copyItem(
        atPath: ctx.fileExists(source) ? source : task.contextCopy(source), toPath: copy,
      )
    }
    var since = ""
    if coverage.isEmpty == false {
      since = "\(directory)/since-candidate-\(reviewed["id"].int ?? 0).diff"
      let from = reviewed["commit"].string ?? ""
      let to = candidateRecord["commit"].string ?? ""
      // On the paths the two candidates' own diffs touch, so what a merge with origin/main brought isn't the fix
      let own = task.ownPaths([reviewed, candidateRecord])
      let diff = ctx.gitOutput(["diff", "--no-ext-diff", from, to, "--"] + own, errorOutput: .terminal)
      guard diff.succeeded else {
        throw Failure(
          "Couldn't diff candidate \(reviewed["id"].int ?? 0) (\(from.prefix(7))) and this one, so the reviewer can't see what changed since"
        )
      }

      try diff.stdout.write(toFile: since, atomically: true, encoding: .utf8)
    }
    let handoff = "\(directory)/handoff.md"
    let ticket = try writeHandoff(to: handoff, since: since)

    // The answer's shape, written beside the handoff for the reviewer's tool to read
    let schema = "\(directory)/\(type)-review.schema.json"
    try ReviewSchemas.text(for: type).write(toFile: schema, atomically: true, encoding: .utf8)
    let cleanEnvironment = Review.environment(ctx)
    let arguments: [String]
    do {
      arguments = try reviewerArguments(handoff: handoff, schema: schema, environment: cleanEnvironment)
    } catch {
      // A failure preparing the reviewer, as Codex's MCP listing timing out, is this run's, recorded failed so the
      // next flow.sh retries it
      try task.update {
        $0.startRun(
          reviewID: reviewID, run: run, candidate: commit, design: design, handoff: handoff, result: resultPath,
          log: logPath, coverage: .null,
        )
      }
      return finish("failed", (error as? Failure)?.message ?? "\(error)", 1)
    }

    // A code review starts only from exactly the candidate: its commit, its tree, and the material S6 wrote,
    // so a change made while the handoff was written can't become the baseline the review is checked against
    let recordedMaterial = [candidateRecord["diffSha"]] + candidateRecord["ui"]["captures"].elements.map { $0["sha"] }
    let recorded = recordedMaterial.compactMap(\.string)
    let before = fingerprint()
    if candidateRecord != .null {
      let expected =
        "\(candidateRecord["commit"].string ?? "") \(candidateRecord["commit"].string ?? "") \(candidateRecord["tree"].string ?? "")"
      if before != expected {
        throw Failure(
          "The worktree changed from candidate \(candidateRecord["id"].int ?? 0) while the review was prepared. Check the change from S5: task.sh back S5 --reason <why>"
        )
      }
      if material() != recorded {
        throw Failure(
          "Candidate \(candidateRecord["id"].int ?? 0)'s diff or captures aren't what S6 recorded. Record the candidate again: task.sh back S6 --reason <why>"
        )
      }
    }
    let coverageRecord: JSON = coverage.isEmpty ? .null : ["scope": .string(coverage), "reason": .string(why)]
    try task.update {
      $0.startRun(
        reviewID: reviewID, run: run, candidate: commit, design: design, handoff: handoff, result: resultPath,
        log: logPath,
        coverage: coverageRecord,
      )
      $0.recordRunTicket(reviewID: reviewID, run: run, revision: ticket)
    }

    Log.step(
      "Asking \(cli) for the \(type) review, as \(model) at \(effort) (review \(reviewID), run \(run)). The log is in \(ctx.relative(logPath))."
    )
    FileManager.default.createFile(atPath: outPath, contents: nil)
    FileManager.default.createFile(atPath: logPath, contents: nil)
    guard let out = FileHandle(forWritingAtPath: outPath), let log = FileHandle(forWritingAtPath: logPath) else {
      throw Failure("Couldn't write \(ctx.relative(outPath))")
    }

    let review = self
    let cleanup = Interrupts.shared.push {
      _ = review.finish("interrupted", "It stopped before answering.", 130)
    }
    let (code, timedOut) = Shell.stream(
      arguments, in: ctx.root, environment: cleanEnvironment, output: out, errorOutput: log,
      input: FileHandle.nullDevice, timeout: Self.timeout(ctx),
    )
    try? out.close()
    try? log.close()
    Interrupts.shared.pop(cleanup)

    let answer = readAnswer()
    if cli == "claude" {
      let text: String =
        if answer != .null, answer["structured_output"] != .null {
          TaskCommand.compact(answer["structured_output"])
        } else {
          answer["result"].string ?? ""
        }
      try? text.write(toFile: resultPath, atomically: true, encoding: .utf8)
    }
    let resultSize = (try? FileManager.default.attributesOfItem(atPath: resultPath))?[.size] as? Int ?? 0
    if fingerprint() != before {
      return finish("failed", "It changed the worktree, which only the owning session may do. See git status.", 1)
    }
    if timedOut {
      return finish(
        "failed", "It timed out after \(Self.limit(ctx)), and was stopped. The next flow.sh retries it.", 1,
        stopped: true,
      )
    }
    if code != 0 {
      return finish("failed", "\(cli) exited with \(code)\(lastError().map { ": \($0)" } ?? ".")", 1)
    }
    if cli == "claude", answer["is_error"].bool != false {
      return finish("failed", "claude reported an error.", 1)
    }
    if cli == "claude" {
      let models = answer["modelUsage"].fields.keys.sorted()
      if models.contains(where: { Self.ran(on: $0, as: model) }) == false {
        return finish("failed", "It didn't run on \(model): \(models.joined(separator: ", ")).", 1)
      }
    }
    if resultSize == 0 {
      return finish("failed", "It gave no answer.", 1)
    }
    if design != .null, Shell.sha256(of: designCopy) != design["sha"].string {
      return finish(
        "failed", "The design it read changed during the review, so its answer covers no recorded design.", 1,
      )
    }
    if candidateRecord != .null {
      if (try? task.load().lastCandidate) != candidateRecord {
        return finish(
          "failed", "Another candidate was recorded during the review, so its answer covers no current candidate.", 1,
        )
      }
      if material() != recorded {
        return finish(
          "failed",
          "The candidate's diff or captures changed during the review, so its answer covers no recorded candidate.", 1,
        )
      }
    }
    // Exactly one result: of several, the first alone would be recorded, and a later one's findings lost
    guard let result = try? JSON.read(file: URL(fileURLWithPath: resultPath)), isValid(result) else {
      return finish(
        "failed",
        "Its answer isn't the \(type) review's result: findings with a severity, location, evidence, expected behavior, and remedy, and questions.",
        1, refused: true,
      )
    }

    try result.text().write(toFile: resultPath, atomically: true, encoding: .utf8)
    let questions = result["questions"].elements.compactMap(\.string).joined(separator: " ")
    var denied = ""
    if cli == "claude" {
      denied = Set(answer["permission_denials"].elements.compactMap { $0["tool_name"].string }).sorted().joined(
        separator: ", "
      )
    }
    let refused = denied.isEmpty ? "" : " It was refused: \(denied)."

    // The architecture result decides S3: a Critical or High finding sends the design back to S2, questions
    // block the task for the developer, a Medium finding is the session's to revise unless they accept its risk, and
    // otherwise the session completes S3
    if type == "architecture" {
      let findings = result["findings"].elements
      let outcome =
        findings.contains { $0["severity"].isIn("Critical", "High") }
        ? "changes-required" : (questions.isEmpty == false ? "needs-input" : "accepted")
      let medium = findings.count(where: { $0["severity"].string == "Medium" })
      // A refused answer, as one of a design recorded again since, fails its run, as a code review's does
      do {
        try task.update {
          try $0.recordArchitectureReview(
            reviewID: reviewID, run: run, design: design, outcome: outcome, medium: medium,
          )
        }
      } catch let error as TaskError {
        return finish("failed", error.message, 1, refused: true)
      }
      let version = "design v\(design["version"].int ?? 0)"
      switch outcome {
      case "needs-input":
        try ask(at: "S3", questions)
        return finish(
          "needs-input", "It has questions only the developer can answer, so S3 is blocked until they're answered.", 2,
        )

      case "changes-required":
        try task.back(to: "S2", reason: "Architecture review \(reviewID) sent \(version) back")
        if questions.isEmpty == false {
          try ask(at: "S2", questions)
          return finish(
            "needs-input",
            "It sent \(version) back with blocking findings, and asks the developer questions, so S2 is blocked until they're answered: then revise the design.",
            2,
          )
        }
        // Past the rounds the developer allows, the next revision is theirs to grant
        if let cap = try task.load().designCap {
          return finish(
            "needs-input",
            "It sent \(version) back with blocking findings. \(cap), so the developer decides: another round, task.sh decide round --reason <what the developer decided>.\(refused)",
            2,
          )
        }
        return finish(
          "answered",
          "It sent \(version) back with blocking findings, so the task is at S2 again: revise the design, record it, and have it reviewed again before S4.\(refused)",
          0,
        )

      default:
        let next =
          medium > 0
          ? "Revise it for its Medium findings: task.sh back S2 --reason <why>. They can go to the developer instead: task.sh stage S3 completed --reason <what the developer decided>"
          : "Complete S3 with task.sh stage S3 completed"
        return finish("answered", "It accepted \(version). \(next).\(refused)", 0)
      }
    }

    // The code result goes on S7, with an outcome for the code and one for the UI/UX. The engine keeps its
    // findings, and refuses an answer that doesn't say what became of each earlier one.
    do {
      try task.update { try $0.reviewed(reviewID: reviewID, run: run, answer: result) }
    } catch let error as TaskError {
      return finish("failed", error.message, 1, refused: true)
    } catch {
      return finish("failed", "\(error)", 1)
    }
    let state = try task.load()
    let s7 = try state.stage("S7")
    let outcomes =
      "code \(s7["review"]["code"]["outcome"].string ?? ""), UI/UX \(s7["review"]["ui"]["outcome"].string ?? "")"
    let candidateID = candidateRecord["id"].int ?? 0
    if questions.isEmpty == false {
      try ask(at: "S7", questions)
      return finish(
        "needs-input",
        "Candidate \(candidateID): \(outcomes). It asks the developer: \(questions) S7 is blocked until they're answered.",
        2,
      )
    }
    if s7["status"].string == "blocked" {
      return finish(
        "needs-input",
        "Candidate \(candidateID): \(outcomes). \(s7["reason"].string ?? ""), so the developer decides: \(TaskState.roundCap).",
        2,
      )
    }
    return finish(
      "answered",
      "Candidate \(candidateID): \(outcomes). Read its findings: Critical and High send the candidate back to S4.\(refused)",
      0,
    )
  }

  /// Blocks the stage on the review's questions, until the developer's answer is recorded: task.sh answer
  func ask(at stage: String, _ questions: String) throws {
    try task.stage(stage, "blocked", reason: "Review \(reviewID) asks the developer: \(questions)")
    try task.update { try $0.ask(stage: stage, review: reviewID, questions: questions) }
  }

  /// The handoff is everything the reviewer knows about the task: it shares no memory with the session. Gives the
  /// revision of the ticket's change it lists last, which the run's answer clears
  func writeHandoff(to path: String, since: String) throws -> JSON {
    let state = try task.load()
    var lines: [String] = []
    lines.append("# The \(type) review of \(task.name) (review \(reviewID), run \(run))")
    lines.append("")
    lines.append(
      "- Worktree: \(ctx.root), on branch \(ctx.currentBranch ?? ""), at commit \(commit)\(dirty ? ", with uncommitted changes" : "")"
    )
    lines.append("- You review as \(model) at \(effort) effort. The session that owns the task works as")
    let sessionModel = session["model"].string ?? ""
    let works =
      session["effort"].string.map { "\(sessionModel) at \($0) effort" }
      ?? "\(sessionModel), at an effort it could not read"
    lines.append("  \(works), and makes every fix.")
    if let reason = reviewer["reason"].string {
      lines.append("- You're of the session's own family, which the config allows since: \(reason)")
    }
    if let none = state.json["hook"]["none"].string {
      lines.append(
        "- No agents' hook saw the task's start, so nothing shows the session's commands went through the guardrails (dev pre-tool-use). The session says why: \(none). Check that it holds, and report as a code finding any change that weakens a guard or makes a move only the developer or publish.sh makes."
      )
    }
    for event in state.json["events"].elements where event["event"] == "ticket" {
      let by = event["by"].string ?? ""
      lines.append(
        "- The ticket's note changed at \(event["stage"].string ?? ""), taken by \(by == "task.sh ticket" ? "task.sh ticket as keeping the task's scope" : by): \(event["reason"].string ?? ""). Its diff: \(ctx.relative(event["diff"].string ?? "")). Check that it holds against the note, and report a finding when the change asks for more than the candidate does."
      )
    }
    for event in state.json["events"].elements where event["event"] == "ticket-move" {
      lines.append(
        "- The ticket's note moved from \(event["from"].string ?? "") to \(event["to"].string ?? ""), as the session recorded: \(event["reason"].string ?? "")"
      )
    }
    lines.append("")
    lines.append("## Checklist")
    lines.append("")
    lines.append(state.show())
    lines.append("")
    if design != .null {
      lines.append(
        "- The design to review, version \(design["version"].int ?? 0): \(ctx.relative(designCopy)). Any other version is history."
      )
    }
    // The reviewer gets no shell to run git in, so it reads the candidate's diff from the file S6 wrote
    if candidateRecord != .null {
      lines.append(
        "- The candidate to review, candidate \(candidateRecord["id"].int ?? 0): commit \(candidateRecord["commit"].string ?? ""). Any other candidate is history."
      )
      lines.append(
        "- Its changes, from \(candidateRecord["base"].string ?? "") where the branch left origin/main: \(ctx.relative(candidateRecord["diff"].string ?? ""))"
      )
      let checks = candidateRecord["checks"].elements.map {
        "\($0["name"].string ?? "") (\(ctx.relative($0["log"].string ?? "")))"
      }
      lines.append("- Its checks passed on that commit: \(checks.joined(separator: ", "))")
      let tests = (try? state.stage("S4"))?["tests"] ?? .null
      if let none = tests["none"].string {
        let sources = tests["sources"].elements.compactMap(\.string).joined(separator: ", ")
        lines.append(
          "- S4 completed with no test added or changed, though the changes touch Swift outside tests (\(sources)). The session says why none is needed: \(none). Check that it holds, and report a finding for a test the change needs."
        )
      }
      let shared = (try? state.stage("S4"))?["sharedPR"] ?? .null
      if let why = shared["reason"].string {
        let risks = state.titles(of: shared["risks"].elements.compactMap(\.string))
        let paths = shared["paths"].elements.compactMap(\.string).joined(separator: ", ")
        lines.append(
          "- S4 completed with changes outside the paths \(risks) may touch in its own PR (\(paths)). The session says why they land together: \(why). Check that it holds, and report a finding for a change that belongs in another PR."
        )
      }
      lines.append(
        "- The project's steps, as this task's config has them and as they resolve in this worktree, then each run:"
      )
      for name in Steps.names {
        lines.append("  - \(Steps.describe(name, config: state.config, ctx: ctx))")
      }
      for step in state.json["steps"].elements {
        var line =
          "  - \(step["name"].string ?? "") at \(step["stage"].string ?? ""): \(step["status"].string ?? "") (\(step["source"].string ?? ""))"
        if let reason = step["reason"].string {
          line += ", \(reason)"
        }
        if let log = step["log"].string {
          line += ", log \(ctx.relative(log))"
        }
        lines.append(line)
      }
      if uiApplies {
        lines.append(
          "- UI/UX applies. The captures of the candidate, each of exactly its source unless it says it was taken earlier:"
        )
        let tree = candidateRecord["tree"].string
        for capture in candidateRecord["ui"]["captures"].elements {
          var line = "  - \(capture["kind"].string ?? ""): \(ctx.relative(capture["copy"].string ?? ""))"
          if let caption = capture["caption"].string, caption.isEmpty == false {
            line += ", \(caption)"
          }
          // A capture of an earlier source, kept since no change after it touched what it names
          if capture["tree"].string != tree {
            let sources = capture["sources"].elements.compactMap(\.string).joined(separator: ", ")
            line += ". Taken on an earlier source, before changes that touch none of its sources: \(sources)"
          }
          lines.append(line)
        }
        // The captures of this source the session dropped, by the image kept in the evidence, each with why
        let dropped = candidateRecord["ui"]["dropped"].elements.map { capture in
          let caption = (capture["caption"].string ?? "").isEmpty ? "" : ", \(capture["caption"].string ?? "")"
          let image = ctx.relative("\(task.directory)/evidence/\(capture["file"].string ?? "")")
          return
            "capture \(capture["id"].int ?? 0) (\(image)\(caption)), since \(capture["dropped"]["reason"].string ?? "")"
        }
        if dropped.isEmpty == false {
          lines.append(
            "- Captures of this source the session dropped from the candidate's: \(dropped.joined(separator: "; ")). Check that the captures above show what they did, and report a finding for one the review needs."
          )
        }
        let previews = candidateRecord["ui"]["previews"]
        let uncovered = previews["uncovered"].elements.compactMap(\.string)
        let covered = previews["files"].elements.compactMap(\.string).filter { uncovered.contains($0) == false }
        if covered.isEmpty == false {
          lines.append(
            "- Changed files with previews, each named as the source of a preview capture above: \(covered.joined(separator: ", "))"
          )
        }
        if uncovered.isEmpty == false {
          lines.append(
            "- Changed files with previews that no preview capture names: \(uncovered.joined(separator: ", ")). The session says why their previews can't show the change: \(previews["reason"].string ?? ""). Check that the captures above still show what they change."
          )
        }
      } else {
        lines.append(
          "- UI/UX doesn't apply, since nothing a screen shows changed: \(candidateRecord["ui"]["reason"].string ?? "")"
        )
        let detected = candidateRecord["ui"]["detected"].elements.compactMap(\.string)
        if detected.isEmpty == false {
          lines.append(
            "- The changes match the project's ui.detect, which names what a screen shows: \(detected.prefix(5).joined(separator: "; ")). The session says what keeps every screen the same: \(candidateRecord["ui"]["override"].string ?? ""). Check that it holds, and report as a code finding anything showing that a screen did change."
          )
        }
      }
      if let changelog = candidateRecord["changelog"]["reason"].string {
        lines.append(
          "- The branch adds no changelog entry in Changes/. The session says why it needs none: \(changelog). Check that it holds, and report a finding for a change a project sees that needs one."
        )
      }
      if let pages = candidateRecord["pages"]["reason"].string {
        lines.append(
          "- The branch adds its changelog entry and changes neither \(ChangesCommand.pages.joined(separator: " nor ")), which describe the flow. The session says why neither describes what it changed: \(pages). Check that it holds, and report a finding for what either page says that the change makes wrong."
        )
      }
    }
    if coverage.isEmpty == false {
      lines.append("- The review's coverage, as the session decided: \(coverage), since \(why)")
      lines.append(
        "- The changes since candidate \(reviewed["id"].int ?? 0), the last one reviewed: \(ctx.relative(since))"
      )
    }
    // Earlier findings keep their ids, so the review says what became of each
    if type == "code" {
      for finding in state.openFindings {
        var line =
          "- Earlier finding \(finding["id"].string ?? ""), \(finding["severity"].string ?? "") (\(finding["part"].string ?? "")), at \(finding["location"].string ?? ""): \(finding["evidence"].string ?? "")"
        if finding["decision"] != .null {
          line +=
            " The developer decided: \(finding["decision"]["kind"].string ?? ""), \(finding["decision"]["reason"].string ?? "")"
        }
        lines.append(line)
      }
    }
    // What the developer answered a review's questions, which no other review asked, and its recheck may not recall
    for answer in state.json["answers"].elements {
      lines.append(
        "- Review \(answer["review"].int ?? 0) asked the developer: \(answer["questions"].string ?? "") The developer answered: \(answer["answer"].string ?? "")"
      )
    }
    lines.append("")
    lines.append("## Context")
    lines.append("")
    let copies = ((try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/context")) ?? []).sorted()
    if copies.isEmpty {
      lines.append("None given.")
    } else {
      for copy in copies {
        lines.append("- \(ctx.relative("\(directory)/context/\(copy)"))")
      }
    }
    try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    return state.json["ticketPending"]["revision"]
  }

  /// The reviewer's command line: each adapter gets the reviewer's model and effort, read-only access, and no way
  /// to ask for more, and a project's script the same inputs in its environment, keeping the rest itself. Neither
  /// adapter reaches Xcode or any other MCP server: the session captures the previews, and a reviewer judges them.
  /// Codex keeps its plugins' servers through an empty `mcp_servers` override, and refuses an override of a server
  /// no config file defines, so its plugins are switched off and each server its config files still list is
  /// disabled by name, as its listing shows them.
  func reviewerArguments(handoff: String, schema: String, environment: [String: String]) throws -> [String] {
    // The project's vision, and what a visual change is judged by: Apple's guidelines where the ux-design skill is
    let vision =
      ctx.fileExists("\(ctx.root)/Docs/vision.md")
      ? "the project's vision in Docs/vision.md" : "the project's vision in the Vision section of AGENTS.md"
    let guidelines =
      ctx.fileExists("\(ctx.root)/.agents/skills/ux-design/SKILL.md")
      ? "Apple's Human Interface Guidelines and the audit checklist in .agents/skills/ux-design/SKILL.md"
      : "the design guidelines AGENTS.md names, and \(vision)"
    var prompt =
      if run == 1 {
        "You're the independent \(type) reviewer of a task in this project, running locally in its git worktree: \(ctx.root). Stay in it. Read \(ctx.relative(handoff)) first: the task, its checklist, and the context you're given. Follow AGENTS.md."
      } else if type == "architecture" {
        "Read \(ctx.relative(handoff)) again: it names the design to review now, and any new context. Continue your architecture review where it stopped. If you finished it, review that design: list again as findings the earlier ones it leaves unresolved, since only this answer's findings count, and any new ones, and say in the summary which earlier ones it resolves."
      } else {
        "Read \(ctx.relative(handoff)) again: it has the current commit, the design to review, and any new context. Continue your \(type) review where it stopped. If you finished it, recheck each earlier finding against the current changes, say which are fixed, and report any new ones."
      }
    // A resumed reviewer whose last run failed, as on an answer the flow refused, is told why
    if run != 1, failure.isEmpty == false {
      prompt += "\nYour last run failed: \(failure)"
    }
    prompt +=
      "\nYou only review: change no file, commit nothing, and start no agent or worktree. The session that owns the task makes every fix."
    if type == "architecture" {
      prompt += """

        Examine the technical design the handoff names before it's implemented: the approach, module boundaries, data and its storage, shared contracts, and risks, against the ticket's acceptance criteria, the code it touches, and \(vision).
        Check that it answers the S2 checklist: the isolation contract of each actor or @MainActor type (what it hides from synchronous callers, and what crosses its boundary); the lifetime of every piece of state (who owns what outlives a view, and what a recreated view loses); and for each failure it injects, whether it matches the real one (a throw before or after the mutation, and what each leaves behind).
        Answer only with the JSON your output schema asks for. Give each finding a severity (Critical and High send the design back, Medium needs a fix or the developer's decision), its location in the design or the code, the evidence, the expected behavior, and the remedy you recommend. Leave findings empty if you found none.
        Put in questions what only the developer can decide: a product ambiguity, a scope decision, an approval such as a schema's model design, or the choice between a finding's remedies when they differ in what the product does. Your review doesn't replace those approvals.
        """
    } else {
      prompt += """

        Review the candidate the handoff names: its changes are in its diff, and the worktree holds its commit. Read the files they touch for context, and check them against the ticket's acceptance criteria in the context and \(vision).
        Answer only with the JSON your output schema asks for, with the code and the UI/UX reported separately. When UI/UX applies, judge the candidate's captures the handoff lists against \(guidelines). When it doesn't, leave its findings empty, and report as a code finding anything showing that a screen did change.
        Give each finding a severity (Critical and High block the candidate, Medium needs a fix or the developer's decision, Low can wait), its location, the evidence, the expected behavior, and the remedy you recommend. Leave findings empty if you found none.
        Give each finding its id: the earlier finding's, as the handoff lists it, when that one remains, and empty when it's new. Its route is design when the fix changes the technical design (a module boundary, stored data, or a shared contract), and implementation otherwise. inScope is false when the fix goes beyond the ticket's acceptance criteria.
        In earlier, say of each earlier finding the handoff lists whether it's fixed or remains, with what changed or why it remains. Leave it empty when the handoff lists none.
        Put in questions what only the developer can decide, such as a product ambiguity, a scope decision, or the choice between a finding's remedies when they differ in what the product does.
        """
      if coverage == "targeted" {
        prompt +=
          "\nThis review is targeted: recheck the earlier findings, and review the changes since the last candidate reviewed, reading the rest of the candidate only as far as they need."
      } else if coverage == "full" {
        prompt += "\nReview the whole candidate again, not only what changed since the last one reviewed."
      }
    }
    // A project's script runs as a step does, with the review's inputs as the contract in "Reviews" in
    // Docs/development-process.md names them
    if Agents.adapters.contains(cli) == false {
      return [
        "env", "DEV_FLOW_REVIEW_PROMPT=\(prompt)", "DEV_FLOW_REVIEW_MODEL=\(model)", "DEV_FLOW_REVIEW_EFFORT=\(effort)",
        "DEV_FLOW_REVIEW_SCHEMA=\(schema)", "DEV_FLOW_REVIEW_RESULT=\(resultPath)",
        "DEV_FLOW_REVIEW_SESSION=\(sessionRef)",
        "bash", "-c", cli,
      ]
    }
    if cli == "codex" {
      var arguments = ["codex", "exec"]
      if run != 1 {
        arguments.append("resume")
      }
      arguments += [
        "--json", "-o", resultPath, "-m", model, "-c", "model_reasoning_effort=\"\(effort)\"", "-c",
        "sandbox_mode=\"read-only\"", "--output-schema", schema,
      ]
      let isolation = try codexIsolation(environment: environment)
      arguments += isolation
      let left = try codexServers(enabled: true, overrides: isolation, environment: environment)
      guard left.isEmpty else {
        throw Failure(
          "Codex still has MCP servers enabled with \(isolation.joined(separator: " ")): \(left.joined(separator: ", "))"
        )
      }

      if run != 1 {
        arguments.append(sessionRef)
      }
      arguments.append(prompt)
      return arguments
    }
    guard let schemaText = try? String(contentsOfFile: schema, encoding: .utf8) else {
      throw Failure("No schema at \(schema)")
    }

    var arguments = [
      "claude", "-p", prompt, "--model", model, "--effort", effort, "--output-format", "json", "--permission-mode",
      "dontAsk", "--strict-mcp-config",
    ]
    arguments += run == 1 ? ["--session-id", sessionRef] : ["--resume", sessionRef]
    // No shell at all: even git's reading commands can write files, as git diff --output does
    arguments += ["--tools", "Read,Grep,Glob", "--allowedTools", "Read", "Grep", "Glob", "--json-schema", schemaText]
    return arguments
  }

  /// The overrides that leave Codex no MCP server: its plugins off, and each server its config files list disabled
  func codexIsolation(environment: [String: String]) throws -> [String] {
    let plugins = ["--disable", "plugins"]
    let servers = try codexServers(enabled: true, overrides: plugins, environment: environment)
    return plugins + servers.flatMap { ["-c", "mcp_servers.\($0).enabled=false"] }
  }

  /// The servers `codex mcp list` shows with the overrides, enabled or not, by name. A listing that fails or
  /// answers something else stops the review: no reviewer starts on servers nobody checked
  func codexServers(enabled: Bool, overrides: [String], environment: [String: String]) throws -> [String] {
    let command = ["codex"] + overrides + ["mcp", "list", "--json"]
    let (listing, timedOut) = Shell.capture(
      command, in: ctx.root, environment: environment, errorOutput: .capture, timeout: Self.timeout(ctx),
    )
    if timedOut {
      throw Failure(
        "Codex's MCP listing timed out after \(Self.limit(ctx)) (\(command.joined(separator: " "))), and was stopped"
      )
    }
    guard listing.succeeded else {
      let diagnostics = [listing.text, listing.stderr.trimmingCharacters(in: .newlines)].filter { $0.isEmpty == false }
      throw Failure(
        "Codex couldn't list its MCP servers (\(command.joined(separator: " "))): \(diagnostics.joined(separator: "\n"))"
      )
    }
    guard let data = listing.stdout.data(using: .utf8),
      let servers = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else {
      throw Failure(
        "Codex's MCP listing isn't the JSON array expected (\(command.joined(separator: " "))): \(listing.stdout)"
      )
    }

    return servers.filter { ($0["enabled"] as? Bool ?? false) == enabled }.compactMap { $0["name"] as? String }.sorted()
  }

  /// The hashes of the candidate's diff and captures as they are now
  func material() -> [String] {
    let files =
      [candidateRecord["diff"].string ?? ""]
      + candidateRecord["ui"]["captures"].elements.compactMap { $0["copy"].string }
    return files.map { Shell.sha256(of: $0) ?? "missing" }
  }

  /// The commit and the content of every file git sees, tracked or not
  func fingerprint() -> String {
    "\(commit) \(ctx.headCommit ?? "") \(ctx.snapshotTree() ?? "")"
  }

  /// The reviewer's output, as claude -p prints one JSON object
  func readAnswer() -> JSON {
    (try? JSON.read(file: URL(fileURLWithPath: outPath))) ?? .null
  }

  /// The last error event of the reviewer's output, on one line: where codex says why it stopped
  func lastError() -> String? {
    var message: String?
    for line in (try? String(contentsOfFile: outPath, encoding: .utf8))?.split(separator: "\n") ?? [] {
      if let data = line.data(using: .utf8), let event = try? JSONDecoder().decode(JSON.self, from: data),
        event["type"].string == "error", let text = event["message"].string
      {
        message = text
      }
    }
    return message?.split(whereSeparator: \.isNewline).joined(separator: " ")
  }

  func isValid(_ result: JSON) -> Bool {
    func validFindings(_ findings: JSON) -> Bool {
      findings.array != nil
        && findings.elements.allSatisfy { finding in
          finding["severity"].isIn("Critical", "High", "Medium", "Low")
            && ["location", "evidence", "expected", "remedy"].allSatisfy { (finding[$0].string ?? "").isEmpty == false }
        }
    }
    guard result.object != nil, result["summary"].string != nil, result["questions"].array != nil,
      // A blank question asks nothing, and would leave the stage neither blocked nor completable
      result["questions"].elements.allSatisfy({
        $0.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      })
    else {
      return false
    }

    if type == "code" {
      for part in ["code", "ui"] {
        guard result[part]["summary"].string != nil, validFindings(result[part]["findings"]),
          result[part]["findings"].elements.allSatisfy({
            $0["id"].string != nil && $0["route"].isIn("implementation", "design") && $0["inScope"].bool != nil
          })
        else {
          return false
        }
      }
      guard uiApplies || result["ui"]["findings"].elements.isEmpty else {
        return false
      }

      return result["earlier"].array != nil
        && result["earlier"].elements.allSatisfy {
          $0["id"].string != nil && $0["status"].isIn("fixed", "remains") && $0["note"].string != nil
        }
    }
    return validFindings(result["findings"])
  }

  /// Records how the run ended, and reports it to the session; returns the exit code. An answer the flow refused is
  /// marked so, and a Claude run stopped before it answered, interrupted or timed out, keeps the session it started
  func finish(_ status: String, _ reason: String, _ code: Int32, refused: Bool = false, stopped: Bool = false)
    -> Int32
  {
    var ref = ""
    var reached = false
    let answer = readAnswer()
    if cli == "codex" {
      for line in (try? String(contentsOfFile: outPath, encoding: .utf8))?.split(separator: "\n") ?? [] {
        if let data = line.data(using: .utf8), let event = try? JSONDecoder().decode(JSON.self, from: data),
          event["type"].string == "thread.started", let thread = event["thread_id"].string
        {
          ref = thread
          break
        }
      }
      if ref.isEmpty {
        ref = sessionRef
      }
    } else if Agents.adapters.contains(cli) == false {
      // A script names its session on a line of its own, the last one counting, or keeps the one it was given
      let named = ((try? String(contentsOfFile: outPath, encoding: .utf8)) ?? "").split(separator: "\n").last {
        $0.hasPrefix("session: ")
      }
      ref = named.map { String($0.dropFirst("session: ".count)) } ?? sessionRef
    } else if answer["modelUsage"].fields.isEmpty == false {
      reached = true
      ref = answer["session_id"].string ?? ""
    } else if status == "interrupted" || stopped {
      ref = sessionRef
    }
    // Claude names its session before it starts, but has one only once a run reaches the model. A review whose
    // runs all failed before, as on an expired login, has none to resume, so the next run starts a new review.
    try? task.update {
      $0.finishRun(reviewID: reviewID, run: run, status: status, reason: reason, reached: reached, session: ref)
      if refused {
        $0.refuseAnswer(reviewID: reviewID, run: run)
      }
    }
    let result = (try? String(contentsOfFile: resultPath, encoding: .utf8)) ?? ""
    let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
    if result.isEmpty == false {
      var lines = result.split(separator: "\n", omittingEmptySubsequences: false)
      if lines.last == "" {
        lines.removeLast()
      }
      Log.write(lines.prefix(ReviewCommand.outputLines).joined(separator: "\n"))
      let count = result.count(where: { $0 == "\n" })
      if count > ReviewCommand.outputLines {
        Log.write("… \(count - ReviewCommand.outputLines) more lines in \(ctx.relative(resultPath))")
      }
    } else if log.isEmpty == false {
      Log.write(log.split(separator: "\n").suffix(20).joined(separator: "\n"))
    }
    Log.write("")
    Log.write("Review \(reviewID) (\(type), run \(run), by \(model) at \(effort)): \(status). \(reason)")
    if ref.isEmpty == false {
      Log.write("Resume it, or have it recheck after fixes: review.sh resume \(reviewID)")
    }
    if result.isEmpty {
      Log.write("The log is in \(ctx.relative(logPath)), and the reviewer's output in \(ctx.relative(outPath)).")
    } else {
      Log.write("The answer is in \(ctx.relative(resultPath)), and the log in \(ctx.relative(logPath)).")
    }
    return code
  }
}
