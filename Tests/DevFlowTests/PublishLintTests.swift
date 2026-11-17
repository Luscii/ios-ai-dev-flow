@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// The PR template's headings, as Templates/pull_request_template.md has them
private let template = """
  ## Ticket

  <!-- The note -->

  ## Why

  ## What changed

  ## Flags

  ## Schema change

  ## Size

  ## How to verify
  """

/// A body that fills in every section for a ticketed candidate of 120 counted lines that changes no flag or schema
private func body(
  ticket: String = "gates-02-publish", flags: String = "None", schema: String = "No", size: String = "120",
)
  -> String
{
  """
  ## Ticket

  \(ticket)

  ## Why

  The rules were prose.

  ## What changed

  publish checks them.

  ## Flags

  \(flags)

  ## Schema change

  \(schema)

  ## Size

  \(size) / 300 added lines of logic and infrastructure

  ## How to verify

  The suites.
  """
}

private let facts = PublishLint.Facts(
  size: 120, ticket: "gates-02-publish", schema: false,
  flags: .init(type: "DevelopmentFlag", gate: "isEnabled(", cases: false, gating: false),
)

// MARK: - PublishLintTitleTests

struct PublishLintTitleTests {
  /// A team's own title format, as a project's pr.title gives it
  static let format = #"^(feat|fix|chore)\([a-z-]+\): .+ \([A-Z]+-[0-9]+\)$"#

  @Test(arguments: [
    "feat: Add the lint", "fix(publish): Refuse a body", "Chore!: Bump", "docs: Say so", "test: Cover it",
    "perf: Count faster", "build: Pin the tool", "ci: Run the suites", "style: Format", "revert: Undo the lint",
    "tests: Cover more", "Feat : A space before the colon",
  ])
  func `a type prefix is refused`(title: String) {
    #expect(PublishLint.title(title).count == 1)
  }

  @Test func `a project's title pattern takes the place of the rule against a type prefix`() {
    #expect(PublishLint.title("feat(push): Keep the splits (ABC-12)", pattern: Self.format) == [])
    #expect(
      PublishLint.title("Keep the splits", pattern: Self.format)
        == ["The title doesn't match the project's pr.title, \(Self.format)"]
    )
    // An update that gives no title has none to check
    #expect(PublishLint.title("", pattern: Self.format) == [])
  }

  @Test func `an attribution pattern is refused where it matches, ignoring case, naming what matched`() {
    let patterns = ["co-authored-by:", "generated with .*"]
    #expect(PublishLint.attribution("Keep the splits\n\nFixes the list.", patterns: patterns, what: "The body") == [])
    #expect(
      PublishLint.attribution(
        "Keep the splits\n\nCo-Authored-By: An Agent <a@example.com>", patterns: patterns,
        what: "Commit abc1234's message",
      )
        == [#"Commit abc1234's message matches the attribution pattern "co-authored-by:": "Co-Authored-By:""#]
    )
    #expect(
      PublishLint.attribution("## Why\n\nGenerated with a tool\n", patterns: patterns, what: "The body")
        == [#"The body matches the attribution pattern "generated with .*": "Generated with a tool""#]
    )
  }

  @Test func `an attribution pattern that isn't a regular expression is a problem, since it checks nothing`() {
    #expect(
      PublishLint.attribution("Fine", patterns: ["(unclosed"], what: "The body")
        == [#"pr.attribution's "(unclosed" isn't a regular expression, so it checks nothing"#]
    )
  }

  @Test func `a trailing period is refused`() {
    #expect(
      PublishLint.title("feat(push): Keep the splits (ABC-12).", pattern: "^feat")
        == PublishLint.title("Keep the splits.")
    )
    #expect(PublishLint.title("Check the PR's title and body before publishing.").count == 1)
  }

  @Test func `a plain imperative sentence passes, and so does a word that only starts like a type`() {
    #expect(PublishLint.title("Check the PR's title and body before publishing") == [])
    #expect(PublishLint.title("Fixture the stand-in: a template") == [])
  }
}

// MARK: - PublishLintBodyTests

struct PublishLintBodyTests {
  @Test func `a complete body consistent with the candidate passes`() {
    #expect(PublishLint.body(body(), template: template, facts: facts) == [])
  }

