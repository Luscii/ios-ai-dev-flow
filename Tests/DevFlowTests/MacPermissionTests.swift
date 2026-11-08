@testable import DevFlow
import Testing

/// The Mac's permissions doctor warns of, from macOS's answers as each test gives them, so none reads this
/// computer's own or asks for any
struct MacPermissionTests {
  // MARK: Internal

  @Test func `each permission the terminal lacks is named, with where the developer allows it`() {
    let answers: [MacPermission: MacPermission.Answer] = [
      .screenRecording: .denied, .accessibility: .denied, .automation: .unasked,
    ]
    let ctx = Self.project().context.with(["__CFBundleIdentifier": nil])
    #expect(
      MacPermission.warnings(ctx) { answers[$0] ?? .granted } == [
        "The terminal can't record the screen, which validate-ui's screenshots on the Mac need: allow the terminal in System Settings › Privacy & Security › Screen & System Audio Recording",
        "The terminal can't use Accessibility, which validate-ui's clicks, keys and window sizes on the Mac need: allow the terminal in System Settings › Privacy & Security › Device Control and Data Access, which earlier macOS calls Accessibility",
        "The terminal hasn't been allowed to control System Events, which validate-ui's clicks, keys and window sizes on the Mac go through, and macOS asks the first time one runs: run osascript -e 'tell application \"System Events\" to count processes' while you're at the computer, and allow it",
      ]
    )
  }

  @Test func `Automation turned off names its switch under the terminal's app, and nothing granted is named`() {
    let ctx = Self.project().context.with(["__CFBundleIdentifier": "com.apple.Terminal"])
    #expect(
      MacPermission.warnings(ctx) { $0 == .automation ? .denied : .granted } == [
        "The terminal can't control System Events, which validate-ui's clicks, keys and window sizes on the Mac go through: turn on System Events under Terminal in System Settings › Privacy & Security › Automation"
      ]
    )
    #expect(
      MacPermission.warnings(ctx) { $0 == .automation ? .unknown : .granted } == [
        "Whether the terminal can control System Events, which validate-ui's clicks, keys and window sizes on the Mac go through, couldn't be read: see under Terminal in System Settings › Privacy & Security › Automation"
      ]
    )
    #expect(MacPermission.warnings(ctx) { _ in .granted }.isEmpty)
  }

  @Test(arguments: zip([#"["ios", "watchos"]"#, #"["macos"]"#], [#"["process", "apple"]"#, #"["process"]"#]))
  func `a project the apple set doesn't ship on the Mac asks macOS nothing`(platforms: String, skills: String) {
    var asked = false
    let warnings = MacPermission.warnings(Self.project(platforms: platforms, skills: skills).context) { _ in
      asked = true
      return .denied
    }
    #expect(warnings.isEmpty && asked == false)
  }

  // MARK: Private

  /// A checkout of a project on these platforms, with these skill sets
  private static func project(platforms: String = #"["ios", "macos"]"#, skills: String = #"["process", "apple"]"#)
    -> Fixture
  {
    let fixture = Fixture()
    fixture.write(
      Project.configFile, #"{"project": {"name": "Summit", "platforms": \#(platforms), "skills": \#(skills)}}"#,
    )
    return fixture
  }
}
