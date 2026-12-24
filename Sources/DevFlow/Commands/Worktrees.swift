import Foundation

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
    try Usage.takeOne(arguments, usage)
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
      new <type>/<slug>  Make a ticket's worktree on a new branch from origin/main, and print its path: the type is one of the config's branches.types, or feat, fix, chore, refactor, docs or test without it, the slug kebab-case

    Environment, in the main checkout's .dev/.env:
      DEV_FLOW_SESSION=<command>  The session's command instead of claude --name <name>, run with bash -c and the name in DEV_FLOW_SESSION_NAME
    """

  /// wt.sh new <type>/<slug>: a ticket's worktree, fresh from origin/main, set up as its own checkout (setUp)
  static func create(_ arguments: [String], _ ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    let types = ctx.project.branchTypes
    guard arguments.count == 1, let name = StartGates.branchParts(arguments[0], types: types) else {
      throw Failure(
        "Name the worktree's branch <type>/<kebab-slug>, with a type of \(types.joined(separator: ", ")): wt.sh new \(types[0])/dark-mode"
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

    // The main checkout's tool guards every worktree, so it comes to the same origin/main and to its pin, as
    // merged.sh brings it. One already at the origin/main just fetched, as a bump pulled there by hand leaves it,
    // is set up from what it has, with no second trip to origin to fail
    if ctx.git(["rev-parse", "HEAD"], in: main) != ctx.git(["rev-parse", "origin/main"], in: main) {
      MergedCommand.pull(main, ctx)
    } else {
      MergedCommand.setUp(main, ctx)
    }
    guard
      ctx.gitOutput(
        ["worktree", "add", "--quiet", "-b", branch, path, "origin/main"], in: main, errorOutput: .terminal,
      )
      .succeeded
    else {
      throw Failure("Couldn't add the worktree \(path) on \(branch)")
    }

    // The ticket's branch takes the choice the developer made for the one it's made from, and none a branch of the
    // same name left
    try FlowSwitch(main: main, branch: branch).save(FlowSwitch(main: main, branch: ctx.currentBranch).saved)
    let worktree = try setUp(path, main: main, ctx)
    Log.success(
      "Worktree \(path) on \(branch), from origin/main at \(worktree.git(["rev-parse", "--short", "HEAD"]) ?? "")"
    )
    Log.write(path)
  }

  /// Sets a worktree up as its own checkout, and gives its context: the files its config syncs, its framework
  /// installed on its own pin, and its workspace generated. What fails leaves the worktree, with the step that
  /// finishes the setup
  static func setUp(_ path: String, main: String, _ ctx: Context) throws -> Context {
    let worktree = context(of: path, ctx)
    // What's left once a step fails, as one command line: each step by the worktree's path, with its options. A
    // private layer's worktree has no shim before its install, so its sync is the main checkout's bootstrap's
    let sync =
      Setup.isPrivate(worktree)
      ? ["\(main)/Scripts/dev", "sync-worktrees", path] : ["\(path)/Scripts/sync-worktrees.sh", path]
    let steps = [(step: "sync-worktrees", command: sync)] + setupSteps(worktree)
    let left = { (first: Int) in
      steps[first...].lazy.map { $0.command.map(Shell.quoted).joined(separator: " ") }.joined(separator: " && ")
    }
    do {
      try SyncWorktreesCommand.run([(path as NSString).lastPathComponent], ctx: worktree)
    } catch {
      throw Failure("The worktree is at \(path), but its files didn't sync. Once fixed, run: \(left(0))")
    }
    for (index, step) in steps.enumerated().dropFirst() {
      guard worktree.run(step.command, in: path) == 0 else {
        throw Failure("The worktree is at \(path), but its \(step.step) failed. Once fixed, run: \(left(index))")
      }
    }
    return worktree
  }

  /// A worktree's own context, with its own config, pin and root: the scripts' bootstrap sets the root from the
  /// worktree's own Scripts folder
  static func context(of path: String, _ ctx: Context) -> Context {
    Context(root: path, scripts: "\(path)/Scripts", callerDirectory: path, environment: ctx.environment)
      .with(["DEV_FLOW_ROOT": nil, "DEV_FLOW_SCRIPTS": nil])
  }

  /// The commands that finish a worktree's setup once its files are synced, each by the worktree's path: its
  /// install.sh and its generate.sh --auto, of those it has. A private layer's worktree has no shim before its
  /// install, which runs by the bootstrap its sync brings. worktree.generate, the project's own command, runs in the
  /// worktree in place of generate.sh, read from the main checkout's config before the sync brings the worktree's
  static func setupSteps(_ ctx: Context) -> [(step: String, command: [String])] {
    let script = { (step: String) in "\(ctx.root)/Scripts/\(step).sh" }
    let has = { (step: String) in FileManager.default.isExecutableFile(atPath: script(step)) }
    var steps: [(step: String, command: [String])] = []
    if Setup.isPrivate(ctx) {
      steps.append(("install", ["\(ctx.root)/Scripts/dev", "install"]))
    } else if has("install") {
      steps.append(("install", [script("install")]))
    }
    let configured = ctx.fileExists("\(ctx.root)/\(Project.configFile)")
    let project = configured ? ctx.project : Project.load(root: (try? mainCheckout(ctx)) ?? ctx.root)
    if let generate = project.worktreeGenerate {
      steps.append(("generate", ["bash", "-c", "cd \(Shell.quoted(ctx.root)) && \(generate)"]))
    } else if has("generate") {
      steps.append(("generate", [script("generate"), "--auto"]))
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
    // A file newer in the worktree is its own edit, which stays
    var options = ["-aR", "--update"]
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
    // What git tracks comes with the worktree's own checkout, whose edit of it a copy would undo
    existing = try untracked(existing, in: main, ctx)
    // A worktree with no config or bootstrap of its own, as a private layer's, whose files git doesn't track, gets the
    // main checkout's first
    let copies = targets.map { destination in
      let own = [Project.configFile, "Scripts/dev"].filter {
        exists("\(main)/\($0)") && exists("\(destination)/\($0)") == false
      }
      return (destination, own + existing.filter { own.contains($0) == false })
    }
    // rsync given only a destination lists it
    if copies.allSatisfy(\.1.isEmpty) {
      Log.write("Nothing to sync: the main checkout has none of the files the config's sync lists")
      return
    }

    for (destination, existing) in copies where existing.isEmpty == false {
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
    .worktrees/, or into those named, each by its folder there or its path. One with no config or bootstrap of its own,
    as a private layer's, gets the main checkout's first.

    Environment:
      DRY_RUN=1  Preview the copy without copying anything
    """

  /// The paths to sync, relative to the main checkout, globs allowed, from the project's config, or the main
  /// checkout's in a checkout with none, as a private layer's worktree before its first sync. Build and generated
  /// artifacts (.build, .swiftpm, Derived, the workspace, DerivedData) are deliberately left out: each worktree
  /// generates its own.
  static func paths(_ ctx: Context, main: String) -> [String] {
    Project.load(root: exists("\(ctx.root)/\(Project.configFile)") ? ctx.root : main).syncPaths
  }

  /// Of the main checkout's paths given, what rsync copies: nothing git tracks there, and in place of a folder that
  /// holds a tracked file, what of each of its entries, so its untracked files, links and subfolders are copied as
  /// they were. A path is compared by the name git has for it: its place on disk from the checkout's top, whatever
  /// its spelling, a ./ or another case, and through any link above it, under its own name when it's a link, which
  /// git tracks as one. Git lists the names NUL-separated, for pathspecs read as they are, so an accent is in no
  /// quotes and a bracket no pattern, and rsync is given paths, never a pattern. A path outside the checkout is none
  /// of its repository's
  static func untracked(_ paths: [String], in main: String, _ ctx: Context) throws -> [String] {
    let top = WorktreeCommand.physical(main)
    let name = { (path: String) -> String? in
      let full = "\(main)/\(path)" as NSString
      let disk =
        (try? FileManager.default.destinationOfSymbolicLink(atPath: full as String)) == nil
        ? WorktreeCommand.physical(full as String)
        : "\(WorktreeCommand.physical(full.deletingLastPathComponent))/\(full.lastPathComponent)"
      return disk == top ? "" : disk.hasPrefix("\(top)/") ? String(disk.dropFirst(top.count + 1)) : nil
    }
    let inside = paths.compactMap(name).map { $0.isEmpty ? "." : $0 }
    let listing = ctx.gitOutput(["--literal-pathspecs", "ls-files", "-z", "--full-name", "--"] + inside, in: top)
    guard inside.isEmpty || listing.succeeded else {
      throw Failure("Couldn't list what git tracks in \(main), so nothing was synced: \(listing.text)")
    }

    let tracked = inside.isEmpty ? [] : Set(listing.stdout.split(separator: "\0").map(String.init))
    func rest(_ path: String) -> [String] {
      guard let name = name(path) else {
        return [path]
      }
      guard tracked.contains(name) == false else {
        return []
      }
      guard tracked.contains(where: { $0.hasPrefix(name.isEmpty ? "" : "\(name)/") }) else {
        return [path]
      }

      let entries = (try? FileManager.default.contentsOfDirectory(atPath: "\(main)/\(path)")) ?? []
      return entries.sorted().flatMap { rest("\(path)/\($0)") }
    }
    return paths.flatMap(rest)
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
