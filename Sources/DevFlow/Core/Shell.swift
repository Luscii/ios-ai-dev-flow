import CryptoKit
import Foundation

// MARK: - Output

/// What a command printed, and how it ended
public struct Output: Sendable {
  public let status: Int32
  public let stdout: String
  public let stderr: String

  public var succeeded: Bool {
    status == 0
  }

  /// The output as a $(...) substitution reads it: without its trailing newlines
  public var text: String {
    stdout.trimmingCharacters(in: .newlines)
  }

  /// The output's lines, as a `while read` loop reads them: blank lines included, and none for the newline
  /// that ends the output
  public var lines: [String] {
    var lines = stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last == "" {
      lines.removeLast()
    }
    return lines
  }
}

// MARK: - Buffer

private final class Buffer: @unchecked Sendable {
  var data: Data = .init()
}

// MARK: - Child

/// A tool started with posix_spawn in this process's own group, as bash started its tools: it can read the
/// terminal, and the terminal's Ctrl-C reaches it directly. A tool with a time limit, or a check, whose streams
/// aren't the terminal's, leads a group of its own instead, so the limit or an interruption stops whatever it
/// started. It gets the three standard streams it's given and nothing else, with every signal back at its default.
private struct Child {
  // MARK: Lifecycle

  init(
    _ arguments: [String], in directory: String?, environment: [String: String], input: FileHandle,
    output: FileHandle, errorOutput: FileHandle, group: Bool = false,
  ) throws {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    var opened: [Int32] = []
    defer { opened.forEach { close($0) } }
    for (handle, target) in [(input, STDIN_FILENO), (output, STDOUT_FILENO), (errorOutput, STDERR_FILENO)] {
      // The null device has no descriptor of its own, and a closed standard stream gets it too
      var fd = handle.fileDescriptor
      if fd < 0 || fcntl(fd, F_GETFD) < 0 {
        fd = open("/dev/null", O_RDWR)
        opened.append(fd)
      }
      if fd == target {
        posix_spawn_file_actions_addinherit_np(&actions, fd)
      } else {
        posix_spawn_file_actions_adddup2(&actions, fd, target)
      }
    }
    if let directory {
      posix_spawn_file_actions_addchdir_np(&actions, directory)
    }
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var all = sigset_t()
    sigfillset(&all)
    posix_spawnattr_setsigdefault(&attributes, &all)
    var none = sigset_t()
    sigemptyset(&none)
    posix_spawnattr_setsigmask(&attributes, &none)
    // A tool with a time limit, or a check, leads a group of its own, so the limit or an interruption stops
    // whatever it started too
    if group {
      posix_spawnattr_setpgroup(&attributes, 0)
    }
    posix_spawnattr_setflags(
      &attributes,
      Int16(
        POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
          | (group ? POSIX_SPAWN_SETPGROUP : 0)
      ),
    )
    let argv = (["env"] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { (argv + envp).forEach { free($0) } }
    var pid: pid_t = 0
    let error = posix_spawn(&pid, "/usr/bin/env", &actions, &attributes, argv, envp)
    guard error == 0 else {
      throw Failure("Couldn't start \(arguments.first ?? "env"): \(String(cString: strerror(error)))")
    }

    self.pid = pid
    Interrupts.shared.track(pid)
  }

  // MARK: Internal

  let pid: pid_t

  /// Waits for the end, and returns the status as bash reports it: 128 plus the signal for a tool a signal stopped
  func wait() -> Int32 {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    Interrupts.shared.untrack(pid)
    let signal = status & 0x7F
    return signal == 0 ? (status >> 8) & 0xFF : 128 + signal
  }
}

// MARK: - Deadline

/// A time limit on a tool, which leads a process group of its own: past it, the group gets SIGTERM, and SIGKILL ten
/// seconds later while any of it still runs, as a child that outlives the tool and holds its output would. On a
/// thread of its own, as the captures' readers are, since a global-queue block may never get a worker while the
/// caller's thread waits. A tool that ended first is never signaled
private final class Deadline: @unchecked Sendable {
  // MARK: Lifecycle

