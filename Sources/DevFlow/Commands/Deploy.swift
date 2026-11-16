import Foundation
import TaskEngine

/// dev deploy: the project's deploy step (S12), run only when the developer asks. Neither flow nor task runs it, and
/// install writes no shim for it: Scripts/deploy.sh is the project's own implementation, by convention.
/// Tests: Scripts/tests/test-task.sh.
public enum DeployCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    if let extra = arguments.first {
      throw Failure("Unknown option: \(extra)")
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

    Runs the project's deploy step (steps.deploy, or Scripts/deploy.sh), only when the developer asks for a deploy.
    """
}
