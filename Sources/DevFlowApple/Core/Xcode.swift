import DevFlow
import Foundation

/// The workspace, its schemes, xcodebuild, and the build products in DerivedData
public enum Xcode {
  // MARK: Public

  public static let configuration = "Dev-Debug"

  public static func workspace(_ ctx: Context) -> String {
    ctx.project.workspace
  }

  public static func appScheme(_ ctx: Context) -> String {
    ctx.project.appScheme
  }

  public static func checkWorkspace(_ ctx: Context) -> Bool {
    let workspace = workspace(ctx)
    guard ctx.directoryExists("\(ctx.root)/\(workspace)") else {
      Log.warning("Workspace not found: \(workspace)")
      Log.info("Run './Scripts/generate.sh' to generate the workspace")
      return false
    }

    Log.debug("Found workspace: \(workspace)")
    return true
  }

  public static func requireWorkspace(_ ctx: Context) throws {
    if checkWorkspace(ctx) == false {
      throw Exit(1)
    }
  }

  public static func checkScheme(_ scheme: String, _ ctx: Context) -> Bool {
    let lines = listing(ctx)
    guard lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == scheme }) else {
      Log.error("Scheme '\(scheme)' not found in workspace")
      Log.info("Available schemes:")
      var inSchemes = false
      for line in lines {
        if line.contains("Schemes:") {
          inSchemes = true
          continue
        }
        if inSchemes {
          if line.isEmpty {
            break
          }
          Log.write("  \(line)")
        }
      }
      return false
    }

    Log.debug("Found scheme: \(scheme)")
    return true
  }

  public static func requireScheme(_ scheme: String, _ ctx: Context) throws {
    if checkScheme(scheme, ctx) == false {
      throw Exit(1)
    }
  }

  /// run_xcodebuild: builds the scheme, through xcbeautify when it's installed, and fails with xcodebuild's code, or
  /// on any warning the build leaves, since this project builds with none
  public static func build(scheme: String, configuration: String, destination: String, _ ctx: Context) throws {
    Log.step("Building \(scheme) (\(configuration))...")
    let start = Date()
    let results = "\(NSTemporaryDirectory())dev-flow-build-\(UUID().uuidString).xcresult"
    defer { try? FileManager.default.removeItem(atPath: results) }
    let arguments = [
      "xcodebuild", "-workspace", workspace(ctx), "-scheme", scheme, "-configuration", configuration, "-destination",
      destination, "-resultBundlePath", results, "build",
    ]
    let code: Int32
    if ctx.which("xcbeautify") != nil {
      code = Shell.pipeline(arguments, ["xcbeautify"], environment: ctx.environment)
    } else {
      Log.warning("xcbeautify not found, output will be verbose")
      code = ctx.run(arguments)
    }
    Log.duration("Build", since: start)
    switch code {
    case 0:
      guard let found = warnings(inResults: results, ctx) else {
        Log.error("Build failed: its result bundle's warnings couldn't be read, so none can be ruled out")
        throw Exit(1)
      }
      guard found.isEmpty else {
        Log.error("Build failed: \(found.count) warning(s), and this project builds with none")
        found.forEach { Log.write("  \($0)") }
        throw Exit(1)
      }

      Log.success("Build successful")

    case 65:
      Log.error("Build failed (compilation errors)")

    case 70:
      Log.error("Build failed (internal error)")

    default:
      Log.error("Build failed (exit code: \(code))")
    }
    if code != 0 {
      throw Exit(code)
    }
  }

  /// Xcode's DerivedData folder for this checkout's workspace: the main checkout and each worktree get their own
  /// <project>-<hash> folder, whose info.plist names the workspace it belongs to
  public static func derivedDataDirectory(_ ctx: Context, quiet: Bool = false) -> String? {
    let workspacePath = "\(ctx.root)/\(workspace(ctx))"
    let derivedData = "\(ctx.home)/Library/Developer/Xcode/DerivedData"
    let folders = ((try? FileManager.default.contentsOfDirectory(atPath: derivedData)) ?? [])
      .filter { $0.hasPrefix("\(ctx.project.name)-") }
      .sorted()
    for folder in folders {
      let directory = "\(derivedData)/\(folder)"
      if let data = FileManager.default.contents(atPath: "\(directory)/info.plist"),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        plist["WorkspacePath"] as? String == workspacePath
      {
        return directory
      }
    }
    if quiet == false {
      Log.error("No DerivedData folder for \(workspacePath)")
      Log.info("Build this checkout first: ./Scripts/build.sh", to: .stderr)
    }
    return nil
  }

  /// The app this checkout built, in its DerivedData folder
  public static func app(
    named name: String, configuration: String = configuration, sdk: String = "iphonesimulator", _ ctx: Context,
  )
    -> String?
  {
    guard let derivedData = derivedDataDirectory(ctx) else {
      return nil
    }

    let products = sdk == "macosx" ? configuration : "\(configuration)-\(sdk)"
    let path = "\(derivedData)/Build/Products/\(products)/\(name).app"
    guard ctx.directoryExists(path) else {
      Log.error("App '\(name).app' not found in \(derivedData) (config=\(configuration), sdk=\(sdk))")
      Log.info("Make sure the build completed successfully", to: .stderr)
      return nil
    }

    Log.debug("Found app: \(path)", to: .stderr)
    return path
  }

  /// The app's bundle identifier, from its Info.plist, with a warning when it isn't the one expected
  public static func bundleIdentifier(of appPath: String, expected: String) -> String? {
    Log.step("Reading bundle identifier...", to: .stderr)
    guard let data = FileManager.default.contents(atPath: "\(appPath)/Info.plist"),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let identifier = plist["CFBundleIdentifier"] as? String, identifier.isEmpty == false
    else {
      Log.error("Could not read bundle identifier from \(appPath)/Info.plist")
      return nil
    }

    if expected.isEmpty == false, identifier != expected {
      Log.warning("Bundle ID mismatch: using \(identifier) instead of \(expected)", to: .stderr)
    }
    Log.info("Bundle ID: \(identifier)", to: .stderr)
    return identifier
  }

  // MARK: Internal

  /// The listing of the workspace's schemes, read whole
  static func listing(_ ctx: Context) -> [String] {
    ctx.capture(["xcodebuild", "-workspace", workspace(ctx), "-list"], errorOutput: .discard).lines
  }

  /// The warnings a build's result bundle holds, as Xcode's Issue Navigator lists them: each with its file and line,
  /// relative to the checkout. Nil when the bundle can't be read
  static func warnings(inResults path: String, _ ctx: Context) -> [String]? {
    let output = ctx.capture(["xcrun", "xcresulttool", "get", "build-results", "--path", path], errorOutput: .discard)
    guard output.succeeded, let data = output.stdout.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let warnings = root["warnings"] as? [[String: Any]]
    else {
      return nil
    }

    return warnings.map { warning in
      let message = warning["message"] as? String ?? ""
      guard let url = (warning["sourceURL"] as? String).flatMap(URLComponents.init(string:)) else {
        return message
      }

      let file = url.path.hasPrefix("\(ctx.root)/") ? String(url.path.dropFirst(ctx.root.count + 1)) : url.path
      // Xcode counts lines from 0
      let line =
        url.fragment?
        .split(separator: "&")
        .first { $0.hasPrefix("StartingLineNumber=") }
        .flatMap { Int($0.dropFirst("StartingLineNumber=".count)) }
        .map { ":\($0 + 1)" } ?? ""
      return "\(file)\(line): \(message)"
    }
  }
}
