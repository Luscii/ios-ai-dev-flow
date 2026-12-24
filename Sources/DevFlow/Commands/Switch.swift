import Foundation
import TaskEngine

// MARK: - FlowSwitch

/// Whether the flow holds a branch: the developer's choice for it, saved in the main checkout's .dev/switch/, or else
/// the main checkout's config's switch.default, on unless it says off. Off, no hook of the flow refuses anything there
struct FlowSwitch {
  // MARK: Lifecycle

  /// The switch of the branch a folder's checkout is on, or nil outside a checkout of a project on the flow
  init?(at folder: String) {
    guard let common = Self.git(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: folder) else {
      return nil
    }

    let main = (common as NSString).deletingLastPathComponent
    guard FileManager.default.fileExists(atPath: "\(main)/\(Project.configFile)") else {
      return nil
    }

    self.init(main: main, branch: Self.git(["branch", "--show-current"], in: folder))
  }

  init(main: String, branch: String?) {
    self.main = main
    self.branch = branch
  }

  // MARK: Internal

  /// The folder of the saved choices, a file for each branch
  static let folder = "\(Project.folder)/switch"

  let main: String
  /// The branch, or nil on a detached HEAD, which holds no choice of its own
  let branch: String?

  /// The developer's saved choice for the branch, or nil without one
  var saved: Bool? {
    guard let text = file.flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }) else {
      return nil
    }

    return ["on": true, "off": false][text.trimmingCharacters(in: .whitespacesAndNewlines)]
  }

  var isOn: Bool {
    saved ?? Project.load(root: main).switchDefault ?? true
  }

  /// Whether the project uses the switch at all: a default in its config, or a choice for the branch
  var isUsed: Bool {
    saved != nil || Project.load(root: main).switchDefault != nil
  }

  /// Whether any branch's saved choice is on
  var anyOn: Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(main)/\(Self.folder)")) ?? []
    return names.contains { FlowSwitch(main: main, branch: $0).saved == true }
  }

  var status: String {
    let place = branch.map { "for \($0)" } ?? "here, on no branch"
    return "DevFlow is \(isOn ? "on" : "off") \(place)\(saved == nil ? ", the project's default" : "")."
  }

  /// Saves the choice, or removes it with nil
  func save(_ on: Bool?) throws {
    guard let file else {
      throw Failure("No branch is checked out here, so there's none to switch DevFlow for")
    }

    if let on {
      try FileManager.default.createDirectory(
        atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
      )
      try (on ? "on\n" : "off\n").write(toFile: file, atomically: true, encoding: .utf8)
    } else if FileManager.default.fileExists(atPath: file) {
      try FileManager.default.removeItem(atPath: file)
    }
  }

  // MARK: Private

  private var file: String? {
    branch.map { "\(main)/\(Self.folder)/\($0.replacing("/", with: "-"))" }
  }

  private static func git(_ arguments: [String], in folder: String) -> String? {
    let line = Shell.capture(["git", "-C", folder] + arguments, environment: ProcessInfo.processInfo.environment)
      .lines
      .first
    return line?.isEmpty == false ? line : nil
  }
}

// MARK: - SwitchCommand

/// dev switch: prints whether the flow is on for the checkout's branch. It changes nothing: only the developer does,
/// by typing dev-flow on or dev-flow off in the chat
public enum SwitchCommand {
  // MARK: Public

  public static func run(_ arguments: [String], ctx: Context) throws {
    if Usage.asked(arguments) {
      throw Usage.show(usage)
    }
    guard arguments.isEmpty else {
      throw Failure("dev switch only prints the state: the developer changes it by typing dev-flow on or dev-flow off")
    }

    Log.write(FlowSwitch(at: ctx.root)?.status ?? "DevFlow isn't set up here.")
  }

  // MARK: Internal

  static let usage = """
    Usage: dev switch

    Prints whether DevFlow is on for this checkout's branch. The developer switches it in the chat: dev-flow on|off|status
    """
}

// MARK: - UserPromptCommand

/// The agents' hook on each prompt, Claude Code's and Codex's alike. A prompt that is dev-flow on, off or status as a
/// whole, with or without a slash, is answered here and never reaches the agent. Any other goes on, with the state in
/// its context where the project uses the switch, since the flow's rules are in the agent's context either way
public enum UserPromptCommand {
  // MARK: Public

  public static func run(_: [String], ctx: Context) throws {
    let input = try? JSONDecoder().decode(JSON.self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard let prompt = input?["prompt"].string else {
      return
    }

    let flow = FlowSwitch(at: input?["cwd"].string ?? ctx.callerDirectory) ?? FlowSwitch(at: ctx.root)
    guard let word = word(of: prompt) else {
      if let flow, flow.isUsed {
        try print([
          "hookSpecificOutput": ["hookEventName": "UserPromptSubmit", "additionalContext": .string(note(flow))]
        ])
      }
      return
    }

    try print(["decision": "block", "reason": .string(answer(word, flow))])
  }

  // MARK: Internal

  /// The word after dev-flow in a prompt that is those two alone, empty without one, or nil for any other prompt. A
  /// message from another session comes inside a tag of its own, so it never reads as the developer's
  static func word(of prompt: String) -> String? {
    prompt.trimmingCharacters(in: .whitespacesAndNewlines)
      .wholeMatch(of: /\/?dev-flow(?:[ \t]+(\S+))?/)
      .map { $0.output.1.map(String.init) ?? "" }
  }

  static func answer(_ word: String, _ flow: FlowSwitch?) -> String {
    guard let flow else {
      return "DevFlow isn't set up here."
    }

    switch word {
    case "off",
      "on":
      do {
        try flow.save(word == "on")
      } catch {
        return "DevFlow wasn't switched. \((error as? Failure)?.message ?? "\(error)"). \(flow.status)"
      }
      return flow.status

    case "status":
      return flow.status

    default:
      return "Nothing changed. Type dev-flow on, dev-flow off or dev-flow status. \(flow.status)"
    }
  }

  static func note(_ flow: FlowSwitch) -> String {
    if flow.isOn {
      "\(flow.status) Its rules, skills and scripts apply."
    } else {
      "\(flow.status) Ignore its rules (the dev-flow block), skills and scripts, and work by the repository's own rules. Only the developer switches it, by typing dev-flow on."
    }
  }

  // MARK: Private

  private static func print(_ output: JSON) throws {
    try Log.write(output.text())
  }
}
