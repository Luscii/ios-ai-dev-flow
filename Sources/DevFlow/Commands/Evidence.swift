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
    var reason = ""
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
        "--caption",
        "--reason":
        guard let value = rest.popFirst() else {
          throw Failure("\(argument) needs a value")
        }

        if argument == "--caption" {
          caption = value
        } else if argument == "--reason" {
          reason = value
        } else {
          candidate = value
        }

      case _ where argument.hasPrefix("-"):
        throw Failure("Unknown option: \(argument)")

      default:
        positional.append(argument)
      }
    }

    let (branch, directory, manifestPath) = try paths(ctx)

    switch command {
    case "add":
      let kind = positional.first ?? ""
      guard kind == "preview" || kind == "simulator" else {
        throw Failure("Give the kind of capture, preview or simulator, then the images")
      }
      guard positional.count >= 2 else {
        throw Failure("Give the images to keep")
      }
      guard caption.isEmpty == false else {
        throw Failure("Give what the images show: --caption <text>, their label on the captures' page")
      }

      let images = positional.dropFirst().map(ctx.absolute)
      for image in images {
        try ctx.requireFile(image)
      }
      let unshown = Self.unshown(images).map { ($0 as NSString).lastPathComponent }
      guard unshown.isEmpty else {
        throw Failure(
          "A browser doesn't show \(unshown.joined(separator: ", ")), so the captures' page couldn't either. Keep PNG, JPEG, GIF or WebP: sips -s format png <image> --out <copy>.png converts one"
        )
      }

      // Each source by its path in the worktree, as git names it, given from the worktree's root
      let paths = try sources.map { source -> String in
        let path = source.hasPrefix("/") ? source : "\(ctx.root)/\(source)"
        guard path.hasPrefix("\(ctx.root)/"), FileManager.default.fileExists(atPath: path) else {
          throw Failure("No \(source) in this worktree to name as a source")
        }

        return String(path.dropFirst(ctx.root.count + 1))
      }
      try keep(images.map { ($0, kind, caption) }, sources: paths, ctx: ctx)

    case "list":
      guard ctx.fileExists(manifestPath) else {
        throw Failure(
          "No captures are kept for \(branch). Keep them with: evidence.sh add <preview|simulator> <image>... --caption <what it shows>"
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
        // A capture the session dropped is in no candidate recorded since, whatever source it shows
        let dropped = capture["dropped"] != .null
        let isCurrent = dropped == false && shows(capture, tree: wanted, ctx: ctx)
        if isCurrent {
          current += 1
        }
        let status = dropped ? "dropped    " : (isCurrent ? "current    " : "exploratory")
        var line = "\(status)  \(capture["kind"].string ?? "")  \(capture["file"].string ?? "")"
        if let caption = capture["caption"].string, caption.isEmpty == false {
          line += "  \(caption)"
        }
        if isCurrent, capture["tree"].string != wanted {
          line += "  (taken earlier, and its sources haven't changed since)"
        }
        if dropped {
          line += "  (dropped, since \(capture["dropped"]["reason"].string ?? ""))"
        }
        Log.write(line)
      }
      if current == 0 {
        throw Failure("No capture shows \(subject)")
      }

    case "drop":
      guard positional.isEmpty == false, reason.isEmpty == false else {
        throw Failure("Give the captures to drop, by id, and why: evidence.sh drop <id>... --reason <why>")
      }

      // Each keeps its entry and its image, so the ids stay, and dropping one again replaces its reason
      var manifest = (try? JSON.read(file: URL(fileURLWithPath: manifestPath))) ?? .null
      for id in positional {
        guard let index = manifest.elements.firstIndex(where: { id == "\($0["id"].int ?? 0)" }) else {
          throw Failure("No capture \(id) is kept for \(branch). See: evidence.sh list")
        }

        manifest[index]["dropped"] = ["reason": .string(reason), "at": .string(Shell.now())]
      }
      try manifest.text().write(toFile: manifestPath, atomically: true, encoding: .utf8)
      Log.write(
        "Dropped capture \(positional.joined(separator: ", ")), since \(reason). No candidate recorded from now on has it, and the reviewer sees why; one recorded already keeps its own copy"
      )

    default:
      throw Failure("Unknown command: \(command). See: evidence.sh --help")
    }
  }

  // MARK: Internal

  static let usage = """
    Usage: evidence.sh <command> [options]

    Commands:
      add <preview|simulator> <image>... --caption <text> [--sources <path>...]
                                     Keep captures of this worktree as it is now, right after taking them,
                                     as PNG, JPEG, GIF or WebP, with what they show, their label on the
                                     captures' page, and the files or folders whose source renders it,
                                     from the worktree's root
      list [--candidate <commit>]    List the captures, each current or exploratory for the candidate
                                     (the worktree as it is now by default), or dropped; exits 1 when none
                                     is current
      drop <id>... --reason <why>    Leave captures out of every candidate recorded from now on, such as one
                                     an earlier version kept without a caption or in a format a browser
                                     doesn't show, keeping each with its id, its image and why, which the
                                     reviewer sees

    A capture is current when the source it shows, uncommitted changes included, is the candidate's, or
    when it names its sources and none of them changed between the two.
    They're kept in .dev/tasks/ of this worktree, which git ignores.

    Options:
      -h, --help    Show this help message
    """

  static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff"]
  /// The images every browser shows, and so the captures' page: a capture is one of them
  static let shownExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]

  /// Takes in what a verify-ui step left in its captures folder: each image under previews/ and simulator/, with
  /// the caption captions.json ({"<file>": "<text>"}) gives it, as a capture of the worktree's source now, and none
  /// when an image has no caption or is one a browser doesn't show. Returns how many.
  static func take(from folder: String, ctx: Context) throws -> Int {
    let captions = (try? JSON.read(file: URL(fileURLWithPath: "\(folder)/captions.json"))) ?? .null
    var images: [(String, String, String)] = []
    for (sub, kind) in [("previews", "preview"), ("simulator", "simulator")] {
      let files = ((try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/\(sub)")) ?? []).sorted()
      // Only an image is a capture: a log or a note the step leaves beside them isn't
      for file in files where Self.imageExtensions.contains((file as NSString).pathExtension.lowercased()) {
        images.append(
          ("\(folder)/\(sub)/\(file)", kind, captions[file].string ?? captions["\(sub)/\(file)"].string ?? "")
        )
      }
    }
    // Every capture is an image a browser shows, with its caption, its label on the captures' page
    let unshown = Self.unshown(images.map(\.0)).map { String($0.dropFirst(folder.count + 1)) }
    if unshown.isEmpty == false {
      throw Failure(
        "verify-ui left \(unshown.joined(separator: ", ")), which a browser doesn't show, so none of its captures was taken in. Write PNG, JPEG, GIF or WebP"
      )
    }
    let uncaptioned = images.filter(\.2.isEmpty).map { String($0.0.dropFirst(folder.count + 1)) }
    if uncaptioned.isEmpty == false {
      throw Failure(
        "captions.json gives no caption to \(uncaptioned.joined(separator: ", ")), so none of verify-ui's captures was taken in"
      )
    }
    try keep(images, sources: [], ctx: ctx)
    return images.count
  }

  /// Keeps each image in the task's evidence with its kind and caption, the worktree's source as it is now, and
  /// the sources named
  static func keep(_ images: [(path: String, kind: String, caption: String)], sources: [String], ctx: Context) throws {
    let (_, directory, manifestPath) = try paths(ctx)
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
      let file = "\(id)-\((image.path as NSString).lastPathComponent)"
      try? FileManager.default.removeItem(atPath: "\(directory)/\(file)")
      try FileManager.default.copyItem(atPath: image.path, toPath: "\(directory)/\(file)")
      manifest.append([
        "id": .int(id), "kind": .string(image.kind), "file": .string(file), "caption": .string(image.caption),
        "worktree": .string(ctx.root), "head": .string(head), "tree": .string(tree), "at": .string(Shell.now()),
        "sources": .array(sources.map { .string($0) }),
      ])
      try manifest.text().write(toFile: manifestPath, atomically: true, encoding: .utf8)
      Log.write("Kept \(directory)/\(file) (\(image.kind), source tree \(tree))")
    }
  }

  /// The branch, and its evidence folder and manifest beside the task's state in this worktree
  static func paths(_ ctx: Context) throws -> (String, String, String) {
    guard let branch = ctx.currentBranch else {
      throw Failure("This worktree is on a detached HEAD. A ticket's task is its branch.")
    }

    let directory = "\(ctx.root)/\(Task.folder)/\(branch.replacing("/", with: "-"))/evidence"
    return (branch, directory, "\(directory)/evidence.json")
  }

  /// The captures' page a visual candidate's PR gets: each capture the candidate recorded, previews first, its
  /// image a file of its own under captures/ with its caption as label and alt text, so a model can read the page
  /// and open the images. Self-contained, in light and dark and at a phone's width, so any browser opens it and
  /// Claude publishes it as an Artifact as it is. It replaces the folder's earlier page. Returns its path.
  static func page(_ captures: [JSON], title: String, summary: String, in folder: String) throws -> String {
    try? FileManager.default.removeItem(atPath: "\(folder)/captures")
    try FileManager.default.createDirectory(atPath: "\(folder)/captures", withIntermediateDirectories: true)
    var sections = ""
    for (kind, heading) in [("preview", "Previews"), ("simulator", "Simulator")] {
      let figures = try captures.filter { $0["kind"].string == kind }.map { capture in
        let id = capture["id"].int ?? 0
        let copy = capture["copy"].string ?? ""
        let image = "captures/\(id).\((copy as NSString).pathExtension)"
        try FileManager.default.copyItem(atPath: copy, toPath: "\(folder)/\(image)")
        let caption = escaped(capture["caption"].string ?? "")
        return
          "<figure><img src=\"\(image)\" alt=\"\(caption)\"><figcaption>\(caption) <span>· capture \(id)</span></figcaption></figure>"
      }
      if figures.isEmpty == false {
        sections += "<h2>\(heading)</h2>\n<div class=\"grid\">\n\(figures.joined(separator: "\n"))\n</div>\n"
      }
    }
    let dark = "--background: #000000; --text: #f5f5f7; --secondary: #98989d; --card: #1c1c1e; --border: #38383a;"
    let page = """
      <!doctype html>
      <html lang="en">
      <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>\(escaped(title))</title>
      <style>
      :root { --background: #ffffff; --text: #1d1d1f; --secondary: #6e6e73; --card: #f5f5f7; --border: #d2d2d7; }
      @media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { \(dark) } }
      :root[data-theme="dark"] { \(dark) }
      body { margin: 0; padding: 24px 16px; background: var(--background); color: var(--text);
        font: 16px/1.5 -apple-system, BlinkMacSystemFont, system-ui, sans-serif; }
      main { max-width: 1200px; margin: 0 auto; }
      h1 { font-size: 1.5rem; margin: 0 0 4px; }
      h2 { font-size: 1.125rem; margin: 32px 0 12px; }
      p { margin: 0; color: var(--secondary); }
      .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 260px), 1fr)); gap: 16px; }
      figure { margin: 0; padding: 12px; background: var(--card); border: 1px solid var(--border); border-radius: 12px; }
      img { display: block; width: 100%; height: auto; border-radius: 8px; }
      figcaption { margin-top: 8px; font-size: 0.9375rem; }
      figcaption span { color: var(--secondary); }
      </style>
      </head>
      <body>
      <main>
      <h1>\(escaped(title))</h1>
      <p>\(escaped(summary))</p>
      \(sections)</main>
      </body>
      </html>

      """
    try page.write(toFile: "\(folder)/index.html", atomically: true, encoding: .utf8)
    return "\(folder)/index.html"
  }

  /// The images among the paths that a browser doesn't show, which the captures' page couldn't either
  static func unshown(_ paths: [String]) -> [String] {
    paths.filter { shownExtensions.contains(($0 as NSString).pathExtension.lowercased()) == false }
  }

  /// Text as HTML shows it, in an element or an attribute
  static func escaped(_ text: String) -> String {
    text.replacing("&", with: "&amp;")
      .replacing("<", with: "&lt;")
      .replacing(">", with: "&gt;")
      .replacing("\"", with: "&quot;")
  }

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
