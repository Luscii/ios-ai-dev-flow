@testable import DevFlow
import Foundation
import TaskEngine
import Testing

// MARK: - CapturesPageTests

struct CapturesPageTests {
  /// A capture as the candidate records it, its copy in the fixture's candidate folder
  static func capture(_ id: Int, _ kind: String, _ caption: String, in fixture: Fixture) -> JSON {
    fixture.write("candidate/\(id)-shot.png", "\(kind) \(id)")
    return [
      "id": .int(id), "kind": .string(kind), "caption": .string(caption),
      "copy": .string("\(fixture.root)/candidate/\(id)-shot.png"),
    ]
  }

  @Test func `each capture is on the page, previews first, with its caption as its label and alt text`() throws {
    let fixture = Fixture()
    let captures = [
      Self.capture(3, "simulator", "The race screen", in: fixture),
      Self.capture(1, "preview", "The row, in dark mode", in: fixture),
    ]
    let path = try EvidenceCommand.page(captures, title: "PR #7 captures", summary: "Candidate 2", in: fixture.root)
    let page = try String(contentsOfFile: path, encoding: .utf8)
    #expect(path == "\(fixture.root)/index.html")
    #expect(page.contains("<title>PR #7 captures</title>") && page.contains("<p>Candidate 2</p>"))
    let row = try #require(page.range(of: #"<img src="captures/1.png" alt="The row, in dark mode">"#))
    let race = try #require(page.range(of: #"<img src="captures/3.png" alt="The race screen">"#))
    let simulator = try #require(page.range(of: "<h2>Simulator</h2>"))
    #expect(row.upperBound < simulator.lowerBound && simulator.upperBound < race.lowerBound)
    #expect(page.contains("<figcaption>The race screen <span>· capture 3</span></figcaption>"))
    #expect(try String(contentsOfFile: "\(fixture.root)/captures/3.png", encoding: .utf8) == "simulator 3")
  }

  @Test func `a caption is escaped, in its label and its alt text`() throws {
    let fixture = Fixture()
    let path = try EvidenceCommand.page(
      [Self.capture(1, "simulator", #"Totals <b> & "splits""#, in: fixture)], title: "PR #7 captures", summary: "",
      in: fixture.root,
    )
    let page = try String(contentsOfFile: path, encoding: .utf8)
    #expect(page.contains(#"alt="Totals &lt;b&gt; &amp; &quot;splits&quot;">"#))
    #expect(page.contains("<figcaption>Totals &lt;b&gt; &amp; &quot;splits&quot; <span>"))
    #expect(page.contains("<h2>Previews</h2>") == false)
  }

  @Test func `a new page leaves none of the earlier one's images`() throws {
    let fixture = Fixture()
    fixture.write("captures/9.png", "an earlier candidate's")
    _ = try EvidenceCommand.page(
      [Self.capture(1, "preview", "The row", in: fixture)], title: "PR #7 captures", summary: "", in: fixture.root,
    )
    #expect(FileManager.default.fileExists(atPath: "\(fixture.root)/captures/9.png") == false)
    #expect(FileManager.default.fileExists(atPath: "\(fixture.root)/captures/1.png"))
  }
}
