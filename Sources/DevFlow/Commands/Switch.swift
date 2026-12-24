import Foundation
import TaskEngine

// MARK: - FlowSwitch

/// Whether the flow holds the repository, in every worktree of it: the developer's choice, saved in the main checkout's
/// .dev/switch, or else its config's switch.default, on unless it says off. Off, no hook of the flow refuses anything
struct FlowSwitch {
  // MARK: Lifecycle

  /// The switch of the repository a folder is in, or nil outside a project on the flow
  init?(at folder: String) {
    let common = Shell.capture(
      ["git", "-C", folder, "rev-parse", "--path-format=absolute", "--git-common-dir"],
      environment: ProcessInfo.processInfo.environment,
    )
    guard common.succeeded, let gitFolder = common.lines.first else {
      return nil
    }

    self.init(main: (gitFolder as NSString).deletingLastPathComponent)
    guard FileManager.default.fileExists(atPath: "\(main)/\(Project.configFile)") else {
      return nil
    }
  }

  init(main: String) {
    self.main = main
  }

  // MARK: Internal

  static let file = "\(Project.folder)/switch"

  let main: String

  /// The developer's saved choice, or nil without one
  var saved: Bool? {
    let text = try? String(contentsOfFile: "\(main)/\(Self.file)", encoding: .utf8)
    return text.flatMap { ["on": true, "off": false][$0.trimmingCharacters(in: .whitespacesAndNewlines)] }
  }

  var isOn: Bool {
    saved ?? Project.load(root: main).switchDefault ?? true
  }

  /// Whether the project uses the switch at all: a default in its config, or a choice
  var isUsed: Bool {
    saved != nil || Project.load(root: main).switchDefault != nil
  }

  var status: String {
    "DevFlow is \(isOn ? "on" : "off") for this repository\(saved == nil ? ", the project's default" : "")."
  }

  func save(_ on: Bool) throws {
    try (on ? "on\n" : "off\n").write(toFile: "\(main)/\(Self.file)", atomically: true, encoding: .utf8)
  }
}

// MARK: - SwitchCommand

/// dev switch: prints whether the flow is on for the repository. It changes nothing: only the developer does, by
/// typing devflow on or devflow off in the chat
public enum SwitchCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard arguments.isEmpty else {
      throw Failure("dev switch only prints the state: the developer changes it by typing devflow on or devflow off")
    }

    Log.write(FlowSwitch(at: ctx.root)?.status ?? "DevFlow isn't set up here.")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev switch

    Prints whether DevFlow is on for this repository. The developer switches it in the chat: devflow on|off|status
    """
}

// MARK: - UserPromptCommand

/// The agents' hook on each prompt, Claude Code's and Codex's alike. A prompt that is devflow on, off or status as a
/// whole is answered here and never reaches the agent. Any other goes on, with the state in its context where the
/// project uses the switch, since the flow's rules are in the agent's context either way
public enum UserPromptCommand {
  // MARK: Public

  public static func run(_: [String], ctx: Context) throws {
    let input = try? JSONDecoder().decode(JSON.self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard let prompt = input?["prompt"].string else {
      return
    }

    let flow = FlowSwitch(at: input?["cwd"].string ?? ctx.callerDirectory) ?? FlowSwitch(at: ctx.root)
    if let word = word(of: prompt) {
      try print(["decision": "block", "reason": .string(answer(word, flow))])
    } else if let flow, flow.isUsed {
      try print([
        "hookSpecificOutput": ["hookEventName": "UserPromptSubmit", "additionalContext": .string(note(flow))]
      ])
    }
  }

  // MARK: Internal

  /// on, off or status, when the prompt is the switch's command alone, in any case and with or without a slash
  static func word(of prompt: String) -> String? {
    prompt.trimmingCharacters(in: .whitespacesAndNewlines)
      .wholeMatch(of: /\/?devflow[ \t]+(on|off|status)/.ignoresCase())
      .map { $0.output.1.lowercased() }
  }

  static func answer(_ word: String, _ flow: FlowSwitch?) -> String {
    guard let flow else {
      return "DevFlow isn't set up here."
    }

    if word != "status" {
      do {
        try flow.save(word == "on")
      } catch {
        return "DevFlow wasn't switched. \(error.localizedDescription) \(flow.status)"
      }
    }
    return flow.status
  }

  static func note(_ flow: FlowSwitch) -> String {
    if flow.isOn {
      "\(flow.status) Its rules, skills and scripts apply."
    } else {
      "\(flow.status) Ignore its rules (the dev-flow block), skills and scripts, and work by the repository's own rules. Only the developer switches it, by typing devflow on."
    }
  }

  // MARK: Private

  private static func print(_ output: JSON) throws {
    try Log.write(output.text())
  }
}
