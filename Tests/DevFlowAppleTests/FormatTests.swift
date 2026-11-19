@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// format.sh runs SwiftFormat and Apple swift-format until a pass changes no file
struct FormatTests {
  /// A fake swift-format that fails on a file holding "broken", as the real one fails on Swift it can't parse, after
  /// formatting the files before it in place
  static let refusing =
    "if grep -q '^broken$' \"$file\"; then exit 1; fi; "
    + "sed -i '' 's/^long$/wrapped/' \"$file\""

  /// A checkout with fakes that settle as the real pair does: the fake swift-format wraps a "long" line, and
  /// the fake SwiftFormat settles a "wrapped" one on the next pass. Each logs its call.
  static func fixture(
    swiftFormat: String = "sed -i '' 's/^wrapped$/settled/' \"$file\"",
    appleFormat: String = "sed -i '' 's/^long$/wrapped/' \"$file\"",
  ) -> Fixture {
    let fixture = Fixture()
    fixture.fakeTool(
      "mise",
      """
      echo "mise $*" >> "$(dirname "$0")/../calls.log"
      shift 3
      for file in "$@"; do
        case "$file" in
          -*) break ;;
          *) \(swiftFormat) ;;
        esac
      done
      """,
    )
    fixture.fakeTool(
      "xcrun",
      """
      if [ "$1" = "--find" ]; then
        echo /usr/bin/swift-format
        exit 0
      fi
      echo "xcrun $*" >> "$(dirname "$0")/../calls.log"
      for file in "$@"; do
        case "$file" in
          *.swift) \(appleFormat) ;;
        esac
      done
      """,
    )
    return fixture
  }

  static func format(_ file: String, in fixture: Fixture) throws -> Log.Capture {
    let messages = Log.Capture()
    try Log.$capture.withValue(messages) {
      try FormatCommand.run(["\(fixture.root)/\(file)"], ctx: fixture.context)
    }
    return messages
  }

  @Test func `a file the formatters settle on their second pass is formatted in one run`() throws {
    let fixture = Self.fixture()
    fixture.write("Sample.swift", "long\n")
    let messages = try Self.format("Sample.swift", in: fixture)
    #expect(fixture.context.lines(of: "\(fixture.root)/Sample.swift") == ["settled"])
    #expect(fixture.calls.count(where: { $0.hasPrefix("mise exec -- swiftformat") }) == 3)
    #expect(fixture.calls.count(where: { $0.hasPrefix("xcrun swift-format format --in-place") }) == 3)
    #expect(messages.contains("The formatters changed 1 file(s). Formatting again, until a pass changes none"))
    #expect(messages.contains("Run format.sh again") == false)
  }

  @Test func `a formatted file gets one pass`() throws {
    let fixture = Self.fixture()
    fixture.write("Sample.swift", "settled\n")
    let messages = try Self.format("Sample.swift", in: fixture)
    #expect(fixture.calls.count == 2)
    #expect(messages.contains("Formatting again") == false)
  }

  @Test func `formatters that never settle get three passes and a warning`() throws {
    let fixture = Self.fixture(appleFormat: "echo more >> \"$file\"")
    fixture.write("Sample.swift", "long\n")
    let messages = try Self.format("Sample.swift", in: fixture)
    #expect(fixture.calls.count(where: { $0.hasPrefix("xcrun") }) == 3)
    #expect(messages.contains("The formatters still changed 1 file(s) on pass 3. Run dev format again"))
  }

  @Test func `a file whose content ends as it started keeps its date, and a changed one gets a new date`() throws {
    let fixture = Self.fixture()
    fixture.write("Settled.swift", "settled\n")
    fixture.write("Long.swift", "long\n")
    let earlier = Date(timeIntervalSinceNow: -3600)
    for file in ["Settled.swift", "Long.swift"] {
      try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: "\(fixture.root)/\(file)")
    }
    let messages = Log.Capture()
    try Log.$capture.withValue(messages) {
      try FormatCommand.run(["\(fixture.root)/Settled.swift", "\(fixture.root)/Long.swift"], ctx: fixture.context)
    }
    func date(_ file: String) throws -> Date? {
      try FileManager.default.attributesOfItem(atPath: "\(fixture.root)/\(file)")[.modificationDate] as? Date
    }
    #expect(try date("Settled.swift") == earlier)
    #expect(try date("Long.swift").map { $0 > earlier } == true)
  }

  @Test func `a failure of Apple swift-format puts every file back as the run found it, with its date`() throws {
    // The fake SwiftFormat writes what the fake swift-format can't read, as wrapIfStatementBodies did
    let fixture = Self.fixture(swiftFormat: "sed -i '' 's/^condition$/broken/' \"$file\"", appleFormat: Self.refusing)
    fixture.write("Fine.swift", "long\n")
    fixture.write("Broken.swift", "condition\n")
    let earlier = Date(timeIntervalSinceNow: -3600)
    let files = ["Fine.swift", "Broken.swift"].map { "\(fixture.root)/\($0)" }
    for file in files {
      try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: file)
    }
    let messages = Log.Capture()
    #expect(throws: Exit.self) {
      try Log.$capture.withValue(messages) { try FormatCommand.run(files, ctx: fixture.context) }
    }
    // Both formatters had written: SwiftFormat to Broken.swift, and swift-format to Fine.swift before it failed
    #expect(fixture.calls.count(where: { $0.hasPrefix("xcrun swift-format format --in-place") }) == 1)
    #expect(fixture.context.lines(of: files[0]) == ["long"])
    #expect(fixture.context.lines(of: files[1]) == ["condition"])
    for file in files {
      #expect(try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date == earlier)
    }
    #expect(messages.contains("Apple swift-format failed"))
    #expect(
      messages.contains(
        "Every file is as it was before the run. SwiftFormat had changed \(files[1]): swiftformat --lint <file> names the rule that wrote each."
      )
    )
  }

  @Test func `a failure on Swift that didn't parse before the run names no file of SwiftFormat's`() throws {
    let fixture = Self.fixture(appleFormat: Self.refusing)
    fixture.write("Fine.swift", "long\n")
    fixture.write("Broken.swift", "broken\n")
    let files = ["Fine.swift", "Broken.swift"].map { "\(fixture.root)/\($0)" }
    let messages = Log.Capture()
    #expect(throws: Exit.self) {
      try Log.$capture.withValue(messages) { try FormatCommand.run(files, ctx: fixture.context) }
    }
    #expect(fixture.context.lines(of: files[0]) == ["long"])
    #expect(fixture.context.lines(of: files[1]) == ["broken"])
    #expect(messages.contains("Every file is as it was before the run."))
    #expect(messages.contains("SwiftFormat had changed") == false)
  }
}
