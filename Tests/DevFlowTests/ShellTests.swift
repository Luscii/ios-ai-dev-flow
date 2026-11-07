@testable import DevFlow
import Foundation
import Testing

/// How the checks and steps run: under caffeinate when the Mac has it, so it doesn't sleep through them, and as they
/// are when it doesn't, with their status either way
struct ShellTests {
  @Test func `a timed capture stops a child the tool left holding its error stream, and says it timed out`() {
    let start = Date()
    let (_, timedOut) = Shell.capture(
      ["bash", "-c", "sleep 30 > /dev/null & exit 0"], environment: ProcessInfo.processInfo.environment, timeout: 1,
    )
    #expect(timedOut)
    #expect(Date().timeIntervalSince(start) < 15)
  }

  @Test func `a timed stream returns only once its whole process group is gone`() {
    // A duration made now, which no other process's command line holds, for a sleep the tool runs in the
    // background ignoring SIGTERM, which only the escalation to SIGKILL stops, and one in the foreground
    let seconds = "40.\(Int.random(in: 100_000 ... 999_999))"
    let start = Date()
    let (_, timedOut) = Shell.stream(
      ["bash", "-c", "(trap '' TERM; sleep \(seconds)) & sleep \(seconds)"],
      environment: ProcessInfo.processInfo.environment,
      output: FileHandle.nullDevice, errorOutput: FileHandle.nullDevice, input: FileHandle.nullDevice, timeout: 1,
    )
    #expect(timedOut)
    #expect(Date().timeIntervalSince(start) < 15)
    let survivors = Shell.capture(
      ["pgrep", "-f", "^sleep \(seconds)$"], environment: ProcessInfo.processInfo.environment,
    )
    #expect(survivors.stdout.isEmpty)
  }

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
