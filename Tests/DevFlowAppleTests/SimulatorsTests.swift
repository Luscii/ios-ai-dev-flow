@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// What the simulators' core reads from simctl's listings. Scripts/tests/test-simulators.sh and
/// test-xcode-project.sh run the boots themselves, through simulators.sh boot, run.sh and test.sh
struct SimulatorsTests {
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

  @Test func `a listing gives its booted and booting simulators, by name and UDID, and no other`() {
    let listing = [
      "Using Previews Device Set: '/Users/someone/Library/Developer/Xcode/UserData/Previews/Simulator Devices'",
      "== Devices ==",
      "-- iOS 27.2 --",
      "    Summit (B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6) (Booted) ",
      "    Summit hike (AAAAAAAA-0000-4000-8000-000000000001) (Shutdown) ",
      "    Summit hike (archive) (AAAAAAAA-0000-4000-8000-000000000002) (Booting) ",
      "    Summit climb (AAAAAAAA-0000-4000-8000-000000000003) (Shutting Down) ",
      "    Summit Tests (aaaaaaaa-0000-4000-8000-000000000004) (Booted)",
      "-- Unavailable: com.apple.CoreSimulator.SimRuntime.iOS-26-0 --",
      "    Old (AAAAAAAA-0000-4000-8000-000000000005) (Shutdown) (unavailable, runtime profile not found)",
    ]
    let running = Simulators.running(in: listing)
    #expect(running.map(\.name) == ["Summit", "Summit hike (archive)", "Summit Tests"])
    #expect(
      running.map(\.udid) == [
        "B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6", "AAAAAAAA-0000-4000-8000-000000000002",
        "aaaaaaaa-0000-4000-8000-000000000004",
      ]
    )
  }

  @Test func `a listing gives every simulator's name, in any state, one with parentheses of its own too`() {
    let listing = [
      "== Devices ==",
      "-- iOS 27.2 --",
      "    Summit hike (AAAAAAAA-0000-4000-8000-000000000001) (Shutdown) ",
      "    Summit hike iPad Pro 11-inch (M5) (16GB) (AAAAAAAA-0000-4000-8000-000000000002) (Booted) ",
      "-- Unavailable: com.apple.CoreSimulator.SimRuntime.iOS-26-0 --",
      "    Summit hike iPad (A16) (AAAAAAAA-0000-4000-8000-000000000003) (Shutdown) (unavailable, runtime profile not found)",
    ]
    let listed = Simulators.listed(in: listing)
    #expect(
      listed.map(\.name) == ["Summit hike", "Summit hike iPad Pro 11-inch (M5) (16GB)", "Summit hike iPad (A16)"]
    )
    #expect(listed.map(\.udid).last == "AAAAAAAA-0000-4000-8000-000000000003")
  }
}
