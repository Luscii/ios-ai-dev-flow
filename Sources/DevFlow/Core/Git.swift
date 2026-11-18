import Foundation

extension Context {
  /// A git command's output, trimmed, or nil when it fails, run in the root unless another folder is given
  public func git(_ arguments: [String], in directory: String? = nil, variables: [String: String] = [:]) -> String? {
    let output = gitOutput(arguments, in: directory, variables: variables)
    return output.succeeded ? output.text : nil
  }

  /// A git command's whole output and status. Its errors stay captured unless the caller has to see them.
  public func gitOutput(
    _ arguments: [String], in directory: String? = nil, variables: [String: String] = [:],
    errorOutput: Shell.ErrorOutput = .capture,
  ) -> Output {
    var environment = environment
    for (name, value) in variables {
      environment[name] = value
    }
    // Whatever the developer's git config says, the output keeps the shape every reader below parses: no colors,
    // color.diff's included, which color.ui doesn't override, a patch's a/ and b/ prefixes, and no signature's check
    // in a log. A diff's or a log's paths are from the folder git runs in, as ls-files' and the config's patterns
    // are, leaving out what's outside it: the project's own, where the project is a subfolder of its repository,
    // and the same at its top
    let shape = [
      "-c", "color.ui=never", "-c", "color.diff=never", "-c", "diff.noprefix=false", "-c", "diff.mnemonicPrefix=false",
      "-c", "diff.relative=true", "-c", "log.showSignature=false",
    ]
    return Shell.capture(
      ["git"] + shape + arguments, in: directory ?? root, environment: environment, errorOutput: errorOutput,
    )
  }

  /// The paths a git command lists with -z, separated by NUL, as they are: a path git would quote, such as one
  /// with an accent, unquoted
  public func paths(_ arguments: [String]) -> [String] {
    (git(arguments) ?? "").split(separator: "\0").map(String.init)
  }

  /// Whether the file is in the worktree where git neither tracks nor ignores it, so a commit of everything would put
  /// it in the PR, as a session's note given as a review's context
  internal func isUntracked(_ file: String) -> Bool {
    git(["ls-files", "--others", "--exclude-standard", "--", file])?.isEmpty == false
  }

  /// The environment gh runs with. In a clone with another remote beside origin, gh may take that one's repository
  /// as the one its calls are about, as it does a fork's `upstream`, so GH_REPO names origin's, the one publish
  /// pushes to. A clone with only origin, or an origin whose URL names no repository, leaves gh to find it as it does
  internal var githubEnvironment: [String: String] {
    guard (git(["remote"]) ?? "").contains("\n"), let url = git(["remote", "get-url", "origin"]),
      let repository = Self.githubRepository(url, sshHost: sshHost)
    else {
      return environment
    }

    var environment = environment
    environment["GH_REPO"] = repository
    return environment
  }

  /// The host ssh connects to for the name a URL gives, which its config may make an alias (Host work, HostName
  /// github.com), as gh reads a remote's: the hostname `ssh -G` prints, GitHub's own for its ssh.github.com, which
  /// serves ssh on port 443. The name itself when ssh gives none
  internal func sshHost(_ name: String) -> String {
    let host = capture(["ssh", "-G", name], errorOutput: .discard)
      .lines
      .first { $0.hasPrefix("hostname ") }
      .map { String($0.dropFirst("hostname ".count)) }
    return host == "ssh.github.com" ? "github.com" : host ?? name
  }

