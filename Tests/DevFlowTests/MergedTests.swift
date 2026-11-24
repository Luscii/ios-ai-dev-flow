@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What merged reads and writes without git or GitHub: Xcode's open workspaces in the shape Xcode 27.2 declares,
/// the merge's date, and the ticket's records in the vault. The checks and steps on a real worktree are in
/// Scripts/tests/test-merged.sh.
struct MergedTests {
  // MARK: Internal

  @Test func `a server that isn't running has nothing open, and one with none lists none`() {
    #expect(Merged.openWorkspaces(.object(["running": .bool(false)])) == [])
    #expect(Merged.openWorkspaces(Self.status([])) == [])
  }

  @Test func `each open workspace is its WorkspaceStatus's path`() {
    let status = Self.status([
      Self.workspace("/Code/summit/.worktrees/hike-splits/Summit.xcworkspace"),
      .object(["displayName": .string("Summit"), "path": .string("/Code/summit/Summit.xcworkspace")]),
    ])
    #expect(
      Merged.openWorkspaces(status) == [
        "/Code/summit/.worktrees/hike-splits/Summit.xcworkspace", "/Code/summit/Summit.xcworkspace",
      ]
    )
  }

  @Test(arguments: [
    JSON.string("/Code/summit/Summit.xcworkspace"),
    .object(["displayName": .string("Summit")]),
    .object(["displayName": .string("Summit"), "path": .string("Summit.xcworkspace")]),
    .object(["displayName": .string("Summit"), "path": .int(1)]),
  ])
  func `an entry of another shape leaves the status unreadable, never closed`(entry: JSON) {
    #expect(Merged.openWorkspaces(Self.status([Self.workspace("/Code/summit/Summit.xcworkspace"), entry])) == nil)
  }

  @Test func `a running server without the list, or with something else in its place, is unreadable`() {
    #expect(Merged.openWorkspaces(.object(["running": .bool(true)])) == nil)
    #expect(Merged.openWorkspaces(.object(["running": .bool(true), "openWorkspaces": .object([:])])) == nil)
    #expect(Merged.openWorkspaces(.null) == nil)
  }

  @Test func `the merge's date is the day its time falls on here`() throws {
    #expect(try Merged.date("2026-11-04T20:11:59Z", in: #require(TimeZone(identifier: "Asia/Tokyo"))) == "2026-11-05")
    #expect(try Merged.date("2026-11-04T20:11:59Z", in: #require(TimeZone(identifier: "UTC"))) == "2026-11-04")
    #expect(
      try Merged.date("2026-11-04T00:30:00Z", in: #require(TimeZone(identifier: "America/New_York"))) == "2026-11-03"
    )
    #expect(Merged.date("yesterday") == nil)
  }

  @Test func `the backlog is the vault folder's tasks note, with a leading ~ expanded`() {
    #expect(Merged.backlog("/Vault/product/summit") == "/Vault/product/summit/summit-tasks.md")
    #expect(Merged.backlog("~/Vault/summit") == NSString(string: "~/Vault/summit/summit-tasks.md").expandingTildeInPath)
    #expect(Merged.backlog(nil) == nil)
    #expect(Merged.backlog("") == nil)
    #expect(Merged.name("/Vault/product/summit/issues/hike-splits-01-screen.md") == "hike-splits-01-screen")
  }

  @Test func `an open task line is ticked, with the date at its end and its trailing spaces dropped`() throws {
    let ticked = try #require(Merged.tick(Self.backlog, note: "hike-splits-01-screen", date: "2026-11-04"))
    var expected = Self.lines
    expected[3] = "- [x] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04"
    #expect(ticked == expected.joined(separator: "\n") + "\n")
  }

  @Test func `a ticked line is left as it is, and an alias link is the note's`() throws {
    #expect(Merged.tick(Self.backlog, note: "hike-list-01-rows", date: "2026-11-04") == Self.backlog)
    let ticked = try #require(Merged.tick(Self.backlog, note: "hike-splits-02-export", date: "2026-11-04"))
    #expect(
      ticked.contains("- [x] Feature: Splits export [[hike-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01 ✅ 2026-11-04")
    )
  }

  @Test func `a changelog's version is the first heading that names one alone, whatever its line endings`() {
    #expect(Framework.version(in: "# Changelog\n\n## Unreleased\n\n## 2.0.0-beta.1\n\n## 1.9.0\n") == "1.9.0")
    #expect(Framework.version(in: "# Changelog\r\n\r\n## 1.9.1 \r\n\r\n- A fix\r\n") == "1.9.1")
    #expect(Framework.version(in: "# Changelog\n\n## 1.9.0.1\n") == nil)
  }

  @Test func `only the first task line that links the note changes, indent kept, and no other kind of line`() throws {
    let ticked = try #require(Merged.tick(Self.backlog, note: "hike-splits-03-share", date: "2026-11-04"))
    let lines = ticked.components(separatedBy: "\n")
    #expect(lines[5] == Self.lines[5])
    #expect(lines[6] == "  - [x] Feature: Share [[hike-splits-03-share]] 🆔 rs-03 ✅ 2026-11-04")
    #expect(lines[7] == Self.lines[7])
  }

  @Test func `a name that another note's starts with, or no line at all, is no task line`() throws {
    #expect(Merged.tick(Self.backlog, note: "hike", date: "2026-11-04") == nil)
    #expect(Merged.tick(Self.backlog, note: "hike-splits-09-none", date: "2026-11-04") == nil)
    let ticked = try #require(Merged.tick(Self.backlog, note: "hikes", date: "2026-11-04"))
    #expect(ticked.components(separatedBy: "\n")[8] == "- [x] Feature: Hikes [[hikes]] 🆔 r-01 ✅ 2026-11-04")
  }

  @Test func `the ticket's line is the first whose first link is the note, past a to-do that links it later`() throws {
    let answered =
      "- [x] Developer: Decide the splits' order [[hike-list-01-rows]]; answered, in [[hike-splits-01-screen]] ✅ 2026-11-02"
    let ticked = try #require(
      Merged.tick("\(answered)\n\(Self.lines[3])\n", note: "hike-splits-01-screen", date: "2026-11-04")
    )
    #expect(
      ticked
        == "\(answered)\n- [x] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04\n"
    )
    #expect(Merged.tick("\(answered)\n", note: "hike-splits-01-screen", date: "2026-11-04") == nil)
  }

  @Test func `the ticket's line carries the note's title, past another task's line that links the note first`() throws {
    let other =
      "- [ ] Maintenance: Uncount the stencil's copies, in [[hike-splits-01-screen]] 🔼 🆔 stencil-size ⛔ rs-01"
    let backlog = "\(other)\n\(Self.lines[3])\n"
    let ticked = try #require(
      Merged.tick(backlog, note: "hike-splits-01-screen", title: "Hike splits", date: "2026-11-04")
    )
    #expect(
      ticked == "\(other)\n- [x] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04\n"
    )
    // A title that holds the note's is another's
    let export = "- [ ] Maintenance: Hike splits export [[hike-splits-01-screen]] 🔼 🆔 rs-x"
    let overlapping = try #require(
      Merged.tick(
        "\(export)\n\(Self.lines[3])\n", note: "hike-splits-01-screen", title: "Hike splits", date: "2026-11-04",
      )
    )
    #expect(
      overlapping.components(separatedBy: "\n") == [
        export, "\(Self.lines[3].replacing("- [ ]", with: "- [x]").trimmingCharacters(in: .whitespaces)) ✅ 2026-11-04",
        "",
      ]
    )
    // A title that ends in the note's is another's too, and a title with a single bracket is still the note's
    let verify = "- [ ] Maintenance: Verify: Hike splits [[hike-splits-01-screen]] 🆔 rs-v"
    #expect(
      Merged.taskLine([verify, Self.lines[3]], note: "hike-splits-01-screen", title: "Hike splits") == 1
    )
    #expect(
      Merged.taskLine(
        ["- [ ] Maintenance: Drafts [[draft-labels]]", "- [ ] Feature: Keep [Draft] labels [[draft-labels]] 🆔 dl-01"],
        note: "draft-labels", title: "Keep [Draft] labels",
      ) == 1
    )
    #expect(
      Merged.taskLine(
        ["- [ ] Maintenance: Drafts [[pr-size-rules]]", "- [ ] Fix: pr-size: its rules [[pr-size-rules]]"],
        note: "pr-size-rules", title: "pr-size: its rules",
      ) == 1
    )
    // With no title, or no line that carries it, the first line whose first link is the note
    for title in [nil, "Hike splits, another title"] {
      let first = try #require(Merged.tick(backlog, note: "hike-splits-01-screen", title: title, date: "2026-11-04"))
      #expect(first.components(separatedBy: "\n")[0] == "\(other.replacing("- [ ]", with: "- [x]")) ✅ 2026-11-04")
    }
  }

  @Test func `a note's title is its first heading after its frontmatter`() {
    #expect(Merged.title(Self.note(estimate: nil)) == "Hike splits")
    #expect(Merged.title("# Untitled frontmatter\n\nText\n") == "Untitled frontmatter")
    #expect(Merged.title("---\ntype: task\n---\n\nNo heading\n") == nil)
  }

  @Test func `the estimate is the frontmatter's whole number`() {
    #expect(Merged.estimate(Self.note(estimate: "250")) == 250)
    #expect(Merged.estimate(Self.note(estimate: nil)) == nil)
    #expect(Merged.estimate(Self.note(estimate: "~250")) == nil)
    #expect(Merged.estimate(Self.note(estimate: nil) + "estimate: 250\n") == nil)
  }

  @Test func `the note is done, with the comment and the run's review, and a status in its body left alone`() {
    let done = Merged.done(Self.note(estimate: "250"), comment: Self.comment, marker: Self.marker, review: Self.review)
    #expect(done.hasPrefix("---\ndate: 2026-11-03\ntype: task\nstatus: done\nestimate: 250\n"))
    #expect(done.contains("ready-for-agent") == false)
    #expect(done.contains("\nstatus: in the body\n"))
    #expect(done.hasSuffix("## Comments\n\n\(Self.comment)\n\n\(Self.review)\n"))
  }

  @Test func `a note done already keeps its one comment`() {
    let done = Merged.done(Self.note(estimate: "250"), comment: Self.comment, marker: Self.marker, review: Self.review)
    #expect(Merged.done(done, comment: Self.comment, marker: Self.marker, review: Self.review) == done)
  }

  @Test func `a note without Comments gets them, and one without a last newline gets it`() {
    let done = Merged.done(
      Self.note(estimate: nil, comments: false), comment: Self.comment, marker: Self.marker, review: Self.review,
    )
    #expect(done.hasSuffix("status: in the body\n\n## Comments\n\n\(Self.comment)\n\n\(Self.review)\n"))
    let bare = Merged.done(
      "---\nstatus: ready-for-agent\n---\n\n# Hike splits", comment: Self.comment, marker: Self.marker,
      review: Self.review,
    )
    #expect(bare == "---\nstatus: done\n---\n\n# Hike splits\n\n## Comments\n\n\(Self.comment)\n\n\(Self.review)\n")
  }

  @Test func `a later run writes the run's review again in place, keeping the comments after it`() {
    let done = Merged.done(Self.note(estimate: "250"), comment: Self.comment, marker: Self.marker, review: Self.review)
    let later = "\n### 2026-11-05 — Follow-up\n\nThe splits shipped.\n"
    let reviewed = "The run's review: logged [[summit-07-sync]]."
    #expect(
      Merged.done(done + later, comment: Self.comment, marker: Self.marker, review: reviewed)
        == done.replacing(Self.review, with: reviewed) + later
    )
    #expect(
      Merged.done(done, comment: Self.comment, marker: Self.marker, review: reviewed)
        == done.replacing(Self.review, with: reviewed)
    )
  }

  @Test func `a comment an earlier version wrote gets the run's review after its size line`() {
    let earlier = Self.note(estimate: "250") + "\n\(Self.comment)\n\n### 2026-11-05 — Follow-up\n"
    #expect(
      Merged.done(earlier, comment: Self.comment, marker: Self.marker, review: Self.review).hasSuffix(
        "\(Self.comment)\n\n\(Self.review)\n\n### 2026-11-05 — Follow-up\n"
      )
    )
  }

  @Test func `the run's review gives its outcome, and an unreviewed run's notes and anomalies`() throws {
    let record = ["2026-11-04T10:00:00Z · Note at S5: The suites failed on a busy computer"]
    #expect(
      Merged.review(RunLog(entries: []), record: record)
        == "The run's review: not reviewed. Its notes and anomalies:\n\n- 2026-11-04T10:00:00Z · Note at S5: The suites failed on a busy computer"
    )
    #expect(Merged.review(RunLog(entries: []), record: []) == "The run's review: not reviewed.")
    let reviewed = try RunLog(entries: [
      RunLog(entries: []).review(logged: [], nothing: "the notes", at: "2026-11-04T11:00:00Z")
    ])
    #expect(Merged.review(reviewed, record: record) == "The run's review: nothing to log: the notes.")
    // A reason that ends with its own full stop gets no second one
    let stopped = try RunLog(entries: [
      RunLog(entries: []).review(logged: [], nothing: "The notes, with no retry.", at: "2026-11-04T11:00:00Z")
    ])
    #expect(Merged.review(stopped, record: []) == "The run's review: nothing to log: The notes, with no retry.")
  }

  // MARK: Private

  private static let marker = "PR #151, merged as"
  private static let comment =
    "### 2026-11-04 — Merged\n\nPR #151, merged as `abc1234`: 3 counted lines against the estimate of 250."
  private static let review =
    "The run's review: not reviewed. Its notes and anomalies:\n\n- 2026-11-04T10:00:00Z · Note at S5: The suites failed"

  /// A backlog with a ticked line, an open one with trailing spaces, an alias link, a link outside a task line,
  /// an indented task line and a second one for the same note, and a note whose name another's starts with
  private static let lines = [
    "## Tasks",
    "",
    "- [x] Feature: Hike list [[hike-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01",
    "- [ ] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01  ",
    "- [ ] Feature: Splits export [[hike-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01",
    "See [[hike-splits-03-share]] for the share sheet.",
    "  - [ ] Feature: Share [[hike-splits-03-share]] 🆔 rs-03",
    "- [ ] Feature: Share again [[hike-splits-03-share]] 🆔 rs-03b",
    "- [ ] Feature: Hikes [[hikes]] 🆔 r-01",
  ]
  private static let backlog = lines.joined(separator: "\n") + "\n"

  private static func status(_ entries: [JSON]) -> JSON {
    .object(["running": .bool(true), "openWorkspaces": .array(entries), "permission": .object([:])])
  }

  /// An entry as Xcode 27.2's WorkspaceStatus encodes it
  private static func workspace(_ path: String) -> JSON {
    .object([
      "displayName": .string("Summit"), "path": .string(path), "activeSchemeName": .string("Summit Dev"),
      "activityText": .string("Indexing"),
    ])
  }

  private static func note(estimate: String?, comments: Bool = true) -> String {
    let estimate = estimate.map { "estimate: \($0)\n" } ?? ""
    return "---\ndate: 2026-11-03\ntype: task\nstatus: ready-for-agent\n\(estimate)source-project: summit\n---\n\n"
      + "# Hike splits\n\n## What to build\n\nThe splits.\nstatus: in the body\n" + (comments ? "\n## Comments\n" : "")
  }
}