  @Test func `a missing heading is refused, naming it`() {
    let text = body().replacing("## How to verify", with: "## Verify")
    #expect(
      PublishLint.body(text, template: template, facts: facts) == ["The body misses the PR template's ## How to verify"]
    )
  }

  @Test func `a size other than the count is refused, and so is none`() {
    #expect(PublishLint.body(body(size: "119"), template: template, facts: facts).count == 1)
    #expect(PublishLint.body(body(size: "About a hundred"), template: template, facts: facts).count == 1)
  }

  @Test func `the ticket must name the recorded note`() {
    #expect(PublishLint.body(body(ticket: "gates-03-start-merged"), template: template, facts: facts).count == 1)
    #expect(PublishLint.body(body(ticket: "[[gates-02-publish]]"), template: template, facts: facts) == [])
  }

  @Test func `a task with no ticket says None`() {
    var none = facts
    none.ticket = ""
    #expect(PublishLint.body(body(ticket: "None."), template: template, facts: none) == [])
    #expect(PublishLint.body(body(ticket: "gates-02-publish"), template: template, facts: none).count == 1)
  }

  @Test func `schema change follows the classification`() {
    var schema = facts
    schema.schema = true
    #expect(PublishLint.body(body(schema: "No"), template: template, facts: schema).count == 1)
    #expect(
      PublishLint.body(
        body(schema: "Yes: Workout gains a field, as the spec approved"), template: template, facts: schema,
      ) == []
    )
    #expect(PublishLint.body(body(schema: "Yes"), template: template, facts: facts).count == 1)
    #expect(PublishLint.body(body(schema: "Not really"), template: template, facts: facts).count == 1)
  }

  @Test func `flags says None only while no case is added or removed`() {
    var cases = facts
    cases.flags?.cases = true
    #expect(PublishLint.body(body(flags: "`None`"), template: template, facts: cases).count == 1)
    #expect(
      PublishLint.body(body(flags: "Adds `raceForm`, on in developer tools"), template: template, facts: cases) == []
    )
  }

  @Test func `flags names a flag only when a case changes or a change gates on one`() {
    let named = body(flags: "Gates the race form behind `raceForm`")
    #expect(PublishLint.body(named, template: template, facts: facts).count == 1)
    var gating = facts
    gating.flags?.gating = true
    #expect(PublishLint.body(named, template: template, facts: gating) == [])
    #expect(PublishLint.body(body(flags: "None"), template: template, facts: gating) == [])
  }

  @Test func `a config without flags has no Flags rule`() {
    var none = facts
    none.flags = nil
    #expect(
      PublishLint.body(body(flags: "Gates the race form behind `raceForm`"), template: template, facts: none) == []
    )
    #expect(PublishLint.body(body(flags: "Anything"), template: template, facts: none) == [])
  }

  @Test func `the refusal names the project's type and gate`() {
    var toggles = facts
    toggles.flags = .init(type: "Toggle", gate: "isOn(", cases: true, gating: false)
    #expect(
      PublishLint.body(body(), template: template, facts: toggles) == [
        "Flags says None, but the diff adds or removes a Toggle case: name it, and how to turn it on"
      ]
    )
    toggles.flags?.cases = false
    #expect(
      PublishLint.body(body(flags: "Gates the race form behind `raceForm`"), template: template, facts: toggles) == [
        "Flags names a flag, but the diff neither adds or removes a Toggle case nor changes a line calling isOn(: write None, and name a flag the work sits behind in How to verify"
      ]
    )
  }
}

// MARK: - PublishLintForbiddenTests

struct PublishLintForbiddenTests {
  @Test func `an HTML comment is refused, but not the report's markers`() {
    #expect(PublishLint.forbidden("## Ticket\n\n<!-- The note -->\n").count == 1)
    let report = "\(PublishCommand.reportStart)\n## Local review\n\(PublishCommand.reportEnd)\n"
    #expect(PublishLint.forbidden(report) == [])
  }

  @Test(arguments: [
    "The markers (`<!-- dev-flow 6.0.0 -->`) keep their text.", "Two spans, `<!--` and ``<!-- a b -->``, on a line.",
    "```html\n<!-- The note -->\n```\n", "Text\n\n  ```\n  <!-- indented -->\n  ```\n\nMore text",
    "~~~\n<!-- in tildes -->\n~~~\n", "````\n```\n<!-- in the longer fence -->\n```\n````\n",
    "```\n```not-a-close\n<!-- still code -->\n```\n", "~~~ a `b`\n<!-- a tilde fence's info holds backticks -->\n~~~",
    "```\n<!-- a block that never closes runs to the end -->", "```\n~~~\n<!-- the other mark closes nothing -->",
    "``some `code` and <!-- shown as code -->``", "A span ```with `` runs` and <!-- a comment -->``` then text",
  ])
  func `an HTML comment shown as code, in a span or a fenced block, is no comment`(text: String) {
    #expect(PublishLint.forbidden(text) == [])
  }

