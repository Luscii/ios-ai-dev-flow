@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// A ticket's note as its task's scope: the note less its Comments, where the session writes its progress
struct TicketTests {
  @Test func `the scope leaves out the Comments, up to the next section, with LF line ends`() {
    #expect(Ticket.scope(of: "# Hike\n\n## Comments\n\n### 2026-11-12 — Progress\n\nText\n") == "# Hike\n")
    #expect(
      Ticket.scope(of: "# Hike\r\n\r\n## Comments  \r\nmine\r\n## Evidence\r\nkept\r\n")
        == "# Hike\n\n## Evidence\nkept\n"
    )
    #expect(
      Ticket.scope(of: "---\nestimate: 200\n---\n# Hike\n### Comments\nkept\n")
        == "---\nestimate: 200\n---\n# Hike\n### Comments\nkept\n"
    )
  }

  @Test func `a note gone from its path is read as the revision the task recorded, never as the path's copy`() {
    let fixture = Fixture()
    let task = Task(ctx: fixture.context, kind: "ticket", name: "feat-test", branch: "feat/test", configPath: "")
    let note = "\(fixture.root)/vault/hike-01.md"
    let scopes = ".dev/tasks/feat-test/ticket-scope"
    var state = TaskState(json: ["ticket": .string(note)], now: "2026-11-18T00:00:00Z")
    // A task that took no revision, as one whose note the start couldn't read: the copy kept when it was added
    #expect(task.kept(note, state) == task.contextCopy(note))

    // A recorded revision whose note isn't kept is missing, which a review says: neither the path's copy nor its
    // scope's copy is it
    let recorded = "aaaaaaaaaaaaaaaa1111"
    state.json["ticketSha"] = .string(recorded)
    fixture.write(
      ".dev/tasks/feat-test/context/\((task.contextCopy(note) as NSString).lastPathComponent)", "# Start\n",
    )
    fixture.write("\(scopes)/aaaaaaaaaaaaaaaa.md", "# Hike\n")
    #expect(
      task.kept(note, state) == task.ticketNote(recorded)
        && fixture.context.fileExists(task.kept(note, state)) == false
    )

    // Kept whole with its revision, the note is read with its Comments
    fixture.write("\(scopes)/aaaaaaaaaaaaaaaa.note.md", "# Hike\n\n## Comments\n")
    #expect(task.kept(note, state) == task.ticketNote(recorded))

    // A take that was then refused left its files under a hash the task doesn't hold: nothing selects them
    fixture.write("\(scopes)/bbbbbbbbbbbbbbbb.note.md", "# Hike, refused\n")
    fixture.write("\(scopes)/bbbbbbbbbbbbbbbb.md", "# Hike, refused\n")
    #expect(task.kept(note, state) == task.ticketNote(recorded))

    // Any other context file is the copy kept when it was added
    let spec = "\(fixture.root)/vault/spec.md"
    #expect(task.kept(spec, state) == task.contextCopy(spec))
  }

  @Test func `a take keeps the scope and the whole note from the one text it was given`() throws {
    let fixture = Fixture()
    let task = Task(ctx: fixture.context, kind: "ticket", name: "feat-test", branch: "feat/test", configPath: "")
    // The note's file changed after the take's read of it, as an edit in the vault meanwhile
    fixture.write("vault/hike-01.md", "# Hike, edited since\n\n## Comments\nlater\n")
    var state = TaskState(json: ["ticket": .string("\(fixture.root)/vault/hike-01.md")], now: "2026-11-18T00:00:00Z")
    try task.takeTicket("# Hike\n\n## Comments\nmine\n", &state, change: nil)
    let sha = state.json["ticketSha"].string ?? ""
    #expect(sha == Shell.sha256(of: Data("# Hike\n".utf8)))
    #expect(try String(contentsOfFile: task.ticketCopy(sha), encoding: .utf8) == "# Hike\n")
    #expect(try String(contentsOfFile: task.ticketNote(sha), encoding: .utf8) == "# Hike\n\n## Comments\nmine\n")
  }
}
