import Foundation

// MARK: - Log

/// The scripts' messages, colored as common.sh colored them when stdout is a terminal, and written unbuffered so
/// they keep their place among the output of the tools a command runs
public enum Log {
  // MARK: Public

  public enum Stream {
    case stdout
    case stderr
  }

  /// Where a test reads the messages instead: bound to its task with `Log.$capture.withValue`, every line goes
  /// there and not to the streams
  public final class Capture: @unchecked Sendable {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    public var lines: [String] {
      lock.withLock { kept }
    }

    public func contains(_ text: String) -> Bool {
      lines.contains { $0.contains(text) }
    }

    // MARK: Internal

    func add(_ line: String) {
      lock.withLock { kept.append(line) }
    }

    // MARK: Private

    private let lock: NSLock = .init()
    private var kept: [String] = []
  }

  /// Decided once from stdout, as setup_colors did
  public nonisolated(unsafe) static var colored = isatty(STDOUT_FILENO) != 0
  /// DEBUG=1 shows the debug messages
  public nonisolated(unsafe) static var debugging = false

  @TaskLocal public static var capture: Capture?

  /// Writes a line, at once
  public static func write(_ text: String, to stream: Stream = .stdout) {
    if let capture {
      capture.add(text)
      return
    }
    let handle = stream == .stdout ? FileHandle.standardOutput : FileHandle.standardError
    try? handle.write(contentsOf: Data((text + "\n").utf8))
  }

  public static func info(_ message: String, to stream: Stream = .stdout) {
    write(paint("ℹ️  \(message)", blue), to: stream)
  }

  public static func success(_ message: String, to stream: Stream = .stdout) {
    write(paint("✅ \(message)", green), to: stream)
  }

  public static func warning(_ message: String, to stream: Stream = .stdout) {
    write(paint("⚠️  \(message)", yellow), to: stream)
  }

  public static func error(_ message: String) {
    write(paint("❌ \(message)", red), to: .stderr)
  }

  public static func debug(_ message: String, to stream: Stream = .stdout) {
    if debugging {
      write(paint("🔍 \(message)", cyan), to: stream)
    }
  }

  public static func step(_ message: String, to stream: Stream = .stdout) {
    write(paint("🔄 \(message)", magenta), to: stream)
  }

  /// The install hint under a missing tool
  public static func hint(_ message: String) {
    write(paint("💡 \(message)", yellow))
  }

  public static func separator() {
    write(String(repeating: "━", count: 40))
  }

  /// How long an operation took, as show_duration printed it
  public static func duration(_ label: String, since start: Date) {
    let seconds = Int(Date().timeIntervalSince(start))
    let text = seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
    write(paint("⏱️  \(label) completed in \(text)", cyan))
  }

  // MARK: Internal

  static let red = "\u{1B}[0;31m"
  static let green = "\u{1B}[0;32m"
  static let yellow = "\u{1B}[1;33m"
  static let blue = "\u{1B}[0;34m"
  static let magenta = "\u{1B}[0;35m"
  static let cyan = "\u{1B}[0;36m"
  static let reset = "\u{1B}[0m"

  static func paint(_ text: String, _ color: String) -> String {
    if colored {
      "\(color)\(text)\(reset)"
    } else {
      text
    }
  }
}

// MARK: - Failure

/// What a command refuses: its message, printed as an error unless it was printed already, and its exit code
public struct Failure: Error, CustomStringConvertible {
  // MARK: Lifecycle

  public init(_ message: String, code: Int32 = 1) {
    self.message = message
    self.code = code
  }

  // MARK: Public

  public let message: String
  public let code: Int32

  public var description: String {
    message
  }
}

// MARK: - Exit

/// An exit with a code, after the command printed what it had to
public struct Exit: Error {
  // MARK: Lifecycle

  public init(_ code: Int32) {
    self.code = code
  }

  // MARK: Public

  public let code: Int32
}
