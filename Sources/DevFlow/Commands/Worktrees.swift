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
    Usage: wt.sh [<worktree>]
           wt.sh new <type>/<slug>

    Commands:
      [<worktree>]       Pick a worktree under .worktrees/, and start a session named after it there
      new <type>/<slug>  Make a ticket's worktree on a new branch from origin/main, and print its path: the type is feat, fix, chore, refactor, docs or test, the slug kebab-case

    Environment, in the main checkout's .dev/.env:
      DEV_FLOW_SESSION=<command>  The session's command instead of claude --name <name>, run with bash -c and the name in DEV_FLOW_SESSION_NAME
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

    // In dev-flow-work, a branch's changelog file is named after it, and one waiting for its release is an earlier PR's
    let entry = ChangesCommand.file(of: branch)
    if ctx.isFramework, ctx.gitOutput(["cat-file", "-e", "origin/main:\(entry)"], in: main).succeeded {
      throw Failure(
        "\(entry) is on origin/main, the entry of an earlier PR on a branch of this name, waiting for its release, so this branch couldn't add its own: name the branch otherwise, wt.sh new <type>/<another-slug>"
      )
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
      .with(["DEV_FLOW_ROOT": nil, "DEV_FLOW_SCRIPTS": nil])
    // A private layer's worktree has no bootstrap or shim, which git doesn't track: it gets the main checkout's
    // bootstrap, which installs it on its own pin, the thin package its sync brings, and syncs by the main checkout's
    let layer = Setup.isPrivate(worktree)
    if layer, FileManager.default.fileExists(atPath: "\(path)/Scripts/dev") == false {
      try? FileManager.default.createDirectory(atPath: "\(path)/Scripts", withIntermediateDirectories: true)
      try? FileManager.default.copyItem(atPath: "\(main)/Scripts/dev", toPath: "\(path)/Scripts/dev")
    }
    // What's left once a step fails, as one command line: each step by the worktree's path, with its options. A
    // private layer's sync runs on the main checkout's bootstrap with the worktree as its root, as the sync here does,
    // so a worktree with no config yet takes the main checkout's
    let sync =
      layer
      ? "DEV_FLOW_ROOT=\(Shell.quoted(path)) \(Shell.quoted("\(main)/Scripts/dev")) sync-worktrees \(Shell.quoted(path))"
      : ["\(path)/Scripts/sync-worktrees.sh", path].map(Shell.quoted).joined(separator: " ")
    let left = { (steps: [String], first: Int) in ([sync] + steps)[first...].joined(separator: " && ") }
    // A sync that fails names the steps as they'll be once it has brought the scripts it copies
    let synced = SyncWorktreesCommand.paths(worktree, main: main).flatMap { SyncWorktreesCommand.glob($0, in: main) }
    do {
      try SyncWorktreesCommand.run([name.slug], ctx: worktree)
    } catch {
      let steps = setupSteps(worktree, syncing: synced).map(\.again)
      throw Failure("The worktree is at \(path), but its files didn't sync. Once fixed, run: \(left(steps, 0))")
    }
    guard layer == false || worktree.fileExists("\(path)/Scripts/Tool/Package.swift") else {
      throw Failure(
        "The worktree is at \(path), but it has no Scripts/Tool/Package.swift, the private layer's thin package. List its files in the main checkout's sync, then: ./Scripts/sync-worktrees.sh \(name.slug), and ./Scripts/dev install there"
      )
    }

    // Read once the sync has run, so a script it brought, as a private layer's shim, is a step
    let steps = setupSteps(worktree)
    for (index, step) in steps.enumerated() {
      guard worktree.run(["bash", "-c", step.command], in: path) == 0 else {
        let rest = left(steps.map(\.again), index + 1)
        throw Failure("The worktree is at \(path), but its \(step.name) failed. Once fixed, run: \(rest)")
      }
    }
    Log.success(
      "Worktree \(path) on \(branch), from origin/main at \(worktree.git(["rev-parse", "--short", "HEAD"]) ?? "")"
    )
    Log.write(path)
  }

  /// The scripts that finish a worktree's setup once its files are synced, of those it has, each with the command
  /// that runs it in the worktree and the one that runs it again from anywhere, by the worktree's path. A private
  /// layer installs with the bootstrap, as it has no shim. A worktree with no config yet, as a private layer's before
  /// its sync, reads the main checkout's, and a script among the paths it's syncing is the main checkout's, which the
  /// sync copies
  static func setupSteps(_ ctx: Context, syncing: [String] = []) -> [(name: String, command: String, again: String)] {
    let main = { (try? mainCheckout(ctx)) ?? ctx.root }
    let shim = { (step: String) in
      let file = "Scripts/\(step).sh"
      let brought = syncing.contains { file == $0 || file.hasPrefix("\($0)/") }
      return FileManager.default.isExecutableFile(atPath: "\(brought ? main() : ctx.root)/\(file)")
    }
    let script = { (step: String) in Shell.quoted("\(ctx.root)/Scripts/\(step)") }
    var steps: [(name: String, command: String, again: String)] = []
    if Setup.isPrivate(ctx) {
      steps.append(("install", "./Scripts/dev install", "\(script("dev")) install"))
    } else if shim("install") {
      steps.append(("install", "./Scripts/install.sh", script("install.sh")))
    }
    // worktree.generate, the project's own command, in place of generate.sh --auto, which runs in the worktree. Run
    // again, it runs whole in a shell of its own there, as wt new runs it, and only once the steps before it pass
    let configured = ctx.fileExists("\(ctx.root)/\(Project.configFile)")
    let project = configured ? ctx.project : Project.load(root: main())
    if let generate = project.worktreeGenerate {
      steps.append(("generate", generate, "(cd \(Shell.quoted(ctx.root)) && bash -c \(Shell.quoted(generate)))"))
    } else if shim("generate") {
      steps.append(("generate", "./Scripts/generate.sh --auto", "\(script("generate.sh")) --auto"))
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
    // Every one of the repository's worktrees under .worktrees/, git's list's, not each folder there, or each one
    // named, by its folder there or its path, which must be one of them
    let linked = (ctx.git(["worktree", "list", "--porcelain"]) ?? "").split(separator: "\n").dropFirst().compactMap {
      $0.hasPrefix("worktree ") ? WorktreeCommand.physical(String($0.dropFirst("worktree ".count))) : nil
    }
    let targets =
      arguments.isEmpty
      ? linked.filter { $0.hasPrefix("\(worktrees)/") }.sorted()
      : arguments.map { $0.contains("/") ? WorktreeCommand.physical(ctx.absolute($0)) : "\(worktrees)/\($0)" }
    let strays = targets.filter { linked.contains(WorktreeCommand.physical($0)) == false }
    guard strays.isEmpty else {
      throw Failure("Not a worktree of this repository, so nothing was synced: \(strays.joined(separator: ", "))")
    }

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

    for destination in targets {
      guard ctx.directoryExists(destination) else {
        Log.write("!! no such worktree at \(destination) — skipping")
        continue
      }

      Log.write("==> syncing into \((destination as NSString).lastPathComponent)")
      let code = ctx.run(["rsync"] + options + existing + ["\(destination)/"], in: main)
      if code != 0 {
        throw Exit(code)
      }
    }
    Log.write("Done.")
  }

  // MARK: Internal

  static let usage = """
    Usage: sync-worktrees.sh [<worktree>...]

    Copies the files the config's sync lists, which git doesn't track, from the main checkout into every worktree under
    .worktrees/, or into those named, each by its folder there or its path.

    Environment:
      DRY_RUN=1  Preview the copy without copying anything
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

  /// The paths a pattern names in a folder, files and symlinks that exist, as the shell expands it in each
  /// component, though no match is the checkout's own .git, .worktrees or .dev
  static func glob(_ pattern: String, in directory: String) -> [String] {
    let matches = pattern.split(separator: "/").map(String.init).reduce([""]) { parents, component in
      parents.flatMap { parent in
        // A pattern at the root, as .env*, has no parent folder to join its matches to
        let names =
          component.contains("*")
          ? ((try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/\(parent)")) ?? []).sorted().filter {
            [".", "..", ".git", ".worktrees", ".dev"].contains($0) == false && fnmatch(component, $0, 0) == 0
          } : [component]
        return names.map { parent.isEmpty ? $0 : "\(parent)/\($0)" }
      }
    }
    return matches.filter { exists("\(directory)/\($0)") }
  }

  static func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: path)
      || (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
  }
}
