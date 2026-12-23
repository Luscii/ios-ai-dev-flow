import CryptoKit
import DevFlow
import Foundation

// MARK: - BuildWarning

/// A warning of a build's result bundle, as Xcode's Issue Navigator lists it
public struct BuildWarning: Equatable {
  /// Its source file, relative to the checkout, or whole outside it. Nil when it's in no file
  public let path: String?
  /// Its file, its line and its message
  public let text: String
}

// MARK: - WarningGate

/// Which of a build's warnings fail it, by the config's build.warnings
public struct WarningGate {
  // MARK: Lifecycle

  /// Throws when the rule needs the files the branch changed and git can't tell them, so none passes unread
  init(_ ctx: Context) throws {
    rule = ctx.project.buildWarnings
    guard rule == .changedAndNew else {
      counted = []
      return
    }
    guard let files = ChangedFiles(ctx)?.changedAndNewFiles() else {
      throw Failure(
        "Couldn't work out the files this branch changed since origin/main, which build.warnings in \(Project.configFile) needs, so nothing was built. Fetch it, with enough history to hold the commit the branch left it at: git fetch origin main"
      )
    }

    counted = Set(files.map { $0.lowercased() })
  }

  // MARK: Internal

  /// The file a gate build that passed leaves in its folder when it ignored warnings: each one's file, with the
  /// SHA-256 of its content. The folder's products hold those warnings, and a build that doesn't recompile the file
  /// lists none of them
  static let recordFile = ".dev-flow-gate-ignored-warnings.json"

  let rule: Project.BuildWarnings

  /// Whether a warning in the file, or in none, fails the build. Whatever its case, since a disk that ignores case lets a
  /// project name a file in another than git does
  func fails(_ path: String?) -> Bool {
    switch rule {
    case .all:
      true
    case .changedAndNew:
      path.map { counted.contains($0.lowercased()) } ?? false
    case .none:
      false
    }
  }

  /// Whether the folder's products may hold a warning this gate would fail that an incremental build wouldn't list: one
  /// an earlier build ignored, in a file that hasn't changed since, so nothing recompiles it. It comes to count when the
  /// rule is tightened, or when the branch's changes come to hold its file, as after a rebase. A file whose content
  /// changed is recompiled, and one that's gone builds into nothing. A record that can't be read may hold any
  func distrusts(_ folder: String, _ ctx: Context) -> Bool {
    guard rule != .none else {
      return false
    }
    guard let ignored = Self.ignored(in: folder) else {
      return true
    }

    return ignored.contains { path, digest in
      fails(path.isEmpty ? nil : path) && digest == Self.digest(path, ctx)
    }
  }

  /// Records the warnings a build into the folder ignored, with those of earlier builds whose files haven't changed
  /// since, which this build may not have recompiled. Warnings that couldn't be read, nil, leave a record that can't be
  /// either, until the folder is built from scratch
  func record(_ warnings: [BuildWarning]?, in folder: String, _ ctx: Context) throws {
    let file = "\(folder)/\(Self.recordFile)"
    guard let warnings, let earlier = Self.ignored(in: folder) else {
      try Data().write(to: URL(fileURLWithPath: file), options: .atomic)
      return
    }

    var ignored = earlier.filter { $0.value == Self.digest($0.key, ctx) }
    for path in Set(warnings.map { $0.path ?? "" }) {
      ignored[path] = Self.digest(path, ctx)
    }
    if ignored.isEmpty {
      try? FileManager.default.removeItem(atPath: file)
    } else {
      try JSONEncoder().encode(ignored).write(to: URL(fileURLWithPath: file), options: .atomic)
    }
  }

  /// Prints what a build's warnings come to under the rule: those that fail it, and how many it ignored. Whether it
  /// passes
  func report(_ warnings: [BuildWarning]) -> Bool {
    let failing = warnings.filter { fails($0.path) }
    let ignored = warnings.filter { fails($0.path) == false }
    if rule == .changedAndNew {
      ignored.filter { $0.path == nil }.forEach { Log.warning("In no source file: \($0.text)") }
    }
    if ignored.isEmpty == false {
      let why = rule == .none ? "since none fails a build" : "in no file this branch changed or added"
      Log.info(
        "Ignored \(ignored.count) warning(s) of the files this build compiled, \(why) (build.warnings: \(rule.rawValue))"
      )
    }
    if failing.isEmpty == false {
      let what = rule == .all ? ", and this project builds with none" : " in files this branch changed or added"
      Log.error("Build failed: \(failing.count) warning(s)\(what)")
      failing.forEach { Log.write("  \($0.text)") }
    }
    return failing.isEmpty
  }

  // MARK: Private

  /// The files the branch changed or added, in lowercase, under changed-and-new
  private let counted: Set<String>

  /// A folder's record, each file's digest by its path, where an empty path stands for a warning in no file. Empty
  /// without one, and nil when it can't be read
  private static func ignored(in folder: String) -> [String: String]? {
    let file = "\(folder)/\(recordFile)"
    guard FileManager.default.fileExists(atPath: file) else {
      return [:]
    }

    return FileManager.default
      .contents(atPath: file)
      .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
  }

  /// The SHA-256 of a file's content, empty without the file
  private static func digest(_ path: String, _ ctx: Context) -> String {
    let file = path.hasPrefix("/") ? path : "\(ctx.root)/\(path)"
    guard path.isEmpty == false, let data = FileManager.default.contents(atPath: file) else {
      return ""
    }

    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