  @Test(arguments: [
    "A span, `code`, then <!-- The note -->", "```\ncode\n```\n<!-- The note -->\n", "An open span ` <!-- The note -->",
    "```\ncode\n```\n```\nmore\n```\n\n<!-- The note -->",
    "```text\n```not-a-close\n```\n<!-- The note -->", "````\ncode\n`````\n<!-- A longer fence closes -->",
    "``` a`b\n<!-- A backtick fence's info holds no backtick -->", "    ```\n<!-- Four spaces make no fence -->",
    "``a ` <!-- No run of two closes it -->", "`a` <!-- between spans --> `b`",
    "``\n<!-- Two backticks open no block -->",
  ])
  func `a comment outside code is still refused, beside a span or after a block`(text: String) {
    #expect(PublishLint.forbidden(text).count == 1)
  }

  @Test(arguments: [
    "See https://claude.ai/artifact/123", "See https://CLAUDE.ai/code/artifact/abc", "Thanks @Claude", "cc @codex",
  ])
  func `an artifact link or an agent's mention is refused, in any case`(text: String) {
    #expect(PublishLint.forbidden(text).count == 1)
  }

  @Test func `the report's quoted text is neutralized, so the whole body passes`() {
    let quoted = "A finding: <!-- hidden --> asks @Claude and @codex, see https://claude.ai/code/artifact/abc."
    let neutral = PublishLint.neutralize(quoted)
    #expect(neutral == "A finding: &lt;!-- hidden --> asks Claude and codex, see (artifact link removed).")
    #expect(PublishLint.forbidden(neutral) == [])
  }

  @Test func `a mention behind several @ is neutralized whole, not left as one`() {
    let neutral = PublishLint.neutralize("Ask @@claude and @@@Codex")
    #expect(neutral == "Ask claude and Codex")
    #expect(PublishLint.forbidden(neutral) == [])
  }
}

// MARK: - FlagCasesTests

struct FlagCasesTests {
  // MARK: Internal

