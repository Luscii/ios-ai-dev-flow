import Foundation
import TaskEngine

/// The project a checkout belongs to, from `.dev/config.json`: the names its app goes by (the workspace or the
/// Xcode project, the default scheme, the built app, the simulators), the scheme and configuration its builds use,
/// its bundle identifiers, its platforms, the prefix of the variables its app reads at launch, its development
/// flags, its PR size target and limit, what it takes for tests, which files its worktrees need, and where its Kit
/// layer rules are. The one thing that differs between the repositories sharing the tool. A key the file leaves out takes the
/// default below, and a checkout with no file is a plain Swift project.
public struct Project: Sendable {
  // MARK: Lifecycle

  public init(json: JSON) {
    let project = json["project"]
    name = project["name"].string ?? "App"
    appName = project["appName"].string.flatMap { $0.isEmpty ? nil : $0 } ?? name
    appFolder = (project["folder"].string ?? "").split(separator: "/").filter { $0 != "." }.joined(separator: "/")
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
    skills = project["skills"].elements.compactMap(\.string)
    sizeTarget = json["size"]["target"].int ?? 600
    sizeLimit = json["size"]["limit"].int ?? 1000
    sizeCommand = json["size"]["command"].string.flatMap { $0.isEmpty ? nil : $0 }
    let pr = json["pr"]
    prDraft = pr["draft"].bool ?? false
    prLocalReport = pr["report"].string == "local"
    prAttribution = pr["attribution"].elements.compactMap(\.string)
    prNoTrace = pr["noTrace"].bool ?? false
    tests = json["tests"].string
    flagType = json["flags"]["type"].string.flatMap { $0.isEmpty ? nil : $0 }
    syncPaths = json["sync"].elements.compactMap(\.string)
    let install = json["install"]
    installPrivate = install["private"].bool ?? false
    installHooks = install["hooks"].string.flatMap { $0.isEmpty ? nil : $0 }
    installSkipSkills = install["skipSkills"].elements.compactMap(\.string)
    worktreeGenerate = json["worktree"]["generate"].string.flatMap { $0.isEmpty ? nil : $0 }
    let types = json["branches"]["types"].elements.compactMap(\.string).filter { $0.isEmpty == false }
    branchTypes = types.isEmpty ? ["feat", "fix", "chore", "refactor", "docs", "test"] : types
    buildWarnings = json["build"]["warnings"].string.flatMap(BuildWarnings.init) ?? .all
    switchDefault = ["on": true, "off": false][json["switch"]["default"].string ?? ""]
    kitRules = json["kitDependencies"].string ?? ".dev/kit-dependencies.txt"
  }

  // MARK: Public

  /// Which of a build's warnings fail it (Docs/options.md)
  public enum BuildWarnings: String, CaseIterable, Sendable {
    /// Any warning
    case all
    /// A warning in a file the branch changed or added
    case changedAndNew = "changed-and-new"
    /// No warning, only errors
    case none
  }

  /// Where a checkout keeps its config, and the tool its tasks and review material
  public static let folder = ".dev"
  public static let configFile = "\(folder)/config.json"
  /// Folders of tests: Tests or tests, or one named like KitTests
  public static let testsFolder = #"/(tests|[A-Za-z]*Tests)/"#

  /// The project's name, which names the workspace or the Xcode project, the default scheme, the build gate's folder
  /// and the simulators
  public let name: String
  /// project.appName, the built app's: its bundle, <appName>.app, and its process. The project's name by default, as
  /// Xcode names a new app's product after its target
  public let appName: String
  /// project.folder, the folder of the workspace, the Xcode project and Tuist's manifests, from the root, or empty
  /// for the root itself
  public let appFolder: String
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
  /// The skill sets to install: process, apple
  public let skills: [String]
  /// size.target, the added lines a ticket is estimated at, at most: 600 by default
  public let sizeTarget: Int
  /// size.limit, the added lines a PR lands at, at most, but on the developer's approval: 1,000 by default
  public let sizeLimit: Int
  /// size.command, a shell command that prints the size's count in place of the built-in one (Docs/options.md, as
  /// for the next four)
  public let sizeCommand: String?
  /// pr.draft: publish.sh opens a PR as a draft, and only the developer marks one ready
  public let prDraft: Bool
  /// pr.report is "local": the local review's report stays off the PR, in .dev/review/<PR>/report.md
  public let prLocalReport: Bool
  /// pr.attribution, patterns publish.sh refuses in the outgoing body and in a commit's message, ignoring case
  public let prAttribution: [String]
  /// pr.noTrace: the agents' hook denies an agent's comment, review, issue and gh api write, read from the main
  /// checkout's config
  public let prNoTrace: Bool
  /// switch.default: whether the flow holds a repository the developer made no choice for, read from the main checkout's
  /// config. Nil unless the config says, which is on
  public let switchDefault: Bool?
  /// tests, a pattern over the paths of tests, or of helpers only tests use, beyond Tests, tests and KitTests
  /// folders
  public let tests: String?
  /// flags.type, the enum whose cases are the development flags: without it there are none
  public let flagType: String?
  /// The files git doesn't track that every worktree needs, relative to the main checkout, globs allowed, none
  /// unless the config lists them
  public let syncPaths: [String]
  /// install.private: install writes no file git tracks and keeps what it writes out of git status, read from the
  /// main checkout's config. False unless the config says (Docs/options.md, as for the next three)
  public let installPrivate: Bool
  /// install.hooks, the folder of the project's own git hooks, from the root, which install chains after the flow's
  public let installHooks: String?
  /// install.skipSkills, the skills of the configured sets install doesn't link, which the project's own replace
  public let installSkipSkills: [String]
  /// worktree.generate, the command wt.sh new runs in a new worktree in place of Scripts/generate.sh --auto
  public let worktreeGenerate: String?
  /// branches.types, the types a branch's name starts with
  public let branchTypes: [String]
  /// build.warnings, which warnings fail a build: any, unless the config gives another rule. A value that is none of
  /// them reads as any too, so a typo never loosens the gate, and doctor reports it
  public let buildWarnings: BuildWarnings
  /// The Kit layer rules, relative to the root
  public let kitRules: String

  public var workspace: String {
    inAppFolder("\(name).xcworkspace")
  }

  public var xcodeproj: String {
    inAppFolder("\(name).xcodeproj")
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

  /// A path in the app's folder, from the root
  public func inAppFolder(_ path: String) -> String {
    if appFolder.isEmpty {
      path
    } else {
      "\(appFolder)/\(path)"
    }
  }

  /// Whether a path from the root is a test, or a helper only tests use: a path in a Tests or tests folder, or in
  /// one named like KitTests, or one the config's tests pattern matches. What S4's gate takes for tests, and what a
  /// recheck's coverage leaves out
  public func isTest(_ path: String) -> Bool {
    ("/" + path).range(of: Self.testsFolder, options: .regularExpression) != nil
      || tests.map { path.range(of: $0, options: .regularExpression) != nil } == true
  }

  // MARK: Internal

  /// The build names by their keys under project, as config.sh prints them
  var buildNames: [String: String] {
    [
      "scheme": appScheme, "configuration": configuration, "testScheme": testScheme, "devBundleID": devBundleID,
      "appName": appName,
    ]
  }
}
