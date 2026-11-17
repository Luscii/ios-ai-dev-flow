@testable import DevFlow
@testable import DevFlowApple
import Foundation
import Testing

/// What the scripts ask simctl of a simulator: whether an app is installed on it, and its boot when no listing
/// shows it running. Scripts/tests/test-simulators.sh and test-xcode-project.sh run simulators.sh boot, run.sh and
/// test.sh themselves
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

  @Test func `boot boots only the simulators no listing shows running, and a run owns one from before its boot`()
    throws
  {
    let fixture = Fixture()
    fixture.write(
      "devices",
      "== Devices ==\n-- iOS 27.0 --\n    Lantern (A) (Shutdown) \n    Lantern Tests (B) (Booted) \n    Mini (C) (Booting) \n",
    )
    fixture.fakeTool(
      "xcrun",
      """
      case "$2" in
        list) cat "\(fixture.root)/devices" ;;
        boot)
          echo "$3" >> "\(fixture.root)/boots"
          [ ! -e "\(fixture.root)/fails" ] || exit 1
          ;;
      esac
      """,
    )
    let ctx = fixture.context
    var started = 0
    // Booted and booting simulators are left as they are, and the run owns none of them
    #expect(try Simulators.boot(udids: ["B", "C"], ctx) { started += 1 } == [])
    #expect(started == 0)
    #expect(try Simulators.boot(udids: ["A", "B"], ctx) { started += 1 } == ["A"])
    #expect(started == 1)
    #expect(try String(contentsOfFile: "\(fixture.root)/boots", encoding: .utf8) == "A\n")
    // A boot that fails may leave the simulator booting, so the run owns it from before the boot
    fixture.write("fails", "")
    let failed = #expect(throws: Failure.self) { try Simulators.boot(udids: ["A"], ctx) { started += 1 } }
    #expect(failed?.message == "Couldn't boot the simulator A")
    #expect(started == 2)
  }
}
