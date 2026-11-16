@testable import DevFlow
@testable import DevFlowApple
import Foundation
import TaskEngine
import Testing

/// The limit on booted simulators and what a listing counts toward it. Scripts/tests/test-simulators.sh and
/// test-xcode-project.sh run the wait itself, through simulators.sh wait, run.sh and test.sh
struct SimulatorSlotsTests {
  static let gigabyte: UInt64 = 1 << 30

  @Test func `a Mac takes a booted simulator for each 8 GB of its memory, rounded down, and at least one`() {
    #expect(SimulatorSlots.limit(memory: 36 * Self.gigabyte) == 4)
    #expect(SimulatorSlots.limit(memory: 64 * Self.gigabyte) == 8)
    #expect(SimulatorSlots.limit(memory: 16 * Self.gigabyte) == 2)
    #expect(SimulatorSlots.limit(memory: 16 * Self.gigabyte - 1) == 1)
    #expect(SimulatorSlots.limit(memory: 8 * Self.gigabyte) == 1)
    #expect(SimulatorSlots.limit(memory: 4 * Self.gigabyte) == 1)
    #expect(SimulatorSlots.limit(memory: 0) == 1)
  }

  @Test func `the settings' value replaces the one the Mac's memory gives`() throws {
    let fixture = Fixture()
    fixture.fakeTool("sysctl", "echo \(32 * Self.gigabyte)")
    #expect(try SimulatorSlots.limit(fixture.context) == 4)
    fixture.write("home/.config/dev-flow/settings", "DEV_FLOW_SIMULATORS=7\n")
    #expect(try SimulatorSlots.limit(fixture.context) == 7)
  }

