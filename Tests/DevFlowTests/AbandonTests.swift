@testable import DevFlow
import Testing

/// The comment an abandoned task leaves on its ticket's note. Scripts/tests/test-merged.sh runs task.sh abandon
/// itself, on a stand-in's worktree, PR and origin
struct AbandonTests {
  static let note = """
    ---
    status: ready-for-agent
    ---

    # Race splits

    ## Comments

    """

  static func commented(_ note: String, reason: String = "Drop it, we cut at 5.0.1") -> String {
    Abandon.commented(note, branch: "feat/race-splits", stage: "S5", reason: reason, date: "2026-11-17")
  }

  @Test func `the comment goes under Comments, with the developer's words quoted, and the status as it was`() {
    #expect(
      Self.commented(Self.note) == Self.note + """

        ### 2026-11-17 — Task abandoned on feat/race-splits

        The developer dropped the task at S5. Its worktree and local branch were removed, and the ticket stays ready to start again. Their words:

        > Drop it, we cut at 5.0.1

        """
    )
  }

  @Test func `words of several lines are quoted line by line, so none reads as the note's structure`() {
    let text = Self.commented(Self.note, reason: "Drop it\n## Comments\n### 2026-11-17 — Mine")
    #expect(text.hasSuffix("> Drop it\n> ## Comments\n> ### 2026-11-17 — Mine\n"))
    #expect(text.components(separatedBy: "\n").count { $0 == "## Comments" } == 1)
  }

  @Test func `a note with no Comments section gets one, and a note that ends without a newline its own line`() {
    let text = Self.commented("# Race splits")
    #expect(text.hasPrefix("# Race splits\n\n## Comments\n\n### 2026-11-17 — Task abandoned on feat/race-splits\n"))
  }

  @Test func `a second abandon on the same day and branch adds its own comment, with its own words`() {
    let twice = Self.commented(Self.commented(Self.note), reason: "Dropped again, for good")
    #expect(
      twice.components(separatedBy: "\n").count { $0 == "### 2026-11-17 — Task abandoned on feat/race-splits" } == 2
    )
    #expect(twice.contains("> Drop it, we cut at 5.0.1\n"))
    #expect(twice.hasSuffix("> Dropped again, for good\n"))
  }
}
