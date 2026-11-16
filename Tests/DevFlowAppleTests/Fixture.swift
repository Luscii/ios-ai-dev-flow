@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// A throwaway checkout for a test: a folder of its own, with fake tools on its PATH and its own HOME, as the
/// bash suites gave their stand-ins. The folders go when the test run ends, so a test needn't keep its
/// fixture alive while it uses the context made from it.
final class Fixture: @unchecked Sendable {
  // MARK: Lifecycle

  init() {
    _ = Self.cleanup
    root = NSTemporaryDirectory() + "dev-flow-test-\(UUID().uuidString)"
    Self.lock.withLock { Self.roots.append(root) }
    try? FileManager.default.createDirectory(atPath: "\(root)/bin", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: "\(root)/home", withIntermediateDirectories: true)
    write(Project.configFile, Self.config)
  }

  // MARK: Internal

  /// The config the bash suites give their stand-ins, with a sample app's values
  static let config: String = {
    let tests = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Scripts/tests/config.json")
    return (try? String(contentsOf: tests, encoding: .utf8)) ?? "{}"
  }()

  let root: String

  /// The context a command gets in this checkout: its root, the fakes first on the PATH, and HOME inside it
  var context: Context {
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = "\(root)/bin:\(environment["PATH"] ?? "/usr/bin:/bin")"
    environment["HOME"] = "\(root)/home"
    environment["DEV_FLOW_ROOT"] = nil
    environment["DEV_FLOW_SCRIPTS"] = nil
    environment["DEBUG"] = nil
    // A test run started by a git hook or alias would otherwise point every git call at the real repository
    for variable in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"] {
      environment[variable] = nil
    }
    return Context(root: root, scripts: "\(root)/Scripts", callerDirectory: root, environment: environment)
  }

  /// The lines the fakes logged
  var calls: [String] {
    context.lines(of: "\(root)/calls.log") ?? []
  }

  /// Writes a file under the root, creating its folders. A write that fails is the test's issue, not a
  /// puzzling assertion later.
  func write(_ path: String, _ content: String) {
    let file = "\(root)/\(path)"
    do {
      try FileManager.default.createDirectory(
        atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
      )
      try content.write(toFile: file, atomically: true, encoding: .utf8)
    } catch {
      Issue.record("Couldn't write \(path): \(error)")
    }
  }

  func remove(_ path: String) {
    try? FileManager.default.removeItem(atPath: "\(root)/\(path)")
  }

  /// A fake tool on the PATH, from a bash script, which can log its calls to calls.log
  func fakeTool(_ name: String, _ script: String) {
    write("bin/\(name)", "#!/bin/bash\n\(script)\n")
    chmod("\(root)/bin/\(name)", 0o755)
  }

  @discardableResult
  func git(_ arguments: [String]) -> Output {
    context.gitOutput(["-c", "user.name=test", "-c", "user.email=test@example.com"] + arguments)
  }

  /// git init on main, with the given files committed as origin/main, and a feature branch checked out
  func repository(branch: String = "feat/test") {
    git(["init", "-q", "-b", "main"])
    git(["add", "-A"])
    git(["commit", "-q", "-m", "base"])
    git(["update-ref", "refs/remotes/origin/main", "HEAD"])
    git(["checkout", "-q", "-b", branch])
  }

  func commitAll(_ message: String) {
    git(["add", "-A"])
    git(["commit", "-q", "-m", message])
  }

  // MARK: Private

  private nonisolated(unsafe) static var roots: [String] = []
  private static let lock: NSLock = .init()
  private static let cleanup: Void = {
    atexit {
      for root in Fixture.lock.withLock({ Fixture.roots }) {
        try? FileManager.default.removeItem(atPath: root)
      }
    }
  }()
}
