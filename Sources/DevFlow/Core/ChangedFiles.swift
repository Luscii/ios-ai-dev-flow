import Foundation

// MARK: - ChangedFiles

/// What a branch changed since it left origin/main, for check's incremental pass. Tests: ChangedFilesTests.
public struct ChangedFiles {
  // MARK: Lifecycle

  /// Nil when origin/main isn't there
  public init?(_ ctx: Context) {
    guard let base = ctx.git(["merge-base", "origin/main", "HEAD"]) else {
      return nil
    }

    self.ctx = ctx
    self.base = base
  }

  // MARK: Public

  /// The commit the branch left origin/main at
  public let base: String

  /// Every path changed since the base: committed, staged, unstaged, and untracked, deletions included, each from
  /// the project's folder git runs in, which can be a subfolder of its repository, and none outside it
  public func changedPaths() -> [String] {
    // NUL-separated, as git writes every path: without -z it quotes one with a quote, a backslash or a tab
    let changed = ctx.paths(["diff", "--name-only", "--no-renames", "-z", base])
    let untracked = ctx.paths(["ls-files", "--others", "--exclude-standard", "-z"])
    return Array(Set(changed + untracked)).sorted()
  }

  /// The files whose content the branch changed or added since the base: committed, staged, unstaged, and untracked but
  /// not ignored. A file only renamed or moved, its content identical, isn't one, whether or not the move is committed
  /// or staged. Read from a snapshot of the worktree, since git pairs a rename's two paths only when its index holds
  /// both. Nil when git can't tell
  public func changedAndNewFiles() -> [String]? {
    let diff = ctx.withSnapshotIndex { variables in
      ctx.gitOutput(
        ["diff", "--cached", "--name-only", "-z", "--find-renames=100%", "--diff-filter=dr", base],
        variables: variables,
        errorOutput: .terminal,
      )
    }
    guard let diff, diff.succeeded else {
      return nil
    }

    return diff.stdout.split(separator: "\0").map(String.init)
  }

  /// The changed Swift files that still exist
  public func changedSwiftFiles() -> [String] {
    changedPaths().filter { $0.hasSuffix(".swift") && ctx.fileExists("\(ctx.root)/\($0)") }
  }

  /// Whether anything under Scripts/ changed: a process script, the tool, a test, or the workflow, which check
  /// runs the script tests for
  public func scriptsChanged() -> Bool {
    changedPaths().contains { $0.hasPrefix("Scripts/") }
  }

  /// Whether mise.toml or a formatter config changed, which needs a full pass
  public func toolsChanged() -> Bool {
    changedPaths().contains { ["mise.toml", ".swiftformat", "swift-format.json"].contains($0) }
  }

  /// The Kits whose Sourcery mocks may be out of date: a changed Swift file there declares a mocked protocol
  /// (// sourcery: AutoMockable) or did at the base, or the Kit's Sourcery setup changed
  public func kitsWithChangedMocks() -> [String] {
    var kits = Set<String>()
    for path in changedPaths() {
      // A package repository keeps its one package at the root, with its .sourcery.yml beside Sources/, and a file
      // at the root is the root package's
      var kit = path.firstIndex(of: "/").map { String(path[..<$0]) } ?? "."
      if ctx.fileExists("\(ctx.root)/\(kit)/.sourcery.yml") == false, kit == "Sources" || kit == "SourceryTemplates",
        ctx.fileExists("\(ctx.root)/.sourcery.yml")
      {
        kit = "."
      }
      guard ctx.fileExists("\(ctx.root)/\(kit)/.sourcery.yml") else {
        continue
      }

      if path == "\(kit)/.sourcery.yml" || path == ".sourcery.yml" || path.hasPrefix("\(kit)/SourceryTemplates/")
        || path.hasPrefix("SourceryTemplates/")
      {
        kits.insert(kit)
      } else if path.contains("/Generated/") {
        continue
      } else if path.hasSuffix(".swift") {
        let marker = "sourcery: AutoMockable"
        let now = (try? String(contentsOfFile: "\(ctx.root)/\(path)", encoding: .utf8)) ?? ""
        if now.contains(marker) || (ctx.git(["show", "\(base):./\(path)"]) ?? "").contains(marker) {
          kits.insert(kit)
        }
      }
    }
    return kits.sorted()
  }

