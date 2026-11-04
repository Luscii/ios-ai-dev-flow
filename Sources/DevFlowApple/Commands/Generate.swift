import DevFlow
import Foundation

/// generate.sh: the Tuist workspace
public enum GenerateCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    // A package, such as the framework's own repository, has no Tuist manifest and no workspace to generate
    if arguments.first == "--auto", ctx.fileExists("\(ctx.root)/Project.swift") == false {
      Log.info("No Project.swift here, so there's no workspace to generate")
      return
    }
    let workspace = "\(ctx.root)/\(Xcode.workspace(ctx))"
    let sources = globbedSources(ctx)
    if arguments.first == "--auto" {
      // Only generate if the workspace doesn't exist or is stale: a manifest newer than it, or a file added to or
      // removed from a globbed target since, which the workspace's targets don't have
      if ctx.directoryExists(workspace) {
        var needsGeneration = false
        for manifest in ["Project.swift", "Tuist.swift"] where isNewer("\(ctx.root)/\(manifest)", than: workspace) {
          needsGeneration = true
          Log.debug("\(manifest) is newer than workspace")
          break
        }
        let stamped = try? String(contentsOfFile: "\(workspace)/\(sourcesStamp)", encoding: .utf8)
        if needsGeneration == false, stamped != sources {
          needsGeneration = true
          Log.info("The files in the manifest's globbed targets changed since the workspace was generated")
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
    let code = ctx.runTool("tuist", ["generate", "--no-open"])
    if code != 0 {
      throw Exit(code)
    }
    try? sources.write(toFile: "\(workspace)/\(sourcesStamp)", atomically: true, encoding: .utf8)
    Log.duration("Generation", since: start)
    Log.success("Workspace generated successfully")
    // Xcode reloads an open workspace it regenerates on its first scheme, AllTests, which can't run previews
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

  /// The Swift files under every `**` glob of Project.swift, as one sorted list of paths. A target's glob is
  /// expanded when the workspace is generated, so a file added since isn't in it: #163's checks passed with three
  /// test files that never compiled, which the next worktree's generation took in
  static func globbedSources(_ ctx: Context) -> String {
    let manifest = (try? String(contentsOfFile: "\(ctx.root)/Project.swift", encoding: .utf8)) ?? ""
    guard let regex = try? NSRegularExpression(pattern: #""([^"*]+)/\*\*[^"]*""#) else {
      return ""
    }

    var roots = Set<String>()
    for match in regex.matches(in: manifest, range: NSRange(manifest.startIndex..., in: manifest)) {
      if let range = Range(match.range(at: 1), in: manifest) {
        roots.insert(String(manifest[range]))
      }
    }
    var paths: [String] = []
    for root in roots.sorted() {
      guard let enumerator = FileManager.default.enumerator(atPath: "\(ctx.root)/\(root)") else {
        continue
      }

      while let path = enumerator.nextObject() as? String {
        if path.hasSuffix(".swift") {
          paths.append("\(root)/\(path)")
        }
      }
    }
    return paths.sorted().joined(separator: "\n")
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
