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
      guard let slash = path.firstIndex(of: "/") else {
        continue
      }

      // A package repository keeps its one package at the root, with its .sourcery.yml beside Sources/
      var kit = String(path[..<slash])
      if ctx.fileExists("\(ctx.root)/\(kit)/.sourcery.yml") == false,
        kit == "Sources" || kit == "SourceryTemplates" || path == ".sourcery.yml",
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
}