  @Test(arguments: ["0", "-2", "2.5", "four", ""])
  func `a value that isn't a whole number from 1 up is refused, with its file and line`(value: String) {
    let fixture = Fixture()
    fixture.write("home/.config/dev-flow/settings", "# This Mac\nDEV_FLOW_SIMULATORS=\(value)\n")
    let refusal = #expect(throws: Failure.self) { try SimulatorSlots.limit(fixture.context) }
    #expect(
      refusal?.message
        == "\(fixture.root)/home/.config/dev-flow/settings:2: DEV_FLOW_SIMULATORS=\(value) isn't a whole number from 1 up"
    )
  }

  @Test func `the Mac's lock says what its holder is doing while that process runs, and nothing once it's emptied`()
    throws
  {
    let fixture = Fixture()
    let ctx = fixture.context
    let lock = try #require(try SimulatorSlots.lock(ctx))
    defer { close(lock) }
    SimulatorSlots.tell(lock, "booting a simulator", ctx)
    let said = SimulatorSlots.holder(ctx)
    #expect(said?.hasPrefix("booting a simulator: process \(getpid()), ") == true)
    #expect(said?.contains(", in \(ctx.root), since ") == true)
    SimulatorSlots.tell(lock, nil, ctx)
    #expect(SimulatorSlots.holder(ctx) == nil)
    // A holder that ended without emptying it, as an interrupted one does, says nothing
    try "2147483646\ncounting the booted simulators: process 2147483646, run.sh, in /x, since 10:00:00"
      .write(toFile: SimulatorSlots.lockPath(ctx), atomically: false, encoding: .utf8)
    #expect(SimulatorSlots.holder(ctx) == nil)
  }

  @Test func `a wait that passes after a third of its limit notes itself on the task, with what held the slots`()
    throws
  {
    let fixture = Fixture()
    fixture.repository(branch: "feat/lamp")
    // One slot, which Summit holds until the second the file names, the other sets listing nothing
    fixture.write("home/.config/dev-flow/settings", "DEV_FLOW_SIMULATORS=1\n")
    fixture.fakeTool(
      "xcrun",
      """
      [ "$2" != "--set" ] || exit 1
      echo "== Devices =="
      [ "$(date +%s)" -ge "$(cat "\(fixture.root)/until")" ] || echo "    Summit (B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6) (Booted) "
      """,
    )
    let ctx = fixture.context.with(["DEV_FLOW_SLOT_TIMEOUT": "4", "DEV_FLOW_SLOT_REPORT": "0.3", "DEV_FLOW_CHECK": nil])
    let task = try DevFlow.Task.current(ctx)
    let config = try JSONDecoder().decode(JSON.self, from: Data(Fixture.config.utf8))
    try task.save(
      TaskState.start(
        task: task.name, kind: "ticket", branch: "feat/lamp", model: "claude-opus-5-5", effort: "high", config: config,
        now: "2026-11-16T10:00:00Z",
      )
    )
    // Held for over 2 seconds, past a third of the 4-second limit
    fixture.write("until", "\(Int(Date().timeIntervalSince1970) + 3)\n")
    let messages = Log.Capture()
    let admitted = try Log.$capture.withValue(messages) { try SimulatorSlots.admit([], ctx) { _, _, _ in } }
    #expect(admitted && messages.contains("Couldn't note") == false)
    let notes = task.runLog().entries.filter { $0["kind"] == "note" }.compactMap { $0["text"].string }
    #expect(notes.count == 1)
    #expect(notes.first?.hasPrefix("Waited 2s for a simulator slot (") == true)
    #expect(notes.first?.hasSuffix("), which these held: Summit") == true)
  }

  @Test func `an app is installed when simctl listapps lists it, and a listing that fails or can't be read can't say`()
    throws
  {
    let fixture = Fixture()
    fixture.fakeTool(
      "xcrun",
      """
      [ ! -e "\(fixture.root)/fails" ] || { echo "No devices are booted." >&2; exit 149; }
      [ ! -e "\(fixture.root)/garbled" ] || { echo "{ not a list"; exit 0; }
      printf '%s\\n' '{' '    "com.apple.mobilesafari" =     {' '        CFBundleIdentifier = "com.apple.mobilesafari";' \\
        '    };' '}'
      """,
    )
    let ctx = fixture.context
    #expect(try Simulators.installed("com.apple.mobilesafari", on: "U", ctx))
    #expect(try Simulators.installed("com.example.lantern", on: "U", ctx) == false)
    fixture.write("fails", "")
    let failed = #expect(throws: Failure.self) { try Simulators.installed("com.example.lantern", on: "U", ctx) }
    #expect(failed?.message == "xcrun simctl listapps U failed: No devices are booted.")
    fixture.remove("fails")
    fixture.write("garbled", "")
    let garbled = #expect(throws: Failure.self) { try Simulators.installed("com.example.lantern", on: "U", ctx) }
    #expect(garbled?.message == "Couldn't read the apps xcrun simctl listapps U lists")
  }

  @Test func `a listing's booted and booting simulators count, by name and UDID, and no other`() {
    let listing = [
      "Using Previews Device Set: '/Users/someone/Library/Developer/Xcode/UserData/Previews/Simulator Devices'",
      "== Devices ==",
      "-- iOS 27.2 --",
      "    Summit (B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6) (Booted) ",
      "    Summit race (AAAAAAAA-0000-4000-8000-000000000001) (Shutdown) ",
      "    Summit race (archive) (AAAAAAAA-0000-4000-8000-000000000002) (Booting) ",
      "    Summit climb (AAAAAAAA-0000-4000-8000-000000000003) (Shutting Down) ",
      "    Summit Tests (aaaaaaaa-0000-4000-8000-000000000004) (Booted)",
      "-- Unavailable: com.apple.CoreSimulator.SimRuntime.iOS-26-0 --",
      "    Old (AAAAAAAA-0000-4000-8000-000000000005) (Shutdown) (unavailable, runtime profile not found)",
    ]
    let running = SimulatorSlots.running(in: listing)
    #expect(running.map(\.name) == ["Summit", "Summit race (archive)", "Summit Tests"])
    #expect(
      running.map(\.udid) == [
        "B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6", "AAAAAAAA-0000-4000-8000-000000000002",
        "aaaaaaaa-0000-4000-8000-000000000004",
      ]
    )
  }

  @Test func `a preview's boot reads in minutes, and in hours from two hours on`() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let before = { (seconds: TimeInterval) in SimulatorSlots.booted(now.addingTimeInterval(-seconds), now: now) }
    #expect(before(30) == "booted 0 minutes ago")
    #expect(before(60) == "booted 1 minute ago")
    #expect(before(5 * 60 + 59) == "booted 5 minutes ago")
    #expect(before(119 * 60) == "booted 119 minutes ago")
    #expect(before(2 * 3600) == "booted 2 hours ago")
    #expect(before(-90) == "booted 0 minutes ago")
  }

  @Test func `ps's elapsed time reads in seconds, with its hours and days when it gives them`() {
    #expect(SimulatorSlots.elapsed("05:09") == 309)
    #expect(SimulatorSlots.elapsed("02:00:01") == 7201)
    #expect(SimulatorSlots.elapsed("1-01:00:00") == 90000)
    #expect(SimulatorSlots.elapsed("12") == nil)
    #expect(SimulatorSlots.elapsed("a:00") == nil)
    #expect(SimulatorSlots.elapsed("x-01:00:00") == nil)
  }

  @Test func `the previews' listing gives each one's boot by UDID, and nothing when it fails`() throws {
    let fixture = Fixture()
    let devices = """
      {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
        {"udid": "DDDDDDDD-0000-4000-8000-000000000001", "name": "iPhone 18 Pro", "lastUsedAt": "2026-11-12T14:02:33Z"},
        {"udid": "DDDDDDDD-0000-4000-8000-000000000002", "name": "iPad Pro 11-inch (M5)"},
        {"udid": "DDDDDDDD-0000-4000-8000-000000000003", "name": "iPhone 17", "lastUsedAt": "yesterday"}]}}
      """
    fixture.fakeTool("xcrun", "cat <<'EOF'\n\(devices)\nEOF")
    let used = SimulatorSlots.previewsLastUsed(fixture.context, within: 5)
    #expect(
      try used == [
        "DDDDDDDD-0000-4000-8000-000000000001": #require(ISO8601DateFormatter().date(from: "2026-11-12T14:02:33Z"))
      ]
    )
    fixture.fakeTool("xcrun", "exit 1")
    #expect(SimulatorSlots.previewsLastUsed(fixture.context, within: 5).isEmpty)
  }
}
