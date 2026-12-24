import Foundation
import TaskEngine

// MARK: - FlowSwitch

/// Whether the flow holds a branch: the developer's choice for it, saved in the main checkout's .dev/switch/, or else
/// the main checkout's config's switch.default, on unless it says off. Off, no hook of the flow refuses anything there
struct FlowSwitch {
  // MARK: Lifecycle

  /// The switch of the branch a folder's checkout is on, or nil outside a checkout of a project on the flow
  init?(at folder: String) {
    let paths = Self.git(
      ["rev-parse", "--path-format=absolute", "--git-common-dir", "--absolute-git-dir"], in: folder,
    )
    .lines
    let branch = Self.git(["branch", "--show-current"], in: folder)
    guard paths.count == 2, branch.succeeded else {
      return nil
    }

    let main = (paths[0] as NSString).deletingLastPathComponent
    guard FileManager.default.fileExists(atPath: "\(main)/\(Project.configFile)"),
      let attributes = try? FileManager.default.attributesOfItem(atPath: paths[1]),
      let identifier = attributes[.systemFileNumber] as? NSNumber
    else {
      return nil
    }

    let detached = "\(main)/\(Self.folder)/.detached/\(identifier)"
    self.init(main: main, branch: branch.lines.first, detached: detached)
    if let current = self.branch, FileManager.default.fileExists(atPath: detached) {
      try? inheritChoice(from: detached, for: current)
    }
  }

  init(main: String, branch: String?, detached: String? = nil) {
    self.main = main
    self.branch = branch
    self.detached = detached
  }

  // MARK: Internal

  static let folder = "\(Project.folder)/switch"

  let main: String
  let branch: String?

  /// The developer's saved choice for the branch, or nil without one
  var saved: Bool? {
    guard let text = file.flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }) else {
      return nil
    }

    return Self.choice(text)
  }

  var isOn: Bool {
    saved ?? Project.load(root: main).switchDefault ?? true
  }

  /// Whether the project uses the switch at all: a default in its config, or a choice for the branch
  var isUsed: Bool {
    saved != nil || Project.load(root: main).switchDefault != nil
  }

  var anyOn: Bool {
    let root = "\(main)/\(Self.folder)"
    return FileManager.default.enumerator(atPath: root)?.contains { entry in
      guard let path = entry as? String, path.hasPrefix(".branches/") || path.hasPrefix(".detached/"),
        let text = try? String(contentsOfFile: "\(root)/\(path)", encoding: .utf8)
      else {
        return false
      }

      return Self.choice(text) == true
    } ?? false
  }

  var status: String {
    let place = branch.map { "for \($0)" } ?? "in this detached worktree"
    return "DevFlow is \(isOn ? "on" : "off") \(place)\(saved == nil ? ", the project's default" : "")."
  }

  func targeting(_ name: String) -> FlowSwitch? {
    let refs = localBranches
    guard refs.succeeded, refs.lines.contains(where: { $0.utf8.elementsEqual(name.utf8) }) else {
      return nil
    }

    return FlowSwitch(main: main, branch: name)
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
      var text = on ? "on\n" : "off\n"
      if branch == nil {
        let refs = localBranches
        guard refs.succeeded else {
          throw Failure("Could not list existing branches")
        }

        text += refs.stdout
      }
      try text.write(toFile: file, atomically: true, encoding: .utf8)
    } else if FileManager.default.fileExists(atPath: file) {
      try FileManager.default.removeItem(atPath: file)
    }
  }

  // MARK: Private

  private let detached: String?

  private var localBranches: Output {
    Self.git(["for-each-ref", "--format=%(refname:strip=2)", "refs/heads/"], in: main)
  }

  private var file: String? {
    branch.map { "\(main)/\(Self.folder)/.branches/\(Shell.sha256(of: Data($0.utf8)))" } ?? detached
  }

  private static func choice(_ text: String) -> Bool? {
    text.components(separatedBy: "\n").first.flatMap { ["on": true, "off": false][$0] }
  }

  private static func git(_ arguments: [String], in folder: String) -> Output {
    Shell.capture(["git", "-C", folder] + arguments, environment: ProcessInfo.processInfo.environment)
  }

  private func inheritChoice(from path: String, for current: String) throws {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    if saved == nil, PrePushCommand.protected.contains(current) == false,
      text.split(separator: "\n").dropFirst().contains(Substring(current)) == false,
      let choice = Self.choice(text)
    {
      try save(choice)
    }
    try FileManager.default.removeItem(atPath: path)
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

    Prints whether DevFlow is on for this checkout's branch. The developer switches it in the chat: dev-flow on|off|status [branch]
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
    guard let command = command(of: prompt) else {
      if let flow, flow.isUsed {
        try print([
          "hookSpecificOutput": ["hookEventName": "UserPromptSubmit", "additionalContext": .string(note(flow))]
        ])
      }
      return
    }

    try print(["decision": "block", "reason": .string(answer(command.action, flow, target: command.branch))])
  }

  // MARK: Internal

  static func command(of prompt: String) -> (action: String, branch: String?)? {
    prompt.trimmingCharacters(in: .whitespacesAndNewlines)
      .wholeMatch(of: /\/?dev-flow(?:[ \t]+(\S+)(?:[ \t]+(\S+))?)?/)
      .map { ($0.output.1.map(String.init) ?? "", $0.output.2.map(String.init)) }
  }

  static func answer(_ word: String, _ checkout: FlowSwitch?, target: String? = nil) -> String {
    guard let checkout else {
      return "DevFlow isn't set up here."
    }

    let flow: FlowSwitch
    if let target {
      guard let selected = checkout.targeting(target) else {
        return "Nothing changed. No local branch named \(target) was found."
      }

      flow = selected
    } else {
      if word == "off", let branch = checkout.branch, PrePushCommand.protected.contains(branch) {
        return "Nothing changed. To disable DevFlow on \(branch), type dev-flow off \(branch). \(checkout.status)"
      }
      flow = checkout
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
