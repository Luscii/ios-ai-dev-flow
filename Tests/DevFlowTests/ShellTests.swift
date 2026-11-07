@testable import DevFlow
import Foundation
import Testing

/// How the checks and steps run: under caffeinate when the Mac has it, so it doesn't sleep through them, and as they
/// are when it doesn't, with their status either way
struct ShellTests {
  @Test func `a logged command runs under caffeinate -i, with its status and its output`() {
    let fixture = Fixture()
    fixture.fakeTool("caffeinate", "echo \"caffeinate $*\" >> \"\(fixture.root)/calls.log\"\nshift\nexec \"$@\"")
    let log = "\(fixture.root)/check.log"
    let status = Shell.logged("echo ran; exit 3", in: fixture.root, environment: fixture.context.environment, to: log)
    #expect(status == 3)
    #expect(fixture.context.lines(of: log) == ["ran"])
    #expect(fixture.calls == ["caffeinate -i bash -c echo ran; exit 3"])
  }

  @Test func `without caffeinate on the PATH, a logged command runs as it is`() {
    let fixture = Fixture()
    let status = Shell.logged(
      ["sh", "-c", "exit 3"], in: fixture.root, environment: ["PATH": "/bin"], to: "\(fixture.root)/check.log",
    )
    #expect(status == 3)
  }
}