  init(pid: pid_t, after seconds: TimeInterval) {
    Thread.detachNewThread { [self] in
      Thread.sleep(forTimeInterval: seconds)
      guard expire() else {
        return
      }

      kill(-pid, SIGTERM)
      // Up to ten seconds for the group to go, then SIGKILL. Its id is no new process's while any of it lives
      for _ in 0..<50 where kill(-pid, 0) == 0 {
        Thread.sleep(forTimeInterval: 0.2)
      }
      if kill(-pid, 0) == 0 {
        kill(-pid, SIGKILL)
      }
      escalated.signal()
    }
  }

  // MARK: Internal

  /// Whether the limit passed before the tool ended
  var passed: Bool {
    lock.withLock { expired }
  }

  /// The tool ended: nothing is signaled from here on
  func end() {
    lock.withLock { ended = true }
  }

  /// Waits, once the limit passed, until its signals stopped the whole group, so none of it outlives the caller
  func settle() {
    if passed {
      escalated.wait()
    }
  }

  // MARK: Private

  private let lock: NSLock = .init()
  private let escalated: DispatchSemaphore = .init(value: 0)
  private var ended = false
  private var expired = false

  /// Marks the limit passed, unless the tool ended first
  private func expire() -> Bool {
    lock.withLock {
      expired = ended == false
      return expired
    }
  }
}

// MARK: - Shell

/// Runs the tools the commands drive. A command is found on the environment's PATH, as /usr/bin/env finds it,
/// so a test suite's fake tool takes a real one's place.
public enum Shell {
  // MARK: Public

  public enum ErrorOutput {
    case capture
    case discard
    case merge
    case terminal
  }

  /// Runs a command and reads what it printed, in the folder given or the current one
  public static func capture(
    _ arguments: [String], in directory: String? = nil, environment: [String: String],
    errorOutput: ErrorOutput = .capture,
  ) -> Output {
    capture(arguments, in: directory, environment: environment, errorOutput: errorOutput, timeout: nil).output
  }

  /// capture, stopped once it runs past the time limit given, with whether it did
  public static func capture(
    _ arguments: [String], in directory: String? = nil, environment: [String: String],
    errorOutput: ErrorOutput = .capture, timeout: TimeInterval?,
  ) -> (output: Output, timedOut: Bool) {
    let output = Pipe()
    // Its own pipe, read apart so neither stream can fill up while the other is read; merged after the fact
    let errorPipe = errorOutput == .capture || errorOutput == .merge ? Pipe() : nil
    let child: Child
    do {
      child = try Child(
        arguments, in: directory, environment: environment, input: FileHandle.nullDevice,
        output: output.fileHandleForWriting,
        errorOutput: errorPipe?.fileHandleForWriting
          ?? (errorOutput == .discard ? FileHandle.nullDevice : FileHandle.standardError),
        group: timeout != nil,
      )
    } catch {
      return (Output(status: 127, stdout: "", stderr: "\(error)"), false)
    }
    let deadline = timeout.map { Deadline(pid: child.pid, after: $0) }
    // The child's ends are its alone now, so each read ends when it exits
    try? output.fileHandleForWriting.close()
    try? errorPipe?.fileHandleForWriting.close()
    let errors = Buffer()
    let reading = DispatchGroup()
    if let errorPipe {
      // A thread of its own, not a global-queue block: a block waits for a worker the kernel may never grant
      // while the caller's thread is blocked, which held the tests' captures forever
      reading.enter()
      Thread.detachNewThread {
        errors.data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        reading.leave()
      }
    }
    var data = output.fileHandleForReading.readDataToEndOfFile()
    let status = child.wait()
    // The limit lasts until both streams close, which a child the tool left behind may hold open
    reading.wait()
    deadline?.end()
    deadline?.settle()
    Interrupts.shared.holdIfInterrupted()
    if errorOutput == .merge {
      data += errors.data
      errors.data = Data()
    }
    let result = Output(
      status: status, stdout: String(decoding: data, as: UTF8.self),
      stderr: String(decoding: errors.data, as: UTF8.self),
    )
    return (result, deadline?.passed ?? false)
  }

