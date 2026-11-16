---
name: validate-ui
description: See a UI change working, its SwiftUI previews first through Xcode's MCP server, then in the simulator and on the app's other platforms what previews can't show. Use after UI work, or for "let me see it", "show me how it looks", "take a screenshot", "check it in the simulator", "demo it". Never on a real device (deploy-device); design advice is ux-design's.
---

# Validate UI Changes

Check a UI change in its previews first, and in the simulator only what previews can't show: a preview needs no install, launch, dataset or taps.

| Previews (`RenderPreview`) | The simulator |
|---|---|
| A component, such as a row, card, form field, control or chart, and the states its preview defines | Whole screens with their toolbars and sheets, navigation and every interactive flow |
| Light and dark, every Dynamic Type size, Increased Contrast, landscape, each shipped language, the Mac | Screens that read a dataset's rows or need services, the other platforms, and what one saves for another |

`<name>` is `./Scripts/config.sh name`, which names the workspace (`<name>.xcworkspace`, or `<name>.xcodeproj` without one), the app's process and the simulators; `<scheme>` and `<devBundleID>` are `config.sh scheme` and `config.sh devBundleID`. When `.dev/skills/validate-ui.md` exists, read it too: the project's own additions to this skill, such as a permission prompt a check meets. Read `.dev/datasets.md` and `.dev/platforms.md` when a check needs them.

## Previews first

Connect to Xcode's MCP server as AGENTS.md says: right after the worktree is set up, for a ticket with something to preview, with the developer's `allow-folder` permission (`xcrun mcp-server status` lists the permitted folders).

