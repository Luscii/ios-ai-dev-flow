import AppKit
import ApplicationServices

/// What macOS lets the terminal, the app a shell runs in, do for validate-ui's steps on the Mac, which only the
/// developer allows, once, in System Settings
enum MacPermission: CaseIterable {
  /// For screencapture's screenshots
  case screenRecording
  /// For the clicks, keys and window sizes sent through System Events
  case accessibility
  /// Of System Events, which those go through
  case automation

  // MARK: Internal

  /// What macOS answers for one, read without asking the developer
  enum Answer {
    case granted
    case denied
    /// macOS asks the first time a step needs it
    case unasked
    case unknown
  }

  /// Each permission the terminal lacks, with where the developer allows it, for a project that ships on the Mac
  /// with the apple set, whose validate-ui runs there. answer stands in for macOS's in the tests
  static func warnings(_ ctx: Context, answer: (Self) -> Answer = answer) -> [String] {
    let project = ctx.project
    guard project.platforms.contains("macos"), project.skills.contains("apple") else {
      return []
    }

    let app = app(ctx.environment)
    let settings = "System Settings › Privacy & Security ›"
    let steps = "validate-ui's clicks, keys and window sizes on the Mac"
    return allCases.compactMap { permission in
      switch (permission, answer(permission)) {
      case (_, .granted):
        nil
      case (.screenRecording, _):
        "The terminal can't record the screen, which validate-ui's screenshots on the Mac need: allow \(app) in \(settings) Screen & System Audio Recording"
      case (.accessibility, _):
        "The terminal can't use Accessibility, which \(steps) need: allow \(app) in \(settings) Device Control and Data Access, which earlier macOS calls Accessibility"
      case (.automation, .unasked):
        "The terminal hasn't been allowed to control System Events, which \(steps) go through, and macOS asks the first time one runs: run osascript -e 'tell application \"System Events\" to count processes' while you're at the computer, and allow it"
      case (.automation, .denied):
        "The terminal can't control System Events, which \(steps) go through: turn on System Events under \(app) in \(settings) Automation"
      case (.automation, _):
        "Whether the terminal can control System Events, which \(steps) go through, couldn't be read: see under \(app) in \(settings) Automation"
      }
    }
  }

  /// The terminal's name, from the bundle id LaunchServices gives what it launches, or "the terminal" without one
  static func app(_ environment: [String: String]) -> String {
    environment["__CFBundleIdentifier"]
      .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
      .map { $0.deletingPathExtension().lastPathComponent } ?? "the terminal"
  }

  /// macOS's answer for this process, which is the terminal's, without a prompt. System Events answers only while
  /// it runs, so it's launched hidden first, as a script's first call to it would launch it
  static func answer(_ permission: Self) -> Answer {
    switch permission {
    case .screenRecording:
      return CGPreflightScreenCaptureAccess() ? .granted : .denied

    case .accessibility:
      return AXIsProcessTrusted() ? .granted : .denied

    case .automation:
      let id = "com.apple.systemevents"
      if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
      {
        let hidden = NSWorkspace.OpenConfiguration()
        hidden.activates = false
        hidden.hides = true
        NSWorkspace.shared.openApplication(at: url, configuration: hidden)
      }
      var target = AEAddressDesc()
      guard
        Array(id.utf8).withUnsafeBytes({ AECreateDesc(typeApplicationBundleID, $0.baseAddress, $0.count, &target) })
          == noErr
      else {
        return .unknown
      }

      defer { AEDisposeDesc(&target) }
      // Up to two seconds while it starts
      for _ in 0..<20 {
        switch Int(AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false)) {
        case Int(noErr):
          return .granted
        case errAEEventNotPermitted:
          return .denied
        case errAEEventWouldRequireUserConsent:
          return .unasked
        case procNotFound:
          Thread.sleep(forTimeInterval: 0.1)
        default:
          return .unknown
        }
      }
      return .unknown
    }
  }
}
