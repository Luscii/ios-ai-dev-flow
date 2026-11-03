import Foundation
import TaskEngine

/// evidence.sh: a task's UI captures, previews and simulator screenshots, with the source each one shows, so a
/// review can tell captures of its candidate from exploratory ones taken before later changes. See "Previews
/// first" in Docs/development-process.md. Tests: Scripts/tests/test-evidence.sh
public enum EvidenceCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    guard let command = arguments.first, Usage.asked(arguments) == false else {
      throw Usage.show(usage)
    }

    var rest = arguments.dropFirst()[...]
    var caption = ""
    var candidate = ""
    var positional: [String] = []
    var sources: [String] = []
    while let argument = rest.popFirst() {
      switch argument {
      case "--sources":
        while let path = rest.first, path.hasPrefix("-") == false {
          sources.append(path)
          rest.removeFirst()
        }
        if sources.isEmpty {
          throw Failure("--sources needs the files or folders whose source renders the captures")
        }

      case "--candidate",
        "--caption":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        if argument == "--caption" {
          caption = value
        } else {
          candidate = value
        }

      case _ where argument.hasPrefix("-"):
        throw Failure("Unknown option: \(argument)")

      default:
        positional.append(argument)
      }
    }

    guard let branch = ctx.currentBranch else {
      throw Failure("This worktree is on a detached HEAD. A ticket's task is its branch.")
    }

    // Beside the task's state, in this worktree
    let directory = "\(ctx.root)/\(Task.folder)/\(branch.replacing("/", with: "-"))/evidence"
    let manifestPath = "\(directory)/evidence.json"

    switch command {
    case "add":
      let kind = positional.first ?? ""
      guard kind == "preview" || kind == "simulator" else {
        throw Failure("Give the kind of capture, preview or simulator, then the images")
      }
      guard positional.count >= 2 else {
        throw Failure("Give the images to keep")
      }

      let images = positional.dropFirst().map(ctx.absolute)
      for image in images {
        try ctx.requireFile(image)
      }
      // Each source by its path in the worktree, as git names it, given from the worktree's root
      let paths = try sources.map { source -> String in
        let path = source.hasPrefix("/") ? source : "\(ctx.root)/\(source)"
        guard path.hasPrefix("\(ctx.root)/"), FileManager.default.fileExists(atPath: path) else {
          throw Failure("No \(source) in this worktree to name as a source")
        }

        return String(path.dropFirst(ctx.root.count + 1))
      }
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      if ctx.fileExists(manifestPath) == false {
        try "[]".write(toFile: manifestPath, atomically: true, encoding: .utf8)
      }
      // The tree of this worktree as it is now, uncommitted and untracked files included
      guard let tree = ctx.snapshotTree() else {
        throw Failure("Couldn't read the source this worktree shows, so no capture was kept")
      }

      let head = ctx.headCommit ?? ""
      for image in images {
        var manifest = try JSON.read(file: URL(fileURLWithPath: manifestPath))
        let id = manifest.elements.count + 1
        let file = "\(id)-\((image as NSString).lastPathComponent)"
        try? FileManager.default.removeItem(atPath: "\(directory)/\(file)")
        try FileManager.default.copyItem(atPath: image, toPath: "\(directory)/\(file)")
        manifest.append([
          "id": .int(id), "kind": .string(kind), "file": .string(file), "caption": .string(caption),
          "worktree": .string(ctx.root), "head": .string(head), "tree": .string(tree), "at": .string(Shell.now()),
          "sources": .array(paths.map { .string($0) }),
        ])
        try manifest.text().write(toFile: manifestPath, atomically: true, encoding: .utf8)
        Log.write("Kept \(directory)/\(file) (\(kind), source tree \(tree))")
      }

    case "list":
      guard ctx.fileExists(manifestPath) else {
        throw Failure(
          "No captures are kept for \(branch). Keep them with: evidence.sh add <preview|simulator> <image>..."
        )
      }

      let wanted: String
      let subject: String
      if candidate.isEmpty == false {
        guard let tree = ctx.git(["rev-parse", "--verify", "--quiet", "\(candidate)^{tree}"]) else {
          throw Failure("No commit \(candidate) in this worktree")
        }

        wanted = tree
        subject = "candidate \(ctx.git(["rev-parse", "--short", candidate]) ?? candidate)"
      } else {
        guard let tree = ctx.snapshotTree() else {
          throw Failure("Couldn't read the source this worktree shows")
        }

        wanted = tree
        subject = "the worktree as it is now"
      }
      Log.write("Captures for \(subject), in \(directory):")
      let manifest = try JSON.read(file: URL(fileURLWithPath: manifestPath))
      var current = 0
      for capture in manifest.elements {
        let isCurrent = shows(capture, tree: wanted, ctx: ctx)
        if isCurrent {
          current += 1
        }
        var line =
          "\(isCurrent ? "current    " : "exploratory")  \(capture["kind"].string ?? "")  \(capture["file"].string ?? "")"
        if let caption = capture["caption"].string, caption.isEmpty == false {
          line += "  \(caption)"
        }
        if isCurrent, capture["tree"].string != wanted {
          line += "  (taken earlier, and its sources haven't changed since)"
        }
        Log.write(line)
      }
      if current == 0 {
        throw Failure("No capture shows \(subject)")
      }

    default:
      throw Failure("Unknown command: \(command). See: evidence.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: evidence.sh <command> [options]

    Commands:
      add <preview|simulator> <image>... [--caption <text>] [--sources <path>...]
                                     Keep captures of this worktree as it is now, right after taking them,
                                     with the files or folders whose source renders what they show,
                                     from the worktree's root
      list [--candidate <commit>]    List the captures, each current or exploratory for the candidate
                                     (the worktree as it is now by default); exits 1 when none is current

    A capture is current when the source it shows, uncommitted changes included, is the candidate's, or
    when it names its sources and none of them changed between the two.
    They're kept in .dev/tasks/ of this worktree, which git ignores.

    Options:
      -h, --help    Show this help message
    """

  /// Whether a capture shows the source of a tree: the tree it was taken of, or a later one whose changes
  /// touch none of the sources it names
  static func shows(_ capture: JSON, tree: String, ctx: Context) -> Bool {
    guard let taken = capture["tree"].string else {
      return false
    }

    let sources = capture["sources"].elements.compactMap(\.string)
    if taken == tree {
      return true
    }
    if sources.isEmpty {
      return false
    }
    return ctx.capture(["git", "diff", "--quiet", taken, tree, "--"] + sources, in: ctx.root, errorOutput: .discard)
      .succeeded
  }
}