  // MARK: Internal

  /// A hunk of a diff with no context: the lines it removed at the base and added now, and the base line it comes
  /// after, the one a pure insertion follows
  typealias Hunk = (removed: ClosedRange<Int>?, added: ClosedRange<Int>?, after: Int)

  /// What signatures(in:) reads in a source: each public declaration's lines, its cases' included, each case declared
  /// at a public enum's own depth with its enum's identity, and each public enum's identity. `declared` has, for
  /// each of the ranges a signature gave, the line its declaration starts on, which a range cut off a stored
  /// property's value may not hold
  struct Signatures {
    var ranges: [ClosedRange<Int>] = []
    var declared: [ClosedRange<Int>: Int] = [:]
    var cases: [(lines: ClosedRange<Int>, type: String)] = []
    var enums: Set<String> = []
  }

  let ctx: Context

  /// The package whose Sources/ hold a path: the folder before its first Sources/ when it has a Package.swift, "."
  /// for the root's, in the checkout or at the base, so a package the branch deletes whole is still one. An app
  /// target's Sources/, with no manifest, is in none
  static func package(of path: String, _ ctx: Context, base: String? = nil) -> String? {
    let parts = path.split(separator: "/")
    guard let sources = parts.firstIndex(of: "Sources") else {
      return nil
    }

    let folder = sources == 0 ? "." : parts[..<sources].joined(separator: "/")
    let manifest = sources == 0 ? "Package.swift" : "\(folder)/Package.swift"
    if ctx.fileExists("\(ctx.root)/\(manifest)") {
      return folder
    }
    guard let base, ctx.gitOutput(["cat-file", "-e", "\(base):./\(manifest)"]).succeeded else {
      return nil
    }

    return folder
  }