  @Test func `the cases are the declaration's own, with comments, strings and nested blocks left out`() {
    #expect(
      PublishLint.flagCases(in: source, type: "DevelopmentFlag") == [
        "dummy", "raceForm", "splits", "relay", "teams", "later",
      ]
    )
  }

  @Test func `a quote or a comment inside an interpolation doesn't end it, in any kind of string`() {
    let interpolated = """
      enum DevelopmentFlag {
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
    #expect(PublishLint.flagCases(in: interpolated, type: "DevelopmentFlag") == ["dummy", "later"])
  }

  @Test func `a file without the enum has none`() {
    #expect(PublishLint.flagCases(in: "enum Other {\n  case unrelated\n}\n", type: "DevelopmentFlag") == [])
  }

  @Test
  func `a case added to the enum is a flag change, one added to another enum isn't, and an isEnabled( line gates`()
    throws
  {
    let fixture = Fixture()
    fixture.write("FeatureFlagKit/Sources/DevelopmentFlag.swift", source)
    fixture.write("RaceKit/Sources/RaceForm.swift", "struct RaceForm {}\n")
    fixture.repository()
    fixture.write(
      "FeatureFlagKit/Sources/DevelopmentFlag.swift",
      source.replacing("case unrelated", with: "case unrelated, another"),
    )
    fixture.commitAll("Another enum's case")
    try expectChanges(fixture, false, false)

    fixture.write(
      "RaceKit/Sources/RaceForm.swift", "struct RaceForm {\n  var shown: Bool { flags.isEnabled(.raceForm) }\n}\n",
    )
    fixture.commitAll("Gate the form")
    try expectChanges(fixture, false, true)

    fixture.write(
      "FeatureFlagKit/Sources/DevelopmentFlag.swift", source.replacing("  case later\n", with: ""),
    )
    fixture.commitAll("Remove a flag")
    try expectChanges(fixture, true, true)
  }

  // MARK: Private

  /// The shape the adding-feature-flag skill gives, with a second enum and a switch of its own in the file
  private let source = """
    /// Local flags. A doc comment's brace } and its word case dummyComment don't count.
    public enum DevelopmentFlag: String, CaseIterable, Sendable {
      /// Gates nothing }
      case dummy
      case raceForm, splits = "split-times"
      case
        relay,
        teams
      /* A block /* nested } */ case blocked */

      var title: String {
        switch self {
        case .dummy: "Dummy {"
        case .raceForm, .splits, .relay, .teams: #"Raw "} case raw"#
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

/// What flagChanges reads in the fixture's checkout, by its config, the suites' with their development flags
private func expectChanges(_ fixture: Fixture, _ cases: Bool, _ gating: Bool) throws {
  let config = try JSON.read(file: URL(fileURLWithPath: "\(fixture.root)/\(Project.configFile)"))
  let changes = try PublishCommand.flagChanges(fixture.context, config: config)
  #expect(changes?.cases == cases)
  #expect(changes?.gating == gating)
}

// MARK: - FlagChangesTests

struct FlagChangesTests {
  // MARK: Internal

  @Test func `an enum that only moved keeps its cases, and one that moved with a new case doesn't`() throws {
    let fixture = Fixture()
    fixture.write("FeatureFlagKit/Sources/DevelopmentFlag.swift", flags)
    fixture.repository()
    try FileManager.default.createDirectory(
      atPath: "\(fixture.root)/FeatureFlagKit/Sources/Flags", withIntermediateDirectories: true,
    )
    #expect(
      fixture.git([
        "mv", "FeatureFlagKit/Sources/DevelopmentFlag.swift", "FeatureFlagKit/Sources/Flags/DevelopmentFlag.swift",
      ])
      .succeeded
    )
    fixture.commitAll("Move the flags")
    #expect(fixture.git(["ls-files", "FeatureFlagKit"]).text == "FeatureFlagKit/Sources/Flags/DevelopmentFlag.swift")
    #expect(fixture.git(["diff", "--name-status", "origin/main", "HEAD"]).text.hasPrefix("R100"))
    try expectChanges(fixture, false, false)

    fixture.write(
      "FeatureFlagKit/Sources/Flags/DevelopmentFlag.swift", flags.replacing("raceForm", with: "raceForm, splits"),
    )
    fixture.commitAll("Flag the splits")
    try expectChanges(fixture, true, false)
  }

  @Test func `a flag in tests or in TestSupportKit is neither a case nor gating`() throws {
    let fixture = Fixture()
    fixture.write("README.md", "")
    fixture.repository()
    fixture.write("RaceKit/tests/Flags.swift", flags)
    fixture.write("TestSupportKit/Sources/Stub.swift", "let shown = flags.isEnabled(.raceForm)\n")
    fixture.write("RaceKit/RaceKitTests/RaceTests.swift", "let shown = flags.isEnabled(.raceForm)\n")
    fixture.commitAll("Tests that read a flag")
    try expectChanges(fixture, false, false)
  }

  @Test func `the config's own type and gate are the ones read, and a config without flags reads none`() throws {
    let fixture = Fixture()
    fixture.write("App/Sources/Flags.swift", flags + "\nenum Toggle {\n  case raceForm\n}\n")
    fixture.write("App/Sources/RaceForm.swift", "struct RaceForm {}\n")
    fixture.repository()
    let toggles: JSON = ["flags": ["type": "Toggle", "gate": "isOn("]]
    fixture.write(
      "App/Sources/Flags.swift",
      flags.replacing("raceForm", with: "raceForm, splits") + "\nenum Toggle {\n  case raceForm\n}\n",
    )
    fixture.write(
      "App/Sources/RaceForm.swift", "struct RaceForm {\n  var shown: Bool { flags.isEnabled(.raceForm) }\n}\n",
    )
    fixture.commitAll("A DevelopmentFlag case and its gate")
    let flagged = try PublishCommand.flagChanges(fixture.context, config: toggles)
    #expect(flagged?.cases == false)
    #expect(flagged?.gating == false)

    fixture.write("App/Sources/Flags.swift", flags + "\nenum Toggle {\n  case raceForm, splits\n}\n")
    fixture.write("App/Sources/RaceForm.swift", "struct RaceForm {\n  var shown: Bool { toggles.isOn(.splits) }\n}\n")
    fixture.commitAll("A Toggle case and its gate")
    let toggled = try PublishCommand.flagChanges(fixture.context, config: toggles)
    #expect(toggled?.cases == true)
    #expect(toggled?.gating == true)
    #expect(try PublishCommand.flagChanges(fixture.context, config: [:]) == nil)
  }

  // MARK: Private

  private let flags = "public enum DevelopmentFlag: String {\n  case raceForm\n}\n"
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
