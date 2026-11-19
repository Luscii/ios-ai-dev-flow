import DevFlow
import Foundation

// MARK: - CleanCommand

/// clean.sh: a deep clean of this checkout's build artifacts, and nothing another checkout or Tuist shares
public enum CleanCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let dryRun = arguments.first == "-n" || arguments.first == "--dry-run"
    if dryRun {
      Log.info("Dry-run mode enabled - no files will be deleted")
    }
    Log.step("Deep cleaning project...")
    let start = Date()
    var failed = 0

    // This checkout's DerivedData: the folder Xcode keeps for the workspace or the Xcode project it builds, so
    // another checkout's stays, the main checkout's worktrees' under its root included
    if let derivedData = Xcode.derivedDataDirectory(ctx, quiet: true) {
      Log.info("Removing this checkout's DerivedData...")
      if dryRun {
        Log.info("Would remove: \(derivedData)")
      } else if (try? FileManager.default.removeItem(atPath: derivedData)) == nil {
        Log.warning(
          "Couldn't delete \(derivedData). If Xcode has this checkout's workspace open, close it first (XcodeCloseWorkspace)"
        )
        failed += 1
      }
    }
    // The build gate's own DerivedData and the Mac launches' copies of its app, under its lock
    let gate = Xcode.gateFolder(ctx)
    if dryRun {
      if ctx.directoryExists(gate) {
        Log.info("Would remove: \(gate)")
      }
    } else if (try? Xcode.removeGate(ctx)) == nil {
      Log.warning("Couldn't delete the build gate's DerivedData, \(gate)")
      failed += 1
    }

    // Generated Xcode files: the workspace and the project Tuist generates from its Project.swift, and .swiftpm, each
    // only when git tracks nothing in it
    Log.info("Removing generated Xcode files...")
    let tuist = ctx.fileExists("\(ctx.root)/Project.swift")
    for file in (tuist ? [ctx.project.workspace, ctx.project.xcodeproj] : []) + [".swiftpm"]
    where FileManager.default.fileExists(atPath: "\(ctx.root)/\(file)") && untracked(file, ctx) {
      if dryRun {
        Log.info("Would remove: \(file)")
      } else if (try? FileManager.default.removeItem(atPath: "\(ctx.root)/\(file)")) == nil {
        Log.warning("Failed to remove \(file)")
        failed += 1
      }
    }

    // Every Package.resolved file git doesn't track, so a pinned one stays
    Log.info("Removing Package.resolved files...")
    let resolved = ctx.visiblePaths().filter {
      ["Package.resolved", ".package.resolved"].contains(($0 as NSString).lastPathComponent) && untracked($0, ctx)
    }
    if resolved.isEmpty == false {
      Log.info("Found \(resolved.count) Package.resolved file(s)")
      var failures = false
      for file in resolved {
        if dryRun {
          Log.info("Would remove: \(file)")
        } else if (try? FileManager.default.removeItem(atPath: "\(ctx.root)/\(file)")) == nil {
          failures = true
        }
      }
      if failures {
        Log.warning("Failed to remove some Package.resolved files")
        failed += 1
      }
    }

    Log.duration("Clean", since: start)
    if dryRun {
      Log.success("Dry-run complete (no files were deleted)")
    } else if failed == 0 {
      Log.success("Clean complete")
    } else {
      Log.warning("Clean complete with \(failed) warning(s)")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: dev clean [OPTIONS]

    Deep clean this checkout's build artifacts

    Options:
      -h, --help       Show this help message
      -n, --dry-run    Preview what will be deleted without actually deleting

    Environment:
      DEBUG=1          Enable verbose output

    Removes:
      - This checkout's DerivedData
      - With Tuist's Project.swift, its generated workspace and project
      - .swiftpm and the Package.resolved files git doesn't track

    Tuist's caches, which every checkout shares, are the developer's to clear: tuist clean
    """

  /// Whether git tracks nothing in the path, which makes it generated. A git that can't answer keeps it
  static func untracked(_ path: String, _ ctx: Context) -> Bool {
    ctx.git(["ls-files", "--", path]).map(\.isEmpty) ?? false
  }
}

// MARK: - CleanPackagesCommand

/// clean-packages.sh: the .build folders of the local packages
public enum CleanPackagesCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    Log.step("Cleaning .build folders...")
    // The tool's own build folder stays: it holds the running command, and every script would rebuild it
    let folders = ctx.visiblePaths().filter { path in
      (path as NSString).lastPathComponent == ".build" && ctx.directoryExists("\(ctx.root)/\(path)")
        && path.hasPrefix("Scripts/Tool/") == false
    }
    if folders.isEmpty {
      Log.info("No .build folders found")
      return
    }
    for folder in folders {
      try? FileManager.default.removeItem(atPath: "\(ctx.root)/\(folder)")
    }
    Log.success("Removed \(folders.count) .build folders")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev clean-packages

    Remove .build folders from local Swift packages
    """
}

