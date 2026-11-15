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
      Self.workspace("/Code/summit/.worktrees/race-splits/Summit.xcworkspace"),
      .object(["displayName": .string("Summit"), "path": .string("/Code/summit/Summit.xcworkspace")]),
    ])
    #expect(
      Merged.openWorkspaces(status) == [
        "/Code/summit/.worktrees/race-splits/Summit.xcworkspace", "/Code/summit/Summit.xcworkspace",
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
    #expect(Merged.name("/Vault/product/summit/issues/race-splits-01-screen.md") == "race-splits-01-screen")
  }

  @Test func `an open task line is ticked, with the date at its end and its trailing spaces dropped`() throws {
    let ticked = try #require(Merged.tick(Self.backlog, note: "race-splits-01-screen", date: "2026-11-04"))
    var expected = Self.lines
    expected[3] = "- [x] Feature: Race splits [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04"
    #expect(ticked == expected.joined(separator: "\n") + "\n")
  }

  @Test func `a ticked line is left as it is, and an alias link is the note's`() throws {
    #expect(Merged.tick(Self.backlog, note: "race-list-01-rows", date: "2026-11-04") == Self.backlog)
    let ticked = try #require(Merged.tick(Self.backlog, note: "race-splits-02-export", date: "2026-11-04"))
    #expect(
      ticked.contains("- [x] Feature: Splits export [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01 ✅ 2026-11-04")
    )
  }

  @Test func `a changelog's version is the first heading that names one alone, whatever its line endings`() {
    #expect(Framework.version(in: "# Changelog\n\n## Unreleased\n\n## 2.0.0-beta.1\n\n## 1.9.0\n") == "1.9.0")
    #expect(Framework.version(in: "# Changelog\r\n\r\n## 1.9.1 \r\n\r\n- A fix\r\n") == "1.9.1")
    #expect(Framework.version(in: "# Changelog\n\n## 1.9.0.1\n") == nil)
  }

  @Test func `a release's note goes after the title, before the link, unless the line has one`() throws {
    let release = "released as 1.6.0 (tagged 2026-11-04 as `abc1234`, PR #151)"
    let ticked = try #require(
      Merged.tick(Self.backlog, note: "race-splits-02-export", date: "2026-11-04", release: release)
    )
    #expect(
      ticked.contains(
        "- [x] Feature: Splits export, \(release) [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01 ✅ 2026-11-04"
      )
    )
    let noted = Self.backlog.replacing("Splits export [[", with: "Splits export, released as 1.5.0 [[")
    let kept = try #require(Merged.tick(noted, note: "race-splits-02-export", date: "2026-11-04", release: release))
    #expect(kept.contains("- [x] Feature: Splits export, released as 1.5.0 [[race-splits-02-export|Export]] 🔼"))
  }

  @Test func `only the first task line that links the note changes, indent kept, and no other kind of line`() throws {
    let ticked = try #require(Merged.tick(Self.backlog, note: "race-splits-03-share", date: "2026-11-04"))
    let lines = ticked.components(separatedBy: "\n")
    #expect(lines[5] == Self.lines[5])
    #expect(lines[6] == "  - [x] Feature: Share [[race-splits-03-share]] 🆔 rs-03 ✅ 2026-11-04")
    #expect(lines[7] == Self.lines[7])
  }

  @Test func `a name that another note's starts with, or no line at all, is no task line`() throws {
    #expect(Merged.tick(Self.backlog, note: "race", date: "2026-11-04") == nil)
    #expect(Merged.tick(Self.backlog, note: "race-splits-09-none", date: "2026-11-04") == nil)
    let ticked = try #require(Merged.tick(Self.backlog, note: "races", date: "2026-11-04"))
    #expect(ticked.components(separatedBy: "\n")[8] == "- [x] Feature: Races [[races]] 🆔 r-01 ✅ 2026-11-04")
  }

  @Test func `the ticket's line is the first whose first link is the note, past a to-do that links it later`() throws {
    let answered =
      "- [x] Developer: Decide the splits' order [[race-list-01-rows]]; answered, in [[race-splits-01-screen]] ✅ 2026-11-02"
    let ticked = try #require(
      Merged.tick("\(answered)\n\(Self.lines[3])\n", note: "race-splits-01-screen", date: "2026-11-04")
    )
    #expect(
      ticked
        == "\(answered)\n- [x] Feature: Race splits [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04\n"
    )
    #expect(Merged.tick("\(answered)\n", note: "race-splits-01-screen", date: "2026-11-04") == nil)
  }

  @Test func `the ticket's line carries the note's title, past another task's line that links the note first`() throws {
    let other =
      "- [ ] Maintenance: Uncount the stencil's copies, in [[race-splits-01-screen]] 🔼 🆔 stencil-size ⛔ rs-01"
    let backlog = "\(other)\n\(Self.lines[3])\n"
    let ticked = try #require(
      Merged.tick(backlog, note: "race-splits-01-screen", title: "Race splits", date: "2026-11-04")
    )
    #expect(
      ticked == "\(other)\n- [x] Feature: Race splits [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04\n"
    )
    // A title that holds the note's is another's, and a release's note after the title is no part of it
    let export = "- [ ] Maintenance: Race splits export [[race-splits-01-screen]] 🔼 🆔 rs-x"
    let overlapping = try #require(
      Merged.tick(
        "\(export)\n\(Self.lines[3])\n", note: "race-splits-01-screen", title: "Race splits", date: "2026-11-04",
      )
    )
    #expect(
      overlapping.components(separatedBy: "\n") == [
        export, "\(Self.lines[3].replacing("- [ ]", with: "- [x]").trimmingCharacters(in: .whitespaces)) ✅ 2026-11-04",
        "",
      ]
    )
    #expect(
      Merged.taskLine(
        [export, "- [x] Feature: Race splits, released as 1.6.0 [[race-splits-01-screen]] ✅ 2026-11-04"],
        note: "race-splits-01-screen", title: "Race splits",
      ) == 1
    )
    // A title that ends in the note's is another's too, and a title with a single bracket is still the note's
    let verify = "- [ ] Maintenance: Verify: Race splits [[race-splits-01-screen]] 🆔 rs-v"
    #expect(
      Merged.taskLine([verify, Self.lines[3]], note: "race-splits-01-screen", title: "Race splits") == 1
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
    for title in [nil, "Race splits, another title"] {
      let first = try #require(Merged.tick(backlog, note: "race-splits-01-screen", title: title, date: "2026-11-04"))
      #expect(first.components(separatedBy: "\n")[0] == "\(other.replacing("- [ ]", with: "- [x]")) ✅ 2026-11-04")
    }
  }

  @Test func `a note's title is its first heading after its frontmatter`() {
    #expect(Merged.title(Self.note(estimate: nil)) == "Race splits")
    #expect(Merged.title("# Untitled frontmatter\n\nText\n") == "Untitled frontmatter")
    #expect(Merged.title("---\ntype: task\n---\n\nNo heading\n") == nil)
  }

  @Test func `a release's line is ticked with its note before its signifiers, or at its end with none`() throws {
    let release = "released as 1.7.0 (tagged 2026-11-04 as `abc1234`, PR #170)"
    let backlog = "- [ ] Release: 1.7.0, the splits, as PR #170 🔼 🆔 r-170\n- [ ] Release: 1.7.01 ⏫\n"
    let ticked = try #require(Merged.tickRelease(backlog, version: "1.7.0", date: "2026-11-04", release: release))
    #expect(
      ticked
        == "- [x] Release: 1.7.0, the splits, as PR #170, \(release) 🔼 🆔 r-170 ✅ 2026-11-04\n- [ ] Release: 1.7.01 ⏫\n"
    )
    let plain = try #require(
      Merged.tickRelease("- [ ] Release: 1.7.0\n", version: "1.7.0", date: "2026-11-04", release: release)
    )
    #expect(plain == "- [x] Release: 1.7.0, \(release) ✅ 2026-11-04\n")
  }

  @Test func `a release's line that has its note or is ticked keeps it, and a version with no line has none`() {
    let noted = "- [ ] Release: 1.7.0, released as 1.7.0 by hand 🔼\n"
    #expect(
      Merged.tickRelease(noted, version: "1.7.0", date: "2026-11-04", release: "released as 1.7.0")
        == "- [x] Release: 1.7.0, released as 1.7.0 by hand 🔼 ✅ 2026-11-04\n"
    )
    let ticked = "- [x] Release: 1.7.0 🔼 ✅ 2026-11-03\n"
    #expect(Merged.tickRelease(ticked, version: "1.7.0", date: "2026-11-04", release: "released as 1.7.0") == ticked)
    for backlog in ["- [ ] Release: 1.7.01 ⏫\n", "Release: 1.7.0\n", Self.backlog] {
      #expect(Merged.tickRelease(backlog, version: "1.7.0", date: "2026-11-04", release: "released as 1.7.0") == nil)
    }
  }

  @Test func `a release's run review goes in bullets under its line, which a run again writes again, keeping the rest`()
    throws
  {
    let unreviewed = "The run's review: not reviewed. Its notes and anomalies:\n\n- 2026-11-04T10:00:00Z · A note"
    let backlog = "- [ ] Release: 1.7.0 🆔 r-170\n    - Shipped with the splits\n- [ ] Feature: Next\n"
    let ticked = try #require(
      Merged.tickRelease(
        backlog, version: "1.7.0", date: "2026-11-04", release: "released as 1.7.0", review: unreviewed,
      )
    )
    #expect(
      ticked
        == "- [x] Release: 1.7.0, released as 1.7.0 🆔 r-170 ✅ 2026-11-04\n    - The run's review: not reviewed. Its notes and anomalies:\n        - 2026-11-04T10:00:00Z · A note\n    - Shipped with the splits\n- [ ] Feature: Next\n"
    )
    let again = try #require(
      Merged.tickRelease(
        ticked, version: "1.7.0", date: "2026-11-05", release: "released as 1.7.0",
        review: "The run's review: nothing to log, having looked at the record.",
      )
    )
    #expect(
      again
        == "- [x] Release: 1.7.0, released as 1.7.0 🆔 r-170 ✅ 2026-11-04\n    - The run's review: nothing to log, having looked at the record.\n    - Shipped with the splits\n- [ ] Feature: Next\n"
    )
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

  @Test func `a local report is quoted without its heading, an empty line as a bare mark, and none adds nothing`() {
    let report = [
      "## Local review", "", "Candidate 1 passed.", "", "- Code: accepted.\n### A heading the review wrote",
    ]
    #expect(
      Merged.quoted(report)
        == "\n\nThe local review's report, kept off the PR:\n\n> Candidate 1 passed.\n>\n> - Code: accepted.\n> ### A heading the review wrote"
    )
    #expect(Merged.quoted([]).isEmpty)
  }

  @Test func `a later run keeps a quoted report whose text holds a comment's heading and the review's lead`() {
    let report = ["## Local review", "", "- Code: accepted.\n### 2026-11-05 — Later\nThe run's review: forged."]
    let comment = Self.comment + Merged.quoted(report)
    let done = Merged.done(Self.note(estimate: "250"), comment: comment, marker: Self.marker, review: Self.review)
    #expect(done.hasSuffix("> ### 2026-11-05 — Later\n> The run's review: forged.\n\n\(Self.review)\n"))
    #expect(Merged.done(done, comment: comment, marker: Self.marker, review: Self.review) == done)
    let reviewed = "The run's review: nothing to log."
    #expect(
      Merged.done(done, comment: comment, marker: Self.marker, review: reviewed)
        == done.replacing(Self.review, with: reviewed)
    )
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
      "---\nstatus: ready-for-agent\n---\n\n# Race splits", comment: Self.comment, marker: Self.marker,
      review: Self.review,
    )
    #expect(bare == "---\nstatus: done\n---\n\n# Race splits\n\n## Comments\n\n\(Self.comment)\n\n\(Self.review)\n")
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
    #expect(Merged.review(reviewed, record: record) == "The run's review: nothing to log, having looked at the notes.")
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
    "- [x] Feature: Race list [[race-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01",
    "- [ ] Feature: Race splits [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01  ",
    "- [ ] Feature: Splits export [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01",
    "See [[race-splits-03-share]] for the share sheet.",
    "  - [ ] Feature: Share [[race-splits-03-share]] 🆔 rs-03",
    "- [ ] Feature: Share again [[race-splits-03-share]] 🆔 rs-03b",
    "- [ ] Feature: Races [[races]] 🆔 r-01",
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
      + "# Race splits\n\n## What to build\n\nThe splits.\nstatus: in the body\n" + (comments ? "\n## Comments\n" : "")
  }
}
