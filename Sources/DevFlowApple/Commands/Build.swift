import DevFlow
import Foundation

/// build.sh: the app, for the simulator or a device
public enum BuildCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if arguments.contains("--products") {
      guard arguments == ["--products"] else {
        throw Failure("--products prints a folder and takes no other option")
      }

      try printProducts(ctx)
      return
    }
    var kits: [String] = []
    var configuration: String?
    var others: [String] = []
    var rest = arguments[...]
    while let argument = rest.popFirst() {
      guard argument == "--kit" || argument == "--configuration" else {
        others.append(argument)
        continue
      }
      guard let value = rest.popFirst(), value.isEmpty == false, value.hasPrefix("-") == false else {
        throw Failure(
          argument == "--kit" ? "--kit needs a Kit's folder: --kit <Kit>" : "--configuration needs one, such as Release"
        )
      }

      if argument == "--kit" {
        kits.append(value)
      } else {
        configuration = value
      }
    }
    if kits.isEmpty == false {
      let options = others + (configuration.map { ["--configuration", $0] } ?? [])
      guard options.isEmpty else {
        throw Failure("--kit builds a Kit alone, with no destination: \(options.joined(separator: " "))")
      }

      try buildKits(kits, ctx)
      return
    }
    let target = try Simulators.Target.parse(others, script: "dev build", usage: usage, ctx)

    let destination = try Simulators.destination(
      useDevice: target.useDevice, deviceID: target.deviceID, simulator: target.simulator, useMac: target.useMac, ctx,
    )
    Log.info("Destination: \(destination)")
    try GenerateCommand.run(["--auto"], ctx: ctx)
    try ctx.requireXcodeTool("xcodebuild")
    try Xcode.requireContainer(ctx)
    try Xcode.requireScheme(Xcode.appScheme(ctx), ctx)
    guard let configuration else {
      // Into its SDK's gate folder, so one destination's failed build never deletes another's verified one
      let sdk = target.useMac ? "macosx" : target.useDevice ? "iphoneos" : "iphonesimulator"
      try Xcode.gateBuild(
        scheme: Xcode.appScheme(ctx), configuration: ctx.project.configuration, destination: destination,
        folder: Xcode.gateFolder(ctx, sdk: sdk), ctx,
      )
      return
    }

    // Another configuration builds apart, so the gate's build, the one run.sh installs, stays as it was
    let folder = Xcode.configurationsFolder(ctx)
    try Xcode.gateBuild(
      scheme: Xcode.appScheme(ctx), configuration: configuration, destination: destination, folder: folder, ctx,
    )
    Log.info("Built \(configuration) into \(folder), apart from the build dev run installs and --products prints")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev build [OPTIONS]

    Build the app for the iOS Simulator, a real device, or the Mac: project.scheme in .dev/config.json (the
    app's name by default), in project.configuration (Debug by default). Any warning the build leaves fails it.
    A build for a destination other than the app's default, such as a device's, goes into a folder of its own
    beside the build gate's, so one that fails leaves the default destination's build verified.
    --kit <Kit> builds that Kit alone with swift build, for the iOS Simulator at the Kit's own platforms:
    minimum, as the app's build compiles it, into the Kit's own .build folder: a subagent that edited one
    Kit compiles it there without touching the worktree's DerivedData, so several subagents build their Kits
    at once. It compiles the Kit and the Kits it depends on, runs no test, and removes a Package.resolved it
    made that git doesn't keep; the app, its extensions and the Watch still build with dev build alone.
    --products prints the folder dev build builds the app's products into for its default destination, its
    build gate's Build/Products, and builds nothing.
    --configuration <name> builds the scheme in another configuration of the project's, such as Release,
    for the same destinations, into a DerivedData of its own beside the build gate's, so the build dev run
    installs and --products prints is untouched, whether it passes or fails. Warnings fail it too.

    Options:
      -h, --help               Show this help message
      -d, --device [UUID]      Build for a real device (auto-detect or specify UUID)
      -s, --simulator <name>   Build for a specific simulator
      -m, --mac                Build for the Mac, the default for a Mac-only app
      --configuration <name>   Build in that configuration, such as Release, apart from the gate's build
      --kit <Kit>              Build only that Kit, with swift build (repeatable)
      --products               Print the folder dev build builds the app into, and build nothing

    Environment:
      DEBUG=1                  Enable verbose output

    Examples:
      dev build                              # auto-detect simulator
      dev build --device                     # auto-detect connected device
      dev build --device 00001234-ABCDEF     # specific device
      dev build --simulator "<simulator>"    # specific simulator
      dev build --mac                        # the Mac
      dev build --kit <Kit>                  # that Kit alone, into <Kit>/.build
    """

  /// The build gate's Build/Products, where build.sh builds, alone on stdout for a snippet to read. It fails while
  /// the gate holds no build verified clean: none yet, or one whose marker says it wasn't
  static func printProducts(_ ctx: Context) throws {
    let gate = Xcode.gateFolder(ctx)
    let products = "\(gate)/Build/Products"
    guard ctx.directoryExists(products), ctx.fileExists("\(gate)/\(Xcode.gateMarker)") == false else {
      throw Failure("dev build has no verified build in \(gate) yet: run ./Scripts/dev build")
    }

    Log.write(products)
  }

  /// Each Kit compiled by swift build for the simulator SDK, in its own .build folder, which clean-packages.sh
  /// removes. The manifest compiles for the Mac, so the SDK goes to the build alone, not to xcrun. The triple names
  /// no version, so the Kit compiles at its own platforms: minimum, as xcodebuild compiles it for the app: one the
  /// SDK's version named passed an API newer than that minimum
  static func buildKits(_ kits: [String], _ ctx: Context) throws {
    try ctx.requireXcodeTool("swift")
    let sdk = ctx.capture(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"])
      .stdout
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard sdk.isEmpty == false else {
      throw Failure("No iOS Simulator SDK: xcrun --sdk iphonesimulator --show-sdk-path")
    }

    let arch = ctx.capture(["uname", "-m"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    for kit in kits {
      // A package repository keeps its one package at the root: its name builds that package
      var packagePath = "\(ctx.root)/\(kit)"
      if ctx.fileExists("\(packagePath)/Package.swift") == false, ctx.fileExists("\(ctx.root)/Package.swift"),
        ctx.directoryExists("\(ctx.root)/Sources/\(kit)")
      {
        packagePath = ctx.root
      }
      guard ctx.fileExists("\(packagePath)/Package.swift") else {
        throw Failure("No Kit \(kit): \(ctx.relative("\(ctx.root)/\(kit)/Package.swift")) doesn't exist")
      }

      let start = Date()
      let resolved = ctx.relative("\(packagePath)/Package.resolved")
      let unresolved = ctx.fileExists("\(ctx.root)/\(resolved)") == false
      Log.step("Building \(kit) alone, for the iOS Simulator at its own minimum...")
      let code = ctx.run([
        "swift", "build", "--package-path", packagePath, "--triple", "\(arch)-apple-ios-simulator", "--sdk", sdk,
      ])
      // One it resolved, which git neither tracks nor ignores, would leave the worktree changed for S5
      if unresolved, ctx.paths(["ls-files", "-z", "--others", "--exclude-standard", "--", resolved]).isEmpty == false {
        try? FileManager.default.removeItem(atPath: "\(ctx.root)/\(resolved)")
        Log.info("Removed \(resolved), which the build resolved and git doesn't keep")
      }
      guard code == 0 else {
        throw Failure("\(kit) didn't build", code: code)
      }

      Log.duration("\(kit)", since: start)
    }
    Log.success(
      "\(kits.joined(separator: ", ")) built. Only those Kits compiled: build the app with dev build before pushing"
    )
  }
}
