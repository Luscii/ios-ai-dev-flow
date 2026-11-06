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
    var ticket = ""
    var artifact = ""
    var screenshots: [String] = []
    while let argument = rest.popFirst() {
      switch argument {
      case "--artifact",
        "--body",
        "--screenshot",
        "--ticket",
        "--title":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        switch argument {
        case "--title":
          title = value
        case "--body":
          body = ctx.absolute(value)
        case "--screenshot":
          screenshots.append(value)
        case "--ticket":
          ticket = ctx.absolute(value)
        default:
          artifact = ctx.absolute(value)
        }

      default:
        throw Failure("Unknown option: \(argument)")
      }
    }

    try ctx.requireCommand("gh")
    let task = try Task.current(ctx)
    var state = try task.load()
    let candidate = state.lastCandidate
    let candidateID = candidate["id"].int ?? 0
    let commit = candidate["commit"].string ?? ""
    var pr = state.json["pr"]["number"].int.map(String.init) ?? ""
    let branch = ctx.currentBranch ?? ""
    // A PR opened by hand for the branch, or one a lost task state doesn't record, is updated, not duplicated
    if pr.isEmpty, branch.isEmpty == false {
      let open = ctx.capture(
        ["gh", "pr", "list", "--head", branch, "--state", "open", "--json", "number", "--jq", ".[0].number"],
        errorOutput: .discard,
      )
      if open.succeeded, let number = Int(open.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) {
        pr = String(number)
        Log.info("PR #\(pr) is open for \(branch), though the task hadn't recorded it. Updating it")
      }
    }

    if pr.isEmpty, title.isEmpty || body.isEmpty {
      throw Failure("A new PR needs its title and its body, the filled-in PR template: --title <title> --body <file>")
    }
    if body.isEmpty == false, ctx.fileExists(body) == false {
      throw Failure("No body file \(body)")
    }
    // The ticket is the one the task started with. The title, the artifact and the ticket are checked before
    // anything changes, an adopted PR's own title included.
    let recorded = state.ticket
    let resolved = { (path: String) in (path as NSString).resolvingSymlinksInPath }
    if let recorded, ticket.isEmpty == false, resolved(ticket) != resolved(recorded) {
      throw Failure(
        recorded.isEmpty
          ? "The task started with --no-ticket, so its PR names no ticket: leave --ticket out"
          : "The task's ticket is \(recorded): leave --ticket out, and publish uses it"
      )
    }
    if ticket.isEmpty, let recorded {
      ticket = recorded
    }
    var problems = PublishLint.title(title)
    if title.isEmpty, pr.isEmpty == false {
      let current = ctx.capture(["gh", "pr", "view", pr, "--json", "title", "--jq", ".title"], errorOutput: .terminal)
      guard current.succeeded else {
        throw Failure("Couldn't read PR #\(pr)'s title from GitHub, so nothing was pushed or changed. Run this again.")
      }

      problems += PublishLint.title(current.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    if candidate["ui"]["applies"].bool == true, artifact.isEmpty {
      problems.append(
        "Candidate \(candidateID) changes what a screen shows: give the reviewer its Artifact, --artifact <folder>"
      )
    }
    if artifact.isEmpty == false {
      problems += PublishLint.artifact(artifact)
    }
    try refuse(problems)
    // A branch that doesn't merge cleanly into origin/main is neither pushed nor published
    try ctx.requireMergeable()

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
    if candidate["ui"]["applies"].bool == true, screenshots.isEmpty, keeps == false {
      let captures = candidate["ui"]["captures"].elements.map { "\($0["id"].int ?? 0) \($0["caption"].string ?? "")" }
      throw Failure(
        "Candidate \(candidateID) changes what a screen shows. Choose its screenshots: --screenshot <capture id>. Its captures: \(captures.joined(separator: "; "))"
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
        throw Failure("Capture \(id) has no caption. Give its alt text: --screenshot \(id)#<what it shows>")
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
    if state.stageStatus("S9") != "pending", state.stageStatus("S10") == "pending" {
      try task.back(to: "PR", reason: "publish.sh updates PR #\(pr) with candidate \(candidateID)")
    }
    // The PR stage starts only while S8 still passes the candidate the worktree holds
    try task.update { state in
      try state.setStage(
        "PR", "active", reason: "", candidate: "", designSha: task.designSha(state), detected: [],
        head: task.headCommit(),
        material: task.material(state),
      )
    }
    state = try task.load()

    // The body: the template's sections, from --body or the PR, and the report of the candidate. A body gh
    // can't read stops the update here, before the push, rather than replace the PR's with the report alone.
    var base = ""
    var current = ""
    if body.isEmpty || keeps {
      let view = ctx.capture(["gh", "pr", "view", pr, "--json", "body", "--jq", ".body"], errorOutput: .terminal)
      guard view.succeeded else {
        throw Failure("Couldn't read PR #\(pr)'s body from GitHub, so nothing was pushed or changed. Run this again.")
      }

      current = view.stdout
    }
    if body.isEmpty == false {
      base = (try? String(contentsOfFile: body, encoding: .utf8)) ?? ""
    } else {
      base = current
    }
    if keeps {
      // The report's image lines, as gh rewrote them to the uploaded files
      var report = false
      for line in current.split(separator: "\n").map(String.init) {
        if line == reportStart {
          report = true
        } else if line == reportEnd {
          report = false
        } else if report, line.hasPrefix("![") {
          images += line + "\n\n"
        }
      }
      if images.isEmpty {
        throw Failure(
          "PR #\(pr) shows no screenshots of candidate \(candidateID). Choose them: --screenshot <capture id>. See: evidence.sh list --candidate \(commit)"
        )
      }
      Log.info("PR #\(pr) keeps the screenshots it shows of candidate \(candidateID)")
    }

    var kept: [String] = []
    var skipping = false
    for line in base.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
      if line == reportStart {
        skipping = true
      }
      if skipping == false {
        kept.append(line)
      }
      if line == reportEnd {
        skipping = false
      }
    }
    // The report quotes the review's words, which mustn't break the body's rules either
    let report = try report(state, images: images).map(PublishLint.neutralize)
    // The body's closing attribution stays its last line, after the report
    var sections = trim(kept)
    var attribution: [String] = []
    if let last = sections.last, last.hasPrefix("🤖 Generated with") {
      attribution = ["", last]
      sections = trim(sections.dropLast())
    }
    let text =
      (sections + [""] + [reportStart] + trim(report) + [reportEnd] + attribution).joined(separator: "\n") + "\n"
    // The body as GitHub will get it: its sections against the template and the candidate, and all of it against
    // what never goes on a PR
    let flags = try flagChanges(ctx)
    let facts = try PublishLint.Facts(
      size: PRSizeCommand.count(ctx, commit: commit), ticket: state.ticket.map { $0.isEmpty ? "" : noteName($0) },
      schema: state.classifiedRisks.contains("schema"), flagCases: flags.cases, gating: flags.gating,
    )
    try refuse(
      PublishLint.body(sections.joined(separator: "\n"), template: template(ctx), facts: facts)
        + PublishLint.forbidden(text)
    )
    try text.write(toFile: "\(directory)/body.md", atomically: true, encoding: .utf8)

    Log.step("Pushing candidate \(candidateID) (\(commit.prefix(7)))")
    // With a lease: a candidate rebased on main replaces the PR's branch, as long as the branch is where this
    // worktree last saw it. The marker tells the pre-push hook the push is publish's
    let pushed = ctx.with([PrePushCommand.marker: "1"]).run([
      "git", "push", "-u", "--force-with-lease", "origin", "HEAD",
    ])
    if pushed != 0 {
      throw Exit(pushed)
    }

    // gh reads the body's image references relative to its folder, so it runs from there with the same names
    var arguments: [String]
    if pr.isEmpty {
      arguments = [
        "gh", "pr", "create", "--base", "main", "--head", branch, "--title", title, "--body-file", "body.md",
      ]
    } else {
      arguments = ["gh", "pr", "edit", pr]
      if title.isEmpty == false {
        arguments += ["--title", title]
      }
      arguments += ["--body-file", "body.md"]
    }
    let published = ctx.capture(arguments + attachments, in: directory, errorOutput: .terminal)
    let output = published.text
    guard let url = url(in: output) else {
      throw Failure("gh didn't publish the candidate: \(output)")
    }

    pr = String(url.split(separator: "/").last ?? "")
    // A PR whose attachments partly failed is still saved, so the next run updates it rather than opening
    // another, and gets the same housekeeping, since the candidate is pushed either way
    try task.update { try $0.published(number: Int(pr) ?? 0, url: url, complete: published.succeeded) }

    try MarkViewedCommand.run([pr], ctx: ctx)
    if ticket.isEmpty == false || artifact.isEmpty == false {
      let review = "\(ctx.root)/\(Project.folder)/review/\(pr)"
      try FileManager.default.createDirectory(atPath: review, withIntermediateDirectories: true)
      if ticket.isEmpty == false {
        try? FileManager.default.removeItem(atPath: "\(review)/ticket.md")
        try FileManager.default.copyItem(atPath: ticket, toPath: "\(review)/ticket.md")
      }
      if artifact.isEmpty == false {
        try copyContents(of: artifact, to: review)
      }
    }
    if published.succeeded == false {
      throw Failure("PR #\(pr) is published, but some screenshots didn't upload. Run this again to update it.")
    }
    Log.success(
      "Candidate \(candidateID) is PR #\(pr): \(url). The developer reviews it next (S9), and only the developer merges."
    )
    try Log.write(task.load().show())
  }

  // MARK: Internal

  /// The report's place in the PR's body, so an update replaces it and keeps the rest
  static let reportStart = "<!-- local-review:start -->"
  static let reportEnd = "<!-- local-review:end -->"

  static let usage = """
    Usage: publish.sh [--title <title>] [--body <file>] [--screenshot <capture id>[#<alt text>]]...
                      [--ticket <note>] [--artifact <folder>]

    Publishes the candidate S8 passed: pushes the branch, then opens its PR with --title and --body, the
    filled-in PR template, or updates the PR the task already has, or the branch's open PR when the task
    hasn't recorded one, keeping its body unless --body replaces it. Either way it adds a report of the candidate, its local checks, its review's code and UI/UX
    outcomes, and its findings: fixed, decided by the developer, or deferred. A UI candidate's screenshots are
    the captures named with --screenshot, uploaded to GitHub with their captions, or the text after #, as
    alt text; an update keeps the ones the PR shows of the same candidate unless --screenshot names new
    ones. An update once the developer's review started returns the task to the PR stage itself. Then it ticks
    the uncounted files as viewed, and copies the ticket and the artifact's folder for the reviewer to
    .dev/review/<PR number>/. The artifact never goes on the PR.

    It refuses, before anything is pushed: a title with a type prefix (feat:) or a trailing period, the given
    one or the PR's own; a body missing a heading of the PR template, keeping an HTML comment, linking an
    Artifact, or mentioning @claude or @codex; a Size other than pr-size's count; a Ticket that doesn't name
    the note the task started with, or isn't None for --no-ticket; a Schema change that isn't No or Yes as
    the classification's schema risk says; a Flags that says None while the diff adds or removes a
    DevelopmentFlag case, or names one while it neither does nor changes a line calling isEnabled(; and a
    visual candidate without --artifact, whose index.html shows every image in its folder. --ticket defaults
    to the task's ticket.

    Options:
      -h, --help    Show this help message
    """

  /// The report of the candidate: its commit, its checks, where the time went, the review's outcomes, and
  /// each finding fixed, decided by the developer, or deferred
  static func report(_ state: TaskState, images: String) throws -> [String] {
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
    let rounds = max(state.json["reviewed"].elements.count - 1, 0)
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
      "**Timings**: \(timings).",
      "",
    ]
    let reviewer = "\(who["model"].string ?? "") at \(who["effort"].string ?? "")"
    if let reason = who["reason"].string {
      lines.append("**Same-family reviewer**, as the config allows: \(sentence(reason))")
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
    lines.append("")
    lines.append("**Findings**, after \(rounds) round\(rounds == 1 ? "" : "s") of fixes:")
    lines.append("")
    let findings = state.json["findings"].elements
    if findings.isEmpty {
      lines.append("None.")
    }
    for finding in findings {
      var line =
        "- \(finding["id"].string ?? "") \(finding["severity"].string ?? ""), \(finding["part"].string == "ui" ? "UI/UX" : "code"), `\(finding["location"].string ?? "")`: \(finding["evidence"].string ?? "") "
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
    if images.isEmpty == false {
      lines += ["", "**Screenshots** of candidate \(candidate["id"].int ?? 0):", ""]
      lines += images.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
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

  /// cp -R source/. destination/: the folder's contents, over what's there
  static func copyContents(of source: String, to destination: String) throws {
    guard let enumerator = FileManager.default.enumerator(atPath: source) else {
      return
    }

    while let path = enumerator.nextObject() as? String {
      let from = "\(source)/\(path)"
      let to = "\(destination)/\(path)"
      var isDirectory: ObjCBool = false
      FileManager.default.fileExists(atPath: from, isDirectory: &isDirectory)
      if isDirectory.boolValue {
        try FileManager.default.createDirectory(atPath: to, withIntermediateDirectories: true)
      } else {
        try FileManager.default.createDirectory(
          atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
        )
        try? FileManager.default.removeItem(atPath: to)
        try FileManager.default.copyItem(atPath: from, toPath: to)
      }
    }
  }
}