  /// Runs a command with the terminal's input and output, as the scripts' tools run, and returns its status.
  /// Each stream can be a file instead.
  @discardableResult
  public static func stream(
    _ arguments: [String], in directory: String? = nil, environment: [String: String], output: FileHandle? = nil,
    errorOutput: FileHandle? = nil, input: FileHandle? = nil,
  ) -> Int32 {
    stream(
      arguments, in: directory, environment: environment, output: output, errorOutput: errorOutput, input: input,
      timeout: nil,
    ).status
  }

  /// stream, stopped once it runs past the time limit given, with whether it did
  public static func stream(
    _ arguments: [String], in directory: String? = nil, environment: [String: String], output: FileHandle? = nil,
    errorOutput: FileHandle? = nil, input: FileHandle? = nil, timeout: TimeInterval?,
  ) -> (status: Int32, timedOut: Bool) {
    stream(
      arguments, in: directory, environment: environment, output: output, errorOutput: errorOutput, input: input,
      timeout: timeout, group: timeout != nil,
    )
  }

  /// first | second, as bash runs them with pipefail: the second's status when it fails, and the first's otherwise
  public static func pipeline(
    _ first: [String], _ second: [String], in directory: String? = nil, environment: [String: String],
  ) -> Int32 {
    let pipe = Pipe()
    guard
      let producer = try? Child(
        first, in: directory, environment: environment, input: FileHandle.standardInput,
        output: pipe.fileHandleForWriting, errorOutput: FileHandle.standardError,
      )
    else {
      return 127
    }

    try? pipe.fileHandleForWriting.close()
    guard
      let consumer = try? Child(
        second, in: directory, environment: environment, input: pipe.fileHandleForReading,
        output: FileHandle.standardOutput, errorOutput: FileHandle.standardError,
      )
    else {
      // Nobody reads what the producer writes, so it stops here rather than block on a full pipe
      try? pipe.fileHandleForReading.close()
      kill(producer.pid, SIGTERM)
      _ = producer.wait()
      return 127
    }

    try? pipe.fileHandleForReading.close()
    let produced = producer.wait()
    let consumed = consumer.wait()
    Interrupts.shared.holdIfInterrupted()
    return consumed != 0 ? consumed : produced
  }

  /// Runs a shell command with both its outputs in a log file, as the task's checks run
  public static func logged(_ command: String, in directory: String, environment: [String: String], to log: String)
    -> Int32
  {
    logged(["bash", "-c", command], in: directory, environment: environment, to: log)
  }

  /// Runs a command with both its outputs in a log file, under `caffeinate -i` when the environment's PATH has it,
  /// so the Mac doesn't sleep while it runs: caffeinate starts the command as its child, holds the assertion while
  /// it runs, and exits with its status, which ends the assertion. Without caffeinate the command runs as it is.
  /// Either way it leads a group of its own, as a check, so an interruption stops everything the command started
  public static func logged(_ arguments: [String], in directory: String, environment: [String: String], to log: String)
    -> Int32
  {
    logged(arguments, in: directory, environment: environment, to: log, timeout: nil).status
  }

  /// logged, stopped once it runs past the time limit given, with whether it did
  public static func logged(
    _ arguments: [String], in directory: String, environment: [String: String], to log: String, timeout: TimeInterval?,
  ) -> (status: Int32, timedOut: Bool) {
    FileManager.default.createFile(atPath: log, contents: nil)
    guard let handle = FileHandle(forWritingAtPath: log) else {
      return (1, false)
    }

    defer { try? handle.close() }
    let awake = which("caffeinate", environment: environment) == nil ? [] : ["caffeinate", "-i"]
    return stream(
      awake + arguments, in: directory, environment: environment, output: handle, errorOutput: handle,
      input: FileHandle.nullDevice, timeout: timeout, group: true,
    )
  }

