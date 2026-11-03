import DevFlow
import Foundation

// MARK: - CleanCommand

/// clean.sh: a deep clean of the build artifacts and caches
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

    // DerivedData for this project
    let derivedData = "\(ctx.home)/Library/Developer/Xcode/DerivedData"
    if ctx.directoryExists(derivedData) {
      let folders = ((try? FileManager.default.contentsOfDirectory(atPath: derivedData)) ?? [])
        .filter { $0.hasPrefix("\(ctx.project.name)-") && ctx.directoryExists("\(derivedData)/\($0)") }
        .sorted()
      if folders.isEmpty == false {
        Log.info("Removing \(folders.count) \(ctx.project.name) DerivedData director(ies)...")
        var failures = false
        for folder in folders {
          let path = "\(derivedData)/\(folder)"
          if dryRun {
            Log.info("Would remove: \(path)")
          } else if (try? FileManager.default.removeItem(atPath: path)) == nil {
            failures = true
          }
        }
        if failures {
          Log.warning("Failed to remove some DerivedData directories")
          failed += 1
        }
      }
    }

    // Generated Xcode files
    Log.info("Removing generated Xcode files...")
    for file in [ctx.project.workspace, ctx.project.xcodeproj, ".swiftpm"]
    where FileManager.default.fileExists(atPath: file) {
      if dryRun {
        Log.info("Would remove: \(file)")
      } else if (try? FileManager.default.removeItem(atPath: file)) == nil {
        Log.warning("Failed to remove \(file)")
        failed += 1
      }
    }

    // Every Package.resolved file
    Log.info("Removing Package.resolved files...")
    let resolved = files(named: ["Package.resolved", ".package.resolved"], under: ".")
    if resolved.isEmpty == false {
      Log.info("Found \(resolved.count) Package.resolved file(s)")
      var failures = false
      for file in resolved {
        if dryRun {
          Log.info("Would remove: \(file)")
        } else if (try? FileManager.default.removeItem(atPath: file)) == nil {
          failures = true
        }
      }
      if failures {
        Log.warning("Failed to remove some Package.resolved files")
        failed += 1
      }
    }

    // The Tuist cache
    if ctx.which("mise") != nil || ctx.which("tuist") != nil {
      Log.info("Cleaning Tuist cache...")
      if dryRun {
        Log.info("Would run: tuist clean")
      } else if ctx.runTool("tuist", ["clean"], errorOutput: FileHandle.nullDevice) != 0 {
        Log.warning("Failed to clean Tuist cache")
        failed += 1
      }
    } else {
      Log.debug("Tuist not found, skipping cache clean")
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
    Usage: clean.sh [OPTIONS]

    Deep clean project build artifacts and caches

    Options:
      -h, --help       Show this help message
      -n, --dry-run    Preview what will be deleted without actually deleting

    Environment:
      DEBUG=1          Enable verbose output

    Removes:
      - The project's DerivedData
      - Generated Xcode workspace/project files
      - Package.resolved files
      - Tuist cache
    """

  /// find <root> -name <a> -o -name <b>: every file with one of the names, hidden folders included, as ./paths
  static func files(named names: [String], under root: String) -> [String] {
    var found: [String] = []
    guard let enumerator = FileManager.default.enumerator(atPath: root) else {
      return found
    }

    while let path = enumerator.nextObject() as? String {
      if names.contains((path as NSString).lastPathComponent) {
        found.append("\(root)/\(path)")
      }
    }
    return found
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
    var folders: [String] = []
    if let enumerator = FileManager.default.enumerator(atPath: ".") {
      while let path = enumerator.nextObject() as? String {
        // The tool's own build folder stays: it holds the running command, and every script would rebuild it
        if (path as NSString).lastPathComponent == ".build", ctx.directoryExists(path),
          path.hasPrefix("Scripts/Tool/") == false
        {
          folders.append(path)
        }
      }
    }
    if folders.isEmpty {
      Log.info("No .build folders found")
      return
    }
    for folder in folders {
      try? FileManager.default.removeItem(atPath: folder)
    }
    Log.success("Removed \(folders.count) .build folders")
  }

  // MARK: Internal

  static let usage = """
    Usage: clean-packages.sh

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

    if let derivedData = Xcode.derivedDataDirectory(ctx, quiet: true) {
      do {
        try FileManager.default.removeItem(atPath: derivedData)
      } catch {
        // Xcode keeps files of an open workspace's DerivedData in use, which reads as a permission error
        throw Failure(
          "Couldn't delete \(derivedData): \(error.localizedDescription) If Xcode has this worktree's workspace open, close it first (XcodeCloseWorkspace), then run this again."
        )
      }
      Log.success("Deleted this worktree's DerivedData, \((derivedData as NSString).lastPathComponent)")
    } else {
      Log.success("This worktree has no DerivedData to delete")
    }
    // The worktree's simulators go with it
    try SimulatorsCommand.run(["delete"], ctx: ctx)
  }

  // MARK: Internal

  static let usage = """
    Usage: clean-derived.sh

    Delete the DerivedData folder and the simulators of the worktree this runs in. Run it in a merged
    PR's worktree, just before removing the worktree. It refuses to run in the main checkout.

    Options:
      -h, --help    Show this help message
    """
}
