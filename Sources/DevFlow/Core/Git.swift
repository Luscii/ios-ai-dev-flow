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
    return Shell.capture(
      ["git"] + arguments, in: directory ?? root, environment: environment, errorOutput: errorOutput,
    )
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

  /// Whether the worktree has changes, untracked files included
  public var isDirty: Bool {
    guard let status = git(["status", "--porcelain"]) else {
      return true
    }

    return status.isEmpty == false
  }

  /// Whether the root is a linked worktree: only the main checkout's git directory is the one its worktrees share
  public var isLinkedWorktree: Bool {
    git(["rev-parse", "--git-dir"]) != git(["rev-parse", "--git-common-dir"])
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
