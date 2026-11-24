@testable import DevFlow
import Testing

/// The engine's helps: one line per command and option, past each one's usage lines
struct UsageTests {
  @Test func `every engine command's help gives each command and option one line`() {
    let usages = [
      Tool.usage(Tool.commands), TaskCommand.usage, FlowCommand.usage, ReviewCommand.usage, EvidenceCommand.usage,
      PublishCommand.usage, MergedCommand.usage, PRSizeCommand.usage, ChangesCommand.usage,
      InstallCommand.usage, DoctorCommand.usage, WorktreeCommand.usage, ConfigCommand.usage,
      SuitesCommand.usage, SyncWorktreesCommand.usage, PeerReviewCommand.usage,
    ]
    for usage in usages {
      // A line indented past a command's own options continues the line before it
      let lines = usage.split(separator: "\n", omittingEmptySubsequences: false).drop { $0.isEmpty == false }
      for line in lines {
        #expect(line.prefix { $0 == " " }.count <= 4, "\(usage.prefix { $0 != "\n" }): \(line)")
      }
    }
  }

  @Test func `a command that takes no argument shows its usage for -h, and refuses any other by name`() {
    #expect(throws: Never.self) { try Usage.takeNone([], "Usage: x.sh") }
    for help in ["-h", "--help"] {
      #expect { try Usage.takeNone([help, "more"], "") } throws: { ($0 as? Exit)?.code == 0 }
    }
    #expect { try Usage.takeNone(["--dry-run"], "") } throws: {
      ($0 as? Failure)?.message == "Unknown option: --dry-run. See --help for what it takes"
    }
    // The arguments past those a command takes, as config's after its key
    #expect { try Usage.takeNone(["name", "extra"].dropFirst(), "") } throws: {
      ($0 as? Failure)?.message == "Unknown argument: extra. See --help for what it takes"
    }
  }
}
