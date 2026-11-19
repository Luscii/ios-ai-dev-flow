import Foundation

/// Where a command runs: the project root every command works from, the Scripts folder beside the tool (its
/// configuration, schemas, hooks and tests), the folder the command was called from, for files given relative
/// to it, and the environment its tools run with. The test suites give their stand-in checkouts copies of the
/// scripts and set DEV_FLOW_ROOT, so no command assumes the checkout it was built in.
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

  /// The file each clone sets its vault in, which git ignores: the main checkout's .dev/.env, which every
  /// worktree reads, so nothing is synced. This checkout's own when git can't name the main one
  public var vaultFile: String {
    "\((try? WorktreeCommand.mainCheckout(self)) ?? root)/\(Project.folder)/.env"
  }

  /// The folder of the project's notes in this clone: DEV_FLOW_VAULT in the vault file, a whole path from / or ~/.
  /// A leading ~/ reads from HOME. Nil when it gives none
  public var vault: String? {
    let folder = Self.setting("DEV_FLOW_VAULT", in: vaultFile).flatMap {
      $0.hasPrefix("/") || $0.hasPrefix("~/") ? $0 : nil
    }
    return folder.map { $0.hasPrefix("~/") ? "\(home)\($0.dropFirst())" : $0 }
  }

  /// Why no vault is found, with the line that sets it and where it goes. Read only when vault is nil
  public var vaultUnset: String {
    "No vault is set for this clone: write DEV_FLOW_VAULT=<the folder of the project's notes, from / or ~/> in \(vaultFile), which git ignores"
  }

  /// DEBUG=1: verbose output
  public var debug: Bool {
    environment["DEBUG"] == "1"
  }

  /// DEV_FLOW_PATH: a folder of the framework's sources a project's bootstrap builds its thin package against
  /// instead of the pinned tag, to try a change before it's tagged. Nothing about it is committed. Never read in the
  /// framework's own checkout, whose install, doctor and setup check read its own sources
  public var frameworkOverride: String? {
    if isFramework {
      nil
    } else {
      environment["DEV_FLOW_PATH"].flatMap { $0.isEmpty ? nil : absolute($0) }
    }
  }

  /// The link `dev install` writes to the framework's files this checkout runs on, which git ignores
  public var frameworkLink: String {
    "\(root)/\(Project.folder)/framework"
  }

  /// The pinned framework's checkout, which resolving the thin package makes, under the package's name
  public var frameworkCheckout: String {
    "\(root)/Scripts/Tool/.build/checkouts/\(Framework.name)"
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

  /// The file this computer keeps dev-flow-work's own settings in, outside any project, as git keeps its global config
  public var settingsFile: String {
    "\(home)/.config/dev-flow/settings"
  }

  /// The Scripts folder the bootstrap named in DEV_FLOW_SCRIPTS, or Scripts under the current folder, and the root
  /// DEV_FLOW_ROOT names when it's set, as the git hooks set it for the main checkout's tool, or the Scripts folder's
  /// parent. Never PROJECT_ROOT, which another tool, such as direnv, may export for its own use
  public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment)
    -> Context
  {
    let current = FileManager.default.currentDirectoryPath
    let scripts = environment["DEV_FLOW_SCRIPTS"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(current)/Scripts"
    let root =
      environment["DEV_FLOW_ROOT"].flatMap { $0.isEmpty ? nil : $0 } ?? (scripts as NSString).deletingLastPathComponent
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

  // MARK: Internal

  /// dev-flow-work's own vault folder on this computer, where a run's review logs the framework's findings from any
  /// project: DEV_FLOW_FRAMEWORK_VAULT in the settings file, a whole path from / or ~/, ~/ read from HOME. Nil when it
  /// names none. The same line in the clone's .dev/.env wins whatever its value, an empty one included, so a clone
  /// that names its own folder never logs in the computer's
  var frameworkVault: String? {
    Self.setting("DEV_FLOW_FRAMEWORK_VAULT", in: frameworkVaultFile).flatMap { folder in
      folder.hasPrefix("~/") ? "\(home)\(folder.dropFirst())" : folder.hasPrefix("/") ? folder : nil
    }
  }

  /// The file frameworkVault reads: the clone's .dev/.env when it has the line, the settings file otherwise
  var frameworkVaultFile: String {
    if Self.setting("DEV_FLOW_FRAMEWORK_VAULT", in: vaultFile) == nil {
      settingsFile
    } else {
      vaultFile
    }
  }

  /// Why no dev-flow-work vault is found, with the line that sets it and the file it's read from. Read only when
  /// frameworkVault is nil
  var frameworkVaultUnset: String {
    let line = "DEV_FLOW_FRAMEWORK_VAULT=<the folder of dev-flow-work's notes, from / or ~/>"
    return frameworkVaultFile == vaultFile
      ? "DEV_FLOW_FRAMEWORK_VAULT in \(vaultFile) names no folder, and wins over \(settingsFile), so a run's review logs dev-flow-work's findings in the project's backlog: write \(line) there, or remove the line"
      : "No dev-flow-work vault is set for this computer, so a run's review logs dev-flow-work's findings in the project's backlog: write \(line) in \(settingsFile)"
  }

  /// A line of this clone's .dev/.env, the vault's file, or nil when it's missing or empty: how this computer
  /// runs a family's models, for one (Agents)
  func setting(_ name: String) -> String? {
    Self.setting(name, in: vaultFile).flatMap { $0.isEmpty ? nil : $0 }
  }

  // MARK: Private

  /// The last value a file of NAME=value lines gives the name, as the shell reads one, export NAME=value too, with an
  /// inline comment, the spaces around it and one matching pair of outer quotes dropped, so a command keeps its own
  /// quoting. Other lines, comments among them, don't name it. Nil when the file is missing or never names it
  private static func setting(_ name: String, in file: String) -> String? {
    let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    return text.components(separatedBy: .newlines)
      .compactMap { line in
        let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).replacing(/^export\s+/, with: "") == name
        else {
          return nil
        }

        // A comment starts at a # after a space, outside quotes
        let raw = parts[1]
        var quote: Character?
        let comment = raw.indices.first { position in
          if let open = quote {
            quote = raw[position] == open ? nil : open
            return false
          }
          quote = "\"'".contains(raw[position]) ? raw[position] : nil
          return raw[position] == "#" && position > raw.startIndex && raw[raw.index(before: position)].isWhitespace
        }
        let value = raw[..<(comment ?? raw.endIndex)].trimmingCharacters(in: .whitespaces)
        if value.count > 1, let quote = value.first, "\"'".contains(quote), value.last == quote {
          return String(value.dropFirst().dropLast())
        }
        return value
      }
      .last
  }
}