// MARK: - CleanDerivedCommand

/// clean-derived.sh: this worktree's DerivedData and simulators, before removing the worktree. Xcode gives the
/// main checkout and each worktree its own DerivedData folder, 5 to 7 GB, and doesn't delete it when the
/// worktree is removed. Tests: Scripts/tests/test-clean-derived.sh
public enum CleanDerivedCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    // Only the main checkout's Git directory is the one its worktrees share
    guard ctx.isLinkedWorktree else {
      throw Failure("This is the main checkout. Run this in the worktree you're about to remove.")
    }

    // Every workspace's and project's under the worktree, as Xcode opened them, its Tuist project's beside its
    // workspace
    let folders = Xcode.derivedDataDirectories(ctx)
    for derivedData in folders {
      do {
        try FileManager.default.removeItem(atPath: derivedData)
      } catch {
        // Xcode keeps files of an open workspace's DerivedData in use, which reads as a permission error
        throw Failure(
          "Couldn't delete \(derivedData): \(error.localizedDescription) If Xcode has this worktree's workspace open, close it first (XcodeCloseWorkspace), then run this again."
        )
      }
    }
    if folders.isEmpty {
      Log.success(
        "This worktree has no DerivedData to delete: no folder in \(Xcode.derivedDataLocation(ctx)) is of a workspace or project in it"
      )
    } else {
      Log.success(
        "Deleted this worktree's DerivedData, \(folders.lazy.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))"
      )
    }
    // The build gate's own DerivedData and the Mac launches' copies of its app, under its lock, which waits for a
    // gate build or a launch to finish
    if try Xcode.removeGate(ctx) {
      Log.success("Deleted this worktree's build gate's DerivedData")
    }
    // The worktree's simulators go with it
    try SimulatorsCommand.run(["delete"], ctx: ctx)
  }

  // MARK: Internal

  static let usage = """
    Usage: dev clean-derived

    Delete the DerivedData folders and the simulators of the worktree this runs in: the folder of every
    workspace and Xcode project in it that Xcode opened, and its build gate's. Run it in a merged PR's
    worktree, just before removing the worktree. It refuses to run in the main checkout.

    Options:
      -h, --help    Show this help message
    """
}

// MARK: - The checkout's own paths

extension Context {
  /// Every path under the root, relative to it, with a hidden folder listed but not walked into, as SwiftFormat walks
  /// a checkout: a main checkout's worktrees are in .worktrees/, and .git, .build and .swiftpm hold nothing clean,
  /// clean-packages and format change but themselves
  func visiblePaths() -> [String] {
    guard let enumerator = FileManager.default.enumerator(atPath: root) else {
      return []
    }

    var paths: [String] = []
    while let path = enumerator.nextObject() as? String {
      paths.append(path)
      let directory = enumerator.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
      // Nor into a submodule, a folder with its own .git, whose files git asked from here doesn't list
      if directory,
        (path as NSString).lastPathComponent.hasPrefix(".")
          || FileManager.default.fileExists(atPath: "\(root)/\(path)/.git")
      {
        enumerator.skipDescendants()
      }
    }
    return paths
  }
}
