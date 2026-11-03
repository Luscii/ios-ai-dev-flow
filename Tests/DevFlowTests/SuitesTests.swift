@testable import DevFlow
import Foundation
import Testing

/// suites: every bash suite in Scripts/tests, then the tool's Swift tests, each failure named
struct SuitesTests {
  @Test func `every suite runs, and the failing ones are named`() throws {
    let fixture = Fixture()
    fixture.write("Scripts/tests/test-first.sh", "#!/bin/bash\necho first\n")
    fixture.write("Scripts/tests/test-second.sh", "#!/bin/bash\necho second >&2\nexit 1\n")
    fixture.write("Scripts/tests/helper.sh", "#!/bin/bash\nexit 1\n")
    fixture.fakeTool("swift", "echo \"swift $*\" >> \"\(fixture.root)/calls.log\"\nexit 1")
    #expect(throws: Failure.self) {
      try SuitesCommand.runAll(fixture.context)
    }
    #expect(fixture.calls == ["swift test --package-path \(fixture.root)"])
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
