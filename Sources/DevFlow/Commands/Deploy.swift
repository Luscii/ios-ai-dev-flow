import Foundation
import TaskEngine

/// dev deploy: the project's deploy step (S12), run only as approved.sh's step, on the developer's recorded yes.
/// Neither flow nor task runs it, and install writes no shim for it: Scripts/deploy.sh is the project's own
/// implementation, by convention. Tests: Scripts/tests/test-task.sh and Scripts/tests/test-approved.sh.
public enum DeployCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if let extra = arguments.first {
      throw Failure("Unknown option: \(extra)")
    }
    guard ctx.environment[ApprovedCommand.marker]?.isEmpty == false else {
      throw Failure(
        "A deploy is the developer's: ask them, and on their yes run ./Scripts/approved.sh --reason \"<their words>\" -- ./Scripts/dev deploy, which records their words before it deploys."
      )
    }

    let config: JSON
    do {
      config = try JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
    } catch {
      throw Failure("\(Project.configFile) can't be read: \(error)")
    }
    let resolution = Steps.resolve("deploy", config: config, ctx: ctx)
    guard case .command(let command, let source) = resolution else {
      if case .skipped(let reason) = resolution {
        throw Failure("This project skips deploy: \(reason)")
      }
      throw Failure(Steps.fix("deploy", resolution))
    }

    Log.step("deploy: \(command) (\(source)), from \(ctx.root)")
    // The step owns the terminal, as a deploy asks for a login or shows its progress
    let code = Shell.exec(["bash", "-c", "cd \"$0\" && \(command)", ctx.root], environment: ctx.environment)
    throw Failure("deploy couldn't start (\(code))")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev deploy

    Runs the project's deploy step (steps.deploy, or Scripts/deploy.sh), only as approved.sh's step, on the
    developer's yes: approved.sh --reason "<the developer's words>" -- ./Scripts/dev deploy
    """
}
