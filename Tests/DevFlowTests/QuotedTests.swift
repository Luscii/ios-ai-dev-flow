@testable import DevFlow
import Testing

/// The words of a command line the developer runs, as a failed wt.sh new and the start's refusals print them
struct QuotedTests {
  @Test func `a word the shell would split or expand is in single quotes, and a plain one stays as it is`() {
    #expect(
      Shell.quoted("/Users/someone/Code/app/.worktrees/race/Scripts/install.sh")
        == "/Users/someone/Code/app/.worktrees/race/Scripts/install.sh"
    )
    #expect(Shell.quoted("--auto") == "--auto")
    #expect(Shell.quoted("/Users/someone/My Code/app") == "'/Users/someone/My Code/app'")
    #expect(Shell.quoted("it's $HOME") == #"'it'\''s $HOME'"#)
  }
}
