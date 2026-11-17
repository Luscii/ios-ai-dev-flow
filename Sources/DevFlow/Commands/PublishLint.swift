import Foundation
import TaskEngine

// MARK: - PublishLint

/// The rules a PR's title and body follow, which publish refuses a publication for breaking: each a function over
/// text, and publish gathers what they read. Tests: PublishLintTests, Scripts/tests/test-publish.sh
public enum PublishLint {
  // MARK: Public

  /// The names of the cases the declaration of the enum named type has in the source, none when it doesn't declare
  /// it: the case declarations directly in the enum's body, with comments and string literals read as no code
  public static func flagCases(in source: String, type: String) -> Set<String> {
    let code = code(source)
    let pattern = #"\benum\s+"# + NSRegularExpression.escapedPattern(for: type) + #"\b"#
    guard let declaration = code.range(of: pattern, options: .regularExpression),
      let open = code[declaration.upperBound...].firstIndex(of: "{")
    else {
      return []
    }

    // The body's own lines, without what nested braces hold, such as a computed property's switch
    var body = ""
    var depth = 0
    for character in code[code.index(after: open)...] {
      if character == "{" {
        depth += 1
      } else if character == "}" {
        if depth == 0 {
          break
        }
        depth -= 1
      } else if depth == 0 || character == "\n" {
        body.append(character)
      }
    }
    var cases = Set<String>()
    // A declaration over several lines, as `case` alone on its line or a list broken after its commas, on one
    let declarations = body.replacingOccurrences(of: #"\bcase\s*\n\s*"#, with: "case ", options: .regularExpression)
      .replacingOccurrences(of: #",\s*\n"#, with: ", ", options: .regularExpression)
    for line in declarations.split(separator: "\n") {
      guard let range = line.range(of: #"^\s*(indirect\s+)?case\s+"#, options: .regularExpression) else {
        continue
      }

      // Each element of `case a, b(Int, String) = 1`, split where no parenthesis is open
      var parentheses = 0
      var element = ""
      for character in line[range.upperBound...] + "," {
        if character == "(" {
          parentheses += 1
        } else if character == ")" {
          parentheses -= 1
        } else if character == ",", parentheses == 0 {
          if let name = element.range(of: #"^\s*[A-Za-z_][A-Za-z0-9_]*"#, options: .regularExpression) {
            cases.insert(element[name].trimmingCharacters(in: .whitespaces))
          }
          element = ""
          continue
        }
        element.append(character)
      }
    }
    return cases
  }

  // MARK: Internal

  /// What the body's sections are checked against
  struct Facts {
    /// pr-size's count of the candidate
    var size: Int
    /// The ticket note's name, or "" for a task with no ticket
    var ticket: String
    /// Whether the task is classified with the schema risk
    var schema: Bool
    /// What the diff does to the development flags the task's config names, or nil when it names none
    var flags: Flags?
  }

  /// The development flags' enum and the call a gate reads one with, as the config names them, and the diff's
  /// changes to them
  struct Flags {
    var type: String
    var gate: String
    /// Whether the enum's cases differ between the base and the commit
    var cases: Bool
    /// Whether a changed line calls the gate
    var gating: Bool
  }

  /// A title with a type prefix or a trailing period: it becomes the squash commit's subject. A project's pr.title
  /// is the pattern a title matches instead of the rule against a prefix, as a team's own format
  static func title(_ title: String, pattern format: String? = nil) -> [String] {
    var problems: [String] = []
    let pattern = #"^\s*(feat|fix|chore|refactor|docs|tests?|perf|build|ci|style|revert)(\([^)]*\))?!?\s*:"#
    if let format {
      if title.isEmpty == false, title.range(of: format, options: .regularExpression) == nil {
        problems.append("The title doesn't match the project's pr.title, \(format)")
      }
    } else if title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
      problems.append("The title starts with a type prefix, such as feat:. Write a plain imperative sentence instead")
    }
    if title.trimmingCharacters(in: .whitespaces).hasSuffix(".") {
      problems.append("The title ends with a period. Leave it off: the title is the squash commit's subject")
    }
    return problems
  }

  /// The body with the first count in its Size section, which body(_:template:facts:) reads, made the one given
  static func sized(_ body: String, count: Int) -> String {
    var lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let heading = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## Size" }) else {
      return body
    }

    let end = lines[(heading + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
    if let line = lines[(heading + 1)..<end].firstIndex(where: { $0.contains(/\d+/) }) {
      lines[line] = lines[line].replacing(/\d+/, with: String(count), maxReplacements: 1)
    }
    return lines.joined(separator: "\n")
  }

  /// The body's sections against the template's headings and the facts of the candidate
  static func body(_ body: String, template: String, facts: Facts) -> [String] {
    var problems: [String] = []
    let sections = sections(of: body)
    let missing = self.sections(of: template).map(\.heading).filter { heading in
      sections.contains { $0.heading == heading } == false
    }
    if missing.isEmpty == false {
      problems.append("The body misses the PR template's \(missing.joined(separator: ", "))")
    }
    func section(_ name: String) -> String? {
      sections.first { $0.heading == "## \(name)" }?.text
    }

    if let text = section("Size") {
      let count = text.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(text[$0]) }
      if count != facts.size {
        problems.append(
          "Size says \(count.map(String.init) ?? "no count"), but pr-size counts \(facts.size): paste its line"
        )
      }
    }
    if let text = section("Ticket") {
      if facts.ticket.isEmpty, firstWord(text) != "None" {
        problems.append("Ticket names a ticket, but the task started with --no-ticket: write None")
      } else if facts.ticket.isEmpty == false, text.contains(facts.ticket) == false {
        problems.append("Ticket doesn't name the task's ticket note, \(facts.ticket)")
      }
    }
    if let text = section("Schema change") {
      switch firstWord(text) {
      case "No" where facts.schema:
        problems.append("Schema change says No, but the task is classified with the schema risk")
      case "Yes" where facts.schema == false:
        problems.append("Schema change says Yes, but the task isn't classified with the schema risk")
      case "No",
        "Yes":
        break
      default:
        problems.append("Schema change starts with No or Yes")
      }
    }
    if let flags = facts.flags, let text = section("Flags") {
      let none = firstWord(text) == "None"
      if none, flags.cases {
        problems.append(
          "Flags says None, but the diff adds or removes a \(flags.type) case: name it, and how to turn it on"
        )
      } else if none == false, flags.cases == false, flags.gating == false {
        problems.append(
          "Flags names a flag, but the diff neither adds or removes a \(flags.type) case nor changes a line calling \(flags.gate): write None, and name a flag the work sits behind in How to verify"
        )
      }
    }
    return problems
  }

  /// What the whole outgoing body may not hold: an HTML comment other than the report's two markers, an
  /// Artifact's link, and a mention that starts a cloud agent, matched ignoring case as GitHub's agents do
  static func forbidden(_ text: String) -> [String] {
    var problems: [String] = []
    let markers = [PublishCommand.reportStart, PublishCommand.reportEnd]
    let comments = prose(text).split(separator: "\n").filter { $0.contains("<!--") }
    if comments.contains(where: { markers.contains(String($0)) == false }) {
      problems.append(
        "The body keeps an HTML comment. Delete the template's comments once their sections are filled in"
      )
    }
    for link in ["claude.ai/artifact", "claude.ai/code/artifact"]
    where text.range(of: link, options: .caseInsensitive) != nil {
      problems.append(
        "The body links an Artifact (\(link)), which never goes on the PR: publish leaves the captures' page for the reviewer"
      )
    }
    for mention in ["@claude", "@codex"] where text.range(of: mention, options: .caseInsensitive) != nil {
      problems.append("The body mentions \(mention), which starts a cloud agent. Agents only run locally")
    }
    return problems
  }

  /// The body without what GitHub shows as code, where a `<!--` is text to read and no comment: the lines of each
  /// fenced block, its fences included, and each line's code spans. A block runs from its opening fence, three or
  /// more backticks or tildes after at most three spaces, to a line of the same mark, at least as long, with
  /// nothing after it, or to the body's end. Code it doesn't read stays text, so its comment is refused: an
  /// indented block, and a span that runs over several lines
  static func prose(_ text: String) -> String {
    var open: (mark: Character, count: Int)?
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
      let rest = line.drop { $0 == " " }
      let run = rest.prefix { $0 == rest.first }
      let after = rest.dropFirst(run.count)
      let fence =
        line.count - rest.count < 4 && run.count >= 3 ? run.first.flatMap { "`~".contains($0) ? $0 : nil } : nil
      if let block = open {
        if fence == block.mark, run.count >= block.count, after.allSatisfy({ $0 == " " }) {
          open = nil
        }
        return nil
      }
      // A backtick fence's info string holds no backtick: with one, the line is text
      if let fence, fence == "~" || after.contains("`") == false {
        open = (fence, run.count)
        return nil
      }

      return withoutSpans(line)
    }
    return lines.joined(separator: "\n")
  }

