import Foundation
import TaskEngine

// MARK: - ApprovedCommand

/// approved.sh: runs a step that's the developer's on their recorded yes, which the agent asked for in the chat. It
/// records their words with the command, on the worktree's task or in the main checkout's log, runs the command from
/// inside the tool, where the agents' hook doesn't stand, and records its exit status. It runs only the steps a yes
/// can allow, each a closed shape read by its own flags, and refuses any other. Tests: Tests/DevFlowTests/
/// ApprovedTests.swift and Scripts/tests/test-approved.sh
public enum ApprovedCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard arguments.count > 3, arguments[0] == "--reason", arguments[2] == "--" else {
      throw Failure("Give the developer's words and the step: \(form)")
    }

    let reason = arguments[1].trimmingCharacters(in: .whitespaces)
    guard reason.isEmpty == false else {
      throw Failure("--reason is the developer's words, and it's empty: \(form)")
    }

    // The words that run, which the record keeps as they run
    let step = try checked(Array(arguments[3...]), from: ctx.callerDirectory, ctx: ctx).get()

    // The trace comes before the run, so one stopped midway still leaves it: on the worktree's task, or in the main
    // checkout's log. One that can't be written stops the run before anything runs
    let task = (try? Task.current(ctx)).flatMap { $0.exists ? $0 : nil }
    var id = UUID().uuidString
    if let task {
      try task.update { id = $0.approve(reason: reason, command: step) }
    } else {
      try log(
        [
          "id": .string(id), "event": "run", "reason": .string(reason), "command": .array(step.map(JSON.string)),
          "folder": .string(ctx.callerDirectory),
        ],
        ctx,
      )
    }

    // The step, with the terminal's input and output, from the folder it was given in, a gh step on origin's
    // repository as every gh call the flow makes. Neither publish's marker nor a size approval reaches it but the one
    // its words set, and the record's id does, as this script's marker
    var environment = step.first == "gh" ? ctx.githubEnvironment : ctx.environment
    environment[PrePushCommand.marker] = nil
    environment["PR_SIZE_OVERRIDE"] = nil
    environment[Self.marker] = id
    let status = Shell.stream(["/usr/bin/env"] + step, in: ctx.callerDirectory, environment: environment)
    do {
      if let task {
        try task.update { $0.approved(id: id, status: Int(status)) }
      } else {
        try log(["id": .string(id), "event": "exit", "status": .int(Int(status))], ctx)
      }
    } catch {
      Log.warning("The step ran, but its exit status couldn't be recorded on \(id): \(error)")
    }
    if status != 0 {
      throw Exit(status)
    }
  }

  // MARK: Internal

  /// A flag of a shape: its spellings, whether it takes a value, and whether it may repeat
  struct Flag {
    // MARK: Lifecycle

    init(_ names: String..., valued: Bool = false, repeatable: Bool = false) {
      self.names = names
      self.valued = valued
      self.repeatable = repeatable
    }

    // MARK: Internal

    let names: [String]
    let valued: Bool
    let repeatable: Bool
  }

  /// Words read by a shape's flags: each flag's uses, by its first spelling, with the value each took, and the
  /// positionals in order
  struct Parsed {
    var uses: [String: [String?]] = [:]
    var positionals: [String] = []
  }

  /// Why a step's words don't read
  struct Refusal: Error {
    // MARK: Lifecycle

    init(_ message: String) {
      self.message = message
    }

    // MARK: Internal

    let message: String
  }

  static let usage = """
    Usage: approved.sh --reason "<the developer's words>" -- <step>

    Runs a step that's the developer's, on their yes in the chat, with their words recorded on the worktree's task, or
    in the main checkout's .dev/approved.log. Its rules are in Docs/development-process.md's Working with the developer.

    Steps:
      PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh --up-to <count> [<commit>]    A size past the limit, up to a count
      gh api -X PATCH repos/<owner>/<repo> [-F <key>=<value>]...                          The repository's settings
      gh repo edit [<repo>] --<setting>[=<value>]...                                      The repository's settings
      git [-C <folder>] push <remote> --delete <branch>...                                A branch's removal, not main's
      git [-C <folder>] push <remote> v<version>                                          A project's release tag, of a main commit
      gh release create <tag> --verify-tag [<flags>] | gh release delete <tag>            A release of a tag that exists
      ./Scripts/dev deploy --release <version>                                            A deploy of a release, by the project's deploy step

    Options:
      --reason "<the developer's words>"  What the developer said yes with
      -h, --help                          Show this help message
    """

  /// What approved.sh sets, to its record's id, for the step it runs, which dev deploy requires
  static let marker = "DEV_FLOW_APPROVED"

  /// What approved.sh runs, for a refusal of anything else
  static let steps =
    "approved.sh runs only the steps a developer's yes allows: a size past the limit (PR_SIZE_OVERRIDE=… ./Scripts/pr-size.sh --up-to <count>), the repository's settings (gh api -X PATCH repos/<owner>/<repo>, gh repo edit), a branch's removal (git push <remote> --delete <branch>), a project's release tag (git push <remote> v<version>), a release of a tag that exists (gh release create <tag> --verify-tag, gh release delete <tag>), and a deploy (./Scripts/dev deploy --release <version>). Run any other command yourself, as the hook lets it through, or ask the developer."

  /// The words approved.sh runs for the step, or why it won't: as given, but a branch's removal names each branch as
  /// refs/heads/<name>, so a tag of the same name on the remote, which this clone may not hold, is never what goes,
  /// and a release's tag goes as refs/tags/<tag>, never a branch of its name, with --no-follow-tags
  static func checked(_ words: [String], from folder: String, ctx: Context) -> Result<[String], Failure> {
    if let refusal = refusal(of: words, from: folder, ctx: ctx) {
      return .failure(Failure(refusal))
    }
    guard words.first == "git" else {
      return .success(words)
    }

    // The refspecs come after the remote, the first word past push that isn't a flag, since none of push's flags
    // here takes a value. One that neither --delete nor a colon removes is a release's tag
    let push = words.dropFirst().first == "-C" ? 3 : 1
    let deleting = words.contains { ["--delete", "-d"].contains($0) }
    var remote = true
    let named = words.indices.map { index in
      let word = words[index]
      guard index > push, word.hasPrefix("-") == false else {
        return word
      }
      guard remote == false else {
        remote = false
        return word
      }

      let deleted = word.hasPrefix(":")
      let name = deleted ? String(word.dropFirst()) : word
      let kind = deleting || deleted ? "refs/heads/" : "refs/tags/"
      return (deleted ? ":" : "") + (name.hasPrefix(kind) ? name : kind + name)
    }
    // A release's tag goes alone, whatever push.followTags says: no annotated tag its commit reaches goes with it
    return .success(
      named.contains { $0.hasPrefix("refs/tags/") }
        ? Array(named[...push]) + ["--no-follow-tags"] + named[(push + 1)...] : named
    )
  }

  /// Why approved.sh won't run the words, or nil: they match one of the steps a yes allows, read by that step's own
  /// flags, and name nothing under a task's records, as a word or a joined value
  static func refusal(of words: [String], from folder: String, ctx: Context) -> String? {
    let shape: String? =
      switch words.first ?? "" {
      case let first where first.hasPrefix("PR_SIZE_OVERRIDE="):
        size(words, from: folder, ctx: ctx)
      case "gh":
        gh(Array(words.dropFirst()))
      case "git":
        git(Array(words.dropFirst()), from: folder, ctx: ctx)
      case let first
      where (first as NSString).lastPathComponent == "dev" && words.count == 4
        && words[1...2] == ["deploy", "--release"]:
        deploy(first, from: folder, ctx: ctx)
      default:
        steps
      }
    if let shape {
      return shape
    }
    for word in words {
      let named = [word] + word.split(separator: "=", maxSplits: 1).dropFirst().map(String.init)
      if named.contains(where: {
        PreToolUseCommand.checkout(of: PreToolUseCommand.resolve($0, from: folder, home: ctx.home)) != nil
      }) {
        return
          "\(word) names a task's records in .dev/tasks/, which change only through ./Scripts/task.sh and the flow's other scripts: approved.sh names none."
      }
    }
    return nil
  }

  /// Reads words by a shape's flags, left to right: each word a flag it lists, a valued one taking its value as the
  /// next word or joined, or a positional. Refused: a word no flag spells, a flag repeated that may not, a value given
  /// to a flag that takes none, --, short flags run together, and a valued flag left without its value. The hints
  /// say why a flag a shape leaves out is left out
  static func parse(_ words: [String], _ flags: [Flag], hints: [String: String] = [:]) -> Result<Parsed, Refusal> {
    var parsed = Parsed()
    var index = 0
    while index < words.count {
      let word = words[index]
      let long = word.hasPrefix("--")
      guard word != "--" else {
        return .failure(Refusal("-- would read the flags after it as positionals: give the step without it"))
      }
      guard long || word.hasPrefix("-") && word.count > 1 else {
        parsed.positionals.append(word)
        index += 1
        continue
      }

      let name = long ? String(word.prefix { $0 != "=" }) : String(word.prefix(2))
      let rest =
        long
        ? word.dropFirst(name.count).first == "=" ? String(word.dropFirst(name.count + 1)) : nil
        : word.count > 2 ? String(word.dropFirst(2)) : nil
      guard let flag = flags.first(where: { $0.names.contains(name) }) else {
        return .failure(Refusal("\(name) isn't a flag of this step\(hints[name].map { ": \($0)" } ?? "")"))
      }

      var value = rest
      if flag.valued, value == nil {
        guard index + 1 < words.count else {
          return .failure(Refusal("\(name) takes a value"))
        }

        index += 1
        value = words[index]
      } else if flag.valued == false, rest != nil {
        return .failure(Refusal(long ? "\(name) takes no value: \(word)" : "\(word) runs short flags together"))
      }
      parsed.uses[flag.names[0], default: []].append(value)
      index += 1
    }
    if let flag = flags.first(where: { $0.repeatable == false && (parsed.uses[$0.names[0]]?.count ?? 0) > 1 }) {
      return .failure(Refusal("\(flag.names[0]) is given more than once"))
    }
    return .success(parsed)
  }

  /// Adds one line to the main checkout's log of approved steps, in one write under the log's lock, so the lines of
  /// runs in every worktree never mix: the main checkout is the parent of git's common directory
  static func log(_ entry: [String: JSON], _ ctx: Context) throws {
    guard let common = ctx.git(["rev-parse", "--path-format=absolute", "--git-common-dir"]) else {
      throw Failure("This checkout isn't in a git repository, so approved.sh can't find the main checkout's log")
    }

    let folder = "\((common as NSString).deletingLastPathComponent)/\(Project.folder)"
    let path = "\(folder)/approved.log"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let file = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    guard file >= 0 else {
      throw Failure("Couldn't open \(path)")
    }

    defer { close(file) }
    guard flock(file, LOCK_EX) == 0 else {
      throw Failure("Couldn't lock \(path)")
    }

    var entry = entry
    entry["at"] = .string(Shell.now())
    let line = Array("\(TaskCommand.compact(.object(entry)))\n".utf8)
    guard line.withUnsafeBytes({ write(file, $0.baseAddress, $0.count) }) == line.count else {
      throw Failure("Couldn't write \(path)")
    }
  }

  // MARK: Private

  private static let form = #"approved.sh --reason "<the developer's words>" -- <step>"#

  /// PR_SIZE_OVERRIDE=<their words> <checkout>/Scripts/pr-size.sh --up-to <count> [<commit>]: the size check run
  /// with the developer's approval, which pr-size.sh records on that checkout's task up to the count they gave. Where a private layer's team keeps its own Scripts/pr-size.sh, the check runs by the bootstrap,
  /// <checkout>/Scripts/dev pr-size, as the AGENTS.md block's commands name it
  private static func size(_ words: [String], from folder: String, ctx: Context) -> String? {
    let script = PreToolUseCommand.resolve(words.dropFirst().first ?? "", from: folder, home: ctx.home)
    let bootstrap = (script as NSString).lastPathComponent == "dev" && words.dropFirst(2).first == "pr-size"
    let call = bootstrap ? 3 : 2
    guard (call...call + 3).contains(words.count), words[0].count > "PR_SIZE_OVERRIDE=".count else {
      return
        "A size past the limit is PR_SIZE_OVERRIDE=\"<their words>\" ./Scripts/pr-size.sh --up-to <count> [<commit>], with nothing else: \(steps)"
    }

    let scripts = (script as NSString).deletingLastPathComponent
    let checkout = (scripts as NSString).deletingLastPathComponent
    guard bootstrap || (script as NSString).lastPathComponent == "pr-size.sh",
      (scripts as NSString).lastPathComponent == "Scripts",
      FileManager.default.fileExists(atPath: "\(checkout)/\(Project.configFile)")
    else {
      return
        "\(words[1]) isn't a checkout's Scripts/pr-size.sh: a size past the limit runs the size check of the worktree it's for."
    }

    // The team's own script there runs no size check of the framework's, and records no approval
    let layer = Context(root: checkout, scripts: scripts, callerDirectory: checkout, environment: ctx.environment)
    guard bootstrap || Setup.keepsOwn("pr-size", layer) == false else {
      let dev = ((words[1] as NSString).deletingLastPathComponent as NSString).appendingPathComponent("dev")
      return
        "\(words[1]) is the project's own script, not the framework's size check: give the check by the bootstrap, PR_SIZE_OVERRIDE=\"<their words>\" \(dev) pr-size --up-to <count> [<commit>]."
    }

    var rest = words.dropFirst(call)
    guard rest.first == "--up-to" else {
      return
        "A size past the limit is approved up to a count, with room for the local review's fixes: give it with --up-to <count>."
    }
    guard let count = rest.dropFirst().first.flatMap({ Int($0) }), count > 0 else {
      return "--up-to takes the count the developer approves, a whole number of lines."
    }

    rest = rest.dropFirst(2)
    if let word = rest.first, rest.count > 1 || word.hasPrefix("-") {
      return "pr-size.sh takes --up-to <count> and then a commit, not \(rest.joined(separator: " "))."
    }
    return nil
  }

  /// <checkout>/Scripts/dev deploy --release <version>: the project's deploy step, by the bootstrap of the checkout it
  /// ships from, which checks the release itself
  private static func deploy(_ dev: String, from folder: String, ctx: Context) -> String? {
    let scripts = (PreToolUseCommand.resolve(dev, from: folder, home: ctx.home) as NSString).deletingLastPathComponent
    let checkout = (scripts as NSString).deletingLastPathComponent
    guard (scripts as NSString).lastPathComponent == "Scripts",
      FileManager.default.fileExists(atPath: "\(checkout)/\(Project.configFile)")
    else {
      return "\(dev) isn't a checkout's Scripts/dev: a deploy runs the deploy step of the checkout it ships from."
    }

    return nil
  }

  /// gh's steps: the repository's settings, through the API or repo edit, and a release of a tag that exists
  private static func gh(_ words: [String]) -> String? {
    switch (words.first ?? "", words.dropFirst().first ?? "") {
    case ("api", _):
      return settings(Array(words.dropFirst()))

    case ("repo", "edit"):
      // Every flag of gh repo edit is a setting, each given as --name or --name=value, so no word is a bare value
      // the reading could take for the repository, which comes first when it's given
      let rest = Array(words.dropFirst(2))
      let flags = rest.first.map { $0.hasPrefix("-") } == false ? Array(rest.dropFirst()) : rest
      guard flags.isEmpty == false, flags.allSatisfy({ $0.hasPrefix("--") && $0 != "--" }) else {
        return "gh repo edit takes the repository first, when it's given, then each setting as --name or --name=value."
      }

      return nil

    case ("release", "create"):
      let hints = [
        "--target":
          "it makes the tag at a commit: push the tag first, as merged.sh does dev-flow-work's and git push <remote> v<version> a project's"
      ]
      let read = parse(
        Array(words.dropFirst(2)),
        [
          Flag("--verify-tag"), Flag("--title", "-t", valued: true), Flag("--notes", "-n", valued: true),
          Flag("--notes-file", "-F", valued: true), Flag("--draft", "-d"), Flag("--prerelease", "-p"),
          Flag("--generate-notes"), Flag("--repo", "-R", valued: true),
        ],
        hints: hints,
      )
      guard case .success(let parsed) = read else {
        return refused(read)
      }
      guard parsed.uses["--verify-tag"]?.count == 1 else {
        return
          "gh release create takes --verify-tag, so gh refuses a tag that doesn't exist: merged.sh pushes dev-flow-work's version tags, and git push <remote> v<version> a project's release tag."
      }
      guard parsed.positionals.count == 1 else {
        return "gh release create takes its tag alone, with no files to upload."
      }

      return nil

    case ("release", "delete"):
      let read = parse(
        Array(words.dropFirst(2)), [Flag("--yes", "-y"), Flag("--repo", "-R", valued: true)],
        hints: ["--cleanup-tag": "it deletes the tag, which no step removes"],
      )
      guard case .success(let parsed) = read else {
        return refused(read)
      }
      guard parsed.positionals.count == 1 else {
        return "gh release delete takes its tag alone."
      }

      return nil

    default:
      return steps
    }
  }

  /// gh api's step: a PATCH of exactly repos/<owner>/<repo>, its fields all in the words
  private static func settings(_ words: [String]) -> String? {
    let read = parse(
      words,
      [
        Flag("-X", "--method", valued: true), Flag("-f", "--raw-field", valued: true, repeatable: true),
        Flag("-F", "--field", valued: true, repeatable: true), Flag("--hostname", valued: true),
      ],
      hints: [
        "--input": "its payload is a file, which approved.sh can't read", "-H": "a header changes the request",
        "--header": "a header changes the request",
      ],
    )
    guard case .success(let parsed) = read else {
      return refused(read)
    }
    guard let methods = parsed.uses["-X"], methods.count == 1, methods[0]?.uppercased() == "PATCH",
      parsed.positionals.count == 1, parsed.positionals[0].wholeMatch(of: /\/?repos\/[^\/]+\/[^\/]+/) != nil
    else {
      return
        "approved.sh's API step is the repository's settings: gh api -X PATCH repos/<owner>/<repo> -F <key>=<value>..."
    }

    let fields = (parsed.uses["-f"] ?? []) + (parsed.uses["-F"] ?? [])
    if let field = fields.first(where: { $0?.contains("=") != true }) {
      return "\(field ?? "") isn't a field: give each as <key>=<value>."
    }
    if let field = (parsed.uses["-F"] ?? []).compactMap(\.self).first(where: {
      $0.split(separator: "=", maxSplits: 1).last?.hasPrefix("@") == true
    }) {
      return "\(field) reads its value from a file, which approved.sh can't read: give the value in the words."
    }
    return nil
  }

  /// git's steps, to one of the repository's remotes, by its name: removing branches, by name, none of them main, each
  /// run as refs/heads/<name>, so never a tag, or pushing a project's release tag. The pre-push hook still runs, and
  /// lets a deletion and a tag through
  private static func git(_ words: [String], from start: String, ctx: Context) -> String? {
    // -C <folder> is git's only global option here, before push
    var words = words
    var folder = start
    if words.first == "-C", words.count > 1 {
      folder = PreToolUseCommand.resolve(words[1], from: start, home: ctx.home)
      words.removeFirst(2)
    }
    guard words.first == "push" else {
      return steps
    }

    let read = parse(
      Array(words.dropFirst()), [Flag("--delete", "-d"), Flag("--quiet", "-q")],
      hints: [
        "--no-verify": "it skips the git hooks", "--tags": "it pushes every tag: give the release's alone",
        "--follow-tags": "it pushes more tags: give the release's alone",
        "--all": "main changes only through a merged PR",
        "--mirror": "main changes only through a merged PR",
        "--receive-pack": "it runs a program of its own", "--exec": "it runs a program of its own",
      ],
    )
    guard case .success(let parsed) = read else {
      return refused(read)
    }
    guard parsed.positionals.count >= 2 else {
      return "Give the remote and each branch: git push <remote> --delete <branch>..."
    }

    let remote = parsed.positionals[0]
    let remotes = ctx.git(["remote"], in: folder)?.split(separator: "\n").map(String.init) ?? []
    guard remotes.contains(remote) else {
      return "\(remote) isn't one of the repository's remotes: approved.sh pushes to a remote by its name."
    }

    let deleting = parsed.uses["--delete"] != nil
    let refspecs = parsed.positionals.dropFirst()
    if deleting == false, let tag = refspecs.first(where: { $0.hasPrefix(":") == false }) {
      return release(tag, alone: refspecs.count == 1, in: folder, ctx: ctx)
    }
    for refspec in refspecs {
      var branch = refspec
      if deleting == false {
        branch.removeFirst()
      }
      if branch.hasPrefix("refs/heads/") {
        branch.removeFirst("refs/heads/".count)
      } else if branch.hasPrefix("refs/") {
        return "\(refspec) isn't a branch: approved.sh only removes branches."
      }
      guard branch.isEmpty == false, branch.contains(where: { "*:+".contains($0) }) == false else {
        return "\(refspec) isn't a branch's name: approved.sh removes each branch by its name."
      }
      guard ["main", "master", "HEAD"].contains(branch) == false else {
        return "\(branch) changes only through a merged PR."
      }
    }
    return nil
  }

  /// A project's release tag, as the developer's yes allows it: one v<version> tag, alone, of a commit on origin/main
  /// as it is now, never in dev-flow-work's checkout, whose versions merged.sh tags on a release's merge
  private static func release(_ refspec: String, alone: Bool, in folder: String, ctx: Context) -> String? {
    let tag = refspec.hasPrefix("refs/tags/") ? String(refspec.dropFirst("refs/tags/".count)) : refspec
    guard tag.wholeMatch(of: /v\d+(\.\d+)*/) != nil else {
      return
        "A branch push is publish.sh's, after its gate: approved.sh removes a branch, with --delete or :<branch>, and pushes a project's release tag, v<version>."
    }
    guard alone else {
      return "approved.sh pushes one release tag, with nothing else: git push <remote> v<version>."
    }

    let top = ctx.git(["rev-parse", "--show-toplevel"], in: folder) ?? folder
    let checkout = Context(root: top, scripts: "\(top)/Scripts", callerDirectory: top, environment: ctx.environment)
    guard checkout.isFramework == false else {
      return "merged.sh tags dev-flow-work's versions, once on a release's merge, so approved.sh pushes no tag here."
    }
    guard let commit = ctx.git(["rev-parse", "--verify", "--quiet", "refs/tags/\(tag)^{commit}"], in: folder) else {
      return "There's no tag \(tag) here: tag the release's commit first, with git tag \(tag) <commit>."
    }

    let fetch = ctx.gitOutput(["fetch", "--quiet", "origin", "main"], in: folder)
    if fetch.succeeded == false {
      Log.warning(
        "Couldn't fetch origin main, so \(tag) is checked against origin/main as this checkout last fetched it: \(fetch.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }
    guard ctx.gitOutput(["merge-base", "--is-ancestor", commit, "origin/main"], in: folder).succeeded else {
      return "\(tag) tags \(commit.prefix(7)), which isn't on origin/main: a release's tag is of a main commit."
    }

    return nil
  }

  private static func refused(_ read: Result<Parsed, Refusal>) -> String? {
    guard case .failure(let refusal) = read else {
      return nil
    }

    return refusal.message.hasSuffix(".") ? refusal.message : "\(refusal.message)."
  }
}
