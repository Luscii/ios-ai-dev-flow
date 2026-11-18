@testable import DevFlow
import Foundation
import Testing

/// What changes.sh reads and writes without git: a file's kind, entry and History, the merge order, the next
/// version, and the changelog and History a release writes. The release on a real repository is in
/// Scripts/tests/test-changes.sh, and the candidate's gate in test-task.sh.
struct ChangesTests {
  // MARK: Internal

  @Test func `a file names its kind, its entry, and its History's dated entries with their continuation lines`() throws
  {
    let change = try ChangesCommand.Change.read(
      "Kind: minor\r\n\r\n- The entry\r\n  - Its detail\r\n\r\n## History\r\n\r\n- **2026-11-07**: the decision\r\n  - Its part\r\n- **2026-11-06**: an earlier one\r\n",
      named: Self.name,
    )
    #expect(change.kind == .minor)
    #expect(change.entry == "- The entry\n  - Its detail")
    #expect(
      change.history == [
        .init(date: "2026-11-07", text: "- **2026-11-07**: the decision\n  - Its part"),
        .init(date: "2026-11-06", text: "- **2026-11-06**: an earlier one"),
      ]
    )
  }

  @Test func `a file without a History has none`() throws {
    let change = try ChangesCommand.Change.read("Kind: patch\n\n- The fix\n", named: Self.name)
    #expect(change == .init(kind: .patch, entry: "- The fix", history: []))
  }

  @Test(arguments: [
    ("- The entry\n", "names no kind on its first line"),
    ("Kind: huge\n\n- The entry\n", "names no kind on its first line"),
    ("Kind: minor\n\n", "has no entry for the changelog after its kind"),
    ("Kind: minor\n\n## History\n\n- **2026-11-07**: the decision\n", "has no entry for the changelog after its kind"),
    ("Kind: minor\n\n- The entry\n\n## History\n\n", "has a History heading with no dated entry under it"),
    (
      "Kind: minor\n\n- The entry\n\n## History\n\nA note\n- **2026-11-07**: the decision\n",
      "starts with no dated entry",
    ),
  ])
  func `a file that lacks a part is refused, naming the file and the part`(text: String, refusal: String) {
    #expect {
      try ChangesCommand.Change.read(text, named: Self.name)
    } throws: { error in
      "\(error)".contains(Self.name) && "\(error)".contains(refusal)
    }
  }

  @Test func `a branch's file is its name with - for /, and the entries are the Markdown files right in Changes/`() {
    #expect(ChangesCommand.file(of: "feat/changelog-files") == "Changes/feat-changelog-files.md")
    #expect(
      ChangesCommand.entries(["Changes/a.md", "Changes/sub/b.md", "Changes/notes.txt", "Docs/c.md"]) == ["Changes/a.md"]
    )
  }

  @Test func `the merge order is oldest first, a name added again counting at its newest add`() {
    // A first-parent log of the adds, newest first, as git prints it with -z
    let order = ChangesCommand.mergeOrder(["Changes/c.md", "Changes/a.md", "", "Changes/b.md", "Changes/a.md"])
    #expect(order == ["Changes/b.md": 0, "Changes/a.md": 1, "Changes/c.md": 2])
  }

  @Test func `the largest kind names the version after the last one`() {
    #expect(ChangesCommand.next(after: "3.1.0", kind: .patch) == "3.1.1")
    #expect(ChangesCommand.next(after: "3.1.4", kind: .minor) == "3.2.0")
    #expect(ChangesCommand.next(after: "3.1.4", kind: .major) == "4.0.0")
    #expect([ChangesCommand.Kind.patch, .major, .minor].max() == .major)
  }

  @Test func `the version and its entries go before the last version, in merge order`() {
    #expect(
      ChangesCommand.released(
        "# Changelog\n\nThe intro.\n\n## 3.1.0\n\n- Old\n", version: "3.2.0",
        entries: ["- First\n  - Its detail", "- Second"],
      ) == "# Changelog\n\nThe intro.\n\n## 3.2.0\n\n- First\n  - Its detail\n- Second\n\n## 3.1.0\n\n- Old\n"
    )
  }

  @Test func `a bare none is dropped, and its entry's other bullets stay`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Its detail\n- Migration: none.", "- Second\n- Migration: None",
    ])
    #expect(gathered.entries == ["- First\n- Its detail", "- Second"])
    #expect(gathered.migrations.isEmpty)
  }

  @Test func `a none under its bullet's line is dropped too, as S6 reads none, and none said with more is listed`() {
    let gathered = ChangesCommand.migrations(["- First\n- Migration:\n  none.", "- Second\n- Migration: None needed."])
    #expect(gathered.entries == ["- First", "- Second"])
    #expect(gathered.migrations == ["- None needed."])
  }

  @Test func `a major entry's migration that says none as the release reads it is refused, and more than none passes`()
    throws
  {
    let refusal =
      "a.md is Kind: major, a change a project must migrate, so its - Migration: bullet gives the commands and config edits, never none"
    for bullet in ["- Migration: None.", "- Migration:\n  none."] {
      let change = try ChangesCommand.Change.read("Kind: major\n\n- Drops a key\n\(bullet)\n", named: "a.md")
      do {
        try change.requireMigration(named: "a.md")
        Issue.record("\(bullet) passed")
      } catch let failure as Failure {
        #expect(failure.message == refusal)
      }
    }
    try ChangesCommand.Change.read("Kind: major\n\n- Drops a key\n- Migration: None needed.\n", named: "a.md")
      .requireMigration(named: "a.md")
  }

  @Test func `a migration that says more than none is listed, in merge order, without its prefix`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Migration: none. Run `./Scripts/dev install` after the bump.",
      "- Second\n- Migration: rename `a` to `b`:\n  - in `.dev/config.json`\n  - in each note",
    ])
    #expect(gathered.entries == ["- First", "- Second"])
    #expect(
      gathered.migrations == [
        "- None. Run `./Scripts/dev install` after the bump.",
        "- Rename `a` to `b`:\n  - in `.dev/config.json`\n  - in each note",
      ]
    )
  }

  @Test func `a migration keeps a command block after a blank line, and the unindented prose after it stays`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Migration: before bumping:\n\n  ```sh\n  ./Scripts/dev install\n  ```\n\nThe entry's prose."
    ])
    #expect(gathered.entries == ["- First\n\nThe entry's prose."])
    #expect(gathered.migrations == ["- Before bumping:\n\n  ```sh\n  ./Scripts/dev install\n  ```"])
  }

  @Test
  func `a migration in the middle of an entry leaves the bullets after it, and an entry of a migration alone goes`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Migration: none. A project can drop its note.\n- Last", "- Migration: none.", "- Third",
    ])
    #expect(gathered.entries == ["- First\n- Last", "- Third"])
    #expect(gathered.migrations == ["- None. A project can drop its note."])
  }

  @Test func `a migration with no text on its line gives the bullets under it, one level up, each with a capital`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Migration:\n  - before the bump:\n    - run `a`;\n\n  - After it:\n    - delete `b`.\n- Last"
    ])
    #expect(gathered.entries == ["- First\n- Last"])
    #expect(gathered.migrations == ["- Before the bump:\n  - run `a`;", "- After it:\n  - delete `b`."])
  }

  @Test func `the migrations that start before the bump go first, then the others, each in merge order`() {
    // 7.0.0's, shortened, in the order their PRs merged
    let gathered = ChangesCommand.migrations([
      "- Deploy\n- Migration: a developer who deploys from their own terminal runs `dev deploy` through `approved.sh`.",
      "- Abandon\n- Migration: a project whose after-merge step does more than clean up moves the rest out of it.",
      "- Doctor\n- Migration: a project whose `dev doctor` now fails on a step gives it in `.dev/config.json`.",
      "- Removals\n- Migration: before the bump, a config with `project.vault` moves it to `.dev/.env`.",
      "- Report\n- Migration: rename a PR template's `## Screenshots` heading where `pr.report` is `\"local\"`.",
    ])
    #expect(
      gathered.migrations == [
        "- Before the bump, a config with `project.vault` moves it to `.dev/.env`.",
        "- A developer who deploys from their own terminal runs `dev deploy` through `approved.sh`.",
        "- A project whose after-merge step does more than clean up moves the rest out of it.",
        "- A project whose `dev doctor` now fails on a step gives it in `.dev/config.json`.",
        "- Rename a PR template's `## Screenshots` heading where `pr.report` is `\"local\"`.",
      ]
    )
  }

  @Test func `a bullet under a migration that starts before the bump goes first, and its siblings keep their place`() {
    let gathered = ChangesCommand.migrations([
      "- First\n- Migration: run `a`.",
      "- Second\n- Migration:\n  - after the bump, run `b`;\n  - before the bump, run `c`.",
      "- Third\n- Migration: Before the bump, run `d`.",
    ])
    #expect(
      gathered.migrations == [
        "- Before the bump, run `c`.", "- Before the bump, run `d`.", "- Run `a`.", "- After the bump, run `b`;",
      ]
    )
  }

  @Test func `a migration with no text on its line takes the prose under it as its text`() {
    let gathered = ChangesCommand.migrations(["- First\n- Migration:\n  run `a` after the bump,\n  then `b`."])
    #expect(gathered.migrations == ["- Run `a` after the bump,\n  then `b`."])
  }

  @Test func `a migration with no text and nothing under it is left out, as a bare none is`() {
    let entries = ["- First\n- Migration:", "- Second\n- Migration: \n- Last"]
    let gathered = ChangesCommand.migrations(entries)
    #expect(gathered.entries == ["- First", "- Second\n- Last"])
    #expect(gathered.migrations.isEmpty)
    #expect(
      ChangesCommand.released("# Changelog\n\n## 3.1.0\n\n- Old\n", version: "3.2.0", entries: entries)
        == "# Changelog\n\n## 3.2.0\n\n- First\n- Second\n- Last\n\n## 3.1.0\n\n- Old\n"
    )
  }

  @Test func `the version's migrations follow its entries under their heading, and a version of bare nones has none`() {
    let changelog = "# Changelog\n\n## 3.1.0\n\n- Old\n"
    #expect(
      ChangesCommand.released(
        changelog, version: "3.2.0", entries: ["- First\n- Migration: none.", "- Second\n- Migration: run `a`."],
      ) == "# Changelog\n\n## 3.2.0\n\n- First\n- Second\n\n### Migration\n\n- Run `a`.\n\n## 3.1.0\n\n- Old\n"
    )
    #expect(
      ChangesCommand.released(changelog, version: "3.2.0", entries: ["- First\n- Migration: none."])
        == "# Changelog\n\n## 3.2.0\n\n- First\n\n## 3.1.0\n\n- Old\n"
    )
  }

  @Test
  func `History entries go first, newest first, a later merge first on the same date, then in their file's order`() {
    let blocks = [
      // The first merge, with two entries of the same date
      Self.block("2026-11-07", "a", merge: 0, index: 0),
      Self.block("2026-11-07", "b", merge: 0, index: 1),
      // The second, dated earlier though it merged later
      Self.block("2026-11-05", "c", merge: 1, index: 0),
      // The third, of the first's date, with a part
      Self.block("2026-11-07", "d\n  - Its part", merge: 2, index: 0),
    ]
    #expect(
      ChangesCommand.historied("# History\n\nThe intro.\n\n- **2026-11-01**: old\n", blocks: blocks)
        == "# History\n\nThe intro.\n\n- **2026-11-07**: d\n  - Its part\n- **2026-11-07**: a\n- **2026-11-07**: b\n- **2026-11-05**: c\n\n- **2026-11-01**: old\n"
    )
  }

  @Test func `a History with no entry gets them at its end, after a blank line`() {
    let block = Self.block("2026-11-07", "a", merge: 0, index: 0)
    #expect(
      ChangesCommand.historied("# History\n\nThe intro.\n", blocks: [block])
        == "# History\n\nThe intro.\n\n- **2026-11-07**: a\n\n"
    )
    #expect(
      ChangesCommand.historied("# History\n\nThe intro.", blocks: [block])
        == "# History\n\nThe intro.\n\n- **2026-11-07**: a\n\n"
    )
  }

  // MARK: Private

  private static let name = "Changes/feat-changelog-files.md"

  /// A History entry of a date and text, from the merge and position given
  private static func block(_ date: String, _ text: String, merge: Int, index: Int) -> ChangesCommand.Block {
    .init(dated: .init(date: date, text: "- **\(date)**: \(text)"), merge: merge, index: index)
  }
}
