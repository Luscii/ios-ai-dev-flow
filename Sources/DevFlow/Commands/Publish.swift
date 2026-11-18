import Foundation
import TaskEngine

/// publish.sh: a task's review candidate, once it passes the final local gate: pushed, as its new PR or an
/// update of the PR the task already has, with a report of its local checks and review and its selected
/// screenshots. See "Task progress" in Docs/development-process.md. Tests: Scripts/tests/test-publish.sh
public enum PublishCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    var rest = arguments[...]
    var title = ""
    var body = ""
    var screenshots: [String] = []
    while let argument = rest.popFirst() {
      switch argument {
      case "--body",
        "--screenshot",
        "--title":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        switch argument {
        case "--title":
          title = value
        case "--body":
          body = ctx.absolute(value)
        default:
          screenshots.append(value)
        }

      default:
        throw Failure("Unknown option: \(argument)")
      }
    }

    try ctx.requireCommand("gh")
    let task = try Task.current(ctx)
    var state = try task.load()
    // The project's PR options, from the config the task started with, as every gate reads it (Docs/options.md)
    let options = Project(json: state.config)
    let local = options.prLocalReport
    let candidate = state.lastCandidate
    let candidateID = candidate["id"].int ?? 0
    let commit = candidate["commit"].string ?? ""
    var pr = state.json["pr"]["number"].int.map(String.init) ?? ""
    let branch = ctx.currentBranch ?? ""
    // A PR opened by hand for the branch, or one a lost task state doesn't record, is updated, not duplicated: the
    // repository's own, as gh lists a fork's PR from a branch of the same name too
    if pr.isEmpty, branch.isEmpty == false {
      let open = ctx.capture(
        [
          "gh", "pr", "list", "--head", branch, "--state", "open", "--json", "number,isCrossRepository", "--jq",
          "[.[] | select(.isCrossRepository | not)][0].number",
        ],
        errorOutput: .discard,
      )
      if open.succeeded, let number = Int(open.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) {
        pr = String(number)
        Log.info("PR #\(pr) is open for \(branch), though the task hadn't recorded it. Updating it")
      }
    }

    if pr.isEmpty, title.isEmpty || body.isEmpty {
      throw Failure(
        "A new PR needs its title and its body, the filled-in PR template: publish.sh --title <title> --body <file>"
      )
    }
    if body.isEmpty == false, ctx.fileExists(body) == false {
      throw Failure("No body file \(body)")
    }
    // The ticket is the one the task started with, and the title is checked before anything changes, an adopted PR's
    // own included
    let ticket = state.ticket ?? ""
    var problems = PublishLint.title(title, pattern: options.prTitle)
    if title.isEmpty, pr.isEmpty == false {
      let current = ctx.capture(["gh", "pr", "view", pr, "--json", "title", "--jq", ".title"], errorOutput: .terminal)
      guard current.succeeded else {
        throw Failure("Couldn't read PR #\(pr)'s title from GitHub, so nothing was pushed or changed. Run this again.")
      }

      problems += PublishLint.title(
        current.stdout.trimmingCharacters(in: .whitespacesAndNewlines), pattern: options.prTitle,
      )
    }
    try refuse(problems)
    // A branch that doesn't merge cleanly into origin/main is neither pushed nor published, nor is a release whose
    // merge with it holds a changelog file the release didn't gather
    try ctx.requireMergeable()
    if ctx.isFramework {
      try ChangesCommand.requireGathered(ctx)
    }
    // Nor is a size past the limit the developer hasn't approved. Their own run with PR_SIZE_OVERRIDE records the
    // approval on the task, so the state is read again, for the report to show it
    let size = try PRSizeCommand.check(ctx, commit: commit)
    state = try task.load()

    // The screenshots: captures of this candidate only, each with alt text. An update of a PR that already shows
    // this candidate's screenshots keeps them unless new ones are named, rather than asking for them again
    let directory = "\(task.directory)/candidates/\(candidateID)/pr"
    try? FileManager.default.removeItem(atPath: directory)
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    var attachments: [String] = []
    var images = ""
    let shown = state.json["publications"].elements.last
    let keeps =
      pr.isEmpty == false && screenshots.isEmpty && candidate["ui"]["applies"].bool == true
      && shown?["candidate"] == candidate["id"] && shown?["complete"].bool == true
    let captures = candidate["ui"]["captures"].elements.map { "\($0["id"].int ?? 0) \($0["caption"].string ?? "")" }
    let listed = captures.isEmpty ? "none" : captures.joined(separator: "; ")
    if candidate["ui"]["applies"].bool == true, screenshots.isEmpty, keeps == false {
      throw Failure(
        "Candidate \(candidateID) changes what a screen shows. Choose its screenshots: publish.sh --screenshot <capture id>. Its captures: \(listed)"
      )
    }
    for screenshot in screenshots {
      let id =
        screenshot.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
      guard let capture = candidate["ui"]["captures"].elements.first(where: { id == "\($0["id"].int ?? -1)" }) else {
        // One kept since the candidate was recorded, of the source it shows, reaches the PR only on a new candidate,
        // which the reviewer reads, as the PR shows only captures the reviewer judged
        let manifest = try EvidenceCommand.paths(ctx).2
        let kept = (try? JSON.read(file: URL(fileURLWithPath: manifest)))?.elements.first {
          id == "\($0["id"].int ?? -1)"
        }
        if let kept, kept["dropped"] == .null,
          EvidenceCommand.shows(kept, tree: candidate["tree"].string ?? "", ctx: ctx)
        {
          throw Failure(
            "Capture \(id) shows candidate \(candidateID)'s source, but was kept after the candidate was recorded, so the reviewer hasn't judged it. A new candidate of the commit has it, for the reviewer to read, with no check run again: task.sh back S6 --reason <why>. Candidate \(candidateID)'s captures: \(listed)"
          )
        }
        throw Failure("Capture \(id) isn't one of candidate \(candidateID)'s captures: \(listed)")
      }

      var alt = capture["caption"].string ?? ""
      if let hash = screenshot.firstIndex(of: "#") {
        alt = String(screenshot[screenshot.index(after: hash)...])
      }
      alt = alt.filter { $0 != "[" && $0 != "]" && $0 != "\n" }
      if alt.isEmpty {
        throw Failure("Capture \(id) has no caption. Give its alt text: publish.sh --screenshot \(id)#<what it shows>")
      }
      let source = capture["copy"].string ?? ""
      // Names without spaces, so the body's references match the attachments gh uploads
      let name = "screenshot-\(id).\((source as NSString).pathExtension)"
      // A capture given twice is copied once, as cp overwrote it
      try? FileManager.default.removeItem(atPath: "\(directory)/\(name)")
      try FileManager.default.copyItem(atPath: source, toPath: "\(directory)/\(name)")
      attachments += ["--attach", "\(name)#\(alt)"]
      images += "![\(alt)](\(name))\n\n"
    }
    if attachments.isEmpty == false {
      for command in ["create", "edit"]
      where ctx.capture(["gh", "pr", command, "--help"], errorOutput: .merge).stdout.contains("--attach") == false {
        let version = ctx.capture(["gh", "--version"]).lines.first ?? "gh"
        throw Failure(
          "\(version) can't attach images to a PR, which needs 2.99.0 or later. Upgrade it: brew upgrade gh"
        )
      }
    }

    // An update once the developer's review started returns the task to the PR stage itself, as task.sh back PR would
    let startPR = { (started: inout TaskState) in
      if started.stageStatus("S9") != "pending", started.stageStatus("S10") == "pending" {
        try started.back(
          to: "PR", reason: "publish.sh updates PR #\(pr) with candidate \(candidateID)", fixes: [], by: "",
        )
      }
      // The PR stage starts only while S8 still passes the candidate the worktree holds
      try started.setStage(
        "PR", "active", reason: "", designSha: task.designSha(started), detected: [], head: task.headCommit(),
        material: task.material(started),
      )
    }
    // Both on a copy of the state, and once every refusal below has passed, on the state as it's saved then, so a
    // refused publish changes nothing
    try startPR(&state)

    // The body: the template's sections, from --body or the PR, and the report of the candidate. A body gh
    // can't read stops the update here, before the push, rather than replace the PR's with the report alone.
    var base = ""
    var current = ""
    if body.isEmpty || keeps {
      let view = ctx.capture(["gh", "pr", "view", pr, "--json", "body", "--jq", ".body"], errorOutput: .terminal)
      guard view.succeeded else {
        throw Failure("Couldn't read PR #\(pr)'s body from GitHub, so nothing was pushed or changed. Run this again.")
      }

      // GitHub's editor saves a body with "\r\n" line endings, which no line below would match
      current = view.stdout.replacing("\r\n", with: "\n")
    }
    if body.isEmpty == false {
      base = ((try? String(contentsOfFile: body, encoding: .utf8)) ?? "").replacing("\r\n", with: "\n")
    } else {
      // The body GitHub has, with any edit the developer made there, takes pr-size's count as its Size
      base = PublishLint.sized(current, count: size)
      if base != current {
        Log.info("PR #\(pr) keeps its body, with its Size at pr-size's count, \(size)")
      }
    }
    if keeps {
      // The report's image lines, as gh rewrote them to the uploaded files
      images += split(current, local: local).owned.filter { $0.hasPrefix("![") }.map { $0 + "\n\n" }.joined()
      if images.isEmpty {
        throw Failure(
          "PR #\(pr) shows no screenshots of candidate \(candidateID). Choose them: publish.sh --screenshot <capture id>. See: evidence.sh list --candidate \(commit)"
        )
      }
      Log.info("PR #\(pr) keeps the screenshots it shows of candidate \(candidateID)")
    }

    let kept = split(base, local: local).kept
    // The report quotes the review's words, which mustn't break the body's rules either. A local one holds no images
    let report = try report(state, images: local ? "" : images, size: size).map(PublishLint.neutralize)
    // The body's closing attribution stays its end, after the report: its "🤖 Generated with" line, and the blank
    // lines and links after it, such as the session's link Claude Code gives on a line of its own
    var sections = trim(kept)
    var attribution: [String] = []
    if let start = sections.lastIndex(where: { $0.hasPrefix("🤖 Generated with") }),
      sections[(start + 1)...].allSatisfy({
        $0.trimmingCharacters(in: .whitespaces).isEmpty || $0.wholeMatch(of: /https?:\/\/\S+/) != nil
      })
    {
      attribution = [""] + sections[start...]
      sections = trim(sections[..<start])
    }
    let block = local ? localSections(state, images: images) : [reportStart] + trim(report) + [reportEnd]
    let text = (sections + (block.isEmpty ? [] : [""] + block) + attribution).joined(separator: "\n") + "\n"
    // The body as GitHub will get it: its sections against the template and the candidate, and all of it against
    // what never goes on a PR. The Flags rule reads the flags the task's config names, as the gates read theirs
    let flags = try flagChanges(ctx, config: state.config, commit: commit)
    let facts = PublishLint.Facts(
      size: size, ticket: state.ticket.map { $0.isEmpty ? "" : noteName($0) } ?? "",
      schema: state.classifiedRisks.contains("schema"), flags: flags,
    )
    // The project's attribution patterns, over the body and each commit's message since origin/main
    let commits = options.prAttribution.isEmpty ? [] : ctx.gitOutput(["rev-list", "origin/main..\(commit)"]).lines
    let attributed =
      PublishLint.attribution(text, patterns: options.prAttribution, what: "The body")
      + commits.filter { $0.isEmpty == false }.flatMap { sha in
        PublishLint.attribution(
          ctx.git(["show", "-s", "--format=%B", sha]) ?? "", patterns: options.prAttribution,
          what: "Commit \(sha.prefix(7))'s message",
        )
      }
    try refuse(
      PublishLint.body(sections.joined(separator: "\n"), template: template(ctx), facts: facts)
        + PublishLint.forbidden(text, template: template(ctx))
        + (NSOrderedSet(array: attributed).array as? [String] ?? attributed)
    )
    try text.write(toFile: "\(directory)/body.md", atomically: true, encoding: .utf8)
    // The ticket's note as the task took it, compared right before the push, as flow.sh compares it before every step,
    // so an edit made while publish prepared the PR stops it too
    var warned = false
    if let stop = try FlowCommand.checkTicket(task, warned: &warned) {
      throw Failure("\(stop) Nothing was pushed.")
    }
    // The PR stage's start, saved right before the push, the first thing that changes
    try task.update(startPR)

    Log.step("Pushing candidate \(candidateID) (\(commit.prefix(7)))")
    // With a lease: a candidate rebased on main replaces the PR's branch, as long as the branch is where this
    // worktree last saw it, with no commit this worktree never took in, as one the developer added on GitHub and a
    // fetch brought here. The marker tells the pre-push hook the push is publish's
    let pushed = ctx.with([PrePushCommand.marker: "1"]).run([
      "git", "push", "-u", "--force-with-lease", "--force-if-includes", "origin", "HEAD",
    ])
    if pushed != 0 {
      // So flow.sh's next stop names the push's remedy, which another run of publish.sh isn't
      try? task.update { $0.record(event: ["event": "push-refused", "candidate": .int(candidateID)]) }
      throw Failure(
        "git push exited with \(pushed), so nothing was published. A push refused as stale, or as updated since, means origin's \(branch) has commits this worktree doesn't, such as one the developer added on GitHub: ask the developer, then take them in (git pull --rebase origin \(branch)) and go through the flow again."
      )
    }

    // gh reads the body's image references relative to its folder, so it runs from there with the same names
    var arguments: [String]
    if pr.isEmpty {
      arguments = [
        "gh", "pr", "create", "--base", "main", "--head", branch, "--title", title, "--body-file", "body.md",
      ]
      arguments += options.prDraft ? ["--draft"] : []
    } else {
      arguments = ["gh", "pr", "edit", pr]
      if title.isEmpty == false {
        arguments += ["--title", title]
      }
      arguments += ["--body-file", "body.md"]
    }
    // gh opens or updates the PR and marks it ready, and the publication is recorded, all under the task's lock,
    // which a return holds too while it marks the PR a draft (Task.holdPR). So one runs wholly before the other: a
    // return that came first is found here, and nothing is opened or marked ready for the candidate it invalidated,
    // and one that comes after finds the PR to mark
    var link = ""
    var uploaded = false
    var draft: String?
    var review = ""
    var reported = true
    try task.update { current in
      guard current.stageStatus("PR") == "active", current.lastCandidate["id"] == candidate["id"] else {
        throw Failure(
          "The task went back while publish.sh ran, so candidate \(candidateID) isn't published: go through the flow again."
        )
      }

      // gh's errors are read, so a run that publishes nothing names its cause, and shown when it publishes all the
      // same
      let published = ctx.capture(arguments + attachments, in: directory)
      let errors = published.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let url = url(in: published.text) else {
        throw Failure("gh didn't publish the candidate: \(errors.isEmpty ? published.text : errors)")
      }

      if errors.isEmpty == false {
        Log.write(errors, to: .stderr)
      }
      // A PR it updated is marked ready, whoever made it a draft, a return or the developer. One just opened is
      // ready. With pr.draft it opens a draft, which only the developer marks ready, so an update leaves it as it is
      if pr.isEmpty == false, options.prDraft == false {
        let ready = ctx.capture(["gh", "pr", "ready", pr], errorOutput: .merge)
        draft = ready.succeeded ? nil : ready.text
      }
      (link, uploaded) = (url, published.succeeded)
      pr = String(url.split(separator: "/").last ?? "")
      review = "\(ctx.root)/\(Project.folder)/review/\(pr)"
      // A local report is kept for the developer's review. One that can't be written leaves the publication
      // incomplete, as a failed attachment does
      if local {
        try? FileManager.default.createDirectory(atPath: review, withIntermediateDirectories: true)
        let file = trim(report).joined(separator: "\n") + "\n"
        reported = (try? file.write(toFile: "\(review)/report.md", atomically: true, encoding: .utf8)) != nil
      }
      // A PR whose attachments partly failed, or that GitHub didn't mark ready, is still saved, so the next run
      // updates it rather than opening another, and gets the same housekeeping, since the candidate is pushed
      // either way
      try current.published(number: Int(pr) ?? 0, url: url, complete: uploaded && draft == nil && reported)
    }
    let url = link

    // GitHub can be slow to show the push, which mark-viewed waits for: its failure is reported once the review
    // material is written, since the PR is published either way. A project can turn the ticks off
    var unviewed: Error?
    do {
      try options.prViewed ? MarkViewedCommand.run([pr], ctx: ctx) : ()
    } catch {
      unviewed = error
    }
    // The captures' page is the candidate's: an earlier candidate's goes, and only one that changes a screen gets
    // its own, for the developer and the PR's reviewer
    try? FileManager.default.removeItem(atPath: "\(review)/index.html")
    try? FileManager.default.removeItem(atPath: "\(review)/captures")
    let visual = candidate["ui"]["applies"].bool == true
    if ticket.isEmpty == false || visual {
      try FileManager.default.createDirectory(atPath: review, withIntermediateDirectories: true)
    }
    // A note gone from its path, which the compare warned of before the push, has no copy
    if ticket.isEmpty == false, ctx.fileExists(ticket) {
      try? FileManager.default.removeItem(atPath: "\(review)/ticket.md")
      try FileManager.default.copyItem(atPath: ticket, toPath: "\(review)/ticket.md")
    }
    var page = ""
    if visual {
      page = try EvidenceCommand.page(
        candidate["ui"]["captures"].elements, title: "PR #\(pr) captures",
        summary:
          "Candidate \(candidateID), \(commit.prefix(7)): every capture its local review judged. The PR shows the ones chosen for it.",
        in: review,
      )
    }
    if let draft {
      throw Failure(
        "PR #\(pr) is updated, but GitHub didn't mark it ready for review, so it's still a draft: \(draft). Run this again."
      )
    }
    if uploaded == false {
      let options = screenshots.lazy.map { "--screenshot '\($0.replacing("'", with: #"'\''"#))'" }.joined(
        separator: " "
      )
      throw Failure(
        "PR #\(pr) is published, but some screenshots didn't upload. Run this again to update it\(options.isEmpty ? "" : ", with the same --screenshot options: \(options)")."
      )
    }
    if reported == false {
      throw Failure(
        "PR #\(pr) is published, but its report couldn't be written to \(review)/report.md. Run this again to update it."
      )
    }
    if let unviewed {
      FlowCommand.report(unviewed)
      throw Failure(
        "PR #\(pr) is published\(page.isEmpty ? "" : ", with its captures' page at \(page)"), but its uncounted files aren't ticked as viewed. Once GitHub shows the push, tick them: ./Scripts/mark-viewed.sh \(pr)"
      )
    }
    Log.success("Candidate \(candidateID) is PR #\(pr): \(url). Run flow.sh: the developer reviews it next (S9).")
    if page.isEmpty == false {
      Log.info(
        "Its captures' page: \(page). Present it to the developer as an Artifact, or open it locally and give them its path. It never goes on the PR."
      )
    }
  }

  // MARK: Internal

  /// The report's place in the PR's body, so an update replaces it and keeps the rest
  static let reportStart = "<!-- local-review:start -->"
  static let reportEnd = "<!-- local-review:end -->"
  /// With a local report, the sections publish writes after the body's own, which a template mustn't use
  static let localHeadings = (screenshots: "## Screenshots", followUps: "## Follow-ups")

  static let usage = """
    Usage: publish.sh [--title <title>] [--body <file>] [--screenshot <capture id>[#<alt text>]]...

    Opens or updates the PR of the candidate S8 passed, with its local review's report. Its rules, and what it refuses
    before anything is pushed, are in Docs/development-process.md's Task progress ("Publishing the candidate").

    Options:
      --title <title>                         The PR's title, a plain imperative sentence; a new PR needs it
      --body <file>                           The filled-in PR template; a new PR needs it, and an update keeps the PR's own without it
      --screenshot <capture id>[#<alt text>]  A visual candidate's capture for the PR, with its caption, or the text after #, as alt text
      -h, --help                              Show this help message
    """

  /// The report of the candidate: its commit, its checks, where the time went, the review's outcomes, and
  /// each finding fixed, decided by the developer, or deferred
  static func report(_ state: TaskState, images: String, size: Int) throws -> [String] {
    let candidate = state.lastCandidate
    let s7 = try state.stage("S7")
    // The review the report describes: the candidate's, or for a change the developer asked for, the last one before it
    let review =
      s7["review"] != .null
      ? s7["review"] : (s7["history"].elements.compactMap { $0["review"] != .null ? $0["review"] : nil }.last ?? .null)
    let runs = state.review(review["id"].int ?? 0)["runs"].elements
    let resultPath = runs.first { $0["run"] == review["run"] }?["result"].string ?? ""
    let answer = (try? JSON.read(file: URL(fileURLWithPath: resultPath))) ?? .null
    let directed =
      s7["directed"] != .null && s7["directed"]["commit"] == candidate["commit"]
        && (review == .null || review["commit"] != candidate["commit"]) ? s7["directed"] : .null
    let reviewedCandidate =
      review != .null
      ? (state.json["candidates"].elements.first { $0["id"] == review["candidate"] } ?? .null) : candidate
    func outcome(_ part: String) -> String {
      switch review[part]["outcome"].string {
      case "accepted":
        "accepted"
      case "changes-required":
        "changes required"
      case "not-applicable":
        "not applicable"
      default:
        "null"
      }
    }
    func sentence(_ text: String) -> String {
      if text.isEmpty {
        text
      } else {
        (text.hasSuffix(".") ? String(text.dropLast()) : text) + "."
      }
    }
    // The reviewer that ran the review: a later switch of the session leaves it as it was
    let who = state.review(review["id"].int ?? 0)["reviewer"]
    let short = { (value: JSON) in String((value.string ?? "").prefix(7)) }
    let timings = state.timingsText(end: Date().timeIntervalSince1970, summary: true)
    let checks = state.checks(on: candidate["commit"].string ?? "").map {
      "\($0["name"].string ?? "") \($0["status"].string ?? "")"
    }

    var lines = [
      "## Local review",
      "",
      "Candidate \(candidate["id"].int ?? 0), `\(short(candidate["commit"]))`, from `origin/main` at `\(short(candidate["base"]))`, passed the final local gate. If the PR's head isn't `\(short(candidate["commit"]))`, this report doesn't cover it.",
      "",
      "**Local checks**, run on `\(short(candidate["commit"]))` on the developer's computer, not GitHub CI: \(checks.joined(separator: ", ")).",
      "",
    ]
    let approval = state.sizeApproval
    if let limit = approval["limit"].int, size > limit {
      lines += [
        "**Size**: \(size) counted lines, past the \(limit)-line limit, which the developer approved up to \(approval["count"].int ?? 0) lines on \((approval["at"].string ?? "").prefix(10)): \(sentence(approval["reason"].string ?? ""))",
        "",
      ]
    }
    // Each step approved.sh ran on the developer's yes, which their review sees as the reviewer did
    let ran = "Ran on the developer's yes"
    for step in state.approvedSteps {
      lines += ["**\(ran)**\(sentence(String(TaskState.approvedLine(step).dropFirst(ran.count))))", ""]
    }
    // Each fix beyond the ticket the developer allowed with no finding's id, as the reviewer's handoff gave it
    for beyond in state.json["extended"].elements {
      lines += [
        "**Beyond the ticket**, on the developer's word at \(beyond["stage"].string ?? ""): \(sentence(beyond["reason"].string ?? ""))",
        "",
      ]
    }
    lines += ["**Timings**: \(timings).", ""]
    let reviewer = "\(who["model"].string ?? "") at \(who["effort"].string ?? "")"
    if let reason = who["reason"].string {
      lines.append("**Same-family reviewer**, as the config allows: \(sentence(reason))")
      lines.append("")
    }
    if let none = state.json["hook"]["none"].string {
      lines.append("**Started without the agents' hook**, which saw no start of the task: \(sentence(none))")
      lines.append("")
    }
    // The reasons that passed the candidate's gates, as the run's record gives them, a directed candidate's too,
    // which no reviewer reads
    let escapes = state.lastEscapes
    if escapes.isEmpty == false {
      lines += ["**Escapes**, the reasons the candidate's gates passed on:", ""] + escapes.map { "- \(sentence($0))" }
      lines.append("")
    }
    if directed != .null {
      lines.append(
        "**Change requested by the developer** at S9, not independently reviewed, since it is exactly what they asked: \(sentence(directed["reason"].string ?? ""))"
      )
      lines.append("")
      if review != .null {
        lines.append(
          "**Last independent review**, of candidate \(review["candidate"].int ?? 0) (`\(short(review["commit"]))`) by \(reviewer), review \(review["id"].int ?? 0) run \(review["run"].int ?? 0):"
        )
      } else {
        lines.append("**Independent review**: none on this task. The developer skipped it on the earlier candidates.")
      }
    } else if s7["status"].string == "skipped" {
      // The skip is the developer's decision, with its reason recorded, and S8 passed the candidate on it
      lines.append(
        "**Independent review**: skipped by the developer's decision. \(sentence(s7["reason"].string ?? ""))"
      )
    } else {
      var line = "**Independent review** by \(reviewer), review \(review["id"].int ?? 0) run \(review["run"].int ?? 0)"
      if review["coverage"] != .null {
        line += ", \(review["coverage"]["scope"].string ?? ""): \(review["coverage"]["reason"].string ?? "")"
      }
      lines.append(line + ":")
    }
    if review != .null {
      lines.append("")
      lines.append("- Code: \(outcome("code")). \(answer["code"]["summary"].string ?? "")")
      let ui =
        reviewedCandidate["ui"]["applies"].bool == true
        ? (answer["ui"]["summary"].string ?? "") : (reviewedCandidate["ui"]["reason"].string ?? "")
      lines.append("- UI/UX: \(outcome("ui")). \(sentence(ui))")
    }
    // The code review's findings, and the design review's after them, each after its rounds as the checklist counts
    // them, and with what became of each
    let lists = [
      ("Findings", state.json["findings"].elements, state.rounds, "fixes"),
      ("Design findings", state.json["designFindings"].elements, state.designRounds, "revisions"),
    ]
    for (title, findings, rounds, of) in lists where title == "Findings" || findings.isEmpty == false {
      lines += ["", "**\(title)**, after \(rounds) round\(rounds == 1 ? "" : "s") of \(of):", ""]
      if findings.isEmpty {
        lines.append("None.")
      }
      for finding in findings {
        let part = ["ui": "UI/UX", "design": "design"][finding["part"].string ?? ""] ?? "code"
        var line =
          "- \(finding["id"].string ?? "") \(finding["severity"].string ?? ""), \(part), `\(finding["location"].string ?? "")`: \(sentence(finding["evidence"].string ?? "")) "
        if finding["status"].string == "fixed" {
          line += "Fixed: \(sentence(finding["notes"].elements.last?["note"].string ?? ""))"
        } else if finding["decision"]["kind"].string == "accept" {
          line += "Risk accepted by the developer: \(sentence(finding["decision"]["reason"].string ?? ""))"
        } else if finding["decision"]["kind"].string == "reject" {
          line += "Rejected by the developer: \(sentence(finding["decision"]["reason"].string ?? ""))"
        } else {
          line += "Deferred: \(finding["remedy"].string ?? "")"
        }
        lines.append(line)
      }
    }
    if images.isEmpty == false {
      lines += ["", "**Screenshots** of candidate \(candidate["id"].int ?? 0):", ""]
      lines += images.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
    return lines
  }

  /// A body's own lines, and publish's: the report between its markers, and with a local report the sections under
  /// publish's two headings, each up to the next heading or the body's closing attribution
  static func split(_ body: String, local: Bool) -> (kept: [String], owned: [String]) {
    var kept: [String] = []
    var owned: [String] = []
    var report = false
    var section = false
    for line in body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
      if line.hasPrefix("## ") || line.hasPrefix("🤖 Generated with") {
        section = local && [localHeadings.screenshots, localHeadings.followUps].contains(line)
      }
      report = report || line == reportStart
      if report || section {
        owned.append(line)
      } else {
        kept.append(line)
      }
      report = report && line != reportEnd
    }
    return (kept, owned)
  }

  /// With a local report, what publish writes after the body's sections: the chosen screenshots, and each finding
  /// neither fixed nor decided as a follow-up, in plain words that name no reviewer or model
  static func localSections(_ state: TaskState, images: String) -> [String] {
    var lines: [String] = []
    if images.isEmpty == false {
      lines += [localHeadings.screenshots, ""]
      lines += trim(images.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }
    let deferred = (state.json["findings"].elements + state.json["designFindings"].elements).filter {
      $0["status"].string != "fixed" && ["accept", "reject"].contains($0["decision"]["kind"].string ?? "") == false
    }
    if deferred.isEmpty == false {
      lines += (lines.isEmpty ? [] : [""]) + [localHeadings.followUps, ""]
      lines += deferred.map {
        let line = "- `\($0["location"].string ?? "")`: \($0["evidence"].string ?? "") \($0["remedy"].string ?? "")"
        return PublishLint.neutralize(line.replacing("\n", with: " "))
      }
    }
    return lines
  }

  /// The lines without their trailing blank ones
  static func trim(_ lines: some Collection<String>) -> [String] {
    var trimmed = Array(lines)
    while let last = trimmed.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
      trimmed.removeLast()
    }
    return trimmed
  }

  /// The last PR URL in gh's output
  static func url(in output: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: #"https://[^ ]+/pull/[0-9]+"#) else {
      return nil
    }

    return regex.matches(in: output, range: NSRange(output.startIndex..., in: output)).last.flatMap {
      Range($0.range, in: output).map { String(output[$0]) }
    }
  }
}
