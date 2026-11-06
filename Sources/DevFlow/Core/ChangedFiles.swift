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

  /// Every path changed since the base: committed, staged, unstaged, and untracked, deletions included
  public func changedPaths() -> [String] {
    let changed = ctx.gitOutput(["-c", "core.quotePath=false", "diff", "--name-only", "--no-renames", base]).lines
    let untracked = ctx.gitOutput(["-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard"]).lines
    return Array(Set(changed + untracked)).sorted()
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
        if now.contains(marker) || (ctx.git(["show", "\(base):\(path)"]) ?? "").contains(marker) {
          kits.insert(kit)
        }
      }
    }
    return kits.sorted()
  }

  // MARK: Internal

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
    guard let base, ctx.gitOutput(["cat-file", "-e", "\(base):\(manifest)"]).succeeded else {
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

  /// The lines each hunk of a diff with no context (-U0) removed, at the base, and added, now, 1-based: none on
  /// a side whose count is 0, and one when its count is left out
  static func hunks(_ diff: String) -> [(removed: ClosedRange<Int>?, added: ClosedRange<Int>?)] {
    diff.split(separator: "\n").compactMap { line in
      guard let match = line.firstMatch(of: #/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/#) else {
        return nil
      }

      func lines(_ start: Substring, _ count: Substring?) -> ClosedRange<Int>? {
        let first = Int(start) ?? 0
        let length = count.map { Int($0) ?? 0 } ?? 1
        return length > 0 ? first...(first + length - 1) : nil
      }
      return (lines(match.1, match.2), lines(match.3, match.4))
    }
  }

  /// Whether a hunk removed lines inside a declaration at the base, or added lines inside one now
  static func touches(
    _ hunks: [(removed: ClosedRange<Int>?, added: ClosedRange<Int>?)], before: [ClosedRange<Int>],
    now: [ClosedRange<Int>],
  ) -> Bool {
    hunks.contains { hunk in
      before.contains { hunk.removed?.overlaps($0) == true } || now.contains { hunk.added?.overlaps($0) == true }
    }
  }

  /// Whether a hunk of the changes falls inside a public protocol declaration in a package's Sources/, tests left
  /// out: a line it removed inside one at the base, or a line it added inside one now. An untracked file is all added.
  func touchesPublicProtocol(project: Project) -> Bool {
    let untracked = Set(
      ctx.gitOutput(["-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard"]).lines
    )
    return changedPaths().contains { path in
      guard path.hasSuffix(".swift"), Self.package(of: path, ctx, base: base) != nil,
        CountedFiles.isTest(path, project: project) == false
      else {
        return false
      }

      let now = (try? String(contentsOfFile: "\(ctx.root)/\(path)", encoding: .utf8)) ?? ""
      let before = ctx.gitOutput(["show", "\(base):\(path)"])
      let hunks =
        untracked.contains(path)
        ? [(removed: nil, added: 1...Int.max)]
        : Self.hunks(ctx.gitOutput(["diff", "-U0", "--no-renames", base, "--", path]).stdout)
      return Self.touches(
        hunks, before: before.succeeded ? Self.protocols(in: before.stdout) : [], now: Self.protocols(in: now),
      )
    }
  }
}
