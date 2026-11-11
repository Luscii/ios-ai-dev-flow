import Foundation

// MARK: - SetupHooksCommand

/// setup-hooks.sh: the git hooks, from Scripts/hooks. The path is relative, so every worktree runs the hooks
/// from its own checkout.
public enum SetupHooksCommand {
  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show("Usage: setup-hooks.sh\n\nSets up git hooks by pointing to the Scripts directory")
    }
    let code = ctx.run(["git", "-C", ctx.root, "config", "core.hooksPath", "Scripts/hooks"])
    if code != 0 {
      throw Exit(code)
    }
    Log.write("Git hooks configured to use Scripts/hooks/")
  }
}

// MARK: - WorktreeCommand

/// wt.sh: make a ticket's worktree (new), or pick one, name the session, and start it there: Claude Code, or the
/// CLI the main checkout's .dev/.env names
public enum WorktreeCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if arguments.first == "new" {
      return try create(Array(arguments.dropFirst()), ctx)
    }
    let worktrees = try "\(mainCheckout(ctx))/.worktrees"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: worktrees)) ?? [])
      .filter { ctx.directoryExists("\(worktrees)/\($0)") }
      .sorted()
    guard names.isEmpty == false else {
      Log.write("No worktrees under \(worktrees)")
      throw Exit(1)
    }

    var selected = arguments.first ?? ""
    if selected.isEmpty {
      Log.write("Select a worktree:")
      while selected.isEmpty {
        for (index, name) in names.enumerated() {
          Log.write("\(index + 1)) \(name)", to: .stderr)
        }
        try? FileHandle.standardError.write(contentsOf: Data("worktree> ".utf8))
        guard let answer = readLine() else {
          throw Exit(1)
        }

        if let number = Int(answer.trimmingCharacters(in: .whitespaces)), names.indices.contains(number - 1) {
          selected = names[number - 1]
        } else {
          Log.write("Invalid choice — enter a number from the list.")
        }
      }
    }
    let destination = "\(worktrees)/\(selected)"
    guard ctx.directoryExists(destination) else {
      Log.write("No worktree at \(destination)")
      throw Exit(1)
    }

    try? FileHandle.standardError.write(contentsOf: Data("Session name [\(selected)]: ".utf8))
    guard let typed = readLine() else {
      throw Exit(1)
    }

    let name = typed.isEmpty ? selected : typed
    FileManager.default.changeCurrentDirectoryPath(destination)
    // The CLI this computer starts its sessions in: Claude Code, unless the main checkout's .dev/.env names another
    let command = ctx.setting("DEV_FLOW_SESSION") ?? #"claude --name "$DEV_FLOW_SESSION_NAME""#
    Log.write("→ \(command), with DEV_FLOW_SESSION_NAME=\"\(name)\"  (\(destination))")
    throw Exit(
      Shell.exec(["bash", "-c", command], environment: ctx.with(["DEV_FLOW_SESSION_NAME": name]).environment)
    )
  }

  // MARK: Internal

  static let usage = """
    Usage: wt.sh [worktree]
           wt.sh new <type>/<slug>

    Pick a worktree under .worktrees/, name the session, and start it there: `claude --name <name>`, or the
    command DEV_FLOW_SESSION=<command> gives in the main checkout's .dev/.env, run with bash -c and the name in
    DEV_FLOW_SESSION_NAME, such as codex. Claude Code shows the name in its session picker and terminal title.
    Exit the session to return to where you were.

    new makes a ticket's worktree, from any checkout: it fetches origin/main, adds .worktrees/<slug> on a new
    branch <type>/<slug> from it, copies in the files the config's sync lists, runs the worktree's install.sh
    in a project and its generate.sh --auto when it has them, and prints the worktree's path last. The type is
    feat, fix, chore, refactor, docs or test, and the slug is kebab-case.
    """

  /// wt.sh new <type>/<slug>: a ticket's worktree, fresh from origin/main, set up as its own checkout: the files
  /// its config syncs, its framework installed on its own pin, and its workspace generated. What fails after the
  /// worktree is added leaves it, with the step that finishes the setup.
  static func create(_ arguments: [String], _ ctx: Context) throws {
    guard arguments.count == 1, let name = StartGates.branchParts(arguments[0]) else {
      throw Failure(
        "Name the worktree's branch <type>/<kebab-slug>, with a type of \(StartGates.types.joined(separator: ", ")): wt.sh new feat/race-splits"
      )
    }

    let branch = arguments[0]
    let main = try mainCheckout(ctx)
    let path = "\(main)/.worktrees/\(name.slug)"
    guard FileManager.default.fileExists(atPath: path) == false else {
      throw Failure("\(path) exists already: pick it with wt.sh \(name.slug), or name another slug")
    }
    guard ctx.gitOutput(["fetch", "--quiet", "origin", "main"], in: main, errorOutput: .terminal).succeeded else {
      throw Failure("Couldn't fetch origin/main, so the worktree would start from an old main")
    }
    guard
      ctx.gitOutput(
        ["worktree", "add", "--quiet", "-b", branch, path, "origin/main"], in: main, errorOutput: .terminal,
      )
      .succeeded
    else {
      throw Failure("Couldn't add the worktree \(path) on \(branch)")
    }

    // Its own config, pin and root: the scripts' bootstrap sets the root from the worktree's own Scripts folder
    let worktree = Context(root: path, scripts: "\(path)/Scripts", callerDirectory: path, environment: ctx.environment)
      .with(["PROJECT_ROOT": nil, "DEV_FLOW_SCRIPTS": nil])
    do {
      try SyncWorktreesCommand.run([name.slug], ctx: worktree)
    } catch {
      throw Failure(
        "The worktree is at \(path), but its files didn't sync. Once fixed: ./Scripts/sync-worktrees.sh \(name.slug)"
      )
    }
    // A private layer's worktree has no bootstrap or shim, which git doesn't track: it gets the main checkout's
    // bootstrap, which installs it on its own pin, the thin package its sync brought
    if Setup.isPrivate(worktree) {
      guard worktree.fileExists("\(path)/Scripts/Tool/Package.swift") else {
        throw Failure(
          "The worktree is at \(path), but it has no Scripts/Tool/Package.swift, the private layer's thin package. List its files in the main checkout's sync, then: ./Scripts/sync-worktrees.sh \(name.slug), and ./Scripts/dev install there"
        )
      }

      if FileManager.default.fileExists(atPath: "\(path)/Scripts/dev") == false {
        try? FileManager.default.createDirectory(atPath: "\(path)/Scripts", withIntermediateDirectories: true)
        try? FileManager.default.copyItem(atPath: "\(main)/Scripts/dev", toPath: "\(path)/Scripts/dev")
      }
    }
    for step in setupSteps(worktree) {
      guard worktree.run(["bash", "-c", step.command], in: path) == 0 else {
        throw Failure(
          "The worktree is at \(path), but its \(step.name) failed. Once fixed, run it there: \(step.again)"
        )
      }
    }
    Log.success(
      "Worktree \(path) on \(branch), from origin/main at \(worktree.git(["rev-parse", "--short", "HEAD"]) ?? "")"
    )
    Log.write(path)
  }

  /// The scripts that finish a worktree's setup once its files are synced, of those it has, each with the command
  /// that runs it in the worktree and the one that runs it again by hand. The framework's own repository has no thin
  /// package to install, and a private layer installs with the bootstrap, as it has no shim
  static func setupSteps(_ ctx: Context) -> [(name: String, command: String, again: String)] {
    let shim = { (step: String) in FileManager.default.isExecutableFile(atPath: "\(ctx.root)/Scripts/\(step).sh") }
    var steps: [(name: String, command: String, again: String)] = []
    if Setup.isPrivate(ctx) {
      steps.append(("install", "./Scripts/dev install", "./Scripts/dev install"))
    } else if ctx.isFramework == false, shim("install") {
      steps.append(("install", "./Scripts/install.sh", "./Scripts/install.sh"))
    }
    // worktree.generate, the project's own command, in place of generate.sh --auto
    if let generate = ctx.project.worktreeGenerate {
      steps.append(("generate", generate, generate))
    } else if shim("generate") {
      steps.append(("generate", "./Scripts/generate.sh --auto", "./Scripts/generate.sh"))
    }
    return steps
  }

  /// The main checkout, the primary worktree, from the shared git directory, whichever worktree this runs in
  static func mainCheckout(_ ctx: Context) throws -> String {
    guard let common = ctx.git(["rev-parse", "--git-common-dir"]) else {
      throw Failure("Not a git repository: \(ctx.root)")
    }

    let gitDirectory = common.hasPrefix("/") ? common : "\(ctx.root)/\(common)"
    return physical((gitDirectory as NSString).deletingLastPathComponent)
  }

  /// The path with its symlinks resolved, as pwd -P prints it
  static func physical(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else {
      return path
    }

    defer { free(resolved) }
    return String(cString: resolved)
  }
}

