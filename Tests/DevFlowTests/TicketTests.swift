@testable import DevFlow
import Testing

/// A ticket's note as its task's scope: the note less its Comments, where the session writes its progress
struct TicketTests {
  @Test func `the scope leaves out the Comments, up to the next section, with LF line ends`() {
    #expect(Ticket.scope(of: "# Race\n\n## Comments\n\n### 2026-11-12 — Progress\n\nText\n") == "# Race\n")
    #expect(
      Ticket.scope(of: "# Race\r\n\r\n## Comments  \r\nmine\r\n## Evidence\r\nkept\r\n")
        == "# Race\n\n## Evidence\nkept\n"
    )
    #expect(
      Ticket.scope(of: "---\nestimate: 200\n---\n# Race\n### Comments\nkept\n")
        == "---\nestimate: 200\n---\n# Race\n### Comments\nkept\n"
    )
  }
}
