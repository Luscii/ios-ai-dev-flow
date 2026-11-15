import Foundation
import TaskEngine

/// The project a checkout belongs to, from `.dev/config.json`: the names its app goes by (the workspace or the
/// Xcode project, the default scheme, the process, the simulators), the scheme and configuration its builds use,
/// its bundle identifiers, its platforms, the prefix of the variables its app reads at launch, its development
/// flags, what its size count leaves out and counts, which files its worktrees need, and where its Kit layer rules
/// are. The one thing that differs between the repositories sharing the tool. A key the file leaves out takes the
/// default below, and a checkout with no file is a plain Swift project.
public struct Project: Sendable {
  // MARK: Lifecycle

  public init(json: JSON) {
    let project = json["project"]
    name = project["name"].string ?? "App"
    bundleID = project["bundleID"].string ?? "com.example.app"
    appScheme = project["scheme"].string ?? name
    configuration = project["configuration"].string ?? "Debug"
    testScheme = project["testScheme"].string ?? appScheme
    uiTestScheme = project["uiTestScheme"].string.flatMap { $0.isEmpty ? nil : $0 }
    watchUITestScheme = project["watchUITestScheme"].string.flatMap { $0.isEmpty ? nil : $0 }
    devBundleID = project["devBundleID"].string ?? bundleID
    let listed = Set(project["platforms"].elements.compactMap(\.string))
    platforms = listed.isEmpty ? ["ios"] : listed
    environmentPrefix = project["environmentPrefix"].string ?? "APP"
    vault = project["vault"].string
    skills = project["skills"].elements.compactMap(\.string)
    let size = json["size"]
    sizeTarget = size["target"].int ?? 300
    sizeLimit = size["limit"].int ?? 500
    uncounted = size["uncounted"].elements.compactMap(\.string)
    uncountedPatterns = size["uncounted"].elements.compactMap { $0["pattern"].string }
    tests = size["tests"].string
    counted = size["counted"].string
    snapshots = size["snapshots"].string
    sizeCommand = size["command"].string.flatMap { $0.isEmpty ? nil : $0 }
    let pr = json["pr"]
    prDraft = pr["draft"].bool ?? false
    prTitle = pr["title"].string.flatMap { $0.isEmpty ? nil : $0 }
    prViewed = pr["viewed"].bool ?? true
    prLocalReport = pr["report"].string == "local"
    prAttribution = pr["attribution"].elements.compactMap(\.string)
    prNoTrace = pr["noTrace"].bool ?? false
    let install = json["install"]
    installPrivate = install["private"].bool ?? false
    installHooks = install["hooks"].string.flatMap { $0.isEmpty ? nil : $0 }
    installSkipSkills = install["skipSkills"].elements.compactMap(\.string)
    worktreeGenerate = json["worktree"]["generate"].string.flatMap { $0.isEmpty ? nil : $0 }
    flagType = json["flags"]["type"].string.flatMap { $0.isEmpty ? nil : $0 }
    flagGate = json["flags"]["gate"].string.flatMap { $0.isEmpty ? nil : $0 }
    syncPaths = json["sync"].elements.compactMap(\.string)
    kitRules = json["kitDependencies"].string ?? ".dev/kit-dependencies.txt"
  }

  // MARK: Public

  /// Where a checkout keeps its config, and the tool its tasks and review material
  public static let folder = ".dev"
  public static let configFile = "\(folder)/config.json"