1. **Connect**: `XcodeOpenWorkspace` with this worktree's workspace, or its project, by absolute path; under Tuist, run `./Scripts/generate.sh --auto` first when it's missing. Pass the `workspaceIdentifier` it returns to every later call, or the previews render the main checkout's sources.
2. **Scheme and simulator**: `XcodeSwitchScheme` to `<scheme>` (a scheme of test targets alone can't run previews), then `XcodeSwitchRunDestination` to `./Scripts/simulators.sh phone`, this checkout's simulator; never a device. `generate.sh` resets both, and any script that builds or tests can run it, so switch both again before the next render after `build.sh`, `run.sh`, `test.sh` or a check.
3. **Render** each changed view's previews with `RenderPreview`:
   - `sourceFilePath`: the file's path in the Xcode project, from `XcodeGlob`, such as `**/SettingsView.swift`. A local package's file is under the project's folder (`<name>/Packages/<package>/Sources/…`); its path from the repository's root fails with `SourceFileNotFoundInProjectError`.
   - `previewDefinitionIndexInFile`: the file's `#Preview`, counting from 0.
   - `preferredRenderDestination`: `{"identifier": "<UDID>"}` from `./Scripts/simulators.sh phone --udid` (`ipad --udid` for an iPad), on every simulator render. Take again a render whose `renderedDestination.identifier` is another simulator's.
   - Variants the first answer lists: `previewVariantOverrides`, such as `{"Color Scheme": "Dark Appearance", "Dynamic Type": "AX 5"}`, and `previewLocalizationOverride`, such as `de`, for a shipped language.
   - The Mac, for an app that ships there: each `Color Scheme` with `platformName` `macOS`, when the first answer lists it in `renderDestinations`. It's the one check of the appearance the Mac isn't in.
4. **Look** at each `previewSnapshotPath` image: a render without errors can still be wrong. Fix and render again.
5. **Keep** the renders worth showing right after taking them, and the simulator's screenshots the same way, with `simulator`:
   ```bash
   ./Scripts/evidence.sh add preview <image>... --caption "<what it shows>" --sources <path>...
   ```
   - The caption is required: it labels the capture on the captures' page and is its alt text on the PR. Images that show different things go in calls of their own.
   - `--sources`: from the worktree's root, the narrowest files that render the capture, the view's own and those of the views and styles it draws, never a folder. A later commit that touches none keeps it current; without `--sources` it counts only for its exact commit.
   - The review's captures show the committed candidate: take them after its last change, formatting included.

- A changed component with no preview gets one, as the project's preview skill says when it has one: a building block that renders on its own. A whole screen, or a view that needs many services mocked, gets none: the simulator checks it.
- When the connection or a render fails, say so with the error, and which simulator check stood in. Never report a preview check that didn't run.
- Don't render while `build.sh` or `test.sh` runs in the worktree.
- Leave the preview simulators booted: every session and project shares them, and the wait for a slot shuts down one no session has rendered changed code on for an hour (the process doc's Simulators).
- **A preview that presents a sheet**, such as `.sheet(isPresented: .constant(true))`, lags (macOS 27.2): `Dynamic Type` doesn't reach the sheet, a snapshot can show the previous render's sheet or one mid-motion, and the Mac's leaves the sheet out. Render each configuration twice and keep the second once you've looked at it, again while it shows the earlier sheet. Take the text sizes and the Mac from a preview with nothing presented, adding one when the file has none, and report what no render showed, such as the sheet at an accessibility size. A preview of an inspector, or of the view alone, takes every variant.

## Run it in a subagent

When the check is part of a ticket and your tool has subagents (Claude's Agent tool), run the simulator work in one, on the session's model and effort (AGENTS.md), so its screenshots stay out of your conversation. Give it:

- the worktree's path, to build and install from as it is, uncommitted changes included, never making a worktree, switching branches or committing;
- what changed, each screen and state to capture, and the flags to turn on;
- the matrix, built from the ticket's acceptance criteria, not memory, item by item: every text size, device and appearance a criterion names, for every item it covers, plus the default text size for any layout change. A gap the reviewer finds costs a round of fixes;
- each capture's `--sources`, and the folder for its screenshots, such as one in the scratchpad;
- the paths of `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/validate-ui.md` the check needs, and the `workspaceIdentifier` when it renders previews (a Claude subagent shares the session's connection to Xcode);
- its rules: drive the simulator as "Drive and inspect the app" says, never with the iOS Simulator MCP tool, whose access prompt the developer can't answer from the phone; compile a Kit it edited with `./Scripts/build.sh --kit <Kit>`, into the Kit's own folder; shut down no simulator, and return a wait for a slot that names this checkout's own; and stop and return any request only the developer can grant, such as an approval, rather than wait on a prompt they can't see.

While it runs, don't build or test in the worktree. It returns each screenshot's path with a caption and alt text, what it verified and couldn't, and which checks were previews and which the simulator. Open a few of the screenshots before keeping them, and send it back for any that look wrong. When it returns a request only the developer can grant, ask them, recording the wait (AGENTS.md); when it returns a wait for a slot, handle it as AGENTS.md says.

## Run on the simulator

```bash
./Scripts/build.sh                 # generates the workspace when it's missing
./Scripts/run.sh [--flag <name>]   # boots this checkout's simulator, reinstalls the app, erasing its data, and launches it
```

- Boot only through the scripts, never `xcrun simctl boot`: `run.sh`, or for a check with no app to run, or before an install that keeps the app's data, `./Scripts/simulators.sh boot` (`--ipad` for the iPad). They wait for a free slot of the Mac's limit: handle the wait as AGENTS.md says. A preview needs no slot.
- The flow's idle step shuts the checkout's simulators down when the candidate is recorded and at `flow.sh`'s stops for the developer, not at `task.sh wait start`: boot again to resume. At any other time, once no check of the checkout is using them, shut them down yourself with `./Scripts/simulators.sh shutdown`.
- To keep the app's data, as a dataset load or a check across launches needs, install with `simctl` from the folder `build.sh` builds into (a project's own steps, such as a Watch app's, reuse `$PRODUCTS`):
  ```bash
  N=$(./Scripts/config.sh name)
  ./Scripts/simulators.sh boot                # this checkout's simulator, in a free slot
  P=$(./Scripts/simulators.sh phone --udid)   # its UDID, for simctl
  PRODUCTS=$(./Scripts/build.sh --products)   # fails until build.sh has built here
  xcrun simctl install "$P" "$PRODUCTS/$(./Scripts/config.sh configuration)-iphonesimulator/$N.app"
  xcrun simctl launch --terminate-running-process "$P" "$(./Scripts/config.sh devBundleID)"
  ```
- A development flag without `run.sh`: `SIMCTL_CHILD_<prefix>_DEVELOPMENT_FLAGS=<name> xcrun simctl launch …`, with `<prefix>` from `./Scripts/config.sh environmentPrefix`.
- A check the ticket's criteria give the iPad runs on this checkout's iPad Pro, `./Scripts/simulators.sh ipad`, created on first use and deleted with the worktree: `./Scripts/run.sh --simulator "$(./Scripts/simulators.sh ipad)"`, or `boot --ipad` and `P=$(./Scripts/simulators.sh ipad --udid)` above.

## Test data

Every check takes its rows from the same place, so it can be repeated and reviewed:

- **When `.dev/datasets.md` exists**, it says how the app loads named datasets in place: the launch argument, what each loads and how they combine, where their rows and IDs are documented, how to tell a load finished, and what it leaves set. Install with `simctl` as above, and launch with its argument. When no dataset has the rows a check needs, the same PR adds or extends one and lists it there.
- **When it doesn't**, every `run.sh` starts from an empty store, and a check types its rows in through the app. The first ticket whose check needs rows no screen can enter adds the mechanism, a Dev build launched with named recipes that load their rows in place, and writes `.dev/datasets.md`.
- Leave no hand-made rows in a store the developer keeps, typed in or set with `sqlite3`.

## Drive and inspect the app

Drive the simulator with Xcode's DeviceInteraction tools and `xcrun simctl` alone. Reach a screen by tapping there from the app's first screen, so every check takes the same path through the same rows (`.dev/datasets.md` says how to reach the screens its datasets fill). Prefer a dataset or launch arguments to a long path of taps.

- **Drive the app with DeviceInteraction**, Xcode's MCP tools, only once `run.sh` or `./Scripts/simulators.sh boot` booted `$P`, since a session boots a simulator that isn't, outside the slots:
  - **Start** a session with `DeviceInteractionStartSession` on `$P`, never a device. When its answer points to a `device-interaction` skill, go on without it: this set has none, so use the commands below.
  - **Each `DeviceInteractionSynthesize` call** with the session's key runs one command, or none to only read, and returns a screenshot and the UI hierarchy, a system alert's included, with each element's hit point (Xcode 27.2):
    - `t <x> <y>` taps at a hit point from the latest hierarchy, never a position guessed from a screenshot, and flips a SwiftUI `Toggle` too;
    - `mt` touches through positions in brackets, each followed by the seconds to the next, or after the last, the seconds it holds: `mt [680 1000] 0.5 [680 400] 0.3` scrolls a list up;
    - `sender keyboard kbd <text>` types into the field that has the focus, as the call's last command, with `\u{000A}` for Return;
    - `w <seconds>` waits;
    - `orientation landscapeLeft` rotates, and `orientation portrait` turns back: the orientation holds after the session ends.
  - **End** with `DeviceInteractionEndSession` once done, since an open session costs. "Session doesn't exist anymore" means it ended already.
  - Codex's block allows the three calls without asking. A Claude developer allows them in their own settings' `permissions.allow`, as `mcp__xcode__DeviceInteractionStartSession`, `mcp__xcode__DeviceInteractionSynthesize` and `mcp__xcode__DeviceInteractionEndSession`, so a check doesn't stop at each call.
- **Wait about 1.5 s after each tap** before a screenshot, or it may show the screen before the tap.
- **Screenshots**: `xcrun simctl io "$P" screenshot <screenshots>/<what>.png`, at the device's full resolution, then look at the image rather than trusting the command. DeviceInteraction's are at 1x, for reading the screen.
- **A permission**: grant it before the launch with `xcrun simctl privacy "$P" grant <service> <devBundleID>`, for calendar, contacts, location, photos, media-library, microphone, motion, reminders or siri, so no prompt shows. Notifications and Health have no grant: tap through their prompt at its button's hit point, and say so in the report. `xcrun simctl privacy "$P" reset all <devBundleID>` brings back Calendar's and Health's prompts. The notifications prompt comes back only after `xcrun simctl uninstall "$P" <devBundleID>`, `./Scripts/simulators.sh shutdown`, then `./Scripts/run.sh`; without them the app's first request is denied with no prompt. The shutdown is the session's: a subagent returns this step to it, and goes on once the session ran it.
- **Face ID**: enroll a face with `xcrun simctl spawn "$P" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1`, then `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit.enrollmentChanged`. While the app's prompt shows, `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.match` passes it, and `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.nomatch` fails it, with an alert the hierarchy lists.
- **What nothing drives**: a control by its label, only at its hit point; the Face ID prompt itself, which no hierarchy lists; and a live view of the simulator. Say in the report what a check couldn't reach.
- **An iPad's compact width** is a narrow window: drag its bottom-right handle, about 14 pt inside the window's corner in the latest hierarchy, with `mt`. On an iPad Pro 13-inch in portrait (iPadOS 27.2), `mt [1018 1362] 0.5 [800 1362] 0.6 [400 1362] 1.0 [400 1362] 0.4` gives 375 pt, and `mt [690 1362] 0.5 [850 1362] 0.6 [1031 1374] 1.0 [1031 1374] 0.4` restores the full size. Relaunch the app at that width (`xcrun simctl launch --terminate-running-process`) to see what it opens on, and restore the size after: it holds, as the orientation does.
- **Appearance, text size, language**: `xcrun simctl ui "$P" appearance dark`, `xcrun simctl ui "$P" content_size extra-extra-large`, and `xcrun simctl launch "$P" "<devBundleID>" -AppleLanguages "(es)"` for a shipped language.
- **Logs**: `./Scripts/logs.sh` streams the app's console output, `--mac` the Mac's: run it in the background, reproduce, then stop it.

## Other platforms

Check a change on each platform `./Scripts/config.sh platforms` lists whose screens it touches, and on the iPhone what one saves for another. A check that reaches the Mac follows [mac.md](mac.md), beside this skill.

- **When `.dev/platforms.md` exists**, it has the project's steps per platform: the screenshots and appearances each takes, and what to read back. A Watch's check boots this checkout's iPhone with its paired Watch, `./Scripts/simulators.sh watch`, with `./Scripts/simulators.sh boot --watch`, two slots in one turn.
- **When it doesn't**, for a platform beyond the iPhone and the Mac: boot its simulator through the scripts, a Watch with `boot --watch`, install its app from `$PRODUCTS` with `xcrun simctl install` on its UDID (`./Scripts/simulators.sh watch --udid` for a Watch), take its screenshots as on the iPhone, and write the steps into `.dev/platforms.md` in the same PR.

## Checklist

1. The changed components' previews in light **and** dark, on the Mac too when the app ships there, and at an accessibility text size when the change involves text layout.
2. The changed screens in the simulator in light **and** dark, and at one larger Dynamic Type size when the change involves text layout.
3. A list's empty state, when the change touches one: the empty dataset `.dev/datasets.md` names, or a fresh install without one.
4. Reduce Motion, when the change adds animation: the simulator's Settings › Accessibility, or code that respects `accessibilityReduceMotion`.
5. Each other platform's changed screens and states, and what it saved for another.
6. The report, with the screenshots: what was verified, by previews or in the simulator, and what wasn't.

Never deploy to a real device to validate: simulator only (`deploy-device`).
