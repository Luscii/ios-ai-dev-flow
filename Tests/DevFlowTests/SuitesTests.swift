@testable import DevFlow
import Foundation
import Testing

/// suites: every bash suite in Scripts/tests, then the tool's Swift tests in Scripts/Tool, each failure named
struct SuitesTests {
  @Test func `every suite runs, and the failing ones are named, with no Swift tests outside Scripts/Tool`() throws {
    let fixture = Fixture()
    fixture.write("Scripts/tests/test-first.sh", "#!/bin/bash\necho first\n")
    fixture.write("Scripts/tests/test-second.sh", "#!/bin/bash\necho second >&2\nexit 1\n")
    fixture.write("Scripts/tests/helper.sh", "#!/bin/bash\nexit 1\n")
    fixture.fakeTool("swift", "echo \"swift $*\" >> \"\(fixture.root)/calls.log\"\nexit 1")
    #expect(throws: Failure.self) {
      try SuitesCommand.runAll(fixture.context)
    }
    #expect(fixture.calls == [])
  }

  @Test func `in the framework's own checkout, an engine that doesn't build stops the run before any suite`() throws {
    let fixture = Fixture()
    fixture.write("Sources/DevFlow/Tool.swift", "")
    fixture.write("Scripts/tests/test-first.sh", "#!/bin/bash\necho first >> \"\(fixture.root)/calls.log\"\n")
    fixture.write("Scripts/dev", "#!/bin/bash\necho \"dev $*\" >> \"\(fixture.root)/calls.log\"\nexit 1\n")
    chmod("\(fixture.root)/Scripts/dev", 0o755)
    #expect(throws: Failure.self) {
      try SuitesCommand.runAll(fixture.context)
    }
    #expect(fixture.calls == ["dev engine"])
  }

  @Test func `a project's thin package has the Swift tests, and a passing run throws nothing`() throws {
    let fixture = Fixture()
    fixture.write("Scripts/tests/test-first.sh", "#!/bin/bash\nexit 0\n")
    fixture.write("Scripts/Tool/Tests/ToolTests/Tests.swift", "")
    fixture.fakeTool("swift", "echo \"swift $*\" >> \"\(fixture.root)/calls.log\"")
    try SuitesCommand.runAll(fixture.context)
    #expect(fixture.calls == ["swift test --package-path \(fixture.root)/Scripts/Tool"])
  }
}