// MARK: - SyncWorktreesCommand

/// sync-worktrees: the files git doesn't track, which every worktree needs to build, copied from the main
/// checkout into the worktrees under .worktrees/ (the sync-worktrees skill)
public enum SyncWorktreesCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let main = try WorktreeCommand.mainCheckout(ctx)
    let worktrees = "\(main)/.worktrees"
    var options = ["-aR"]
    if ctx.environment["DRY_RUN"] == "1" {
      options += ["-n", "-v"]
    }
    let targets =
      arguments.isEmpty
      ? ((try? FileManager.default.contentsOfDirectory(atPath: worktrees)) ?? [])
        .filter { ctx.directoryExists("\(worktrees)/\($0)") }
        .sorted()
      : arguments
    if targets.isEmpty {
      Log.write("No worktrees found under \(worktrees) — nothing to sync.")
      return
    }

    // The paths, expanded against the main checkout, dropping any that don't exist there
    var existing: [String] = []
    for pattern in paths(ctx, main: main) {
      let matched = glob(pattern, in: main)
      if matched.isEmpty {
        Log.write("  skip (not present in main): \(pattern)")
      }
      existing += matched
    }
    // rsync given only a destination lists it
    if existing.isEmpty {
      Log.write("Nothing to sync: the main checkout has none of the files the config's sync lists")
      return
    }

    for name in targets {
      let destination = "\(worktrees)/\(name)"
      guard ctx.directoryExists(destination) else {
        Log.write("!! \(name): no such worktree at \(destination) — skipping")
        continue
      }

      Log.write("==> syncing into \(name)")
      let code = ctx.run(["rsync"] + options + existing + ["\(destination)/"], in: main)
      if code != 0 {
        throw Exit(code)
      }
    }
    Log.write("Done.")
  }

  // MARK: Internal

  static let usage = """
    Usage: sync-worktrees.sh [worktree...]

    Copy the gitignored-but-needed files from the main checkout into every linked worktree under
    .worktrees/, or only the ones named. DRY_RUN=1 previews the copy without copying anything.
    """

  /// The paths to sync, relative to the main checkout, globs allowed, from the project's config. Build and
  /// generated artifacts (.build, .swiftpm, Derived, the workspace, DerivedData) are deliberately left out: each
  /// worktree generates its own. A checkout with no config, as a worktree of a project whose config git doesn't
  /// track, takes the main checkout's list, and the config itself first
  static func paths(_ ctx: Context, main: String) -> [String] {
    if ctx.fileExists("\(ctx.root)/\(Project.configFile)") || ctx.fileExists("\(main)/\(Project.configFile)") == false {
      return ctx.project.syncPaths
    }
    return [Project.configFile] + Project.load(root: main).syncPaths
  }

  /// The paths a pattern names in a folder, files and symlinks that exist, as the shell expands it
  static func glob(_ pattern: String, in directory: String) -> [String] {
    guard pattern.contains("*") else {
      return exists("\(directory)/\(pattern)") ? [pattern] : []
    }

    let parent = (pattern as NSString).deletingLastPathComponent
    let name = (pattern as NSString).lastPathComponent
    let entries = ((try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/\(parent)")) ?? []).sorted()
    // A pattern at the root, as .env*, has no parent folder to join its matches to
    return entries.filter { fnmatch(name, $0, 0) == 0 }.map { parent.isEmpty ? $0 : "\(parent)/\($0)" }.filter {
      exists("\(directory)/\($0)")
    }
  }

  static func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: path)
      || (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
  }
}
