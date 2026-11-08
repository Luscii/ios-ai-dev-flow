Kind: minor

- validate-ui works on Xcode 27.2, which has no Simulator app:
  - It rotates a simulator with Xcode's DeviceInteraction, `DeviceInteractionSynthesize` with `orientation landscapeLeft`. DeviceHub, which replaces the Simulator app, ignores the Simulator's `DevicePreferences`, and RocketSim can't rotate.
  - Where RocketSim reads nothing, as on an iPad Pro simulator, whose `elements` come back empty on a 0×0 canvas, it taps at positions from DeviceInteraction's hierarchy, in place of Computer Use on the Simulator window.
  - It gives `RenderPreview` a file by its path in the Xcode project, which `XcodeGlob` gives. Xcode refuses a local package's file by its path from the repository's root, with `SourceFileNotFoundInProjectError`. Codex's block approves `XcodeGlob` with the other calls of a preview check.
  - It asks for the narrowest `--sources` that render a capture, the view's file and those of what it draws. A capture kept with a whole `Sources` folder goes stale on any fix there.
- validate-ui's Other platforms has the Mac's steps, which each project's `.dev/skills/validate-ui.md` carried: build, run, a screenshot of the app's window, window sizes, menus and keys, and how to keep a screenshot, with `evidence.sh add simulator`.
  - They take the instance `run.sh --mac` opened, by the bundle path it prints and `./Scripts/config.sh devBundleID`, since `run.sh` leaves an older one running. Its window comes from the window server, which needs no permission.
  - The steps name the three permissions they need of the terminal, which only the developer gives: Screen Recording for `screencapture`, and Accessibility and Automation of System Events for clicks, keys and window sizes.
  - The running app shows the Mac's own appearance, and previews rendered on the Mac check the other one. Nothing outside an app switches its appearance alone on macOS 27.2, and the projects' `defaults write -g AppleInterfaceStyle Dark` changed the developer's whole Mac.
- `doctor` warns, for a project the apple set ships on the Mac, of each of Screen Recording, Accessibility and Automation of System Events that the terminal lacks, with where in System Settings to allow it. It reads macOS's answers without a prompt, and launches System Events hidden, since macOS answers for a running app only.
- `ui.detect` reads the changes outside `Scripts/` and `.dev/`, the flow's tooling, which no screen shows. A candidate whose changes match only there needs no capture and no `--no-ui-reason`. In 3.1.0, every migration's candidate stopped on the old engine's deleted Swift under `Scripts/Tool`, where a line such as `state.timingsText(…)` matched the template's `Text\(`. A match elsewhere, a deleted line included, still counts.
- Migration: none. A project can drop the Mac's steps from its `.dev/skills/validate-ui.md`, keeping what's its own, and its bump's install writes Codex's block with `XcodeGlob`.

## History

- **2026-11-08**: validate-ui for Xcode 27.2 and the Mac, and `ui.detect` without the flow's tooling, for the gaps the adoption review of 2026-11-07 and the first feature run on 3.1.0 in a project found.
  - Xcode 27.2's DeviceHub ignores the Simulator's preferences, and RocketSim couldn't rotate a simulator or read an iPad Pro one, so the skill rotates and taps with Xcode's DeviceInteraction.
  - The Mac's steps were the same in five projects' notes and needed permissions nothing named or checked: a check waited two minutes on a prompt the developer couldn't see, then failed. The skill has the steps and names the permissions, and doctor warns of each the terminal lacks. The window comes from the window server, which needs no permission, so Automation is needed of System Events alone, which doctor can read.
  - Nothing outside an app switches its appearance alone on macOS 27.2: an app launched with `-AppleInterfaceStyle Dark` still drew light. So the developer chose previews rendered on the Mac for the appearance the Mac isn't in ("Previews on the Mac"), over switching the whole Mac for the screenshots or a launch option each app's Dev build would read.
  - `ui.detect` skips `Scripts/` and `.dev/`, as the developer chose ("Tooling paths only"), after every 3.1.0 migration's candidate stopped on an old engine's deleted line. Deleted lines elsewhere still match, since removing a view's line changes a screen.
