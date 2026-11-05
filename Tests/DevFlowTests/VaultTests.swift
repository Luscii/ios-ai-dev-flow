@testable import DevFlow
import Testing

/// The vault on this computer: the config's folder under DEV_FLOW_VAULT, or a whole path, as configs named it
/// before 1.6.0. Scripts/tests/test-install.sh and test-merged.sh run it through config and merged
struct VaultTests {
  static func context(vault: String?, root: String?) -> Context {
    let fixture = Fixture()
    fixture.write(Project.configFile, vault.map { #"{"project": {"vault": "\#($0)"}}"# } ?? "{}")
    var environment = ["HOME": "/Users/someone"]
    environment["DEV_FLOW_VAULT"] = root
    return Context(
      root: fixture.root, scripts: "\(fixture.root)/Scripts", callerDirectory: fixture.root, environment: environment,
    )
  }

  @Test func `a folder reads under DEV_FLOW_VAULT, with its ~ from HOME`() {
    #expect(Self.context(vault: "summit", root: "~/Notes").vault == "/Users/someone/Notes/summit")
    #expect(Self.context(vault: "summit", root: "/Volumes/Notes").vault == "/Volumes/Notes/summit")
  }

  @Test func `a whole path reads whole, whatever DEV_FLOW_VAULT says`() {
    #expect(Self.context(vault: "~/Notes/summit", root: "/Elsewhere").vault == "/Users/someone/Notes/summit")
    #expect(Self.context(vault: "/Volumes/Notes/summit", root: nil).vault == "/Volumes/Notes/summit")
  }

  @Test func `a folder without DEV_FLOW_VAULT, or no vault at all, is none, and only the folder says why`() {
    let unset = Self.context(vault: "summit", root: nil)
    #expect(unset.vault == nil)
    #expect(unset.vaultUnset?.contains("names summit, a folder under DEV_FLOW_VAULT, which this computer") == true)
    #expect(Self.context(vault: "summit", root: "").vault == nil)
    let none = Self.context(vault: nil, root: "/Volumes/Notes")
    #expect(none.vault == nil)
    #expect(none.vaultUnset == nil)
  }
}
