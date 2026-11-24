import Foundation
import TaskEngine

// MARK: - ReviewCommand

/// review.sh: the reviewer's review of this task, with the settings the task saved: an architecture review of
/// its design, or a code review of its candidate. The reviewer runs locally, through this computer's review
/// command for its family (Agents): codex exec or claude -p, read-only, or a project's script, in this worktree,
/// and reads a handoff: what it judges the task by, and copies of each context file. Exit 0 means only that the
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
    var afresh = ""
    while let argument = rest.popFirst() {
      switch argument {
      // --afresh is flow.sh's, saying why it starts a new review rather than resume the last one
      case "--afresh",
        "--coverage",
        "--reason":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        if argument == "--coverage" {
          coverage = value
        } else if argument == "--reason" {
          why = value
        } else {
          afresh = value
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
    review.afresh = afresh
    throw try Exit(review.perform())
  }

  // MARK: Internal

  /// How many lines of the reviewer's answer come back to the session. The rest stays in the run's file.
  static let outputLines = 200

  static let usage = """
    Usage: review.sh <architecture|code> [--context <file>]... [--coverage <targeted|full> --reason <why>]
           review.sh resume <review id> [--context <file>]... [--coverage <targeted|full> --reason <why>]

    Has the task's reviewer review its design or candidate, as flow.sh does at S3 and S7, and prints its answer.
    Its rules are in Docs/development-process.md's Task progress.

    Commands:
      architecture        Review the design's last version, while S3 is active
      code                Review the last candidate, while S7 is active
      resume <review id>  Continue an interrupted review in the reviewer's own session, or recheck it after fixes

    Options:
      --context <file>                           A file the reviewer reads too, such as the spec or a decision
      --coverage <targeted|full> --reason <why>  What a fix's code review covers, and why
      -h, --help                                 Show this help message

    Exits 0 when the reviewer answered, which doesn't mean the review passed, 2 when it needs the developer, 130 when
    interrupted, and 1 on failure.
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
    // The command the task saved at its start
    let family = reviewer["family"].string ?? ""
    guard let saved = state.json["reviewCommand"].string else {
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
    // A stage blocked on a review's questions waits for their answer, which nothing else lifts
    if let blocked = state.stages.first(where: { $0["asks"]["review"].int != nil }) {
      let asked = blocked["asks"]["review"].int ?? 0
      throw Failure(
        "\(blocked["id"].string ?? "") is blocked on review \(asked)'s questions. Record the developer's answer, which sets it active again: task.sh answer \(asked) --reason <what they said>"
      )
    }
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
      // A visual candidate's run before its captures are recorded reviews its code alone, and the next judges them
      awaitsCaptures = TaskState.awaitsCaptures(candidate)
      uiApplies = candidate["ui"]["applies"].bool == true && awaitsCaptures == false
      guard candidate != .null, state.stageStatus("S7") == "active",
        (try? state.stage("S6"))?["candidate"] == candidate["commit"]
      else {
        throw Failure("A code review runs while S7 is active, on the candidate S6 recorded. See: task.sh candidate")
      }

      // At S7's round cap too, as task.sh back refuses the fix
      if let cap = state.fixCap {
        throw Failure("\(cap). Ask the developer: \(state.fixCapWays)")
      }

      if ctx.isDirty {
        throw Failure(TaskState.uncommitted(candidate))
      }
      if ctx.headCommit != candidate["commit"].string {
        throw Failure(
          "The worktree isn't candidate \(candidate["id"].int ?? 0) (\((candidate["commit"].string ?? "").prefix(7))) anymore, so the review wouldn't cover it. Check the change from S5 and record a new candidate: task.sh back S5 --reason <why>"
        )
      }
      // A fix is a new candidate, and the session decides how much of it the review covers
      let last = state.json["reviewed"].elements.last
      let earlier = state.json["candidates"].elements.first { $0["id"] == last && last != candidate["id"] }
      reviewed = earlier ?? .null
      if reviewed != .null, ["targeted", "full"].contains(coverage) == false || why.isEmpty {
        throw Failure(
          "Candidate \(reviewed["id"].int ?? 0) was reviewed before this one. Say what the review covers, and why: review.sh … --coverage <targeted|full> --reason <why>, targeted for a limited fix, or full when its impact is broader"
        )
      }
      if reviewed == .null {
        coverage = ""
        why = ""
      }
    } else {
      candidateRecord = .null
      uiApplies = false
      awaitsCaptures = false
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
      + [state.ticket].filter { $0.isEmpty == false }
    let named = context.map { $0.hasPrefix("/") ? $0 : "\(ctx.root)/\($0)" }
    var seen = Set<String>()
    let all = (savedContext + named).filter { seen.insert($0).inserted }
    // A file gone from its path is read from the copy the task kept of it, a ticket's note as last recorded
    for gone in all where ctx.fileExists(gone) == false {
      guard ctx.fileExists(task.kept(gone, state)) else {
        throw Failure(
          "The task's context \(gone) is gone, so the reviewer wouldn't read it: restore it. A ticket's note moved or renamed in the vault is pointed at with task.sh ticket --path <note>"
        )
      }

      Log.warning(
        "The task's context \(gone) is gone, so the review reads the copy the task kept of it, as last recorded: \(ctx.relative(task.kept(gone, state)))"
      )
    }
    self.context = all
    if given == nil, all.isEmpty {
      throw Failure(
        "Give the reviewer the ticket, with its acceptance criteria, and the decisions so far: review.sh <architecture|code> --context <file>"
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
  /// Whether the run judges the candidate's captures: it changes a screen, and they're recorded
  let uiApplies: Bool
  /// Whether the candidate changes a screen whose captures follow this run, which reviews its code alone
  let awaitsCaptures: Bool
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
  /// Why flow.sh starts this review afresh rather than resume the last one, or empty
  var afresh = ""
  /// The answer as the session reads it, once the flow recorded it: a line per finding
  var digest: [String] = []

  /// A fresh environment, as in a new terminal, so the reviewer never inherits the owning session's: HOME, PATH,
  /// USER, LOGNAME, SHELL, TMPDIR and LANG, the config folders claude and codex sign in under, CLAUDE_CONFIG_DIR and
  /// CODEX_HOME, so a reviewer signs in to the session's accounts, and each variable DEV_FLOW_REVIEWER_ENV in the main
  /// checkout's .dev/.env names, by spaces or commas, with its value in this shell, or as NAME=value the value given,
  /// a leading ~/ read from HOME, whatever this shell has, a config folder's included. The listing of Codex's MCP
  /// servers and doctor's sign-in checks run in it too, so they see the configuration the reviewer will
  static func environment(_ ctx: Context) -> [String: String] {
    let user = ctx.environment["USER"] ?? ctx.capture(["id", "-un"]).text
    var environment = [
      "HOME": ctx.home, "PATH": ctx.environment["PATH"] ?? "", "USER": user,
      "LOGNAME": ctx.environment["LOGNAME"] ?? user,
      "SHELL": ctx.environment["SHELL"] ?? "/bin/zsh", "TMPDIR": ctx.environment["TMPDIR"] ?? "/tmp",
      "LANG": ctx.environment["LANG"] ?? "en_US.UTF-8",
    ]
    // A name this shell doesn't set adds nothing, and keeps a default. The line's entries come after the config
    // folders, so its NAME=value for one gives that value, whatever this shell has
    let named = (ctx.setting("DEV_FLOW_REVIEWER_ENV") ?? "").split(whereSeparator: { $0 == " " || $0 == "," })
    for entry in ["CLAUDE_CONFIG_DIR", "CODEX_HOME"] + named.map(String.init) {
      let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
      if parts.count == 2 {
        environment[parts[0]] = parts[1].hasPrefix("~/") ? "\(ctx.home)\(parts[1].dropFirst())" : parts[1]
      } else {
        environment[parts[0]] = ctx.environment[parts[0]] ?? environment[parts[0]]
      }
    }
    return environment
  }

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

  /// The command line that asks a reviewer for an answer in a schema: a review's, and the one word a start asks of
  /// the reviewer it saves, through the same command, so the start meets what a review would
  static func command(
    cli: String, prompt: String, model: String, effort: String, schema: String, resultPath: String,
    sessionRef: String, run: Int, environment: [String: String], _ ctx: Context,
  ) throws -> [String] {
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
      // Nor the agents' hook: the sandbox leaves the reviewer none of the moves it guards, so a denial would only
      // take a check from the reviewer, and land on the session's run log as its own. As a config value, which a
      // Codex that doesn't know the feature ignores, where --disable would refuse every review
      arguments += ["-c", "features.hooks=false"]
      let isolation = try codexIsolation(environment: environment, ctx)
      arguments += isolation
      let left = try codexServers(enabled: true, overrides: isolation, environment: environment, ctx)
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
    // Nor the developer's own settings, plugins, skills and commands. Measured on 2026-11-14, they cost a run 40
    // tokens, since --tools leaves no Skill tool, and sign-in works without them
    arguments += ["--disable-slash-commands", "--setting-sources", "project,local"]
    return arguments
  }

  /// The overrides that leave Codex no MCP server: its plugins off, and each server its config files list disabled
  static func codexIsolation(environment: [String: String], _ ctx: Context) throws -> [String] {
    let plugins = ["--disable", "plugins"]
    let servers = try codexServers(enabled: true, overrides: plugins, environment: environment, ctx)
    return plugins + servers.flatMap { ["-c", "mcp_servers.\($0).enabled=false"] }
  }

  /// The servers `codex mcp list` shows with the overrides, enabled or not, by name. A listing that fails or
  /// answers something else stops the review: no reviewer starts on servers nobody checked
  static func codexServers(
    enabled: Bool, overrides: [String], environment: [String: String], _ ctx: Context,
  ) throws -> [String] {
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

  /// The review, from the handoff to the reviewer's answer and what it decides; returns the exit code
  mutating func perform() throws -> Int32 {
    // The context of this run only, so a ticket's note task.sh ticket --path replaced isn't listed beside its new one
    try? FileManager.default.removeItem(atPath: "\(directory)/context")
    try FileManager.default.createDirectory(atPath: "\(directory)/context", withIntermediateDirectories: true)
    if design != .null {
      designCopy = "\(directory)/design-v\(design["version"].int ?? 0).md"
      try? FileManager.default.removeItem(atPath: designCopy)
      try FileManager.default.copyItem(atPath: design["copy"].string ?? "", toPath: designCopy)
      if Shell.sha256(of: designCopy) != design["sha"].string {
        throw Failure(
          "The saved copy of design v\(design["version"].int ?? 0) isn't what was recorded. Record the design again from S2: task.sh back S2 --reason <why>, then task.sh design <file>."
        )
      }
    }
    // One saved state for this run's copies of the context and its handoff: under the task's lock, which each command
    // that saves the task holds, until the handoff is written
    var since = ""
    let handoff = "\(directory)/handoff.md"
    try task.lock()
    do {
      defer { task.unlock() }
      let saved = try task.load()
      // Each copy's name starts with a hash of the file's path, so two files of one name keep a copy each
      for file in context {
        let source = file.hasPrefix("/") ? file : "\(ctx.root)/\(file)"
        let copy =
          "\(directory)/context/\(Shell.sha256(of: Data(source.utf8)).prefix(8))-\((file as NSString).lastPathComponent)"
        try? FileManager.default.removeItem(atPath: copy)
        try FileManager.default.copyItem(
          atPath: ctx.fileExists(source) ? source : task.kept(source, saved), toPath: copy,
        )
      }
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
      try writeHandoff(to: handoff, since: since)
    }

    // The answer's shape, written beside the handoff for the reviewer's tool to read
    let schema = "\(directory)/\(type)-review.schema.json"
    try ReviewSchemas.text(for: type).write(toFile: schema, atomically: true, encoding: .utf8)
    let cleanEnvironment = Review.environment(ctx)
    // The run's coverage, which a run that fails keeps too, for the next to take
    let coverageRecord: JSON = coverage.isEmpty ? .null : ["scope": .string(coverage), "reason": .string(why)]
    let arguments: [String]
    do {
      arguments = try reviewerArguments(handoff: handoff, schema: schema, environment: cleanEnvironment)
    } catch {
      // A failure preparing the reviewer, as Codex's MCP listing timing out, is this run's, recorded failed so the
      // next flow.sh retries it
      try task.update {
        $0.startRun(
          reviewID: reviewID, run: run, candidate: commit, design: design, handoff: handoff, result: resultPath,
          log: logPath, coverage: coverageRecord,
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
          "Candidate \(candidateRecord["id"].int ?? 0)'s diff or captures aren't what was recorded. Record the candidate again: task.sh back S6 --reason <why>"
        )
      }
    }
    let captures = uiApplies
    try task.update {
      $0.startRun(
        reviewID: reviewID, run: run, candidate: commit, design: design, handoff: handoff, result: resultPath,
        log: logPath, coverage: coverageRecord, captures: captures,
      )
    }

    // One line: the stage, the reviewer, what it reviews, and the run's log
    let stage = (try? task.load().stage(type == "code" ? "S7" : "S3")) ?? .null
    let what = type == "code" ? "candidate \(candidateRecord["id"].int ?? 0)" : "design v\(design["version"].int ?? 0)"
    Log.step(
      "\(stage["id"].string ?? "") \(stage["title"].string ?? ""): \(cli) reviews \(what) as \(model) at \(effort)\(afresh.isEmpty ? "" : ", in a new review, since \(afresh)") (review \(reviewID), run \(run); log \(ctx.relative(logPath)))"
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
      return finish(
        "failed",
        "The worktree changed while it ran, by the reviewer, which only reads, or by the session's own edit, so its answer isn't kept. See git status, and change nothing there during a review.",
        1,
      )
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

    // The architecture result is S3's, as the engine records it with its findings, which block nothing: the session
    // revises the design by them. Questions block S3 for the developer, and otherwise flow.sh completes it. What to do
    // next is flow.sh's to say, so the messages give only the outcome.
    if type == "architecture" {
      var outcome = ""
      // A refused answer, as one that loses an earlier finding or one of a design recorded again since, fails its
      // run, as a code review's does
      do {
        try task.update {
          outcome = try $0.recordArchitectureReview(reviewID: reviewID, run: run, design: design, answer: result)
        }
      } catch let error as TaskError {
        return finish("failed", error.message, 1, refused: true)
      }
      let state = try task.load()
      digest = findingsDigest(result, state, key: "designFindings", parts: ["design"])
      let version = "design v\(design["version"].int ?? 0)"
      if outcome == "needs-input" {
        try ask(at: "S3", questions)
        return finish("needs-input", "It asks the developer: \(questions) S3 is blocked until they're answered.", 2)
      }
      let todo = state.designNeedsAction
      return finish(
        "answered",
        todo.isEmpty
          ? "It accepted \(version).\(refused)"
          : "It reviewed \(version), with findings the session revises the design by, \(TaskState.ids(todo)), which block nothing.\(refused)",
        0,
      )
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
    digest = findingsDigest(result, state, key: "findings", parts: ["code", "ui"])
    let s7 = try state.stage("S7")
    let outcomes = ["code", "ui"]
      .lazy
      .map {
        "\($0 == "ui" ? "UI/UX" : "code") \((s7["review"][$0]["outcome"].string ?? "").replacing("-", with: " "))"
      }
      .joined(separator: ", ")
    let candidateID = candidateRecord["id"].int ?? 0
    if questions.isEmpty == false {
      try ask(at: "S7", questions)
      return finish(
        "needs-input",
        "Candidate \(candidateID): \(outcomes). It asks the developer: \(questions) S7 is blocked until they're answered.",
        2,
      )
    }
    if let cap = state.fixCap {
      return finish(
        "needs-input",
        "Candidate \(candidateID): \(outcomes). \(cap), so the developer decides: \(state.fixCapWays).", 2,
      )
    }
    return finish("answered", "Candidate \(candidateID): \(outcomes).\(refused)", 0)
  }

  /// A finding on one line: an architecture review's has no route
  func line(_ finding: JSON) -> String {
    let close = { (text: String) in text.hasSuffix(".") ? text : text + "." }
    let traits = [finding["severity"].string ?? ""] + [finding["route"].string].compactMap(\.self)
    return
      "- \(finding["id"].string.map { "\($0) " } ?? "")\(traits.joined(separator: ", ")), at \(finding["location"].string ?? ""): \(close(finding["evidence"].string ?? "")) Expected: \(close(finding["expected"].string ?? "")) Remedy: \(close(finding["remedy"].string ?? ""))"
  }

  /// A review's answer as the session reads it, once the engine recorded it: its summaries, and a line for each
  /// finding it reports, under the id the engine gave it, with the note on one that remains, and on each it found
  /// fixed. A design review's findings are its answer's own, under `key` in the task
  func findingsDigest(_ result: JSON, _ state: TaskState, key: String, parts: [String]) -> [String] {
    var lines = [result["summary"].string ?? ""]
    let answered = { (part: String) in part == "design" ? result["findings"] : result[part]["findings"] }
    let listed = Set(parts.flatMap { answered($0).elements.compactMap { $0["id"].string } })
    for part in parts {
      if let summary = result[part]["summary"].string, summary.isEmpty == false {
        lines.append("\(part == "ui" ? "UI/UX" : "Code"): \(summary)")
      }
      for finding in state.json[key].elements where finding["part"].string == part {
        let note = finding["notes"].elements.last ?? .null
        let now = note["review"].int == reviewID && note["run"].int == run
        if finding["review"].int == reviewID, finding["run"].int == run {
          lines.append(line(finding))
        } else if now, note["status"] == "remains", listed.contains(finding["id"].string ?? "") {
          lines.append(line(finding) + " Remains: \(note["note"].string ?? "")")
        } else if now, note["status"] == "fixed" {
          lines.append("- \(finding["id"].string ?? "") fixed: \(note["note"].string ?? "")")
        }
      }
    }
    return lines
  }

  /// Blocks the stage on the review's questions, until the developer's answer is recorded: task.sh answer
  func ask(at stage: String, _ questions: String) throws {
    try task.update { try $0.ask(stage: stage, review: reviewID, questions: questions) }
  }

  /// The handoff is everything the reviewer knows about the task: it shares no memory with the session. It carries
  /// what the reviewer judges by, and nothing the prompt says or the review doesn't use, such as the reviewer's own
  /// model or the checklist
  func writeHandoff(to path: String, since: String) throws {
    let state = try task.load()
    var lines: [String] = []
    lines.append("# The \(type) review of \(task.name) (review \(reviewID), run \(run))")
    lines.append("")
    if let reason = reviewer["reason"].string {
      lines.append("- You're of the session's own family, which the config allows since: \(reason)")
    }
    for event in state.json["events"].elements where event["event"] == "ticket" {
      lines.append(
        "- The ticket's note changed at \(event["stage"].string ?? ""), taken by \(event["by"].string ?? ""): \(event["reason"].string ?? ""). Its diff: \(ctx.relative(event["diff"].string ?? "")). Check that it holds against the note, and report a finding when the change asks for more than the candidate does."
      )
    }
    for event in state.json["events"].elements where event["event"] == "ticket-move" {
      lines.append(
        "- The ticket's note moved from \(event["from"].string ?? "") to \(event["to"].string ?? ""), as the session recorded"
      )
    }
    let branch = ctx.currentBranch ?? ""
    if design != .null {
      lines.append(
        "- The design to review, version \(design["version"].int ?? 0): \(ctx.relative(designCopy)). Any other version is history."
      )
      lines.append("- The worktree is on \(branch) at \(commit.prefix(7))\(dirty ? ", with uncommitted changes" : "").")
    }
    // The Claude adapter's reviewer gets no shell to run git in, so every reviewer reads the candidate's diff from the
    // file S6 wrote
    if candidateRecord != .null {
      lines.append(
        "- The candidate to review, candidate \(candidateRecord["id"].int ?? 0): commit \(candidateRecord["commit"].string ?? "") on \(branch), which the worktree holds. Any other candidate is history."
      )
      lines.append(
        "- Its changes since origin/main at \((candidateRecord["base"].string ?? "").prefix(7)): \(ctx.relative(candidateRecord["diff"].string ?? ""))"
      )
      let checks = candidateRecord["checks"].elements.map {
        "\($0["name"].string ?? "") (\(ctx.relative($0["log"].string ?? "")))"
      }
      lines.append("- Its checks passed on it: \(checks.joined(separator: ", "))")
    }
    // Of the checklist, what the reviewer judges by: the classification, the rule of a logic kept, and the
    // developer's approvals and decisions
    let classification = state.json["classification"]
    if classification != .null {
      let risks = classification["risks"].elements.compactMap(\.string).map { "\($0) (\(state.titles(of: [$0])))" }
      lines.append(
        "- Classified \(classification["design"].bool == true ? "design" : "routine")\(risks.isEmpty ? "" : ", for \(risks.joined(separator: ", "))")\(classification["amendments"].elements.isEmpty ? "" : " (amended)"): \(classification["reason"].string ?? "")"
      )
      let unchanged = classification["unchanged"].elements.compactMap(\.string)
      if unchanged.isEmpty == false {
        lines.append(
          "- Logic unchanged in the paths of \(state.titles(of: unchanged)): check that their changes keep their behavior."
        )
      }
    }
    if let count = state.sizeApproval["count"].int {
      lines.append(
        "- Size: a size up to \(count) counted lines, approved by the developer: \(state.sizeApproval["reason"].string ?? "")"
      )
    }
    lines += state.json["approvals"].elements.map {
      "- The developer approved design v\($0["design"].int ?? 0) for \(state.titles(of: [$0["risk"].string ?? ""])): \($0["reason"].string ?? "")"
    }
    // On a finding of either review, so a later review of the other type has it too
    for (of, key) in [("design finding", "designFindings"), ("finding", "findings")] {
      lines += state.json[key].elements.filter { $0["decision"] != .null }.map {
        "- The developer decided \(of) \($0["id"].string ?? ""): \($0["decision"]["kind"].string ?? ""), \($0["decision"]["reason"].string ?? "")"
      }
    }
    if candidateRecord != .null {
      if state.isDesignTask, state.design != .null {
        // The design as the session built it, what its review read, and its findings, which blocked nothing: the code
        // review checks what's left of them
        let read = (try? state.stage("S3"))?["review"] ?? .null
        let version = state.design["version"].int ?? 0
        var line = "- The design, version \(version): \(ctx.relative(state.design["copy"].string ?? ""))"
        if let reviewed = read["design"].int, reviewed != version {
          line +=
            ". Its review, review \(read["id"].int ?? 0), read version \(reviewed), and the session revised it since, by that review's findings"
        }
        lines.append(line)
        let advised = state.openDesignFindings.filter { $0["decision"] == .null }
        if advised.isEmpty == false {
          lines.append(
            "- The design review's findings, which block nothing and which the session revises the design by. Report as a code finding one the candidate still has:"
          )
          lines += advised.map {
            "  - \($0["id"].string ?? ""), \($0["severity"].string ?? ""), at \($0["location"].string ?? ""): \($0["evidence"].string ?? "") Remedy: \($0["remedy"].string ?? "")"
          }
        }
      }
      let tests = (try? state.stage("S4"))?["tests"] ?? .null
      if let none = tests["none"].string {
        let sources = tests["sources"].elements.compactMap(\.string).joined(separator: ", ")
        lines.append(
          "- S4 completed with no test added or changed, though the changes touch Swift outside tests (\(sources)). The session says why none is needed: \(none). Check that it holds, and report a finding for a test the change needs."
        )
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
            "- Changed files with previews that no preview capture names: \(uncovered.joined(separator: ", ")). Check that the captures above still show what they change, and report a finding for one the review needs."
          )
        }
      } else if awaitsCaptures {
        lines.append(
          "- UI/UX waits for the captures, which the session takes once this review's code findings are answered, and a later run of this review judges."
        )
      } else {
        // The session's reasons as it wrote them, which the prompt has the reviewer check against the changes
        lines.append("- UI/UX doesn't apply, as the session said: \(candidateRecord["ui"]["reason"].string ?? "")")
        let detected = candidateRecord["ui"]["detected"].elements.compactMap(\.string)
        if detected.isEmpty == false {
          lines.append(
            "- The changes match the project's ui.detect, which names what a screen shows: \(detected.prefix(5).joined(separator: "; ")). The session said why they need no captures: \(candidateRecord["ui"]["override"].string ?? "")"
          )
        }
      }
    }
    if coverage.isEmpty == false {
      lines.append("- Coverage: \(coverage), since \(why)")
      lines.append(
        "- The changes since candidate \(reviewed["id"].int ?? 0), the last one reviewed: \(ctx.relative(since))"
      )
    }
    // Earlier findings keep their ids, so the review says what became of each, a design review's as a code review's,
    // but a UI/UX one before the captures, which the run on them judges
    for finding in listedFindings(state) {
      var line =
        "- Earlier finding \(finding["id"].string ?? ""), \(finding["severity"].string ?? "") (\(finding["part"].string ?? "")), at \(finding["location"].string ?? ""): \(finding["evidence"].string ?? "")"
      if finding["decision"] != .null {
        line +=
          "\(line.hasSuffix(".") ? "" : ".") The developer decided: \(finding["decision"]["kind"].string ?? ""), \(finding["decision"]["reason"].string ?? "")"
        // Their decision is on the finding as they read it, which the task keeps, and a reviewer with no memory of
        // that text needs it to tell what more it asks, which is another finding's
        let read = ["expected", "remedy"].map { finding[$0].string ?? "" }.map { $0.hasSuffix(".") ? $0 : $0 + "." }
        line +=
          "\(line.hasSuffix(".") ? "" : ".") It keeps the expected behavior and the remedy they read. Expected: \(read[0]) Remedy: \(read[1]) Report what more you'd ask of it as a new finding."
      }
      lines.append(line)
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
      ? "the project's vision in Docs/vision.md"
      : "the project's vision in the Vision or Principles section of AGENTS.md"
    let guidelines =
      ctx.fileExists("\(ctx.root)/.agents/skills/ux-design/SKILL.md")
      ? "Apple's Human Interface Guidelines and the audit checklist in .agents/skills/ux-design/SKILL.md"
      : "the design guidelines AGENTS.md names"
    let read = ctx.relative(handoff)
    // Only the branches that apply: UI/UX's, and the earlier findings', which the handoff lists when any is open
    let ui =
      if uiApplies {
        "UI/UX applies: report under ui your findings on the captures the handoff lists, judged against \(guidelines)."
      } else if awaitsCaptures {
        "UI/UX waits for the captures, which the session takes once this review's code findings are answered, so a code fix never takes them again: leave ui's findings empty, and a later run of this review judges them."
      } else {
        "UI/UX doesn't apply: leave ui's findings empty, check the session's reasons the handoff gives against the changes, and report as a code finding one that doesn't hold."
      }
    let loaded = try? task.load()
    let listed = loaded.map(listedFindings)?.isEmpty == false
    // The run on a visual candidate's captures, after this review's run on its code, which S7 holds
    let s7 = (try? loaded?.stage("S7"))?["review"] ?? .null
    let followsCode =
      uiApplies && s7["id"].int == reviewID && s7["commit"] == candidateRecord["commit"]
      && s7["ui"]["outcome"] == "pending"
    let rubric =
      "Rate each finding's severity by who meets it: Critical for data loss, security, or a broken build or flow; High for a defect an ordinary use of the change hits, or the ticket's main outcome unmet; Medium for one off the main path, or with a way around it; Low for a wrong message, a doc, or polish."
    // AGENTS.md also holds the flow's rules for how a session works a ticket, which no review judges: on 2026-11-22 a
    // design review blocked S3 on a question about the PR's size, which the size check asks itself. Nor does a review
    // read the task's other records, as its run log or an earlier review's output, which took a third of one's time
    var prompt = """
      You're the independent \(type) reviewer of a task, running locally in its git worktree, \(ctx.root): stay in it, and only read: change no file, commit nothing, and start no agent or worktree. The session that owns the task makes every fix.
      Read \(read) first: it names what you review, and the context. Under .dev/tasks, read only the files the handoff names.
      Judge the change by the project's conventions in AGENTS.md. Its rules for how a session works a ticket, such as the PR's size or a split, are the session's and the scripts': report no finding and ask no question about them.

      """
    if run == 1, type == "architecture" {
      prompt += """
        Examine the technical design the handoff names before it's implemented: the approach, module boundaries, data and its storage, shared contracts, and risks, against the ticket's acceptance criteria, the code it touches, and \(vision).
        Check that it answers the S2 checklist: the isolation contract of each actor or @MainActor type (what it hides from synchronous callers, and what crosses its boundary); the lifetime of every piece of state (who owns what outlives a view, and what a recreated view loses); and for each failure it injects, whether it matches the real one (a throw before or after the mutation, and what each leaves behind).
        Answer only with the JSON your output schema asks for, with findings empty if you found none. \(rubric) None blocks the design: the session revises it by your Critical, High and Medium findings before it builds it, the code review checks what's left, and Low can wait. Give each finding its location in the design or the code, the evidence, the expected behavior, the remedy you recommend, and its id: \(listed ? "the earlier finding's, as the handoff lists it, when that one remains, and empty for a new one" : "empty, since the handoff lists no earlier finding").
        \(listed ? "In earlier, say of each earlier finding the handoff lists whether it's fixed or remains, with what changed or why it remains." : "Leave earlier empty.")
        Put in questions what only the developer can decide: a product ambiguity, a scope decision, an approval such as a schema's model design, or the choice between a finding's remedies when they differ in what the product does. Your review doesn't replace those approvals.
        """
    } else if run == 1 {
      prompt += """
        Review the candidate's changes, reading the files they touch for context, against the ticket's acceptance criteria in the context and \(vision).
        \(ui)
        Answer only with the JSON your output schema asks for, with findings empty if you found none. \(rubric) Critical and High block the candidate, Medium needs a fix or the developer's decision, and Low can wait. Give each finding:
        - its location, the evidence, the expected behavior, and the remedy you recommend;
        - its id: \(listed ? "the earlier finding's, as the handoff lists it, when that one remains, and empty for a new one" : "empty, since the handoff lists no earlier finding");
        - its route: design when the fix changes the technical design (a module boundary, stored data, or a shared contract), and implementation otherwise.
        \(listed ? "In earlier, say of each earlier finding the handoff lists whether it's fixed or remains, with what changed or why it remains." : "Leave earlier empty.")
        Put in questions what only the developer can decide, such as a product ambiguity, a scope decision, or the choice between a finding's remedies when they differ in what the product does.
        """
    } else if type == "architecture" {
      // A recheck runs in the reviewer's own session, which holds the first run's rules: it says only what's new
      prompt =
        "Read \(read) again: it names the design to review now, and any new context. Your first prompt's rules still hold. Continue your architecture review where it stopped, or if you finished it, review that design: say in earlier which of the earlier findings the handoff lists are fixed and which remain, list each that remains under its id, and report any new ones."
    } else if followsCode {
      // The run on the captures of the candidate this review's last answer covered, whose code it reviewed
      prompt =
        "Read \(read) again: the session took the captures of the candidate your last run reviewed, which it lists now. Your first prompt's rules still hold. \(ui) Its code is the one you reviewed: say in earlier which of the earlier findings the handoff lists are fixed and which remain, list each that remains under its id, and report any new ones."
    } else {
      prompt =
        "Read \(read) again: it names the candidate to review now, and any new context. Your first prompt's rules still hold. Continue your code review where it stopped, or if you finished it, review the new candidate: say in earlier which of the earlier findings the handoff lists are fixed and which remain, list each that remains under its id, and report any new ones."
      // UI/UX's rule, when an earlier run of this review may have been sent another one, as a run on a visual
      // candidate's code before its captures, or one interrupted or failed on a candidate whose UI applied otherwise,
      // which the session may still hold. A run records only its commit, which candidates recorded again on it
      // share, so each of theirs counts, with whether the run judged captures
      let state = try? task.load()
      let rule = { (applies: Bool, captures: Bool) in applies ? (captures ? "captures" : "waits") : "none" }
      let sent = state?.review(reviewID)["runs"].elements.flatMap { run in
        state?.json["candidates"].elements.filter { $0["commit"] == run["candidate"] }.map {
          rule($0["ui"]["applies"].bool ?? false, run["captures"].bool ?? false)
        } ?? []
      }
      let now = rule(candidateRecord["ui"]["applies"].bool ?? false, uiApplies)
      if sent?.contains(where: { $0 != now }) == true {
        prompt += "\n\(ui)"
      }
    }
    // A resumed reviewer whose last run failed, as on an answer the flow refused, is told why
    if run != 1, failure.isEmpty == false {
      prompt += "\nYour last run failed: \(failure)"
    }
    if coverage == "targeted" {
      prompt +=
        "\nThis review is targeted: recheck the earlier findings, and review the changes since the last candidate reviewed, reading the rest of the candidate only as far as they need."
    } else if coverage == "full" {
      prompt += "\nReview the whole candidate again, not only what changed since the last one reviewed."
    }
    return try Self.command(
      cli: cli, prompt: prompt, model: model, effort: effort, schema: schema, resultPath: resultPath,
      sessionRef: sessionRef, run: run, environment: environment, ctx,
    )
  }

  /// The earlier findings the handoff lists, which the answer says are fixed or remain: a design review's, or a code
  /// review's but a UI/UX one in a run before the candidate's captures, which the run on them judges
  func listedFindings(_ state: TaskState) -> [JSON] {
    if type == "code" {
      state.openFindings.filter { awaitsCaptures == false || $0["part"] != "ui" }
    } else {
      state.openDesignFindings
    }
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

  /// Whether the answer is the review's result, in its schema's shape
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

    // Both reviews say of each earlier finding whether it's fixed or remains
    let earlier =
      result["earlier"].array != nil
      && result["earlier"].elements.allSatisfy {
        $0["id"].string != nil && $0["status"].isIn("fixed", "remains") && $0["note"].string != nil
      }
    if type == "code" {
      for part in ["code", "ui"] {
        guard result[part]["summary"].string != nil, validFindings(result[part]["findings"]),
          result[part]["findings"].elements.allSatisfy({
            $0["id"].string != nil && $0["route"].isIn("implementation", "design")
          })
        else {
          return false
        }
      }
      guard uiApplies || result["ui"]["findings"].elements.isEmpty else {
        return false
      }

      return earlier
    }
    return validFindings(result["findings"]) && result["findings"].elements.allSatisfy { $0["id"].string != nil }
      && earlier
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
    // A recorded answer prints a line per finding; one the flow didn't record, as it came, bounded
    if digest.isEmpty == false {
      Log.write(digest.joined(separator: "\n"))
    } else if result.isEmpty == false {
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
    // flow.sh resumes or rechecks the review itself, so this names no command, and a log only when the run failed
    let files =
      result.isEmpty
      ? "Its log: \(ctx.relative(logPath)), and the reviewer's output: \(ctx.relative(outPath))"
      : "Its answer: \(ctx.relative(resultPath))\(status == "failed" ? ", and its log: \(ctx.relative(logPath))" : "")"
    let why = reason.isEmpty || ".?!".contains(reason.last ?? ".") ? reason : reason + "."
    Log.write("Review \(reviewID) run \(run): \(status). \(why) \(files)")
    return code
  }
}
