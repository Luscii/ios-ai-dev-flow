import Foundation

/// changes.sh: the changelog's entries waiting for a release, one file per PR in Changes/, named after its branch,
/// so that no PR's merge makes another conflict. A file's first line names its kind, "Kind: patch", "Kind: minor"
/// or "Kind: major", by the changelog's rule. Its entry for the changelog follows, and under "## History", its
/// dated entries for the History, Docs/development-history.md. release gathers them: it names the version from the
/// largest kind, writes the entries under it in CHANGELOG.md in the order their PRs merged into origin/main, with
/// their migrations after them under the version's "### Migration", those before the bump first, puts the History
/// entries at the top of the History's, newest first, and deletes the files. Only the framework's own checkout keeps
/// them, and task.sh candidate requires a branch's there. See "Releases" in Docs/development-process.md.
/// Tests: ChangesTests, Scripts/tests/test-changes.sh and test-task.sh
public enum ChangesCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard ctx.isFramework else {
      throw Failure("Only dev-flow-work's own checkout keeps changelog files, since a project keeps no changelog")
    }
    guard arguments == ["release"] else {
      throw Failure("Gather the files waiting for a release: dev changes release")
    }

    // A run that stopped partway leaves its writes behind, and a release on top of them would release twice
    guard ctx.isDirty == false else {
      throw Failure("Commit or discard the changes first: a release gathers the files as committed")
    }
    guard ctx.gitOutput(["fetch", "--quiet", "origin", "main"], errorOutput: .terminal).succeeded else {
      throw Failure(
        "Couldn't fetch origin main, whose history orders the files. Run this again once it fetches: git fetch origin main"
      )
    }

    let files = entries(ctx.paths(["ls-files", "-z", "--", "\(folder)/"]))
    // origin/main's files that HEAD lacks: ones an earlier run of the release deleted, or ones merged since the
    // branch last took in origin/main
    let behind = entries(ctx.paths(["ls-tree", "-r", "-z", "--name-only", "origin/main", "--", "\(folder)/"]))
      .filter { files.contains($0) == false }
    if behind.isEmpty == false {
      let base = ctx.git(["merge-base", "origin/main", "HEAD"]) ?? "origin/main"
      let deleted = ctx.paths(["diff", "--name-only", "-z", "--no-renames", "--diff-filter=D", base, "HEAD", "--"])
      let gathered = behind.filter(deleted.contains)
      throw Failure(
        gathered.isEmpty
          ? "origin/main has \(behind.joined(separator: ", ")), which this branch doesn't. Merge origin/main first, so the release gathers every merged PR's entry"
          : "This branch deleted \(gathered.joined(separator: ", ")), which origin/main still has: an earlier run of the release gathered them. Revert the release's commits, merge origin/main, and run this again, so one release gathers every file"
      )
    }
    guard files.isEmpty == false else {
      throw Failure("No file waits in \(folder)/, so there's nothing to release")
    }

    // Every file is read and placed before anything is written, so a refusal leaves the worktree as it was
    let changes = try files.map { file in
      try Change.read((try? String(contentsOfFile: "\(ctx.root)/\(file)", encoding: .utf8)) ?? "", named: file)
    }
    let order = mergeOrder(
      ctx.paths([
        "log", "-z", "--first-parent", "--diff-filter=A", "--name-only", "--format=", "origin/main", "--",
        "\(folder)/",
      ])
    )
    let unmerged = files.filter { order[$0] == nil }
    guard unmerged.isEmpty else {
      throw Failure(
        "origin/main's history adds no \(unmerged.joined(separator: ", ")): a release gathers only the files of PRs merged into main"
      )
    }

    let changelogPath = "\(ctx.root)/CHANGELOG.md"
    let changelog = (try? String(contentsOfFile: changelogPath, encoding: .utf8)) ?? ""
    guard let last = Framework.version(in: changelog) else {
      throw Failure("CHANGELOG.md names no version to release after (a \"## <major>.<minor>.<patch>\" heading)")
    }

    let historyPath = "\(ctx.root)/\(history)"
    let historyText = try? String(contentsOfFile: historyPath, encoding: .utf8)
    let merged = zip(files, changes).sorted { order[$0.0, default: 0] < order[$1.0, default: 0] }.map(\.1)
    let blocks = merged.enumerated().flatMap { merge, change in
      change.history.enumerated().map { Block(dated: $1, merge: merge, index: $0) }
    }
    guard blocks.isEmpty || historyText != nil else {
      throw Failure("\(history) is missing, so the History entries have no file to go in")
    }

    let version = next(after: last, kind: changes.map(\.kind).max() ?? .patch)
    try released(changelog, version: version, entries: merged.map(\.entry))
      .write(toFile: changelogPath, atomically: true, encoding: .utf8)
    if blocks.isEmpty == false, let historyText {
      do {
        try historied(historyText, blocks: blocks).write(toFile: historyPath, atomically: true, encoding: .utf8)
      } catch {
        throw Failure(
          "CHANGELOG.md has \(version)'s entries, but \(history) couldn't be written: \(error.localizedDescription). Restore both before running this again: git checkout -- CHANGELOG.md \(history)"
        )
      }
    }
    for file in files {
      try FileManager.default.removeItem(atPath: "\(ctx.root)/\(file)")
    }
    // The folder goes with its last file, as git, which keeps no empty folder, sees it
    if (try? FileManager.default.contentsOfDirectory(atPath: "\(ctx.root)/\(folder)"))?.isEmpty == true {
      try? FileManager.default.removeItem(atPath: "\(ctx.root)/\(folder)")
    }
    Log.info(
      "\(version) gathers \(files.count) file\(files.count == 1 ? "" : "s"). Write its intro under its heading in CHANGELOG.md, pin it in Templates/Tool/Package.swift, and commit"
    )
    Log.write(version)
  }

  // MARK: Internal

  /// A change's kind, by the changelog's rule: a fix that changes no contract, a stricter gate or an optional
  /// config key whose absence keeps the old behavior, or a change a project must migrate
  enum Kind: Int, Comparable {
    case patch
    case minor
    case major

    // MARK: Internal

    static func < (lhs: Kind, rhs: Kind) -> Bool {
      lhs.rawValue < rhs.rawValue
    }
  }

  /// A dated entry of the History: its date, and its text, continuation lines included
  struct Dated: Equatable {
    let date: String
    let text: String
  }

  /// A file's kind, its entry for the changelog, and its dated entries for the History
  struct Change: Equatable {
    let kind: Kind
    let entry: String
    let history: [Dated]

    /// The file read, or refused with what it lacks, naming it. Lines end at "\n" or "\r\n"
    static func read(_ text: String, named name: String) throws -> Change {
      let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
      guard let first = lines.first?.wholeMatch(of: /Kind: (patch|minor|major)[ \t]*/),
        let kind = ["patch": Kind.patch, "minor": .minor, "major": .major][String(first.1)]
      else {
        throw Failure("\(name) names no kind on its first line: Kind: patch, Kind: minor or Kind: major")
      }

      let rest = Array(lines.dropFirst())
      let heading = rest.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "## History" }
      let entry = rest[..<(heading ?? rest.endIndex)]
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard entry.isEmpty == false else {
        throw Failure("\(name) has no entry for the changelog after its kind")
      }

      var history: [Dated] = []
      for line in rest[(heading.map { $0 + 1 } ?? rest.endIndex)...] {
        if let dated = line.prefixMatch(of: /- \*\*([0-9]{4}-[0-9]{2}-[0-9]{2})\*\*/) {
          history.append(Dated(date: String(dated.1), text: line))
        } else if let last = history.popLast() {
          history.append(Dated(date: last.date, text: last.text + "\n" + line))
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty == false {
          throw Failure("\(name)'s History starts with no dated entry: - **YYYY-MM-DD**: <the decision>")
        }
      }
      if heading != nil, history.isEmpty {
        throw Failure("\(name) has a History heading with no dated entry under it: - **YYYY-MM-DD**: <the decision>")
      }
      return Change(
        kind: kind, entry: entry,
        history: history.map { Dated(date: $0.date, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) },
      )
    }

    /// Refuses an entry with no `- Migration:` bullet or an empty one, and a major one's that says none as the
    /// release reads it, as a project must migrate. The bullet runs on over its indented and blank lines
    func requireMigration(named name: String) throws {
      let lines = entry.split(separator: "\n", omittingEmptySubsequences: false)
      let bullet = lines.firstIndex { $0.hasPrefix("- Migration:") }.map { start in
        ([lines[start].dropFirst("- Migration:".count)]
          + lines[(start + 1)...].prefix { $0.isEmpty || $0.first == " " || $0.first == "\t" })
          .joined(separator: " ")
          .trimmingCharacters(in: .whitespaces)
      }
      guard let bullet, bullet.isEmpty == false else {
        throw Failure(
          "\(name) has no - Migration: bullet, or an empty one: say what a project does on the version that ships it beyond the bump's dev install, or - Migration: none. when nothing remains, as for a change that reaches a project only through what install writes, such as the AGENTS.md block or a skill"
        )
      }

      if kind == .major, ChangesCommand.migrations([entry]).migrations.isEmpty {
        throw Failure(
          "\(name) is Kind: major, a change a project must migrate, so its - Migration: bullet gives the commands and config edits, never none"
        )
      }
    }
  }

  /// A History entry to gather, with the position of its file's merge and its own position in the file
  struct Block {
    let dated: Dated
    let merge: Int
    let index: Int
  }

  /// The folder of the files waiting for a release
  static let folder = "Changes"

  /// The History, the dated decisions behind the process doc's rules, which only the framework's checkout keeps
  static let history = "Docs/development-history.md"

  /// The pages that describe the flow to its readers, which a change every project sees updates with it
  static let pages = ["README.md", "Docs/development-flow.html"]

  static let usage = """
    Usage: dev changes release

    The changelog's entries waiting for a release, one file per PR in Changes/<branch, with - for />.md, in dev-flow-work's own checkout.
    Their rules are in AGENTS.md and Docs/development-process.md's Releases.

    Commands:
      release  Gather the files into the next version on the release's branch: CHANGELOG.md, Docs/development-history.md, the files deleted
    """

  /// The file a branch adds: its name with "-" for "/"
  static func file(of branch: String) -> String {
    "\(folder)/\(branch.replacing("/", with: "-")).md"
  }

  /// The entries among paths: the Markdown files right in the folder
  static func entries(_ paths: [String]) -> [String] {
    paths.filter {
      $0.hasPrefix("\(folder)/") && $0.hasSuffix(".md") && $0.dropFirst(folder.count + 1).contains("/") == false
    }
  }

  /// Each file's position in the order its PR merged, oldest first, from a first-parent log of its adds, newest
  /// first: a name added again after a release counts at its newest add
  static func mergeOrder(_ adds: [String]) -> [String: Int] {
    var newest: [String] = []
    for file in adds where file.isEmpty == false && newest.contains(file) == false {
      newest.append(file)
    }
    return Dictionary(uniqueKeysWithValues: newest.reversed().enumerated().map { ($1, $0) })
  }

  /// The version after the last one, for the largest kind
  static func next(after version: String, kind: Kind) -> String {
    let parts = version.split(separator: ".").compactMap { Int($0) }
    guard parts.count == 3 else {
      return version
    }

    switch kind {
    case .major:
      return "\(parts[0] + 1).0.0"
    case .minor:
      return "\(parts[0]).\(parts[1] + 1).0"
    case .patch:
      return "\(parts[0]).\(parts[1]).\(parts[2] + 1)"
    }
  }

  /// The changelog with the version's heading and its entries, in merge order, before its first version, then
  /// their migrations under the version's own "### Migration", when any says more than none
  static func released(_ changelog: String, version: String, entries: [String]) -> String {
    var released = changelog
    let first = changelog.firstRange(of: #/^## [0-9]+\.[0-9]+\.[0-9]+[ \t\r]*$/#.anchorsMatchLineEndings())
    let gathered = migrations(entries)
    let list = gathered.migrations.isEmpty ? "" : "\n\n### Migration\n\n" + gathered.migrations.joined(separator: "\n")
    released.insert(
      contentsOf: "## \(version)\n\n" + gathered.entries.joined(separator: "\n") + list + "\n\n",
      at: first?.lowerBound ?? changelog.endIndex,
    )
    return released
  }

  /// A migration bullet as the version's list takes it: without its "Migration: ", and with a capital first. One with
  /// no text on its line takes it from the lines under it: bullets go one level up, each an item of the list with a
  /// capital of its own, and prose is the bullet's text. With nothing under it, it's left out, as a bare none is
  static func migration(_ bullet: [String]) -> [String] {
    let capital = { (text: Substring) in "- " + text.prefix(1).uppercased() + text.dropFirst() }
    var text = bullet[0].dropFirst("- Migration:".count).drop { $0 == " " }
    var under = bullet.dropFirst()
    if text.allSatisfy(\.isWhitespace) {
      under = under.drop { $0.allSatisfy(\.isWhitespace) }
      guard let first = under.first else {
        return []
      }

      let indent = first.prefix { $0 == " " }.count
      text = first.dropFirst(indent)
      if text.hasPrefix("- ") {
        var bullets: [[String]] = []
        for line in under {
          let line = line.dropFirst(min(indent, line.prefix { $0 == " " }.count))
          if line.hasPrefix("- ") {
            bullets.append([capital(line.dropFirst(2))])
          } else {
            bullets[bullets.count - 1].append(String(line))
          }
        }
        return bullets.map { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
      }
      under = under.dropFirst()
    }
    return [([capital(text)] + under).joined(separator: "\n")]
  }

  /// The entries without their migration bullets, and the bullets that say more than none, in the same order but those
  /// that start "Before the bump" first, as a project works down the list, each without its "Migration: ", which the
  /// heading says. A migration bullet is a line "- Migration: …" at column 0,
  /// with the indented lines after it and the blank lines between them, up to the next line at column 0. An entry
  /// that held only its migration is left out
  static func migrations(_ entries: [String]) -> (entries: [String], migrations: [String]) {
    var kept: [String] = []
    var migrations: [String] = []
    for entry in entries {
      var lines = entry.components(separatedBy: "\n")
      while let start = lines.firstIndex(where: { $0.hasPrefix("- Migration:") }) {
        let rest = lines[(start + 1)...]
        let next = rest.firstIndex { $0.isEmpty == false && $0.first?.isWhitespace == false } ?? lines.endIndex
        let end =
          rest[..<next].lastIndex { $0.trimmingCharacters(in: .whitespaces).isEmpty == false }.map { $0 + 1 }
          ?? start + 1
        let bullet = Array(lines[start..<end])
        lines.removeSubrange(start..<end)
        // None alone, over the bullet's lines, says none, which S6 refuses a major's: any other text is listed
        let text = bullet.joined(separator: " ").dropFirst("- Migration:".count).trimmingCharacters(in: .whitespaces)
        if text.wholeMatch(of: /[Nn][Oo][Nn][Ee]\.?/) == nil {
          migrations += migration(bullet)
        }
      }
      let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty == false {
        kept.append(text)
      }
    }
    let before = { (migration: String) in migration.hasPrefix("- Before the bump") }
    return (kept, migrations.filter(before) + migrations.filter { before($0) == false })
  }

  /// The History with the entries first, before its newest: newest first, a later merge first on the same date,
  /// then in their file's order, and a blank line after them, as it groups each release's
  static func historied(_ history: String, blocks: [Block]) -> String {
    let sorted = blocks.sorted { ($0.dated.date, $0.merge, $1.index) > ($1.dated.date, $1.merge, $0.index) }
    let text = sorted.map(\.dated.text).joined(separator: "\n") + "\n\n"
    let at = history.firstRange(of: #/^- /#.anchorsMatchLineEndings())?.lowerBound ?? history.endIndex
    // A blank line before them too, where the text before has none
    let before = history[..<at]
    let gap = before.hasSuffix("\n\n") ? "" : before.hasSuffix("\n") ? "\n" : "\n\n"
    var historied = history
    historied.insert(contentsOf: gap + text, at: at)
    return historied
  }

  /// Refuses S4's snapshot or a candidate of the framework's own checkout, the commit given, whose branch has no entry
  /// of its own (entry(of:changed:)), or adds or edits one the release couldn't read, unless the reason says why it
  /// needs none, and one that deletes a file its base holds, a rename included, unless the reason says why it goes,
  /// as a revert of that file's PR does. A release's branch needs none (requireGathered)
  static func requireEntry(branch: String, base: String, commit: String, reason: String, ctx: Context) throws {
    if try requireGathered(ctx, commit: commit) {
      return
    }
    let changed = changedEntries(base: base, commit: commit, ctx: ctx)
    let deleted = changed.filter { $0.status == "D" }.map(\.path)
    guard deleted.isEmpty || reason.isEmpty == false else {
      let what = deleted.count == 1 ? "another PR's entry" : "other PRs' entries"
      throw Failure(
        "This branch deletes \(what) waiting for the release, \(deleted.joined(separator: ", ")): git checkout \(base) -- \(deleted.joined(separator: " ")) puts \(deleted.count == 1 ? "it" : "them") back. Or say why, as a revert of that PR does: dev task stage S4 completed --no-changelog-reason <why>"
      )
    }

    // The changelog is the release's to write, from the waiting files
    if ctx.gitOutput(["diff", "--quiet", base, commit, "--", "CHANGELOG.md"]).succeeded == false {
      throw Failure(
        "This branch changes CHANGELOG.md, which only a release's branch writes: git checkout \(base) -- CHANGELOG.md puts it back, and the change's entry goes in \(file(of: branch))"
      )
    }
    for (_, file) in changed.filter({ $0.status != "D" }) {
      try Change.read(ctx.gitOutput(["show", "\(commit):./\(file)"]).stdout, named: file).requireMigration(named: file)
    }
    let file = file(of: branch)
    if let own = entry(of: branch, changed: changed) {
      guard reason.isEmpty || deleted.isEmpty == false else {
        throw Failure(
          "--no-changelog-reason is for a branch that adds or edits no changelog entry, or deletes another PR's, and this one has \(own)"
        )
      }

      return
    }
    // A change to the waiting file of an earlier PR whose branch had this name would lose its entry
    if ctx.git(["cat-file", "-e", "\(base):./\(file)"]) != nil {
      throw Failure(
        "\(file) holds an earlier PR's entry, waiting for its release, so this branch can't add its own. Do this work on a branch of another name: dev wt new <type>/<slug>"
      )
    }
    guard reason.isEmpty == false else {
      throw Failure(
        "This branch adds no changelog entry. Write it in \(file): its kind on the first line (Kind: patch, Kind: minor or Kind: major), then its entry. Or say why it needs none: dev task stage S4 completed --no-changelog-reason <why>"
      )
    }
  }

  /// The branch's own entry among the entries it changes: the file it adds under its name, or a waiting entry of
  /// another PR it edits, as a PR that replaces what that one says does. An edit of the file an earlier PR of this
  /// branch's name left isn't one, since this PR's entry would go into that one's
  static func entry(of branch: String, changed: [(status: String, path: String)]) -> String? {
    changed.first {
      ($0.status == "A" && $0.path == file(of: branch)) || ($0.status == "M" && $0.path != file(of: branch))
    }?
    .path
  }

  /// Each entry file the branch changes from base to commit, after its status, a rename as its old path's deletion
  /// and its new one's addition
  static func changedEntries(base: String, commit: String, ctx: Context) -> [(status: String, path: String)] {
    let statuses = ctx.paths(["diff", "--name-status", "-z", "--no-renames", base, commit, "--", "\(folder)/"])
    return stride(from: 0, to: statuses.count - 1, by: 2)
      .map { (status: statuses[$0], path: statuses[$0 + 1]) }
      .filter { entries([$0.path]).isEmpty == false }
  }

  /// Whether the commit, HEAD unless S4 gives its snapshot's, is a release's: its CHANGELOG.md names another first
  /// version than its merge base with origin/main does, as merged.sh tells a release's merge. A release is refused while its merge with origin/main holds a file
  /// waiting here, which a PR merged after the release gathered the others, with AGENTS.md's remedy
  @discardableResult
  static func requireGathered(_ ctx: Context, commit: String = "HEAD") throws -> Bool {
    let base = ctx.git(["merge-base", "origin/main", commit]) ?? "origin/main"
    let version = { (commit: String) in Framework.version(in: ctx.git(["show", "\(commit):./CHANGELOG.md"]) ?? "") }
    guard version(commit) != version(base) else {
      return false
    }

    let tree = ctx.gitOutput(["merge-tree", "--write-tree", "origin/main", commit]).lines.first ?? ""
    let waiting = entries(ctx.paths(["ls-tree", "-r", "-z", "--name-only", tree, "--", "\(folder)/"]))
    guard waiting.isEmpty else {
      throw Failure(
        "This release's merge with origin/main holds \(waiting.joined(separator: ", ")), which a PR merged after the release gathered the others. Revert the release's commits, merge origin/main, run ./Scripts/dev changes release again, then write the version's intro and its pin in Templates/Tool/Package.swift again"
      )
    }

    return true
  }

  /// Refuses S4's snapshot or a candidate of the framework's own checkout, the commit given, whose branch has its
  /// changelog entry and changes neither page that describes the flow, unless the reason says why neither describes
  /// what it changed
  static func requirePages(branch: String, base: String, commit: String, reason: String, ctx: Context) throws {
    let own = entry(of: branch, changed: changedEntries(base: base, commit: commit, ctx: ctx))
    let changed = ctx.paths(["diff", "--name-only", "-z", "--no-renames", base, commit, "--"] + pages)
    let names = pages.joined(separator: " nor ")
    guard own != nil, changed.isEmpty else {
      guard reason.isEmpty else {
        throw Failure(
          "--no-pages-reason is for a branch that has its changelog entry and changes neither \(names), and this one \(changed.isEmpty ? "has no entry" : "changes \(changed.joined(separator: " and "))")"
        )
      }

      return
    }
    guard reason.isEmpty == false else {
      throw Failure(
        "This branch has its changelog entry, a change every project sees, and changes neither \(names), which describe the flow. Update what they say of what it changed, or say why neither describes it: dev task stage S4 completed --no-pages-reason <why>"
      )
    }
  }
}
