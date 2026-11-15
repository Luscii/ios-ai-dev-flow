@testable import DevFlow
import Testing

/// The engine's helps: one line per command and option, past each one's usage lines
struct UsageTests {
  @Test func `every engine command's help gives each command and option one line`() {
    let usages = [
      Tool.usage(Tool.commands), TaskCommand.usage, FlowCommand.usage, ReviewCommand.usage, EvidenceCommand.usage,
      PublishCommand.usage, MergedCommand.usage, ApprovedCommand.usage, PRSizeCommand.usage, ChangesCommand.usage,
      InstallCommand.usage, DoctorCommand.usage, WorktreeCommand.usage, ConfigCommand.usage, MarkViewedCommand.usage,
      SuitesCommand.usage, SyncWorktreesCommand.usage, DeployCommand.usage,
    ]
    for usage in usages {
      // A line indented past a command's own options continues the line before it
      let lines = usage.split(separator: "\n", omittingEmptySubsequences: false).drop { $0.isEmpty == false }
      for line in lines {
        #expect(line.prefix { $0 == " " }.count <= 4, "\(usage.prefix { $0 != "\n" }): \(line)")
      }
    }
  }
}