  /// Runs a tool from a cleanup an interruption runs (Interrupts.push), where every other function here would hold
  /// its caller for the exit under way, and the cleanup would never return. The tool starts apart from them, with
  /// nothing read, in a group of its own, which is killed once it runs past the limit. Returns either way.
  public static func duringInterruption(_ arguments: [String], environment: [String: String], limit: TimeInterval) {
    guard
      let child = try? Child(
        arguments, in: nil, environment: environment, input: FileHandle.nullDevice, output: FileHandle.nullDevice,
        errorOutput: FileHandle.nullDevice, group: true,
      )
    else {
      return
    }

    let end = Date().addingTimeInterval(limit)
    var status: Int32 = 0
    while waitpid(child.pid, &status, WNOHANG) == 0 {
      if Date() >= end {
        kill(-child.pid, SIGKILL)
        _ = child.wait()
        return
      }
      usleep(100_000)
    }
    Interrupts.shared.untrack(child.pid)
  }

  /// Replaces this process with the command, as a script's exec does, so the command owns the terminal. It only
  /// returns when the command can't start.
  public static func exec(_ arguments: [String], environment: [String: String]) -> Int32 {
    // The program gets the signals this tool ignores back at their defaults: an ignored disposition survives the
    // exec, and a shell can't trap a signal it started with ignored
    signal(SIGINT, SIG_DFL)
    signal(SIGTERM, SIG_DFL)
    signal(SIGHUP, SIG_DFL)
    let argv = (["env"] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    execve("/usr/bin/env", argv, envp)
    return 127
  }

  /// command -v: where the tool is on the PATH, or nil
  public static func which(_ tool: String, environment: [String: String]) -> String? {
    if tool.contains("/") {
      return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil
    }
    for directory in (environment["PATH"] ?? "").split(separator: ":") {
      let path = "\(directory)/\(tool)"
      if FileManager.default.isExecutableFile(atPath: path) {
        return path
      }
    }
    return nil
  }

  /// The SHA-256 of a file, as shasum prints it, or nil when the file is missing
  public static func sha256(of path: String) -> String? {
    guard let data = FileManager.default.contents(atPath: path) else {
      return nil
    }

    return sha256(of: data)
  }

  public static func sha256(of data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// Now, as the scripts stamp it: 2026-10-26T20:10:00Z
  public static func now() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: Date())
  }

  // MARK: Internal

  /// A word of a command line the developer runs, as the shell gives it back: as it is when the shell would neither
  /// split nor expand it, and in single quotes otherwise, such as a path with a space
  static func quoted(_ word: String) -> String {
    word.allSatisfy { $0.isLetter || $0.isNumber || "/._-+=:@,%".contains($0) }
      ? word : "'\(word.replacing("'", with: #"'\''"#))'"
  }

  // MARK: Private

  /// stream, its tool leading a group of its own when group is set, as one with a time limit has to
  private static func stream(
    _ arguments: [String], in directory: String?, environment: [String: String], output: FileHandle?,
    errorOutput: FileHandle?, input: FileHandle?, timeout: TimeInterval?, group: Bool,
  ) -> (status: Int32, timedOut: Bool) {
    guard
      let child = try? Child(
        arguments, in: directory, environment: environment, input: input ?? FileHandle.standardInput,
        output: output ?? FileHandle.standardOutput, errorOutput: errorOutput ?? FileHandle.standardError,
        group: group,
      )
    else {
      return (127, false)
    }

    let deadline = timeout.map { Deadline(pid: child.pid, after: $0) }
    let status = child.wait()
    deadline?.end()
    deadline?.settle()
    Interrupts.shared.holdIfInterrupted()
    return (status, deadline?.passed ?? false)
  }
}

// MARK: - Interrupts

/// The session's interruption, Ctrl-C, a TERM or a hangup, taken over at the start. Most tools a command runs share its
/// process group, so the terminal's Ctrl-C reaches them on its own. Either signal is passed on as a TERM to each
/// tool still running and everything under it: to the whole group of a tool that leads its own, a check or one
/// with a time limit, as the scripts' traps killed a check's whole group, which takes in a process the tool forks
/// while the interruption is under way, and to each other process ps lists under the tools. Whatever is left after
/// ten seconds is killed. Then the cleanups the commands pushed run, newest first, and the tool exits with 130, as
/// the traps did for each signal. A command that was waiting on a tool holds until then, rather than go on as if
/// the tool had failed.
public final class Interrupts: @unchecked Sendable {
  // MARK: Public