  /// The lines of each public protocol declaration in a Swift source, 1-based, from the attributes attached above
  /// it to its closing brace. A line's code is what's left without its string literals and its // comment. A
  /// comment or a string that runs across lines (/*, """) hides where the braces are, so a declaration that
  /// holds one runs to the end of the file, as does one whose braces never balance: read wide, never short.
  static func protocols(in source: String) -> [ClosedRange<Int>] {
    let lines = source.components(separatedBy: "\n")
    var ranges: [ClosedRange<Int>] = []
    var start: Int?
    // Where the attributes on the lines just above start: lines of code that start with @, the rest of an
    // attribute's parentheses, and the blank and comment lines between them, a block comment's included
    var attributes: Int?
    var comment = false
    var depth = 0
    var parens = 0
    for (index, line) in lines.enumerated() {
      let code = line.replacing(#/"(?:[^"\\]|\\.)*"/#, with: "\"\"").replacing(#/\/\/.*/#, with: "")
      let trimmed = code.trimmingCharacters(in: .whitespaces)
      let commented = comment || trimmed.hasPrefix("/*")
      comment = code.contains("*/") ? false : comment || code.contains("/*")
      if start == nil {
        // A modifier can come between, as in public nonisolated protocol
        if trimmed.contains(#/(^|\s)public\s+(?:[a-z]+\s+)*protocol\s/#) {
          start = attributes ?? index
          depth = 0
        } else if trimmed.hasPrefix("@") || (attributes != nil && parens > 0) {
          attributes = attributes ?? index
        } else if trimmed.isEmpty == false, commented == false {
          attributes = nil
        }
      }
      parens += code.count(where: { $0 == "(" }) - code.count(where: { $0 == ")" })
      guard let first = start else {
        continue
      }

      if line.contains("/*") || line.contains("\"\"\"") {
        break
      }
      for character in code where character == "{" || character == "}" {
        depth += character == "{" ? 1 : -1
        if depth == 0 {
          ranges.append((first + 1)...(index + 1))
          (start, attributes) = (nil, nil)
          break
        }
      }
    }
    if let first = start {
      ranges.append((first + 1)...max(lines.count, first + 1))
    }
    return ranges
  }

  /// The lines of each public declaration's signature in a Swift source, 1-based, in reading order: from the
  /// attributes attached above it, through a parameter list or a return type across lines, by the brackets still
  /// open, to the line its body's brace opens on, or with no body the line they close on when the next line doesn't
  /// go on. A declaration is public when it says public or open, when it's a member of a public extension at its
  /// body's depth that says none of private, fileprivate or internal, or when it's a case at a public enum's own
  /// depth, which a switch's case, a scope deeper, never is. A public enum is one that says public or a member enum
  /// of a public extension, and its identity is the names of the types and extensions around it and its own, joined
  /// by dots. A public protocol counts whole, as protocols(in:) reads it. A string or a comment across lines is
  /// skipped outside a signature, its brackets and braces uncounted, and inside one makes the rest of the file count:
  /// read wide, never short. A stored property's signature leaves out its value, as withoutValue(_:property:in:)
  /// reads it.
  static func signatures(in source: String) -> Signatures {
    let lines = source.components(separatedBy: "\n")
    var found = Signatures(ranges: protocols(in: source))
    // The types and extensions open, each with its body's depth, the one the next brace opens, and the signature
    // open: its first line, its attributes' included, its enum's identity when it's a case, and whether it's a
    // stored property's
    var scopes: [(name: String, depth: Int, members: Bool, isEnum: Bool)] = []
    var opening: (name: String, members: Bool, isEnum: Bool)?
    var open: (start: Int, type: String?, property: Bool, line: Int)?
    // A signature's ranges, each kept with the line its declaration starts on
    func keep(_ ranges: [ClosedRange<Int>], of line: Int) {
      found.ranges += ranges
      for range in ranges {
        found.declared[range] = line
      }
    }
    var attributes = Int?.none
    var depth = 0
    var brackets = 0
    var angles = 0
    var unfinished = false
    var string = false
    var comment = false
    for (index, line) in lines.enumerated() {
      // The rest of a string or a comment across lines, unless the line closes it
      var text = Substring(line)
      if string || comment {
        guard let end = text.range(of: string ? "\"\"\"" : "*/") else {
          continue
        }

        (text, string, comment) = (text[end.upperBound...], false, false)
      }
      var code = Self.code(String(text)).replacing(#/\/\*.*?\*\//#, with: "")
      let across = code.firstRange(of: #/\/\*|"""/#)
      if let across {
        (comment, string) = (code[across] == "/*", code[across] != "/*")
        code = String(code[..<across.lowerBound])
      }
      let trimmed = code.trimmingCharacters(in: .whitespaces)
      let scope = scopes.last.flatMap { $0.depth == depth ? $0 : nil }
      // A line that starts a declaration ends a signature still open above it, whatever its counts left open
      if let signature = open, brackets <= 0, declaration(trimmed) != nil {
        keep(
          Self.withoutValue((signature.start + 1)...index, property: signature.property, in: lines), of: signature.line,
        )
        if let type = signature.type {
          found.cases.append(((signature.start + 1)...index, type))
        }
        (open, attributes) = (nil, nil)
      }
      if open == nil, attributes == nil {
        (brackets, angles) = (0, 0)
      }
      // A line inside a signature, or inside an attribute's brackets, goes on with it
      if open == nil, attributes == nil || brackets <= 0 {
        if let match = declaration(trimmed) {
          let modifiers = Set(match.modifiers.split(separator: " ").map(String.init))
          let hidden = modifiers.contains { ["private", "fileprivate", "internal"].contains($0) }
          let isPublic =
            modifiers.contains("public") || modifiers.contains("open") || (scope?.members == true && hidden == false)
          let names = scopes.map(\.name)
          if ["struct", "class", "enum", "actor", "extension", "protocol"].contains(match.keyword) {
            opening = (match.name, match.keyword == "extension" && isPublic, match.keyword == "enum" && isPublic)
            if match.keyword == "enum", isPublic {
              found.enums.insert((names + [match.name]).joined(separator: "."))
            }
          }
          let isCase = match.keyword == "case" && scope?.isEnum == true
          if (isPublic && match.keyword != "protocol") || isCase {
            open = (
              attributes ?? index, isCase ? names.joined(separator: ".") : nil, ["let", "var"].contains(match.keyword),
              index + 1,
            )
          }
          attributes = nil
        } else if trimmed.hasPrefix("@") {
          attributes = attributes ?? index
        } else if trimmed.isEmpty == false {
          attributes = nil
        }
      }
      if let signature = open, across != nil {
        keep([(signature.start + 1)...max(lines.count, signature.start + 1)], of: signature.line)
        break
      }
      var body = false
      for character in code {
        switch character {
        case "(",
          "[":
          brackets += 1

        case ")",
          "]":
          brackets -= 1

        case "{":
          body = body || (open != nil && brackets <= 0)
          depth += 1
          if let type = opening, brackets <= 0 {
            scopes.append((type.name, depth, type.members, type.isEnum))
            opening = nil
          }

        case "}":
          depth -= 1
          scopes.removeAll { $0.depth > depth }

        default:
          break
        }
      }
      // The next line of code, past blank lines and comments' own
      let following =
        lines[(index + 1)...]
        .lazy
        .map { Self.code($0).trimmingCharacters(in: .whitespaces) }
        .first { $0.isEmpty == false } ?? ""
      // A line that starts with a dot goes on the expression above it, as an inferred type's value chained on does
      let goesOn = ["{", "->", "throws", "rethrows", "async", "where", "."].contains { following.hasPrefix($0) }
      // A signature's generic arguments across lines keep it open as its brackets do. A generic's < follows its
      // name, where a comparison's has a space before it, as the formatter writes it, and the arrow's > is no angle
      if open != nil {
        var previous = Character(" ")
        for mark in code.replacing("->", with: "") {
          if mark == "<", previous.isLetter || previous.isNumber || previous == "_" {
            angles += 1
          } else if mark == ">", angles > 0 {
            angles -= 1
          }
          previous = mark
        }
      }
      // A line that leaves its return type, its constraints, its inheritance or its value unfinished goes on below
      // too, through a blank or a comment's line, which leaves it as unfinished as the line before
      let ending = code.trimmingCharacters(in: .whitespaces)
      unfinished = ending.isEmpty ? unfinished : ending.contains(#/(->|,|:|&|=|\bwhere|\bsome|\bany)$/#)
      let closed = brackets <= 0 && angles <= 0 && goesOn == false && unfinished == false
      if let signature = open, body || closed {
        keep(
          Self.withoutValue((signature.start + 1)...(index + 1), property: signature.property, in: lines),
          of: signature.line,
        )
        if let type = signature.type {
          found.cases.append(((signature.start + 1)...(index + 1), type))
        }
        (open, attributes) = (nil, nil)
      }
    }
    found.ranges.sort { $0.lowerBound < $1.lowerBound }
    return found
  }

  /// A signature's lines, 1-based, less a stored property's value: each line inside the brackets a binding's = opens,
  /// or after an = that ends its line, when the binding declares its type before it, which the value then isn't. A
  /// line the brackets close on, or with a comma outside them, stays, as another binding may start there, and so
  /// does an inferred type's value, which gives the type
  static func withoutValue(_ range: ClosedRange<Int>, property: Bool, in lines: [String]) -> [ClosedRange<Int>] {
    guard property else {
      return [range]
    }

    var level = 0
    var angles = 0
    var typed = false
    var value = false
    var kept: [ClosedRange<Int>] = []
    for number in range {
      let inside = value
      let start = level
      var lowest = level
      var another = false
      let code = Array(Self.code(lines[number - 1]).replacing(#/\/\*.*?\*\//#, with: ""))
      for (offset, mark) in code.enumerated() {
        let previous: Character = offset > 0 ? code[offset - 1] : " "
        let next: Character = offset + 1 < code.count ? code[offset + 1] : " "
        let top = level == 0 && angles == 0
        switch mark {
        case "(",
          "[":
          level += 1
        case ")",
          "]":
          level -= 1
        // A generic's < follows its name, and an arrow's > is no angle, as signatures(in:) reads them
        case "<" where previous.isLetter || previous.isNumber || previous == "_":
          angles += 1
        case ">" where angles > 0 && previous != "-":
          angles -= 1
        case ":" where top && value == false:
          typed = true
        case "=" where top && typed && "=!<>".contains(previous) == false && next != "=":
          value = true
        case "," where top:
          (typed, value, another) = (false, false, true)
        default:
          break
        }
        lowest = min(lowest, level)
      }
      if inside, start > 0 ? lowest > 0 : another == false {
        continue
      }
      if let last = kept.last, last.upperBound == number - 1 {
        kept[kept.count - 1] = last.lowerBound...number
      } else {
        kept.append(number...number)
      }
    }
    return kept
  }

  /// A line's code: what's left without its string literals and its // comment
  static func code(_ line: String) -> String {
    line.replacing(#/"(?:[^"\\]|\\.)*"/#, with: "\"\"").replacing(#/\/\/.*/#, with: "")
  }

  /// Whether a line's code, trimmed, declares something: a declaration's keyword after its attributes and modifiers
  static func declares(_ code: String) -> Bool {
    declaration(code) != nil
  }

  /// The modifiers, the keyword and the name of the declaration a line's code, trimmed, starts, past its attributes
  static func declaration(_ code: String) -> (modifiers: Substring, keyword: String, name: String)? {
    let declaration =
      #/(?:@[\w.]+(?:\([^()]*\))?\s*)*((?:[a-z]+(?:\([a-z]+\))?\s+)*)(func|init|subscript|var|let|typealias|struct|class|enum|actor|extension|protocol|case)\b\s*([\w.]*)/#
    return code.prefixMatch(of: declaration).map { ($0.1, String($0.2), String($0.3)) }
  }

  /// The lines each hunk of a diff with no context (-U0) removed, at the base, and added, now, 1-based: none on
  /// a side whose count is 0, and one when its count is left out. And the base line it comes after: the one a pure
  /// insertion follows, or the one before the first it removes
  static func hunks(_ diff: String) -> [Hunk] {
    // A line ends at "\n" or "\r\n", which a file saved with Windows line endings keeps in its diff
    diff.split(whereSeparator: \.isNewline).compactMap { line in
      guard let match = line.firstMatch(of: #/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/#) else {
        return nil
      }

      func lines(_ start: Substring, _ count: Substring?) -> ClosedRange<Int>? {
        let first = Int(start) ?? 0
        let length = count.map { Int($0) ?? 0 } ?? 1
        return length > 0 ? first...(first + length - 1) : nil
      }
      let removed = lines(match.1, match.2)
      return (removed, lines(match.3, match.4), (Int(match.1) ?? 0) - (removed == nil ? 0 : 1))
    }
  }

  /// The declaration a hunk removed lines inside at the base, or added lines inside now, the first there is, with
  /// the side it's on
  static func touches(
    _ hunks: [Hunk], before: [ClosedRange<Int>], now: [ClosedRange<Int>],
  ) -> (range: ClosedRange<Int>, base: Bool)? {
    hunks.lazy
      .compactMap { hunk in
        before.first { hunk.removed?.overlaps($0) == true }.map { ($0, true) }
          ?? now.first { hunk.added?.overlaps($0) == true }.map { ($0, false) }
      }
      .first
  }

  /// The line that names a declaration, trimmed, for a refusal to show, given one of its ranges: the line its
  /// declaration starts on where signatures(in:) kept it, else the range's first line that declares, as a
  /// protocol's has, else its first line. A range always gives a line
  static func line(of range: ClosedRange<Int>, in lines: [String], declared: [ClosedRange<Int>: Int] = [:]) -> String {
    let within = range.clamped(to: 1...max(lines.count, 1))
    let number =
      declared[range] ?? within.first { declares(code(lines[$0 - 1]).trimmingCharacters(in: .whitespaces)) }
      ?? within.lowerBound
    return lines.indices.contains(number - 1) ? lines[number - 1].trimmingCharacters(in: .whitespaces) : ""
  }

  /// The public declaration the hunks change as the base has it, by its line, the first there is, or nil: one they
  /// remove a line inside, or insert a line between two lines of, as `before` has it; one an attribute they insert
  /// attaches to, wherever the hunks fall; or a case they insert into a public enum, at the enum's own depth, the
  /// last two as the source has them now. A new declaration, its attributes included, breaks no thin package, and
  /// neither does a new enum
  static func changes(_ hunks: [Hunk], in base: Signatures, before: [String], now: [String]) -> String? {
    let inserted = hunks.compactMap { $0.added?.clamped(to: 1...now.count) }
    let current = signatures(in: now.joined(separator: "\n"))  // the current source's cases, each with its enum
    let changed = hunks.lazy.compactMap { hunk in
      base.ranges.first { range in
        hunk.removed.map(range.overlaps) ?? (range.lowerBound <= hunk.after && hunk.after < range.upperBound)
      }
    }
    let attributed = inserted.joined().lazy.compactMap { line -> Int? in
      guard code(now[line - 1]).trimmingCharacters(in: .whitespaces).hasPrefix("@"),
        let target = attached(from: line, in: now), inserted.allSatisfy({ $0.contains(target) == false }),
        base.ranges.contains(where: { $0.contains(position(of: target, in: hunks)) })
      else {
        return nil
      }

      return target
    }
    let added = current.cases.first { item in
      base.enums.contains(item.type) && inserted.contains { $0.overlaps(item.lines) }
    }
    return changed.first.map { line(of: $0, in: before, declared: base.declared) }
      ?? attributed.first.map { line(of: $0...$0, in: now) }
      ?? added.map { line(of: $0.lines, in: now, declared: current.declared) }
  }

  /// The line of the declaration an attribute on `line` attaches to, reading attributes as `protocols(in:)` does:
  /// past lines of code that start with @, the rest of an attribute's parentheses, and the blank and comment lines
  /// between them, a block comment's included. A line that declares is the declaration's, the attribute's own too
  static func attached(from line: Int, in lines: [String]) -> Int? {
    var comment = false
    var parens = 0
    for index in (line - 1)..<lines.count {
      let code = Self.code(lines[index]).trimmingCharacters(in: .whitespaces)
      let commented = comment || code.hasPrefix("/*")
      comment = code.contains("*/") ? false : comment || code.contains("/*")
      if declares(code) || (parens == 0 && code.isEmpty == false && code.first != "@" && commented == false) {
        return index + 1
      }
      parens += code.count(where: { $0 == "(" }) - code.count(where: { $0 == ")" })
    }
    return nil
  }

  /// The base line of a line the hunks leave as it was: its line now, less the lines the hunks above it insert,
  /// plus those they remove. A pure deletion is above it when the base's line after the deletion is
  static func position(of line: Int, in hunks: [Hunk]) -> Int {
    var base = line
    for hunk in hunks where (hunk.added?.lowerBound ?? (hunk.removed?.lowerBound ?? 0) - (base - line)) <= line {
      base += (hunk.removed?.count ?? 0) - (hunk.added?.count ?? 0)
    }
    return base
  }

  /// publicProtocols' check: the line of the public protocol a hunk falls inside, a line it removed inside one at
  /// the base or a line it added inside one now, or nil
  static func protocolChange(_ hunks: [Hunk], base: String?, now: String) -> String? {
    touches(hunks, before: base.map { protocols(in: $0) } ?? [], now: protocols(in: now)).map {
      line(of: $0.range, in: ($0.base ? base ?? "" : now).components(separatedBy: "\n"))
    }
  }

  /// publicAPI's check: the line of the public declaration the hunks change as the base has it
  /// (changes(_:in:before:now:)), or nil. A file with no base is all new, so it changes none
  static func apiChange(_ hunks: [Hunk], base: String?, now: String) -> String? {
    base.flatMap {
      changes(
        hunks, in: signatures(in: $0), before: $0.components(separatedBy: "\n"),
        now: now.components(separatedBy: "\n"),
      )
    }
  }

  /// What a check finds in the Swift files of a package's Sources/, tests left out, as `<path>: <the declaration's
  /// line>`, for the first changed file it finds one in, or nil. The check is given the file's hunks with no
  /// context, its text at the base, nil when it has none, and its text now. An untracked file is all added.
  func publicChange(project: Project, _ check: ([Hunk], _ base: String?, _ now: String) -> String?) -> String? {
    let untracked = Set(ctx.paths(["ls-files", "--others", "--exclude-standard", "-z"]))
    for path in changedPaths() {
      guard path.hasSuffix(".swift"), Self.package(of: path, ctx, base: base) != nil,
        project.isTest(path) == false
      else {
        continue
      }

      let now = (try? String(contentsOfFile: "\(ctx.root)/\(path)", encoding: .utf8)) ?? ""
      let before = ctx.gitOutput(["show", "\(base):./\(path)"])
      let hunks =
        untracked.contains(path)
        ? [(removed: nil, added: 1...Int.max, after: 0)]
        : Self.hunks(ctx.gitOutput(["diff", "--no-ext-diff", "-U0", "--no-renames", base, "--", path]).stdout)
      if let line = check(hunks, before.succeeded ? before.stdout : nil, now) {
        return "\(path): \(line)"
      }
    }
    return nil
  }
}
