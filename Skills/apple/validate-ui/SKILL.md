---
name: validate-ui
description: See a UI change working and take its captures, its SwiftUI previews first through Xcode's MCP server, then in the simulator and on the app's other platforms what previews can't show. Use after UI work, for a visual candidate's captures, or for "let me see it", "show me how it looks", "take a screenshot", "check it in the simulator", "demo it". Never on a real device (deploy-device); design advice is ux-design's.
---

# Validate UI Changes

Check a UI change in its previews first, and in the simulator only what previews can't show: a preview needs no install, launch, dataset or taps.

| Previews (`RenderPreview`) | The simulator |
|---|---|
| A component, such as a row, card, form field, control or chart, and the states its preview defines | Whole screens with their toolbars and sheets, navigation and every interactive flow |
| The variants the ticket names: an appearance, a text size, Increased Contrast, landscape, a shipped language, the Mac | Screens that read a dataset's rows or need services, the other platforms, and what one saves for another, in one appearance at the default text size |

The names the steps use:

- `<name>` is `./Scripts/config.sh name`. It names the workspace (`<name>.xcworkspace`, or `<name>.xcodeproj` without one, in the folder the config's `project.folder` names, or at the root when it names none) and the simulators.
- `<appName>` is `./Scripts/config.sh appName`. It names the built app (`<appName>.app`) and its process: `<name>`, unless the config sets `project.appName`.
- `<scheme>` is `./Scripts/config.sh scheme`.
- `<devBundleID>` is `./Scripts/config.sh devBundleID`.

The project's own files:

- When `.dev/skills/validate-ui.md` exists, read it too: the project's own additions to this skill, such as a permission prompt a check meets.
- Read `.dev/datasets.md` and `.dev/platforms.md` when a check needs them. "Test data" and "Other platforms" say what to do without one.

## Previews first

Connect to Xcode's MCP server when AGENTS.md says to: right after the worktree is set up, for a ticket with something to preview. The connection needs the developer's `allow-folder` permission, and `xcrun mcp-server status` lists the permitted folders.

1. **Connect**: call `XcodeOpenWorkspace` with this worktree's workspace, or its project, by absolute path.
   - Under Tuist, run `./Scripts/generate.sh --auto` first when the workspace is missing.
   - Pass the `workspaceIdentifier` it returns to every later call, or the previews render the main checkout's sources.
2. **Scheme and simulator**: call `XcodeSwitchScheme` with `<scheme>`, then `XcodeSwitchRunDestination` with `./Scripts/simulators.sh phone`, this checkout's simulator, never a device.
   - A scheme of test targets alone can't run previews.
   - `generate.sh` resets both, and any script that builds or tests can run it. Switch both again before the next render after `build.sh`, `test.sh` or a check.
3. **Render** each changed view's previews with `RenderPreview`:
   - `sourceFilePath`: the file's path in the Xcode project, from `XcodeGlob`, such as `**/SettingsView.swift`. A local package's file is under the project's folder (`<name>/Packages/<package>/Sources/…`). Its path from the repository's root fails with `SourceFileNotFoundInProjectError`.
   - `previewDefinitionIndexInFile`: the file's `#Preview`, counting from 0.
   - `preferredRenderDestination`: `{"identifier": "<UDID>"}`, on every simulator render, with the UDID `./Scripts/simulators.sh phone --udid` prints (`ipad --udid` for an iPad). Take again a render whose `renderedDestination.identifier` is another simulator's.
   - Each variant the ticket names, of those the first answer lists: `previewVariantOverrides`, such as `{"Color Scheme": "Dark Appearance", "Dynamic Type": "AX 5"}`, and for a shipped language `previewLocalizationOverride`, such as `de`.
   - The Mac, when the ticket names it and the app ships there: render each appearance the ticket names with `preferredRenderDestination` `{"platformName": "macOS"}`, when the first answer lists it in `renderDestinations`. These renders are the one check of the appearance the Mac isn't in.
4. **Look** at each `previewSnapshotPath` image: a render without errors can still be wrong. Fix and render again.
5. **Keep** the renders worth showing, right after taking them:
   ```bash
   ./Scripts/evidence.sh add preview <image>... --caption "<what it shows>" --sources <path>...
   ```
   - Keep the simulator's screenshots the same way, with `simulator` in place of `preview`.
   - `--caption` is required: it labels the capture on the captures' page and is its alt text on the PR. Images that show different things go in calls of their own.
   - `--sources` takes the narrowest files that render the capture, from the worktree's root: the view's own, and those of the views and styles it draws, never a folder. A later commit that touches none of them keeps the capture current. Without `--sources`, the capture counts only for its exact commit.
   - Take the review's captures once the candidate's code review is answered, after its last change, formatting included. They show the committed candidate, so a code finding's fix never takes them again.

While you check previews:

- **A changed component with no preview** gets one, a building block that renders on its own, as the project's preview skill says when it has one. A whole screen, or a view that needs many services mocked, gets none: the simulator checks it.
- **When the connection or a render fails**, say so with the error, and say which simulator check stood in. Never report a preview check that didn't run.
- Don't render while `build.sh` or `test.sh` runs in the worktree.
- Leave the preview simulators booted: they're Xcode's, every session and project shares them, and no script of the flow shuts one down.
- **A preview that presents a sheet**, such as `.sheet(isPresented: .constant(true))`, lags (macOS 27.2): `Dynamic Type` doesn't reach the sheet, a snapshot can show the previous render's sheet or one mid-motion, and the Mac's render leaves the sheet out.
  - Render each configuration twice, and keep the second once you've looked at it. Render again while it shows the earlier sheet.
  - Take the text sizes and the Mac the ticket names from a preview with nothing presented, adding one when the file has none.
  - Report what no render showed, such as the sheet at an accessibility size.
  - A preview of an inspector, or of the view alone, takes every variant the ticket names.

## Run it in a subagent

When the check is part of a ticket and your tool has subagents (Claude's Agent tool), run the simulator work in one, on the session's model and effort (AGENTS.md), so its screenshots stay out of your conversation. Put these three lists in its prompt.

Give it:

- The worktree's path.
- What changed: each screen and state to capture, and the flags to turn on.
- The matrix, built item by item from the ticket's variants, not from memory: the previews in each variant a criterion names, and the simulator's interactions in one appearance at the default text size, with a variant previews can't show. A gap the reviewer finds costs a round of fixes.
- Each capture's `--sources`.
- The folder for its screenshots, such as one in the scratchpad.
- The paths of `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/validate-ui.md`, each when it exists and the check needs it.
- The `workspaceIdentifier`, when it renders previews. A Claude subagent shares the session's connection to Xcode.

Its rules:

- Build and install from the worktree as it is, uncommitted changes included. Never make a worktree, switch branches or commit.
- Drive the simulator as this skill's "Drive and inspect the app" says, never with the iOS Simulator MCP tool, whose access prompt the developer can't answer from the phone.
- Compile a Kit you edited with `./Scripts/build.sh --kit <Kit>`, which builds into the Kit's own folder.
- Shut down no simulator.
- Stop and return any request only the developer can grant, such as an approval, rather than wait on a prompt they can't see.

What it returns:

- Each screenshot's path, with a caption and alt text.
- What it verified, and what it couldn't.
- Which checks were previews, and which the simulator.

While it runs, don't build or test in the worktree. Once it returns:

- Open a few of the screenshots before keeping them, and send it back for any that look wrong.
- When it returns a request only the developer can grant, ask the developer.

## Run on the simulator

```bash
./Scripts/build.sh                 # generates the workspace when it's missing
./Scripts/run.sh [--flag <name>]   # boots this checkout's simulator, reinstalls the app, erasing its data, and launches it
```

- **Build again after every edit**, a fix's included, before the captures: `./Scripts/build.sh`. `run.sh` and `build.sh --products` build nothing, and refuse an app built before a source of the checkout changed, naming the file.
  - A `--configuration` or `--device` build alone doesn't clear the refusal.
  - Every file git lists counts as a source, a text file of release notes included. Only a test, and a Markdown file outside a `Sources` or `Resources` folder, refuse nothing.
- **Boot only through the scripts**, never with `xcrun simctl boot`. They boot the simulator at once and wait until it finished booting.
  - `./Scripts/run.sh` boots it to run the app.
  - `./Scripts/simulators.sh boot` boots it for a check with no app to run, or before an install that keeps the app's data.
- **Shutting down**: the flow's idle step shuts the checkout's simulators down when the candidate is recorded, when its captures are, and at each of `flow.sh`'s stops for the developer. Boot again to resume. At any other time, once no check of the checkout is using them, shut them down yourself with `./Scripts/simulators.sh shutdown`.
- **To keep the app's data**, as a dataset load or a check across launches needs, install with `simctl` from the folder `build.sh` builds into. Each line runs only once the one before passed, so a refused `--products` installs and launches nothing:
  ```bash
  N=$(./Scripts/config.sh appName) &&
    PRODUCTS=$(./Scripts/build.sh --products) &&   # refused until build.sh built here, and after a source changed
    ./Scripts/simulators.sh boot &&                # this checkout's simulator
    P=$(./Scripts/simulators.sh phone --udid) &&   # its UDID, for simctl
    xcrun simctl install "$P" "$PRODUCTS/$(./Scripts/config.sh configuration)-iphonesimulator/$N.app" &&
    xcrun simctl launch --terminate-running-process "$P" "$(./Scripts/config.sh devBundleID)"
  ```
  A project's own steps, such as a Watch app's, reuse `$PRODUCTS`.
- **A development flag without `run.sh`**: set it on that chain's launch, with `<prefix>` from `./Scripts/config.sh environmentPrefix`: `SIMCTL_CHILD_<prefix>_DEVELOPMENT_FLAGS=<name> xcrun simctl launch --terminate-running-process "$P" "$(./Scripts/config.sh devBundleID)"`.
- **The iPad**: when the ticket's criteria give the iPad a check, follow [ipad.md](ipad.md), beside this skill. It has the checkout's iPad simulator, the iPad a criterion names, and an iPad's compact width.

## Test data

Every check takes its rows from the same place, so it can be repeated and reviewed.

- **When `.dev/datasets.md` exists**, it says how the app loads named datasets in place: the launch argument, what each loads and how they combine, where their rows and IDs are documented, how to tell a load finished, and what it leaves set.
  - Install with `simctl` as "Run on the simulator" shows, and launch with the dataset's argument in that same chain, after `&&`. A launch on a line of its own runs after a refused install too, on the app the simulator already had.
  - When no dataset has the rows a check needs, add or extend one in the same PR, and list it there.
- **When it doesn't**, every `run.sh` starts from an empty store, and a check types its rows in through the app.
  - The first ticket whose check needs rows no screen can enter adds the mechanism, a Dev build launched with named recipes that load their rows in place, and writes `.dev/datasets.md`.
- Leave no hand-made rows in a store the developer keeps, whether typed in or set with `sqlite3`.

## Drive and inspect the app

Drive the simulator with Xcode's DeviceInteraction tools and `xcrun simctl` alone. `$P` is the simulator's UDID, which `./Scripts/simulators.sh phone --udid` prints.

- **Reach a screen** by tapping there from the app's first screen, so every check takes the same path through the same rows. Prefer a dataset or launch arguments to a long path of taps. `.dev/datasets.md`, when it exists, says how to reach the screens its datasets fill.
- **Drive the app with DeviceInteraction**, Xcode's MCP tools, only once `run.sh` or `./Scripts/simulators.sh boot` booted `$P`. A session boots a simulator that isn't booted, without the scripts' wait for the boot to finish.
  - **Start** a session with `DeviceInteractionStartSession` on `$P`, never a device. When its answer points to a `device-interaction` skill, go on without it: this set has none, so use the commands below.
  - **Each `DeviceInteractionSynthesize` call** with the session's key runs one command, or none to only read. It returns a screenshot and the UI hierarchy, a system alert's included, with each element's hit point (Xcode 27.2). Its commands:
    - `t <x> <y>` taps at a hit point from the latest hierarchy, never a position guessed from a screenshot. It flips a SwiftUI `Toggle` too.
    - `mt` touches through positions in brackets, each followed by the seconds to the next, or after the last, the seconds it holds: `mt [680 1000] 0.5 [680 400] 0.3` scrolls a list up.
    - `sender keyboard kbd <text>` types into the field that has the focus, as the call's last command, with `\u{000A}` for Return.
    - `w <seconds>` waits.
    - `orientation landscapeLeft` rotates, and `orientation portrait` turns back. The orientation holds after the session ends.
  - **End** the session with `DeviceInteractionEndSession` once done, since an open session costs. "Session doesn't exist anymore" means it ended already.
  - **Allowing the three calls**, so a check doesn't stop at each one: Codex's block allows them without asking. A Claude developer allows them in their own settings' `permissions.allow`, as `mcp__xcode__DeviceInteractionStartSession`, `mcp__xcode__DeviceInteractionSynthesize` and `mcp__xcode__DeviceInteractionEndSession`.
- **Wait about 1.5 s after each tap** before a screenshot, or it may show the screen before the tap.
- **Screenshots**: `xcrun simctl io "$P" screenshot <screenshots>/<what>.png`, at the device's full resolution, into a folder of your own, such as one in the scratchpad. Look at the image rather than trusting the command. DeviceInteraction's screenshots are at 1x, for reading the screen.
- **A permission prompt, or Face ID**: follow [prompts.md](prompts.md), beside this skill. It has the grants that keep a prompt from showing, how to bring a prompt back, and how to enroll, pass and fail Face ID.
- **What nothing drives**: a control by its label, only at its hit point; the Face ID prompt itself, which no hierarchy lists; and a live view of the simulator. Say in the report what a check couldn't reach.
- **Appearance, text size, language**:
  - `xcrun simctl ui "$P" appearance dark`
  - `xcrun simctl ui "$P" content_size extra-extra-large`
  - `xcrun simctl launch "$P" "<devBundleID>" -AppleLanguages "(es)"`, for a shipped language.
- **Logs**: `./Scripts/logs.sh` streams the app's console output, and `./Scripts/logs.sh --mac` the Mac's. Run it in the background, reproduce, then stop it.

## Other platforms

Check a change on each platform `./Scripts/config.sh platforms` lists whose screens it touches. Check on the iPhone what one platform saves for another.

- **The Mac**: a check that reaches it follows [mac.md](mac.md), beside this skill.
- **A Watch**: its check boots this checkout's iPhone with its paired Watch, `./Scripts/simulators.sh watch`, with `./Scripts/simulators.sh boot --watch`.
- **When `.dev/platforms.md` exists**, it has the project's steps per platform: the screenshots and appearances each takes, and what to read back.
- **When it doesn't**, for a platform beyond the iPhone and the Mac:
  1. Boot its simulator through the scripts, a Watch with `./Scripts/simulators.sh boot --watch`.
  2. Install its app from `$PRODUCTS` with `xcrun simctl install` on its UDID, which `./Scripts/simulators.sh watch --udid` prints for a Watch.
  3. Take its screenshots as on the iPhone.
  4. Write the steps into `.dev/platforms.md` in the same PR.

## Checklist

1. The changed components' previews in each variant the ticket names, on the Mac too when it names the Mac.
2. The changed screens' interactions in the simulator, in one appearance at the default text size, and in a variant the ticket names that previews can't show.
3. A list's empty state, when the change touches one: the empty dataset `.dev/datasets.md` names, or a fresh install without one.
4. Reduce Motion, when the change adds animation: the simulator's Settings › Accessibility, or code that respects `accessibilityReduceMotion`.
5. Each other platform's changed screens and states, and what it saved for another.
6. The report, with the screenshots: what was verified, by previews or in the simulator, and what wasn't.

Never deploy to a real device to validate: simulator only (`deploy-device`).
