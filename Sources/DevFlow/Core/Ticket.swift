import Foundation
import TaskEngine

// MARK: - Ticket

/// A ticket's note as the scope its task works to: the note less its Comments, where the session writes its
/// progress, so flow.sh stops when the rest changes under a started task
public enum Ticket {
  /// The note's text less its `## Comments` section, up to the next `## ` heading, with LF line ends
  public static func scope(of text: String) -> String {
    var comments = false
    return text.replacing("\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .filter { line in
        if line.hasPrefix("## ") {
          comments = line.trimmingCharacters(in: .whitespaces) == "## Comments"
        }
        return comments == false
      }
      .joined(separator: "\n")
  }
}

extension Task {
  /// The copy of the ticket's scope with that hash, which a change's diff starts from. A copy per hash keeps the
  /// one the task took while a command that writes another is refused before the task saves it
  func ticketCopy(_ sha: String) -> String {
    "\(directory)/ticket-scope/\(sha.prefix(16)).md"
  }

  /// The ticket's scope now, or nil for a task with no ticket or no note at its path
  func ticketScope(_ state: TaskState) -> String? {
    guard let path = state.ticket, path.isEmpty == false else {
      return nil
    }

    return (try? String(contentsOfFile: path, encoding: .utf8)).map(Ticket.scope(of:))
  }

  /// Keeps the scope as the task takes it, and records its hash, with the change's diff when it's a change
  func takeTicket(_ scope: String, _ state: inout TaskState, change: (by: String, reason: String)?) throws {
    let recorded = state.json["ticketSha"].string ?? ""
    let diff = try change.map { _ in try ticketDiff(from: recorded, to: scope) }
    let sha = Shell.sha256(of: Data(scope.utf8))
    try FileManager.default.createDirectory(atPath: "\(directory)/ticket-scope", withIntermediateDirectories: true)
    try scope.write(toFile: ticketCopy(sha), atomically: true, encoding: .utf8)
    state.recordTicketScope(sha, change: change.map { ($0.by, $0.reason, diff ?? "") })
  }

  /// Takes the ticket's note when it changed since the task last took it, and says whether it did. A task
  /// started before the flow recorded its note has nothing to compare
  func takeTicketChange(_ state: inout TaskState, by: String, reason: String) throws -> Bool {
    guard let recorded = state.json["ticketSha"].string, let scope = ticketScope(state),
      Shell.sha256(of: Data(scope.utf8)) != recorded
    else {
      return false
    }

    try takeTicket(scope, &state, change: (by, reason))
    return true
  }

  /// Writes the next diff of the ticket's scope, from the copy of the one with that hash, which the task took, to
  /// the scope given, and gives its path
  func ticketDiff(from sha: String, to scope: String) throws -> String {
    let folder = "\(directory)/ticket-changes"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let count = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.count(where: { $0.hasSuffix(".diff") })
    let path = "\(folder)/\((count ?? 0) + 1).diff"
    let now = "\(folder)/now.md"
    try scope.write(toFile: now, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: now) }
    let diff = ctx.capture(
      ["diff", "-u", "--label", "as the task took it", "--label", "now", ticketCopy(sha), now], errorOutput: .discard,
    )
    try diff.stdout.write(toFile: path, atomically: true, encoding: .utf8)
    return path
  }
}