  public static let shared: Interrupts = .init()

  /// Takes over SIGINT, SIGTERM and SIGHUP, once, so a review whose terminal closes records how it ended. The tools
  /// a command runs get the default handling back.
  public func install() {
    for number in [SIGINT, SIGTERM, SIGHUP] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { [self] in fire() }
      source.resume()
      sources.append(source)
    }
  }

  public func track(_ pid: Int32) {
    lock.withLock { children.append(pid) }
  }

  public func untrack(_ pid: Int32) {
    lock.withLock { children.removeAll { $0 == pid } }
  }

  /// What to do once the tools are stopped, such as recording that a review was interrupted
  @discardableResult
  public func push(_ cleanup: @escaping () -> Void) -> Int {
    lock.withLock {
      nextID += 1
      cleanups.append((nextID, cleanup))
      return nextID
    }
  }

  /// Drops a cleanup once its command got past the step it covered. An interruption already being handled
  /// wins: the caller holds for the exit instead of going on to an end of its own.
  public func pop(_ id: Int) {
    holdIfInterrupted()
    lock.withLock { cleanups.removeAll { $0.id == id } }
  }

  /// Holds the caller while an interruption is being handled, since the exit is on its way
  public func holdIfInterrupted() {
    while lock.withLock({ triggered }) {
      sleep(60)
    }
  }

  // MARK: Private

  private let lock: NSLock = .init()
  private var children: [Int32] = []
  private var cleanups: [(id: Int, run: () -> Void)] = []
  private var nextID = 0
  private var sources: [DispatchSourceSignal] = []
  private var triggered = false

  private func fire() {
    let (roots, cleanups) = lock.withLock {
      triggered = true
      return (children, self.cleanups)
    }
    // A tool that leads a group of its own is stopped through the group, which takes in what it forks after the
    // listing, and what its parent's end left to launchd. Each other process listed gets its own TERM, once
    let groups = roots.filter { getpgid($0) == $0 }
    let pids = descendants(of: roots).filter { groups.contains(getpgid($0)) == false }
    for group in groups {
      kill(-group, SIGTERM)
    }
    for pid in pids {
      kill(pid, SIGTERM)
    }
    let running = { pids.contains { kill($0, 0) == 0 } || groups.contains { kill(-$0, 0) == 0 } }
    for _ in 0..<100 where running() {
      usleep(100_000)
    }
    for pid in pids where kill(pid, 0) == 0 {
      kill(pid, SIGKILL)
    }
    for group in groups where kill(-group, 0) == 0 {
      kill(-group, SIGKILL)
    }
    for cleanup in cleanups.reversed() {
      cleanup.run()
    }
    exit(130)
  }

  /// The tools given and every process under them, as ps lists them: a check's shell and the build it runs.
  /// ps runs apart from Shell, which would hold for the exit now under way.
  private func descendants(of roots: [Int32]) -> [Int32] {
    var childrenOf: [Int32: [Int32]] = [:]
    let listing = Pipe()
    if let ps = try? Child(
      ["ps", "-axo", "pid=,ppid="], in: nil, environment: ["PATH": "/bin:/usr/bin"], input: FileHandle.nullDevice,
      output: listing.fileHandleForWriting, errorOutput: FileHandle.nullDevice,
    ) {
      try? listing.fileHandleForWriting.close()
      let text = String(decoding: listing.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      _ = ps.wait()
      for line in text.split(separator: "\n") {
        let fields = line.split(separator: " ")
        if fields.count == 2, let pid = Int32(fields[0]), let parent = Int32(fields[1]) {
          childrenOf[parent, default: []].append(pid)
        }
      }
    }
    var found: [Int32] = []
    var pending = roots
    while let pid = pending.popLast() {
      found.append(pid)
      pending += childrenOf[pid] ?? []
    }
    return found
  }
}