  /// HOST/OWNER/REPO, as gh's GH_REPO takes it, from a remote's URL with a scheme (https://github.com/owner/repo,
  /// ssh://git@github.com/owner/repo.git) or in ssh's short form (git@github.com:owner/repo.git), an ssh URL's host
  /// as sshHost gives it. Nil for a path
  internal static func githubRepository(_ url: String, sshHost: (String) -> String = { $0 }) -> String? {
    if let match = url.wholeMatch(of: #/([a-z+]+)://(?:[^@/]+@)?([^:/]+)(?::[0-9]+)?/([^/]+)/([^/]+?)(?:\.git)?/?/#) {
      let host = String(match.2)
      return "\(match.1.contains("ssh") ? sshHost(host) : host)/\(match.3)/\(match.4)"
    }
    return url.wholeMatch(of: #/(?:[^@/]+@)?([^:/]+):([^/]+)/([^/]+?)(?:\.git)?/?/#)
      .map { "\(sshHost(String($0.1)))/\($0.2)/\($0.3)" }
  }

  /// The branch the worktree is on, or nil on a detached HEAD
  public var currentBranch: String? {
    guard let branch = git(["branch", "--show-current"]), branch.isEmpty == false else {
      return nil
    }

    return branch
  }

  public var headCommit: String? {
    git(["rev-parse", "HEAD"])
  }

  /// Whether the worktree has changes, untracked files included, whatever status.showUntrackedFiles says
  public var isDirty: Bool {
    guard let status = git(["status", "--porcelain", "--untracked-files=normal"]) else {
      return true
    }

    return status.isEmpty == false
  }

  /// Whether the root is a linked worktree: only the main checkout's git directory is the one its worktrees share
  public var isLinkedWorktree: Bool {
    // Both absolute: in a project kept in a subfolder of its repository, git prints one absolute and one relative
    let directories = git(["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"])?.split(
      separator: "\n"
    )
    guard let directories, directories.count == 2 else {
      return false
    }

    return directories[0] != directories[1]
  }

  /// Runs work with GIT_INDEX_FILE naming a throwaway copy of the index that holds the whole worktree, untracked
  /// files included, so the real index is never touched. Nil when the copy can't be made.
  public func withSnapshotIndex<T>(_ work: ([String: String]) throws -> T) rethrows -> T? {
    guard let indexPath = git(["rev-parse", "--git-path", "index"]) else {
      return nil
    }

    let copy = NSTemporaryDirectory() + "dev-flow-index-\(getpid())-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: copy) }
    let source = indexPath.hasPrefix("/") ? indexPath : "\(root)/\(indexPath)"
    guard (try? FileManager.default.copyItem(atPath: source, toPath: copy)) != nil else {
      return nil
    }

    // Git's own reason shows when the snapshot can't be made, as it did under set -e
    let variables = ["GIT_INDEX_FILE": copy]
    guard gitOutput(["add", "-A"], variables: variables, errorOutput: .terminal).succeeded else {
      return nil
    }

    return try work(variables)
  }

  /// Fetches origin/main, so a merge base with it is main as it is now, as after a pull that took in a branch GitHub
  /// updated. One that can't be fetched is warned of, and the base is main as this checkout last fetched it
  public func fetchMain() {
    let fetch = gitOutput(["fetch", "--quiet", "origin", "main"])
    if fetch.succeeded == false {
      Log.warning(
        "Couldn't fetch origin main, so this counts from origin/main as this checkout last fetched it: \(fetch.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }
  }

  /// Refuses a branch that doesn't merge cleanly into origin/main as it is now: fetches it, then merges the two in
  /// memory with git merge-tree, which changes neither the worktree nor a branch, and names the files that conflict
  public func requireMergeable() throws {
    guard gitOutput(["fetch", "--quiet", "origin", "main"], errorOutput: .terminal).succeeded else {
      throw Failure(
        "Couldn't fetch origin main, so whether this branch merges into it cleanly isn't known. Run this again once it fetches: git fetch origin main"
      )
    }

    let merged = gitOutput(["merge-tree", "--write-tree", "--name-only", "--no-messages", "origin/main", "HEAD"])
    // A conflict exits 1 with the merged tree's id first, then the files; an error exits 1 too, with no tree
    let tree = merged.lines.first ?? ""
    if merged.succeeded {
      return
    }
    guard merged.status == 1, tree.range(of: #"^[0-9a-f]{40,64}$"#, options: .regularExpression) != nil else {
      throw Failure(
        "git merge-tree couldn't merge this branch with origin/main, which needs git 2.38 or later: \(merged.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }

    let files = merged.lines.dropFirst().reduce(into: [String]()) {
      if $0.contains($1) == false {
        $0.append($1)
      }
    }
    throw Failure(
      "This branch conflicts with origin/main in \(files.joined(separator: ", ")). Merge origin/main into it or rebase it on origin/main, resolve them, commit, and check the new commit"
    )
  }

  /// The tree of the worktree as it is now, uncommitted and untracked files included
  public func snapshotTree() -> String? {
    let tree = withSnapshotIndex { variables in gitOutput(["write-tree"], variables: variables, errorOutput: .terminal)
    }
    guard let tree, tree.succeeded else {
      return nil
    }

    return tree.text
  }
}
