import Foundation

/// changes.sh: the changelog's entries waiting for a release, one file per PR in Changes/, named after its branch,
/// so that no PR's merge makes another conflict. A file's first line names its kind, "Kind: patch", "Kind: minor"
/// or "Kind: major", by the changelog's rule. Its entry for the changelog follows, and under "## History", its
/// dated entries for the History, Docs/development-history.md. release gathers them: it names the version from the
/// largest kind, writes the entries under it in CHANGELOG.md in the order their PRs merged into origin/main, with
/// their migrations after them under the version's "### Migration", puts the History
/// entries at the top of the History's, newest first, and deletes the files. Only the framework's own checkout keeps
/// them. See "Releases" in Docs/development-process.md.
/// Tests: ChangesTests and Scripts/tests/test-changes.sh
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
      throw Failure("Gather the files waiting for a release: changes.sh release")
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
        "log", "-z", "--first-parent", "--no-renames", "--diff-filter=A", "--name-only", "--format=", "origin/main",
        "--",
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

  static let usage = """
    Usage: changes.sh release

    The changelog's entries waiting for a release, one file per PR in Changes/<branch>.md, in dev-flow-work's own checkout.
    Their rules are in AGENTS.md and Docs/development-process.md's Releases.

    Commands:
      release  Gather the files into the next version on the release's branch: CHANGELOG.md, Docs/development-history.md, the files deleted
    """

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
  /// no text on its line takes it from the lines under it: bullets go one level up, each a bullet of the list with a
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
        let lines = under.map { line in
          let line = line.dropFirst(min(indent, line.prefix { $0 == " " }.count))
          return line.hasPrefix("- ") ? capital(line.dropFirst(2)) : String(line)
        }
        return [lines.joined(separator: "\n")]
      }
      under = under.dropFirst()
    }
    return [([capital(text)] + under).joined(separator: "\n")]
  }

  /// The entries without their migration bullets, and the bullets that say more than none, in the same order, each
  /// without its "Migration: ", which the heading says. A migration bullet is a line "- Migration: …" at column 0,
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
        if bullet.count > 1 || bullet[0].wholeMatch(of: /- Migration: [Nn][Oo][Nn][Ee]\.?[ \t]*/) == nil {
          migrations += migration(bullet)
        }
      }
      let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty == false {
        kept.append(text)
      }
    }
    return (kept, migrations)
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
}
