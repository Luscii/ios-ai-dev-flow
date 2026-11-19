import Foundation
import TaskEngine

/// dev deploy: the project's deploy step (S12), run only as approved.sh's step, on the developer's recorded yes, from
/// the main checkout with no changes, at origin/main's head as fetched, and only for the release whose task's S11
/// validated that commit, where it records the deploy. Neither flow nor task runs it, and install writes no shim for
/// it, so a project keeps its own Scripts/deploy.sh as the step its config names. Tests: Scripts/tests/test-task.sh
/// and Scripts/tests/test-approved.sh.
public enum DeployCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard arguments.count == 2, arguments[0] == "--release" else {
      throw Failure(
        "Give the release whose task validated what ships, and nothing else: dev deploy --release <version>"
      )
    }
    guard ctx.environment[ApprovedCommand.marker]?.isEmpty == false else {
      throw Failure(
        "A deploy is the developer's: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- ./Scripts/dev deploy --release <version>, which records their words before it deploys."
      )
    }

    if let problem = StartGates.releaseProblem(ctx) {
      throw Failure(problem)
    }
    if ctx.isDirty {
      throw Failure(
        "The main checkout has changes no commit holds, which a deploy would ship with the release: remove them"
      )
    }

    let config: JSON
    do {
      config = try JSON.read(file: URL(fileURLWithPath: "\(ctx.root)/\(Project.configFile)"))
    } catch {
      throw Failure("\(Project.configFile) can't be read: \(error)")
    }
    let entry = Steps.entry("deploy", in: config)
    guard case .command(let command) = entry else {
      if case .skipped(let reason) = entry {
        throw Failure("This project skips deploy: \(reason)")
      }
      throw Failure(Steps.fix("deploy", entry))
    }

    let commit = ctx.headCommit ?? ""
    try Task.current(release: arguments[1], ctx).update { try $0.deploy(command: command, commit: commit) }
    Log.step("deploy: \(command), from \(ctx.root) at \(commit.prefix(7))")
    // The step owns the terminal, as a deploy asks for a login or shows its progress
    let code = Shell.exec(["bash", "-c", "cd \"$0\" && \(command)", ctx.root], environment: ctx.environment)
    throw Failure("deploy couldn't start (\(code))")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev deploy --release <version>

    Runs the project's deploy step, steps.deploy in .dev/config.json, only as dev approved's step, on the
    developer's yes: dev approved --reason "<the developer's words>" -- ./Scripts/dev deploy --release <version>.
    It runs in the main checkout, with no changes, at origin/main's head, and only when that's the commit the
    release's S11 validated. It records the deploy on the release's task, and sets its S12 active.
    """
}