  /// The app's name, which names the workspace or the Xcode project, the default scheme, the process and the
  /// simulators
  public let name: String
  /// The Prod bundle identifier
  public let bundleID: String
  /// project.scheme, the scheme the app builds with: the app's name by default, as Xcode names a new app's
  public let appScheme: String
  /// project.configuration, every build's and test run's: Debug by default, Xcode's for Run and Test
  public let configuration: String
  /// project.testScheme, the scheme tests run with: the app's scheme by default, whose test action holds its tests
  public let testScheme: String
  /// project.uiTestScheme, the scheme of the app's UI tests, which test.sh --ui runs: none by default
  public let uiTestScheme: String?
  /// project.watchUITestScheme, the scheme of the Watch app's UI tests, which test.sh --ui runs after the app's
  public let watchUITestScheme: String?
  /// project.devBundleID, the bundle identifier of the app the scripts build: the Prod one by default
  public let devBundleID: String
  /// ios, macos, watchos
  public let platforms: Set<String>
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
  /// The patterns of size.uncounted's {"pattern": …} entries, over the paths from the root as tests is, whose
  /// matches the size count leaves out too, such as any Kit's copy of one template
  public let uncountedPatterns: [String]
  /// A pattern over the paths of tests, or of helpers only tests use, beyond Tests, tests and KitTests folders
  public let tests: String?
  /// A pattern over the paths that count whatever their kind, such as the prompts a package ships with
  public let counted: String?
  /// A pattern over the frozen model snapshots a schema migration keeps, which the size count leaves out
  public let snapshots: String?
  /// size.command, a command run from the root that prints the size's count, in place of the rules above: none
  /// unless the config gives one (Docs/fork-options.md, as for the pr keys below)
  public let sizeCommand: String?
  /// pr.draft: publish opens a PR as a draft. False unless the config says
  public let prDraft: Bool
  /// pr.title, a pattern a PR's title matches, in place of the rule against a type prefix
  public let prTitle: String?
  /// pr.viewed: publish ticks the files the size leaves out as viewed. True unless the config says false
  public let prViewed: Bool
  /// pr.report is "local": the local review's report stays off the PR, in .dev/review/<PR>/ and the ticket's note
  public let prLocalReport: Bool
  /// pr.attribution, the patterns publish refuses in a branch's commit messages and a PR's body, ignoring case
  public let prAttribution: [String]
  /// pr.noTrace: the agents' hook denies marking a PR ready, commenting, reviewing, and any gh api call but a
  /// plain read. False unless the config says
  public let prNoTrace: Bool
  /// install.private: install writes no file git tracks and keeps what it writes out of git status, read from
  /// the main checkout's config. False unless the config says (Docs/fork-options.md, as for the next three)
  public let installPrivate: Bool
  /// install.hooks, the folder of the project's own git hooks, from the root, which install chains after dev-flow's
  public let installHooks: String?
  /// install.skipSkills, the skills of the configured sets install doesn't link, which the project's own replace
  public let installSkipSkills: [String]
  /// worktree.generate, the command wt.sh new runs in a new worktree in place of Scripts/generate.sh --auto
  public let worktreeGenerate: String?
  /// flags.type, the enum whose cases are the development flags: without it there are none
  public let flagType: String?
  /// flags.gate, the call a gate reads a development flag with, as a changed line writes it
  public let flagGate: String?
  /// The files git doesn't track that every worktree needs, relative to the main checkout, globs allowed, none
  /// unless the config lists them
  public let syncPaths: [String]
  /// The Kit layer rules, relative to the root
  public let kitRules: String

  public var workspace: String {
    "\(name).xcworkspace"
  }

  public var xcodeproj: String {
    "\(name).xcodeproj"
  }

  public var testSimulator: String {
    "\(name) Tests"
  }

  /// An app for the Mac and not the iPhone, which the scripts build, test, run and analyze on the Mac by default
  public var isMacOnly: Bool {
    platforms.contains("macos") && platforms.contains("ios") == false
  }

  /// The project of a checkout, from its config, or the defaults when it has none
  public static func load(root: String) -> Project {
    let file = URL(fileURLWithPath: "\(root)/\(configFile)")
    return Project(json: (try? JSON.read(file: file)) ?? .null)
  }

  // MARK: Internal

  /// The build names by their keys under project, as config.sh prints them
  var buildNames: [String: String] {
    ["scheme": appScheme, "configuration": configuration, "testScheme": testScheme, "devBundleID": devBundleID]
  }
}
