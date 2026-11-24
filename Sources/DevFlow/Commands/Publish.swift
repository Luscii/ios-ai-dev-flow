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

    // A merged PR has nothing to publish, as it has nothing to go back to: its state is read before anything is
    // pushed, and one GitHub didn't give pushes nothing either
    if let number = state.json["pr"]["number"].int {
      let known = task.prState(number)
      if known == "MERGED" {
        throw Failure(Task.merged(number, "nothing is left to publish, and nothing was pushed"))
      }
      guard ["OPEN", "CLOSED"].contains(known) else {
        throw Failure(
          "Couldn't read PR #\(number)'s state from GitHub, so nothing was pushed or changed. Run this again."
        )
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
    // The ticket is the one the task started with
    let ticket = state.ticket
    // A branch that doesn't merge cleanly into origin/main is neither pushed nor published
    try ctx.requireMergeable()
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
    // A stage that refuses the PR says so before the size's line, which counts the last candidate, not the worktree
    var trial = state
    try startPR(&trial)
    // Nor is a size past the limit the developer hasn't approved, which the task records, read again for the report
    // to show it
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
      && shown?["candidate"] == candidate["id"] && (shown?["complete"] == true || shown?["uploaded"] == true)
    if candidate["ui"]["applies"].bool == true, screenshots.isEmpty, keeps == false {
      let captures = candidate["ui"]["captures"].elements.map { "\($0["id"].int ?? 0) \($0["caption"].string ?? "")" }
      throw Failure(
        "Candidate \(candidateID) changes what a screen shows. Choose its screenshots: publish.sh --screenshot <capture id>. Its captures: \(captures.joined(separator: "; "))"
      )
    }
    for screenshot in screenshots {
      let id =
        screenshot.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
      guard let capture = candidate["ui"]["captures"].elements.first(where: { id == "\($0["id"].int ?? -1)" }) else {
        throw Failure(
          "Capture \(id) doesn't show candidate \(candidateID). See: evidence.sh list --candidate \(commit)"
        )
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
      base = sized(current, count: size)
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
    // The report quotes the review's words, neutralized, so they put on the PR nothing that never goes on one. A
    // local one holds no images
    let report = try report(state, images: local ? "" : images, size: size).map(neutralize)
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
    // The project's attribution patterns, over the body and the message of each commit the branch adds
    let commits = options.prAttribution.isEmpty ? [] : ctx.gitOutput(["rev-list", "origin/main..\(commit)"]).lines
    let attributed =
      Self.attribution(text, patterns: options.prAttribution, what: "The body")
      + commits.filter { $0.isEmpty == false }.flatMap { sha in
        Self.attribution(
          ctx.git(["show", "-s", "--format=%B", sha]) ?? "", patterns: options.prAttribution,
          what: "Commit \(sha.prefix(7))'s message",
        )
      }
    if attributed.isEmpty == false {
      throw Failure(
        "Nothing was pushed or published:\n"
          + (NSOrderedSet(array: attributed).array as? [String] ?? attributed)
          .lazy
          .map { "- \($0)." }
          .joined(separator: "\n")
      )
    }
    try text.write(toFile: "\(directory)/body.md", atomically: true, encoding: .utf8)
    // The PR stage's start, saved right before the push, the first thing that changes
    try task.update(startPR)

    Log.step("Pushing candidate \(candidateID) (\(commit.prefix(7)))")
    // With a lease: a candidate rebased on main replaces the PR's branch, as long as the branch is where this
    // worktree last saw it, with no commit this worktree never took in, as one the developer added on GitHub and a
    // fetch brought here. The marker tells the pre-push hook the push is publish's. Origin's tracking refs whose
    // branch is gone go first, or the lease would expect one there: a name a merged PR's branch had, or the PR's
    // branch deleted on GitHub, is pushed as the new branch it is
    let pruned = ctx.gitOutput(["remote", "prune", "origin"])
    let pushed = ctx.with([PrePushCommand.marker: "1"]).run([
      "git", "push", "-u", "--force-with-lease", "--force-if-includes", "origin", "HEAD",
    ])
    if pushed != 0 {
      // So flow.sh's next stop names the push's remedy, which another run of publish.sh isn't
      try? task.update {
        $0.record(event: ["event": "push-refused", "candidate": .int(candidateID), "pruned": .bool(pruned.succeeded)])
      }
    }
    if pushed != 0, pruned.succeeded == false {
      throw Failure(
        "git push exited with \(pushed), so nothing was published. Before it, git remote prune origin failed, so the push may have been refused for a tracking ref of a branch origin no longer has: \(pruned.stderr.split(whereSeparator: \.isNewline).first ?? ""). Once git remote prune origin passes, run ./Scripts/publish.sh again."
      )
    }
    if pushed != 0 {
      throw Failure(
        pr.isEmpty
          ? "git push exited with \(pushed), so nothing was published. A first push refused as stale, or as updated since, means origin already has a branch named \(branch), with commits this worktree never had, as an earlier PR's branch left there. Never pull them in: ask the developer, whose step removing origin's branch is, then run this again."
          : "git push exited with \(pushed), so nothing was published. A push refused as stale, or as updated since, means origin's \(branch) has commits this worktree doesn't, such as one the developer added on GitHub: ask the developer, then take them in (git pull --rebase origin \(branch)) and go through the flow again."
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
      // A local report is kept for the developer's review. One that can't be written leaves the publication
      // incomplete, as a failed attachment does
      if local {
        let folder = "\(ctx.root)/\(Project.folder)/review/\(pr)"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = trim(report).joined(separator: "\n") + "\n"
        reported = (try? file.write(toFile: "\(folder)/report.md", atomically: true, encoding: .utf8)) != nil
      }
      // A PR whose attachments partly failed, or that GitHub didn't mark ready, is still saved, so the next run
      // updates it rather than opening another, and gets the same housekeeping, since the candidate is pushed
      // either way
      try current.published(number: Int(pr) ?? 0, url: url, complete: uploaded && draft == nil && reported)
      if uploaded {
        current.uploadedScreenshots()
      }
    }
    let url = link

    // The captures' page is the candidate's: an earlier candidate's goes, and only one that changes a screen gets
    // its own, for the developer and the PR's reviewer
    let review = "\(ctx.root)/\(Project.folder)/review/\(pr)"
    try? FileManager.default.removeItem(atPath: "\(review)/index.html")
    try? FileManager.default.removeItem(atPath: "\(review)/captures")
    let visual = candidate["ui"]["applies"].bool == true
    try FileManager.default.createDirectory(atPath: review, withIntermediateDirectories: true)
    // A chore's context notes stand for its ticket in every local review, so the PR's reviewer gets the task's copies
    if ticket.isEmpty {
      try? FileManager.default.removeItem(atPath: "\(review)/context")
      try? FileManager.default.copyItem(atPath: "\(task.directory)/context", toPath: "\(review)/context")
    }
    // A note gone from its path has no copy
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
  /// With a local report, the sections publish writes after the body's own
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

  /// The body with the first count in its Size section, made pr-size's count
  static func sized(_ body: String, count: Int) -> String {
    var lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let heading = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## Size" }) else {
      return body
    }

    let end = lines[(heading + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
    if let line = lines[(heading + 1)..<end].firstIndex(where: { $0.contains(/\d+/) }) {
      lines[line] = lines[line].replacing(/\d+/, with: String(count), maxReplacements: 1)
    }
    return lines.joined(separator: "\n")
  }

  /// Text publish quotes in its report, such as a finding's evidence, with no HTML comment, Artifact link or mention
  /// that starts a cloud agent, which never go on a PR
  static func neutralize(_ text: String) -> String {
    var text = text.replacing("<!--", with: "&lt;!--")
    for link in ["claude.ai/code/artifact", "claude.ai/artifact"] {
      text = text.replacingOccurrences(
        of: #"(https?://)?"# + NSRegularExpression.escapedPattern(for: link) + #"(?:[^\s)\]>]*[^\s)\]>.,;:!?])?"#,
        with: "(artifact link removed)", options: [.regularExpression, .caseInsensitive],
      )
    }
    return text.replacingOccurrences(
      of: "@+(claude|codex)", with: "$1", options: [.regularExpression, .caseInsensitive],
    )
  }

  /// The report of the candidate: its commit, its checks, where the time went, the developer's decisions, the review's
  /// outcomes, and each finding fixed, rejected or accepted by the developer, or left
  static func report(_ state: TaskState, images: String, size: Int) throws -> [String] {
    let candidate = state.lastCandidate
    let s7 = try state.stage("S7")
    // The review the report describes: the candidate's, or for a change the developer asked for, the last one before it
    let review =
      s7["review"] != .null
      ? s7["review"] : (s7["history"].elements.last { $0["review"] != .null }?["review"] ?? .null)
    let runs = state.review(review["id"].int ?? 0)["runs"].elements
    let resultPath = runs.first { $0["run"] == review["run"] }?["result"].string ?? ""
    let answer = (try? JSON.read(file: URL(fileURLWithPath: resultPath))) ?? .null
    let directed = s7["directed"]["commit"] == candidate["commit"]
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
      case "pending":
        "pending, its captures unreviewed"
      default:
        "null"
      }
    }
    // The reviewer that ran the review: a later switch of the session leaves it as it was
    let record = state.review(review["id"].int ?? 0)
    let who = record["reviewer"]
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
    lines += ["**Timings**: \(timings).", ""]
    let reviewer =
      "\(who["model"].string ?? "") at \(who["effort"].string ?? ""), through `\(record["cli"].string ?? "")`"
    if let reason = who["reason"].string {
      lines.append("**Same-family reviewer**, as the config allows: \(sentence(reason))")
      lines.append("")
    }
    // The reasons that passed the candidate's gates, as the run's record gives them, a directed candidate's too,
    // which no reviewer reads
    let escapes = state.lastEscapes
    if escapes.isEmpty == false {
      lines += ["**Escapes**, the reasons the candidate's gates passed on:", ""] + escapes.map { "- \(sentence($0))" }
      lines.append("")
    }
    // What the developer decided besides the findings and the size, each as the session recorded it, for their check
    // at the merge: a design they approved, their answer to a review's questions, and a round of fixes they granted
    let on = { (record: JSON) in "on \((record["at"].string ?? "").prefix(10))" }
    let decisions =
      state.json["approvals"].elements.map {
        "The developer approved design v\($0["design"].int ?? 0) for \(state.titles(of: [$0["risk"].string ?? ""])) \(on($0)): \(sentence($0["reason"].string ?? ""))"
      }
      + state.json["answers"].elements.map {
        "Review \($0["review"].int ?? 0) asked the developer at \($0["stage"].string ?? ""): \($0["questions"].string ?? "") The developer answered \(on($0)): \(sentence($0["answer"].string ?? ""))"
      }
      + state.json["grants"].elements.map {
        "The developer granted a round of fixes past those allowed \(on($0)): \(sentence($0["reason"].string ?? ""))"
      }
    if decisions.isEmpty == false {
      lines += ["**The developer's decisions**, in the session's account of what they said:", ""]
      lines += decisions.map { "- \($0)" } + [""]
    }
    // An earlier candidate's review, whose outcomes follow for a candidate no reviewer read
    let last =
      "**Last independent review**, of candidate \(review["candidate"].int ?? 0) (`\(short(review["commit"]))`) by \(reviewer), review \(review["id"].int ?? 0) run \(review["run"].int ?? 0):"
    let skipped = s7["status"].string == "skipped"
    // A skip after a review of this very candidate leaves nothing of it unread
    let read = review["candidate"] == candidate["id"]
    if directed || skipped {
      // What no reviewer read, and what the developer said for each return they asked for since the candidate reviewed,
      // as the run recorded them, so a request the session took over, or one a skip followed, keeps its words: the
      // session's claim that a change is exactly theirs isn't the report's. A candidate recorded again on the commit
      // reviewed has only its captures unread
      var unread = "`\(short(candidate["base"]))..\(short(candidate["commit"]))`, all of the branch"
      if review != .null {
        unread =
          review["commit"] == candidate["commit"]
          ? "candidate \(candidate["id"].int ?? 0) as recorded, its captures included: its commit, `\(short(candidate["commit"]))`, is the one read as candidate \(review["candidate"].int ?? 0)"
          : "`\(short(review["commit"]))..\(short(candidate["commit"]))`, what the branch gained since candidate \(review["candidate"].int ?? 0)"
      }
      let events = state.json["events"].elements
      let since = events.lastIndex { $0["event"] == "candidate" && $0["id"] == review["candidate"] } ?? -1
      let asked = events[(since + 1)...]
        .filter { $0["event"] == "back" && $0["by"] == "developer" }
        .compactMap { $0["reason"].string }
      if asked.isEmpty == false {
        lines.append(
          "**Change requested by the developer** at S9, not independently reviewed: \(sentence(asked.joined(separator: "; "))) No reviewer read \(unread)."
        )
        lines.append("")
      }
      if skipped {
        // The skip is the developer's decision, with its reason recorded, and S8 passed the candidate on it
        lines.append(
          "**Independent review**: skipped by the developer's decision. \(sentence(s7["reason"].string ?? ""))\(asked.isEmpty && read == false ? " No reviewer read \(unread)." : "")"
        )
        lines += review != .null ? ["", last] : []
      } else if review != .null {
        lines.append(last)
      } else {
        lines.append("**Independent review**: none on this task. The developer skipped it on the earlier candidates.")
      }
    } else {
      var line = "**Independent review** by \(reviewer), review \(review["id"].int ?? 0) run \(review["run"].int ?? 0)"
      if review["coverage"] != .null {
        line += ", \(review["coverage"]["scope"].string ?? ""): \(review["coverage"]["reason"].string ?? "")"
      }
      lines.append(line + ":")
    }
    if review != .null {
      lines.append("")
      // A visual candidate's code is reviewed on its diff before its captures, in a run of its own, whose words and
      // coverage the code's outcome gives
      let code = review["code"]
      var label = "Code"
      var codeAnswer = answer
      if let run = code["run"].int, run != review["run"].int || code["review"] != review["id"] {
        let entry = state.review(code["review"].int ?? 0)["runs"].elements.first { $0["run"].int == run } ?? .null
        codeAnswer = (try? JSON.read(file: URL(fileURLWithPath: entry["result"].string ?? ""))) ?? .null
        let coverage = entry["coverage"]
        label =
          "Code, review \(code["review"].int ?? 0) run \(run), on the diff before the captures\(coverage == .null ? "" : ", \(coverage["scope"].string ?? ""): \(coverage["reason"].string ?? "")")"
      }
      lines.append("- \(label): \(outcome("code")). \(codeAnswer["code"]["summary"].string ?? "")")
      let ui =
        reviewedCandidate["ui"]["applies"].bool == true
        ? (answer["ui"]["summary"].string ?? "") : (reviewedCandidate["ui"]["reason"].string ?? "")
      lines.append("- UI/UX\(label == "Code" ? "" : ", on the captures"): \(outcome("ui")). \(sentence(ui))")
    }
    // The design as the session built it, with what its review read, whose findings blocked nothing
    let designReview = (try? state.stage("S3"))?["review"] ?? .null
    let version = state.design["version"].int ?? 0
    let design =
      designReview["design"].int.map {
        ", which block nothing: review \(designReview["id"].int ?? 0) read design v\($0)\($0 == version ? "" : ", and the session revised it since as v\(version)")"
      } ?? ""
    // The code review's findings after its rounds as the checklist counts them, and the design review's after them,
    // each with what became of it
    let lists = [
      (
        "Findings", state.json["findings"].elements,
        ", after \(state.rounds) round\(state.rounds == 1 ? "" : "s") of fixes",
      ),
      ("Design findings", state.json["designFindings"].elements, design),
    ]
    for (title, findings, after) in lists where title == "Findings" || findings.isEmpty == false {
      lines += ["", "**\(title)**\(after):", ""]
      if findings.isEmpty {
        lines.append("None.")
      }
      for finding in findings {
        let part = ["ui": "UI/UX", "design": "design"][finding["part"].string ?? ""] ?? "code"
        var line =
          "- \(finding["id"].string ?? "") \(finding["severity"].string ?? ""), \(part), `\(finding["location"].string ?? "")`: \(sentence(finding["evidence"].string ?? "")) "
        // The developer's decision first, whatever a later review answered of the finding, then that review's note
        let fixed =
          finding["status"].string == "fixed" ? sentence(finding["notes"].elements.last?["note"].string ?? "") : nil
        let remedy = sentence(finding["remedy"].string ?? "")
        if let decided = TaskState.decided(finding) {
          line += sentence(decided) + (fixed.map { " A later review answered it fixed: \($0)" } ?? "")
        } else if let fixed {
          line += "Fixed: \(fixed)"
        } else {
          // Only a Low finding waits: any other left as it was found is still open
          line += "\(finding["severity"].string == "Low" ? "Unfixed" : "Open"): \(remedy)"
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
  /// neither fixed nor decided as a follow-up, in plain words that name no reviewer, model, severity or finding's id
  static func localSections(_ state: TaskState, images: String) -> [String] {
    var lines: [String] = []
    if images.isEmpty == false {
      lines += [localHeadings.screenshots, ""]
      lines += trim(images.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }
    let left = (state.json["findings"].elements + state.json["designFindings"].elements).filter {
      $0["status"].string != "fixed" && TaskState.decided($0) == nil
    }
    if left.isEmpty == false {
      lines += (lines.isEmpty ? [] : [""]) + [localHeadings.followUps, ""]
      lines += left.map {
        let line =
          "- `\($0["location"].string ?? "")`: \(sentence($0["evidence"].string ?? "")) \(sentence($0["remedy"].string ?? ""))"
        return neutralize(line.replacing("\n", with: " "))
      }
    }
    return lines
  }

  /// The text ending with one period, or empty as it is
  static func sentence(_ text: String) -> String {
    if text.isEmpty {
      text
    } else {
      (text.hasSuffix(".") ? String(text.dropLast()) : text) + "."
    }
  }

  /// A problem for each of the project's pr.attribution patterns the text matches, ignoring case, with what
  /// matched, and for each that isn't a regular expression, which would check nothing
  static func attribution(_ text: String, patterns: [String], what: String) -> [String] {
    patterns.compactMap { pattern in
      guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
        return "pr.attribution's \"\(pattern)\" isn't a regular expression, so it checks nothing"
      }

      return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        .flatMap { Range($0.range, in: text) }
        .map { "\(what) matches the attribution pattern \"\(pattern)\": \"\(text[$0])\"" }
    }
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
