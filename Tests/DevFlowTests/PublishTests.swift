@testable import DevFlow
import Foundation
import TaskEngine
import Testing

// MARK: - PublishBodyTests

struct PublishBodyTests {
  @Test func `the body's Size takes pr-size's count, and a body without one stays as it is`() {
    let body = "## Ticket\n\nnotes-01\n\n## Size\n\n120 / 600 added lines, 3 files\n\n## How to verify\n\n1. Run it\n"
    #expect(PublishCommand.sized(body, count: 140) == body.replacing("120 / 600", with: "140 / 600"))
    #expect(PublishCommand.sized("## Ticket\n\nnotes-01\n", count: 140) == "## Ticket\n\nnotes-01\n")
  }

  @Test func `the report's quoted text loses its HTML comments, Artifact links and agents' mentions`() {
    let quoted = "A finding: <!-- hidden --> asks @Claude and @codex, see https://claude.ai/code/artifact/abc."
    #expect(
      PublishCommand.neutralize(quoted)
        == "A finding: &lt;!-- hidden --> asks Claude and codex, see (artifact link removed)."
    )
  }

  @Test func `a mention behind several @ is neutralized whole, not left as one`() {
    #expect(PublishCommand.neutralize("Ask @@claude and @@@Codex") == "Ask claude and Codex")
  }
}

// MARK: - FlagCasesTests

struct FlagCasesTests {
  // MARK: Internal

  @Test func `the cases are the declaration's own, with comments, strings and nested blocks left out`() {
    #expect(
      Project.flagCases(in: source, type: "SummitFlag") == [
        "dummy", "hikeForm", "splits", "huts", "guides", "later",
      ]
    )
  }

  @Test func `a quote or a comment inside an interpolation doesn't end it, in any kind of string`() {
    let interpolated = """
      enum SummitFlag {
        case dummy
        var note: String { "Note \\(String("}")) and \\("{")" }
        var raw: String { #"Raw \\#(String(#"}"#))"# }
        var commented: String { "Note \\(/* ) */ String("}"))" }
        var multiline: String {
          \"\"\"
          Note \\(String("}") // )
          )
          \"\"\"
        }
        case later
      }
      """
    #expect(Project.flagCases(in: interpolated, type: "SummitFlag") == ["dummy", "later"])
  }

  @Test func `a file without the enum has none`() {
    #expect(Project.flagCases(in: "enum Other {\n  case unrelated\n}\n", type: "SummitFlag") == [])
  }

  // MARK: Private

  /// The shape the adding-feature-flag skill gives, with a second enum and a switch of its own in the file
  private let source = """
    /// Local flags. A doc comment's brace } and its word case dummyComment don't count.
    public enum SummitFlag: String, CaseIterable, Sendable {
      /// Gates nothing }
      case dummy
      case hikeForm, splits = "split-times"
      case
        huts,
        guides
      /* A block /* nested } */ case blocked */

      var title: String {
        switch self {
        case .dummy: "Dummy {"
        case .hikeForm, .splits, .huts, .guides: #"Raw "} case raw"#
        }
      }

      var note: String {
        \"\"\"
        A multiline } note
        case multiline
        \"\"\"
      }

      func matches(_ value: Int?) -> Bool {
        switch value {
        case let .some(number): number > 0
        case .none: false
        }
      }

      case later
    }

    enum Other {
      case unrelated
    }
    """
}

// MARK: - NoteStatusTests

struct NoteStatusTests {
  @Test func `the status comes from the frontmatter only`() {
    #expect(
      FlowCommand.status(ofNote: "---\ndate: 2026-11-03\nstatus: ready-for-agent\n---\n\n# Publish lint\n")
        == "ready-for-agent"
    )
    #expect(FlowCommand.status(ofNote: "---\nstatus: \"done\"\n---\n") == "done")
    #expect(FlowCommand.status(ofNote: "---\ndate: 2026-11-03\n---\nstatus: ready-for-agent\n") == nil)
    #expect(FlowCommand.status(ofNote: "# A note\nstatus: ready-for-agent\n") == nil)
  }
}
