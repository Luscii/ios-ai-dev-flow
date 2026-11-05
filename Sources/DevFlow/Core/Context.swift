import Foundation

/// Where a command runs: the project root every command works from, the Scripts folder beside the tool (its
/// configuration, schemas, hooks and tests), the folder the command was called from, for files given relative
/// to it, and the environment its tools run with. The test suites give their stand-in checkouts copies of the
/// scripts and set PROJECT_ROOT, so no command assumes the checkout it was built in.
public struct Context: Sendable {
  // MARK: Lifecycle

  public init(root: String, scripts: String, callerDirectory: String, environment: [String: String]) {
    self.root = root
    self.scripts = scripts
    self.callerDirectory = callerDirectory
    self.environment = environment
  }

  // MARK: Public

  public let root: String
  public let scripts: String
  public let callerDirectory: String
  public let environment: [String: String]

  public var home: String {
    environment["HOME"] ?? NSHomeDirectory()
  }

  /// The project this checkout belongs to, from .dev/config.json
  public var project: Project {
    Project.load(root: root)
  }

  /// The folder of the project's notes on this computer: project.vault under DEV_FLOW_VAULT, the folder each
  /// computer keeps its projects' notes under, or read whole from / or ~/, as configs named it before 1.6.0. Nil
  /// when the config names none, or names a folder under DEV_FLOW_VAULT while it isn't set
  public var vault: String? {
    guard let folder = project.vault, folder.isEmpty == false else {
      return nil
    }

    let expanded = { (path: String) in path.hasPrefix("~/") ? "\(home)\(path.dropFirst())" : path }
    if folder.hasPrefix("/") || folder.hasPrefix("~/") {
      return expanded(folder)
    }
    return environment["DEV_FLOW_VAULT"].flatMap { $0.isEmpty ? nil : "\(expanded($0))/\(folder)" }
  }

  /// Why the vault isn't found on this computer: the config names a folder under DEV_FLOW_VAULT, which isn't set
  public var vaultUnset: String? {
    guard vault == nil, let folder = project.vault, folder.isEmpty == false else {
      return nil
    }

    return
      "\(Project.configFile)'s project.vault names \(folder), a folder under DEV_FLOW_VAULT, which this computer doesn't set: export DEV_FLOW_VAULT=<the folder your projects' notes are under> in ~/.zshenv"
  }

  /// DEBUG=1: verbose output
  public var debug: Bool {
    environment["DEBUG"] == "1"
  }

  /// DEV_FLOW_PATH: a folder of the framework's sources a project's bootstrap builds its thin package against
  /// instead of the pinned tag, to try a change before it's tagged. Nothing about it is committed.
  public var frameworkOverride: String? {
    environment["DEV_FLOW_PATH"].flatMap { $0.isEmpty ? nil : absolute($0) }
  }

  /// The link `dev install` writes to the framework's files this checkout runs on, which git ignores
  public var frameworkLink: String {
    "\(root)/\(Project.folder)/framework"
  }

  /// The pinned framework's checkout, which resolving the thin package makes
  public var frameworkCheckout: String {
    "\(root)/Scripts/Tool/.build/checkouts/dev-flow"
  }

  /// Whether this checkout is the framework's own repository, whose merges tag versions
  public var isFramework: Bool {
    fileExists("\(root)/Sources/DevFlow/Tool.swift")
  }

  /// The framework's files this checkout runs on: the override, this checkout when it's the framework, or
  /// what the link points at. Nil before `dev install`.
  public var framework: String? {
    if let frameworkOverride {
      return frameworkOverride
    }
    if isFramework {
      return root
    }
    return try? FileManager.default.destinationOfSymbolicLink(atPath: frameworkLink)
  }

  /// The Scripts folder the bootstrap named in DEV_FLOW_SCRIPTS, or Scripts under the current folder, and the root
  /// PROJECT_ROOT names when it's set, or the Scripts folder's parent, as common.sh resolved them
  public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment)
    -> Context
  {
    let current = FileManager.default.currentDirectoryPath
    let scripts = environment["DEV_FLOW_SCRIPTS"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(current)/Scripts"
    let root =
      environment["PROJECT_ROOT"].flatMap { $0.isEmpty ? nil : $0 } ?? (scripts as NSString).deletingLastPathComponent
    return Context(root: root, scripts: scripts, callerDirectory: current, environment: environment)
  }

  /// A path given relative to where the command was called, as an absolute path
  public func absolute(_ path: String) -> String {
    if path.isEmpty || path.hasPrefix("/") {
      path
    } else {
      "\(callerDirectory)/\(path)"
    }
  }

  /// A path under the root, as the scripts print it: relative to the root
  public func relative(_ path: String) -> String {
    if path.hasPrefix(root + "/") {
      String(path.dropFirst(root.count + 1))
    } else {
      path
    }
  }

  /// The same context with other variables in its environment, as a tool runs with
  public func with(_ variables: [String: String?]) -> Context {
    var environment = environment
    for (name, value) in variables {
      environment[name] = value
    }
    return Context(root: root, scripts: scripts, callerDirectory: callerDirectory, environment: environment)
  }

  /// Whether a file exists at the path
  public func fileExists(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue == false
  }

  public func directoryExists(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
  }
}
