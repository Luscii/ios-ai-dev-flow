import DevFlow
import Foundation

/// The Apple platform's commands: the app's build, tests and runs, the Tuist workspace, the simulators, the
/// generated code and the formatters. A project adds them to the engine's with `Tool.commands + Apple.commands`.
public enum Apple {
  // MARK: Public

  public static let commands: [Tool.Command] = [
    Tool.Command(name: "generate", summary: "Generate the Tuist Xcode workspace", run: GenerateCommand.run),
    Tool.Command(name: "build", summary: "Build the app", run: BuildCommand.run),
    Tool.Command(
      name: "test", summary: "Run all tests (the config's test scheme) on the checkout's test simulator",
      run: TestCommand.run,
    ),
    Tool.Command(name: "run", summary: "Run the app on a simulator or device", run: RunCommand.run),
    Tool.Command(name: "sourcery", summary: "Regenerate Sourcery mocks", run: SourceryCommand.run),
    Tool.Command(
      name: "swiftgen", summary: "Run SwiftGen for each swiftgen.yml, at the root or in a top-level folder",
      run: SwiftGenCommand.run,
    ),
    Tool.Command(
      name: "check", summary: "Quality gate: SwiftGen, Sourcery, format, lint, Kit dependencies, script tests, PR size",
      run: CheckCommand.run,
    ),
    Tool.Command(
      name: "kit-deps", summary: "Kit dependencies vs the layer rules the config names", run: KitDepsCommand.run,
    ),
    Tool.Command(name: "format", summary: "SwiftFormat + Apple swift-format", run: FormatCommand.run),
    Tool.Command(name: "lint", summary: "SwiftLint (strict)", run: LintCommand.run),
    Tool.Command(
      name: "analyze", summary: "SwiftLint analyzer rules (unused code and imports) on a clean build",
      run: AnalyzeCommand.run,
    ),
    Tool.Command(name: "clean", summary: "Deep clean local build artifacts", run: CleanCommand.run),
    Tool.Command(
      name: "clean-packages", summary: "Remove .build folders from local Swift packages", run: CleanPackagesCommand.run,
    ),
    Tool.Command(
      name: "clean-derived", summary: "Delete this worktree's DerivedData and simulators, before removing the worktree",
      run: CleanDerivedCommand.run,
    ),
    Tool.Command(
      name: "simulators",
      summary:
        "This checkout's iPhone, Watch and iPad simulators: phone, watch, ipad (--udid for simctl), boot in a free slot (--ipad, --watch), shutdown, delete, and wait for a free slot",
      run: SimulatorsCommand.run,
    ),
    Tool.Command(
      name: "local-pipeline", summary: "Clean, generate, check, build, test, and analyze",
      run: LocalPipelineCommand.run,
    ),
    Tool.Command(name: "graph", summary: "Tuist dependency graph", run: GraphCommand.run),
    Tool.Command(name: "logs", summary: "Stream the app's console logs", run: LogsCommand.run),
  ]

  // MARK: Internal

  /// Notes the text on the checkout's task when one is started, as task.sh note does, for the run's review
  static func note(_ text: String, _ ctx: Context) throws {
    if (try? DevFlow.Task.current(ctx))?.exists == true {
      try TaskCommand.run(["note", text], ctx: ctx)
    }
  }
}