  /// A line without its code spans, each from a run of backticks to the next run of the same length, the shorter
  /// and longer runs between them included. A run that no such run closes is text
  static func withoutSpans(_ line: Substring) -> String {
    var text = ""
    var rest = line
    while let start = rest.firstIndex(of: "`") {
      let run = rest[start...].prefix { $0 == "`" }
      var search = rest[run.endIndex...]
      var close: Substring?
      while close == nil, let next = search.firstIndex(of: "`") {
        let candidate = search[next...].prefix { $0 == "`" }
        close = candidate.count == run.count ? candidate : nil
        search = search[candidate.endIndex...]
      }
      text += rest[..<start] + (close == nil ? run : "")
      rest = close.map { rest[$0.endIndex...] } ?? rest[run.endIndex...]
    }
    return text + rest
  }

  /// A problem for each of the project's pr.attribution patterns the text matches, ignoring case, with what
  /// matched, and for each that isn't a regular expression, which would check nothing
  static func attribution(_ text: String, patterns: [String], what: String) -> [String] {
    patterns.compactMap { pattern in
      guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
        return "pr.attribution's \"\(pattern)\" isn't a regular expression, so it checks nothing"
      }

      return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        .flatMap { Range($0.range, in: text) }
        .map { "\(what) matches the attribution pattern \"\(pattern)\": \"\(text[$0])\"" }
    }
  }

  /// Text publish quotes in its report, such as a finding's evidence, made unable to break forbidden's rules
  static func neutralize(_ text: String) -> String {
    var text = text.replacing("<!--", with: "&lt;!--")
    for link in ["claude.ai/code/artifact", "claude.ai/artifact"] {
      text = text.replacingOccurrences(
        of: #"(https?://)?"# + NSRegularExpression.escapedPattern(for: link) + #"(?:[^\s)\]>]*[^\s)\]>.,;:!?])?"#,
        with: "(artifact link removed)", options: [.regularExpression, .caseInsensitive],
      )
    }
    return text.replacingOccurrences(
      of: "@+(claude|codex)", with: "$1", options: [.regularExpression, .caseInsensitive],
    )
  }

  // MARK: Private

  /// Each `## ` heading of the text with what's under it up to the next one, trimmed
  private static func sections(of text: String) -> [(heading: String, text: String)] {
    var sections: [(heading: String, text: String)] = []
    for line in text.components(separatedBy: "\n") {
      if line.hasPrefix("## ") {
        sections.append((line.trimmingCharacters(in: .whitespaces), ""))
      } else if sections.isEmpty == false {
        sections[sections.count - 1].text += line + "\n"
      }
    }
    return sections.map { ($0.heading, $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
  }

  /// The text's first word, past any punctuation, such as None in "`None`."
  private static func firstWord(_ text: String) -> String {
    String(text.drop { $0.isLetter == false }.prefix { $0.isLetter })
  }

  /// The source with its comments and string literals left out, line breaks kept: a `//` comment to the end of
  /// its line, a `/* */` one with Swift's nesting, and a string, `"`, `"""` or raw with any number of `#`
  private static func code(_ source: String) -> String {
    let characters = Array(source)
    func at(_ index: Int) -> Character? {
      if index < characters.count {
        characters[index]
      } else {
        nil
      }
    }

    func matches(_ text: String, _ index: Int) -> Bool {
      text.enumerated().allSatisfy { at(index + $0.offset) == $0.element }
    }
    func opensString(_ index: Int) -> Bool {
      var index = index
      while at(index) == "#" {
        index += 1
      }
      return at(index) == "\""
    }

    var code = ""
    // The index past the comment that opens at the index, a `//` one to its line's end or a `/* */` one with
    // Swift's nesting, or nil when none does
    func skipComment(_ start: Int) -> Int? {
      var index = start
      if matches("//", index) {
        while index < characters.count, characters[index] != "\n" {
          index += 1
        }
        return index
      }
      guard matches("/*", index) else {
        return nil
      }

      var depth = 0
      repeat {
        if matches("/*", index) {
          depth += 1
          index += 2
        } else if matches("*/", index) {
          depth -= 1
          index += 2
        } else {
          if characters[index] == "\n" {
            code.append("\n")
          }
          index += 1
        }
      } while depth > 0 && index < characters.count
      return index
    }

    // The index past the string that opens at the index: its #s and a quote, or three, up to the same quotes and
    // #s, with each interpolation skipped to its closing parenthesis, past the comments and strings inside it
    func skipString(_ start: Int) -> Int {
      var hashes = 0
      while at(start + hashes) == "#" {
        hashes += 1
      }
      let quotes = matches("\"\"\"", start + hashes) ? "\"\"\"" : "\""
      let close = quotes + String(repeating: "#", count: hashes)
      let escape = "\\" + String(repeating: "#", count: hashes)
      var index = start + hashes + quotes.count
      while index < characters.count, matches(close, index) == false {
        if matches(escape + "(", index) {
          index += escape.count
          var depth = 0
          repeat {
            if let next = skipComment(index) {
              index = next
              continue
            }
            if opensString(index) {
              index = skipString(index)
              continue
            }
            depth += characters[index] == "(" ? 1 : characters[index] == ")" ? -1 : 0
            index += 1
          } while depth > 0 && index < characters.count
          continue
        }
        if characters[index] == "\n" || (matches(escape + "\n", index) && quotes.count == 3) {
          code.append("\n")
        }
        index += matches(escape, index) ? escape.count + 1 : 1
      }
      return index + close.count
    }

    var index = 0
    while index < characters.count {
      if let next = skipComment(index) {
        index = next
      } else if opensString(index) {
        index = skipString(index)
      } else {
        code.append(characters[index])
        index += 1
      }
    }
    return code
  }
}

// MARK: - What publish's checks read

extension PublishCommand {
  /// Refuses the publication for every problem at once, so they're fixed in one pass
  static func refuse(_ problems: [String]) throws {
    if problems.isEmpty == false {
      throw Failure("Nothing was pushed or published:\n" + problems.lazy.map { "- \($0)." }.joined(separator: "\n"))
    }
  }

  /// The PR template the body follows, which install copies into every checkout but a private layer's, which follows
  /// its team's, or the framework's when the team has none
  static func template(_ ctx: Context) throws -> String {
    let files =
      ["\(ctx.root)/.github/pull_request_template.md"]
      + (Setup.isPrivate(ctx) ? ctx.framework.map { ["\($0)/Templates/pull_request_template.md"] } ?? [] : [])
    for file in files {
      if let text = try? String(contentsOfFile: file, encoding: .utf8) {
        return text
      }
    }
    throw Failure(
      "No PR template to check the body against, .github/pull_request_template.md. Run ./Scripts/install.sh"
    )
  }

  /// What the commit does since origin/main to the development flags the config names, in Swift outside tests as
  /// its size counts them: whether their enum's cases differ between the base and the commit, over the files that
  /// changed, and whether a changed line calls their gate. Nil when the config names none
  static func flagChanges(_ ctx: Context, config: JSON, commit: String = "HEAD") throws -> PublishLint.Flags? {
    let project = Project(json: config)
    guard let type = project.flagType, let gate = project.flagGate else {
      return nil
    }
    guard let base = ctx.git(["merge-base", "origin/main", commit]) else {
      throw Failure("This branch has no common commit with origin/main. Fetch it first: git fetch origin main")
    }

    // A move as the path it left and the one it took, so an enum that only moved keeps its cases
    let paths = ctx.paths(["diff", "--name-only", "--no-renames", "-z", base, commit, "--", "*.swift"]).filter {
      CountedFiles.isTest($0, project: project) == false
    }
    var before = Set<String>()
    var after = Set<String>()
    for path in paths {
      before.formUnion(PublishLint.flagCases(in: ctx.git(["show", "\(base):./\(path)"]) ?? "", type: type))
      after.formUnion(PublishLint.flagCases(in: ctx.git(["show", "\(commit):./\(path)"]) ?? "", type: type))
    }
    let diff =
      paths.isEmpty ? "" : ctx.git(["diff", "--no-ext-diff", "--no-renames", base, commit, "--"] + paths) ?? ""
    let gating = diff.split(separator: "\n").contains {
      ($0.hasPrefix("+") || $0.hasPrefix("-")) && $0.contains(gate)
    }
    return PublishLint.Flags(type: type, gate: gate, cases: before != after, gating: gating)
  }

  /// A note's name, as a PR's Ticket gives it: its file name without .md
  static func noteName(_ path: String) -> String {
    ((path as NSString).lastPathComponent as NSString).deletingPathExtension
  }
}
