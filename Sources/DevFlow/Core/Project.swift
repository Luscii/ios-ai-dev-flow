import Foundation
import TaskEngine

/// The project a checkout belongs to, from `.dev/config.json`: the names its app goes by (the target, the
/// workspace, the schemes' prefix, the process, the simulators), its bundle identifiers, its platforms, the
/// prefix of the variables its app reads at launch, where its one package is, what its size count leaves out and
/// counts, which files its worktrees need, and where its Kit layer rules are. The one thing that differs between the
/// repositories sharing the tool. A key the file leaves out takes the default below, and a checkout with no
/// file is a plain Swift project.
public struct Project: Sendable {
  // MARK: Lifecycle

  public init(json: JSON) {
    let project = json["project"]
    name = project["name"].string ?? "App"
    bundleID = project["bundleID"].string ?? "com.example.app"
    let listed = Set(project["platforms"].elements.compactMap(\.string))
    platforms = listed.isEmpty ? ["ios"] : listed
    packageAtRoot = project["packageAtRoot"].bool ?? false
    environmentPrefix = project["environmentPrefix"].string ?? "APP"
    vault = project["vault"].string
    skills = project["skills"].elements.compactMap(\.string)
    let size = json["size"]
    sizeTarget = size["target"].int ?? 300
    sizeLimit = size["limit"].int ?? 500
    uncounted = size["uncounted"].elements.compactMap(\.string)
    tests = size["tests"].string
    counted = size["counted"].string
    snapshots = size["snapshots"].string
    let sync = json["sync"].elements.compactMap(\.string)
    syncPaths = sync.isEmpty && json["sync"] == .null ? Self.defaultSync : sync
    kitRules = json["kitDependencies"].string ?? ".dev/kit-dependencies.txt"
  }

  // MARK: Public

  /// Where a checkout keeps its config, and the tool its tasks and review material
  public static let folder = ".dev"
  public static let configFile = "\(folder)/config.json"

  /// The app target's name: also the workspace's, the schemes' prefix, the process name, and the simulator's
  public let name: String
  /// The Prod bundle identifier; Dev builds add ".dev"
  public let bundleID: String
  /// ios, macos, watchos
  public let platforms: Set<String>
  /// A package repository keeps its one package at the root, where an app has its Kits in folders
  public let packageAtRoot: Bool
  /// The prefix of the variables the app reads at launch, as <PREFIX>_DEVELOPMENT_FLAGS
  public let environmentPrefix: String
  /// The product folder in the vault, with the specs, the tickets and the tasks, as configs named it before
  /// 1.6.0: read only as a whole path, when the clone's .dev/.env doesn't set it (Context.vault)
  public let vault: String?
  /// The skill sets to install: process, apple
  public let skills: [String]
  public let sizeTarget: Int
  public let sizeLimit: Int
  /// Path prefixes the size count leaves out beyond the general rules, such as demo fixtures
  public let uncounted: [String]
  /// A pattern over the paths of tests, or of helpers only tests use, beyond Tests, tests and KitTests folders
  public let tests: String?
  /// A pattern over the paths that count whatever their kind, such as the prompts a package ships with
  public let counted: String?
  /// A pattern over the frozen model snapshots a schema migration keeps, which the size count leaves out
  public let snapshots: String?
  /// The files git doesn't track that every worktree needs, relative to the main checkout, globs allowed
  public let syncPaths: [String]
  /// The Kit layer rules, relative to the root
  public let kitRules: String

  public var devBundleID: String { "\(bundleID).dev" }
  public var workspace: String { "\(name).xcworkspace" }
  public var xcodeproj: String { "\(name).xcodeproj" }
  public var appScheme: String { "\(name) Dev" }
  public var testSimulator: String { "\(name) Tests" }
  public var hasWatch: Bool { platforms.contains("watchos") }
  public var hasMac: Bool { platforms.contains("macos") }

  /// The project of a checkout, from its config, or the defaults when it has none
  public static func load(root: String) -> Project {
    let file = URL(fileURLWithPath: "\(root)/\(configFile)")
    return Project(json: (try? JSON.read(file: file)) ?? .null)
  }

  // MARK: Internal

  static let defaultSync = [".env.dev", ".env.prod", ".netrc", ".claude/settings.local.json"]
}
