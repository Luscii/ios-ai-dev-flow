import Foundation

extension Context {
  /// command -v: where a tool is on this context's PATH
  public func which(_ tool: String) -> String? {
    Shell.which(tool, environment: environment)
  }

  /// check_command: whether a tool is installed, with the install hint when it isn't
  public func checkCommand(_ tool: String, hint: String? = nil) -> Bool {
    guard which(tool) != nil else {
      Log.error("Required command '\(tool)' not found")
      if let hint {
        Log.hint("Install with: \(hint)")
      }
      return false
    }

    Log.debug("Found command: \(tool)")
    return true
  }

  public func requireCommand(_ tool: String, hint: String? = nil) throws {
    if checkCommand(tool, hint: hint) == false {
      throw Exit(1)
    }
  }

  /// check_xcode_tool: whether xcrun finds the tool
  public func checkXcodeTool(_ tool: String) -> Bool {
    guard Shell.capture(["xcrun", "--find", tool], environment: environment, errorOutput: .discard).succeeded else {
      Log.error("Xcode tool '\(tool)' not found")
      Log.hint("Make sure Xcode Command Line Tools are installed")
      return false
    }

    Log.debug("Found Xcode tool: \(tool)")
    return true
  }

  public func requireXcodeTool(_ tool: String) throws {
    if checkXcodeTool(tool) == false {
      throw Exit(1)
    }
  }

  public func requireFile(_ path: String, message: String? = nil) throws {
    guard fileExists(path) else {
      Log.error(message ?? "File not found: \(path)")
      throw Exit(1)
    }

    Log.debug("Found file: \(path)")
  }

  /// run_tool: a pinned tool through mise when mise is installed, or from the PATH otherwise, with its output on
  /// the terminal; 1 when it's nowhere
  @discardableResult
  public func runTool(
    _ tool: String, _ arguments: [String] = [], in directory: String? = nil, errorOutput: FileHandle? = nil,
  )
    -> Int32
  {
    if which("mise") != nil {
      Log.debug("Running \(tool) via mise")
      return Shell.stream(
        ["mise", "exec", "--", tool] + arguments, in: directory, environment: environment, errorOutput: errorOutput,
      )
    }
    if which(tool) != nil {
      Log.debug("Running \(tool) from PATH")
      return Shell.stream([tool] + arguments, in: directory, environment: environment, errorOutput: errorOutput)
    }
    Log.error("Tool '\(tool)' not found via mise or PATH")
    Log.info("Install via: brew install mise && mise install")
    return 1
  }

  /// A tool with its output on the terminal, found on the PATH
  @discardableResult
  public func run(
    _ arguments: [String], in directory: String? = nil, output: FileHandle? = nil, errorOutput: FileHandle? = nil,
  )
    -> Int32
  {
    Shell.stream(arguments, in: directory, environment: environment, output: output, errorOutput: errorOutput)
  }

  /// A tool's output, read whole. gh runs on origin's repository (githubEnvironment)
  public func capture(
    _ arguments: [String], in directory: String? = nil, errorOutput: Shell.ErrorOutput = .capture,
  ) -> Output {
    Shell.capture(
      arguments, in: directory, environment: arguments.first == "gh" ? githubEnvironment : environment,
      errorOutput: errorOutput,
    )
  }

  /// A text file's lines
  public func lines(of path: String) -> [String]? {
    (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n").map(String.init)
  }
}

// MARK: - Usage

/// The options every script took: -h, DEBUG, and the text its --help printed
public enum Usage {
  // MARK: Public

  /// Prints the usage and exits 0, as every script did on -h or --help
  public static func show(_ text: String) -> Exit {
    Log.write(text)
    return Exit(0)
  }

  /// Whether the first argument asks for the usage
  public static func asked(_ arguments: [String]) -> Bool {
    arguments.first == "-h" || arguments.first == "--help"
  }

  /// The one rule for arguments a command doesn't take: the usage for -h or --help, and the first other one refused
  /// by name, before the command changes anything
  public static func takeNone(_ arguments: some Collection<String>, _ usage: String) throws {
    if asked(Array(arguments.prefix(1))) {
      throw show(usage)
    }
    if let extra = arguments.first {
      throw Failure("Unknown \(extra.hasPrefix("-") ? "option" : "argument"): \(extra). See --help for what it takes")
    }
  }

  // MARK: Internal

  /// The same rule for a command that takes one operand at most: an option wherever it stands, and a word past the
  /// first
  static func takeOne(_ arguments: [String], _ usage: String) throws {
    try takeNone(arguments.indices.filter { $0 > 0 || arguments[$0].hasPrefix("-") }.map { arguments[$0] }, usage)
  }
}
