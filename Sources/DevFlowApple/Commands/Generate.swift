import DevFlow
import Foundation

/// generate.sh: the Tuist workspace
public enum GenerateCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    let auto = arguments.first == "--auto"
    try Usage.takeNone(arguments.dropFirst(auto ? 1 : 0), usage)
    // A package, such as the framework's own repository, has no Tuist manifest and no workspace to generate
    if auto, ctx.fileExists("\(ctx.appRoot)/Project.swift") == false {
      Log.info("No Project.swift here, so there's no workspace to generate")
      return
    }
    let workspace = "\(ctx.root)/\(Xcode.workspace(ctx))"
    let sources = globbedSources(ctx)
    if auto {
      // Only generate if the workspace doesn't exist or is stale: a manifest newer than it, or a file added to or
      // removed from a globbed target since, which the workspace's targets don't have
      if ctx.directoryExists(workspace) {
        var needsGeneration = false
        for manifest in manifests(ctx) where isNewer("\(ctx.appRoot)/\(manifest)", than: workspace) {
          needsGeneration = true
          Log.debug("\(manifest) is newer than workspace")
          break
        }
        let stamped = try? String(contentsOfFile: "\(workspace)/\(sourcesStamp)", encoding: .utf8)
        if needsGeneration == false, stamped != sources {
          needsGeneration = true
          Log.info("A file was added, removed or renamed since the workspace was generated")
        }
        if needsGeneration == false {
          Log.info("Workspace up to date, skipping generation")
          return
        }
      }
      Log.step("Generating workspace...")
    } else {
      Log.step("Generating Xcode workspace...")
    }
    let start = Date()
    let code = ctx.runTool("tuist", ["generate", "--no-open"], in: ctx.appRoot)
    if code != 0 {
      throw Exit(code)
    }
    try? sources.write(toFile: "\(workspace)/\(sourcesStamp)", atomically: true, encoding: .utf8)
    Log.duration("Generation", since: start)
    Log.success("Workspace generated successfully")
    // Xcode reloads an open workspace it regenerates on its first scheme, which can be one that runs no preview,
    // as the tests' is
    Log.info(
      "If Xcode has this workspace open, switch it back to the \(Xcode.appScheme(ctx)) scheme and the \(Simulators.checkoutName(ctx)) simulator before rendering previews"
    )
  }

  // MARK: Internal

  static let usage = """
    Usage: generate.sh [OPTIONS]

    Generate Xcode workspace using Tuist

    Options:
      -h, --help    Show this help message
      --auto        Only generate if workspace is missing or stale, and never without a Project.swift

    Environment:
      DEBUG=1       Enable verbose output
    """

  /// Where the workspace keeps the files its globbed targets took in
  static let sourcesStamp = ".globbed-sources"

  /// The files git lists, tracked or untracked and not ignored, that exist, as one sorted list of paths. A target's
  /// glob, of its sources or its resources, is expanded when the workspace is generated, so a file added, removed or
  /// renamed since isn't in it: checks have passed with three test files that never compiled. Every file counts,
  /// so a glob a helper builds with string interpolation is covered too, at the cost of a generation for a file no
  /// glob takes, and git lists a deleted file until its deletion is staged
  static func globbedSources(_ ctx: Context) -> String {
    let listed = ctx.gitOutput(["ls-files", "-co", "--exclude-standard", "-z"])
    return listed.stdout
      .split(separator: "\0")
      .map(String.init)
      .filter { ctx.fileExists("\(ctx.root)/\($0)") }
      .sorted()
      .joined(separator: "\n")
  }

  /// The manifests whose edit changes the workspace, from the app's folder: Tuist's own, its package's, and its helpers'
  static func manifests(_ ctx: Context) -> [String] {
    var paths = ["Project.swift", "Tuist.swift", "Workspace.swift", "Tuist/Package.swift"]
    let helpers = "Tuist/ProjectDescriptionHelpers"
    if let enumerator = FileManager.default.enumerator(atPath: "\(ctx.appRoot)/\(helpers)") {
      while let path = enumerator.nextObject() as? String {
        if path.hasSuffix(".swift") {
          paths.append("\(helpers)/\(path)")
        }
      }
    }
    return paths
  }

  /// [ file -nt other ]: the file exists and was modified after the other
  static func isNewer(_ path: String, than other: String) -> Bool {
    guard let date = modified(path) else {
      return false
    }
    guard let otherDate = modified(other) else {
      return true
    }

    return date > otherDate
  }

  static func modified(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
  }
}
