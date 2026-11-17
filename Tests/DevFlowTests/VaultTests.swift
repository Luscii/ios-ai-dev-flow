@testable import DevFlow
import Testing

/// The vault in a clone: DEV_FLOW_VAULT in its main checkout's .dev/.env, or a whole path in the config, as
/// configs named it before 1.6.0. Scripts/tests/test-install.sh and test-merged.sh run it through config, doctor
/// and merged, from a worktree too
struct VaultTests {
  /// A checkout whose computer names dev-flow-work's folder in its settings file, with the clone's .dev/.env given
  static func frameworkVault(file: String?) -> String? {
    let fixture = Fixture()
    fixture.write("home/.config/dev-flow/settings", "DEV_FLOW_FRAMEWORK_VAULT=/Volumes/Notes/dev-flow\n")
    if let file {
      fixture.write(".dev/.env", file)
    }
    return fixture.context.frameworkVault
  }

  /// A checkout outside any repository, with the vault file and the config's project.vault given
  static func context(file: String?, vault: String? = nil, environment: [String: String] = [:]) -> Context {
    let fixture = Fixture()
    fixture.write(Project.configFile, vault.map { #"{"project": {"vault": "\#($0)"}}"# } ?? "{}")
    if let file {
      fixture.write(".dev/.env", file)
    }
    return fixture.context.with(environment.merging(["HOME": "/Users/someone"]) { $1 })
  }

  @Test func `the clone's DEV_FLOW_FRAMEWORK_VAULT wins over the computer's, which a clone without the line uses`() {
    #expect(Self.frameworkVault(file: "DEV_FLOW_FRAMEWORK_VAULT=/Volumes/Work/fork\n") == "/Volumes/Work/fork")
    #expect(Self.frameworkVault(file: nil) == "/Volumes/Notes/dev-flow")
    #expect(Self.frameworkVault(file: "DEV_FLOW_VAULT=/Volumes/Work/app\n") == "/Volumes/Notes/dev-flow")
  }

  @Test(arguments: [
    "DEV_FLOW_FRAMEWORK_VAULT=", #"DEV_FLOW_FRAMEWORK_VAULT="""#, "DEV_FLOW_FRAMEWORK_VAULT=Notes/fork",
  ])
  func `a clone's line that names no whole path names no folder, and never falls back to the computer's`(line: String) {
    #expect(Self.frameworkVault(file: line + "\n") == nil)
  }

  @Test func `the file's DEV_FLOW_VAULT is the vault, with a leading ~ from HOME`() {
    #expect(Self.context(file: "DEV_FLOW_VAULT=~/Notes/summit\n").vault == "/Users/someone/Notes/summit")
    #expect(Self.context(file: "DEV_FLOW_VAULT=/Volumes/Notes/summit").vault == "/Volumes/Notes/summit")
  }

  @Test func `the file's other lines are skipped, the spaces and quotes around a value dropped, and the last wins`() {
    let file = [
      "# This clone's vault",
      "OTHER=/Volumes/Elsewhere",
      "DEV_FLOW_VAULT=/Volumes/Old",
      #" DEV_FLOW_VAULT = "/Volumes/My Notes/summit" "#,
      "# DEV_FLOW_VAULT=/Volumes/Commented",
    ]
    #expect(Self.context(file: file.joined(separator: "\n")).vault == "/Volumes/My Notes/summit")
    #expect(Self.context(file: "DEV_FLOW_VAULT='~/Notes/summit'\r\n").vault == "/Users/someone/Notes/summit")
  }

  @Test
  func `an export line names it too, and a comment after a space outside quotes is dropped, as the shell reads it`() {
    #expect(
      Self.context(file: "export DEV_FLOW_VAULT=/Volumes/Notes/summit  # the notes\n").vault == "/Volumes/Notes/summit"
    )
    #expect(
      Self.context(file: "DEV_FLOW_VAULT=\"/Volumes/My Notes/summit\" # quoted\n").vault == "/Volumes/My Notes/summit"
    )
    #expect(Self.context(file: "DEV_FLOW_VAULT='/Volumes/a # b'\n").vault == "/Volumes/a # b")
    #expect(Self.context(file: "DEV_FLOW_VAULT=/Volumes/Notes#1\n").vault == "/Volumes/Notes#1")
  }

  @Test func `a whole path in the config reads when the file doesn't set the vault, and the file's wins`() {
    #expect(Self.context(file: nil, vault: "~/Notes/summit").vault == "/Users/someone/Notes/summit")
    #expect(Self.context(file: "OTHER=1", vault: "/Volumes/Notes/summit").vault == "/Volumes/Notes/summit")
    #expect(
      Self.context(file: "DEV_FLOW_VAULT=/Volumes/Here", vault: "/Volumes/Notes/summit").vault == "/Volumes/Here"
    )
  }

  @Test func `no file, an empty or relative value, or a folder name in the config is no vault, naming the line`() {
    let contexts = [
      Self.context(file: nil),
      Self.context(file: "DEV_FLOW_VAULT=\n"),
      Self.context(file: "DEV_FLOW_VAULT=Notes/summit\n"),
      Self.context(file: nil, vault: "summit"),
    ]
    for ctx in contexts {
      #expect(ctx.vault == nil)
      #expect(
        ctx.vaultUnset
          == "No vault is set for this clone: write DEV_FLOW_VAULT=<the folder of the project's notes, from / or ~/> in \(ctx.root)/.dev/.env, which git ignores"
      )
    }
  }

  @Test func `the environment's DEV_FLOW_VAULT, 1.6.0's, isn't read`() {
    #expect(Self.context(file: nil, vault: "summit", environment: ["DEV_FLOW_VAULT": "/Volumes/Notes"]).vault == nil)
  }

  @Test func `a worktree reads its main checkout's file, not one of its own`() {
    let fixture = Fixture()
    fixture.repository()
    let path = "\(fixture.root)/.worktrees/other"
    fixture.git(["worktree", "add", "-q", "-b", "feat/other", path])
    fixture.write(".dev/.env", "DEV_FLOW_VAULT=/Volumes/Notes/summit\n")
    fixture.write(".worktrees/other/.dev/.env", "DEV_FLOW_VAULT=/Volumes/Elsewhere\n")
    let main = fixture.context
    let worktree = Context(
      root: path, scripts: "\(path)/Scripts", callerDirectory: path, environment: main.environment,
    )
    #expect(worktree.vaultFile == "\(WorktreeCommand.physical(fixture.root))/.dev/.env")
    #expect(worktree.vault == "/Volumes/Notes/summit")
    #expect(main.vault == "/Volumes/Notes/summit")
  }

  @Test func `the computer's settings give a name's last value, with the number of its line`() {
    let fixture = Fixture()
    #expect(fixture.context.computerSetting("DEV_FLOW_SIMULATORS") == nil)
    fixture.write(
      "home/.config/dev-flow/settings", "DEV_FLOW_SIMULATORS=2\n# A comment\nOTHER=1\n DEV_FLOW_SIMULATORS = '6' \n",
    )
    let setting = fixture.context.computerSetting("DEV_FLOW_SIMULATORS")
    #expect(setting?.value == "6")
    #expect(setting?.line == 4)
    #expect(fixture.context.settingsFile == "\(fixture.root)/home/.config/dev-flow/settings")
    #expect(fixture.context.computerSetting("MISSING") == nil)
  }
}
