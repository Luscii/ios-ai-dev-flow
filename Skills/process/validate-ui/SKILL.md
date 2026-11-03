---
name: validate-ui
description: Run Tepuy on the iOS Simulator, and its Watch app on a paired Watch simulator, and visually verify a feature or UI change — screenshots, log streaming, interaction. Use when the user says "let me see it", "show me how it looks", "does it actually work", "run it and check", "take a screenshot", "check it in the simulator", "try it out", "demo it", or after finishing UI work that should be confirmed in the running app rather than just compiled or unit-tested.
---

# Validate UI Changes on Simulator

Check a UI change in its previews first, and go to the simulator only for what previews can't show. A preview renders straight from the build, with no install, launch, dataset or navigation; a simulator check costs a run, a dataset load and often hundreds of screenshots. Pick the cheapest tier that answers the question:

| Question | Tool |
|---|---|
| "Does this component render correctly, in each appearance, text size and language?" | Its `#Preview`, rendered with `RenderPreview` (see Previews first) |
| "Does the screen/flow look and behave right?" | Build + run on simulator, screenshot |
| "Why is it misbehaving at runtime?" | `./Scripts/logs.sh` while reproducing |

| Previews cover | The simulator still covers |
|---|---|
| A component's layout: rows, cards, form fields, controls, charts | Whole screens, with their toolbars, sheets and navigation |
| Light and dark, every Dynamic Type size, Increased Contrast, landscape | Navigation, sheets opening, and every interactive flow |
| Each language the app ships in | Screens that read a dataset's rows, and anything that needs services wired up |
| Empty, filled and error states a preview defines | The Watch app, and what the phone saves from it |

A visual change still reaches the user as simulator screenshots of each changed screen, on its PR and in an Artifact, once the other family's local review has judged them (see the `opening-pr` skill). Previews settle the components first, so the simulator pass needs fewer rounds.

## Previews first

Xcode's MCP server serves a workspace only from a folder the user permitted. The main checkout's folder is permitted once, with `sudo xcrun mcp-server allow-folder <main checkout> --always`, and that covers every worktree under its `.worktrees/`, so a new worktree's workspace opens without asking; `xcrun mcp-server status` lists the permitted folders. Connect at the start of every ticket, visual or not, right after setting up the worktree, so a missing permission shows while the user is still at the Mac. When `XcodeOpenWorkspace` answers that Xcode is waiting for the user's approval, as on a new Mac or after its permissions are reset, push a notification, ask the user to run that command, which needs `sudo`, and wait for it before `flow.sh start` or anything else, then connect again. The task hasn't started yet, so this wait isn't recorded. Later in the ticket the user may be following from the phone, where they can't approve it. The repository's `.mcp.json` and `.codex/config.toml` give Claude and Codex the `xcode` server, and allow the calls below without asking.

1. **Connect** with `XcodeOpenWorkspace`, passing this worktree's `Tepuy.xcworkspace` by absolute path (run `./Scripts/generate.sh --auto` first if it's missing). Keep the `workspaceIdentifier` it returns and pass it to every later call, so previews render this worktree's sources and not the main checkout's.
2. **Pick the scheme and simulator**: `XcodeSwitchScheme` to `Tepuy Dev`, since `AllTests` can't run previews, then `XcodeSwitchRunDestination` to this checkout's simulator, which `./Scripts/simulators.sh phone` names and creates on first use: `Tepuy` in the main checkout, `Tepuy <worktree>` in a worktree. Never leave a device as the destination. Xcode reloads an open workspace that `generate.sh` regenerates on `AllTests` and some other simulator, so switch both again after every `generate.sh`, before rendering.
3. **Render** each changed view's previews with `RenderPreview`: `sourceFilePath` is the path from the repository's root, such as `DesignKit/Sources/DesignKit/Components/Layout/AdaptiveRow.swift`, and `previewDefinitionIndexInFile` picks the `#Preview` in the file, counting from 0. The first call lists what else it can render: pass `previewVariantOverrides` such as `{"Color Scheme": "Dark Appearance", "Dynamic Type": "AX 5"}`, and `previewLocalizationOverride` such as `de`.
4. **Look** at each `previewSnapshotPath` image yourself; a render without errors can still be wrong. Fix what fails and render again.
5. **Keep** the renders worth showing with `./Scripts/evidence.sh add preview <image>... --caption <what it shows> --sources <path>...`, right after taking them. It records the source each one shows, uncommitted changes included, so a review can tell captures of its candidate from earlier ones. `--sources` names the files or folders, from the worktree's root, whose source renders what they show, such as the view's file and the Kit's `Features/` folder it lives in. A capture stays current for a later commit that touches none of them, so a fix to one screen doesn't retake every other one. Keep simulator screenshots the same way, with `simulator`. Captures for the review show the committed candidate, so take them after its last change, formatting included: `task.sh candidate` takes those of its commit, and those whose sources haven't changed since, which the reviewer sees were taken earlier. Without `--sources`, a capture counts only for exactly its commit.

A changed view with no preview gets one when the `adding-preview` skill says it should. If the connection or a render fails, say so, with the error, and say which simulator check stood in for it: never report a preview check that didn't run. A preview builds into the worktree's DerivedData folder, so don't render while `build.sh` or `test.sh` runs there.

## Run it in a subagent

When the check is part of a ticket and your tool has subagents (Claude's Agent tool), run the simulator work in one, on the session's model and effort, as AGENTS.md sets for every subagent. One ticket's check can take hundreds of screenshots. In a subagent they stay out of the implementing conversation, so every later turn there stays smaller and faster. Give the subagent:

- what changed, and each screen and state to capture, with the flags to turn on
- the matrix, built from the ticket's acceptance criteria, item by item: every text size, device and appearance a criterion names, for every item it covers. Add the default text size for any layout change, since a layout fixed for large sizes can regress there. Check the brief against the ticket, not memory: a gap the reviewer finds costs a whole round of fixes
- the sources to give each capture with `--sources`
- where to save the screenshots, such as a folder in the scratchpad
- the notes it needs, such as the simulator quirks in memory
- to drive the simulator with the `rocketsim` CLI (the `rocketsim` skill), never the iOS Simulator MCP tool, whose request for access to the worktree's simulator is a prompt the user can't answer from the phone. A subagent that edited a Kit checks its compile with `./Scripts/build.sh --kit <Kit>`, which builds into the Kit's own folder, not the worktree's DerivedData
- the `workspaceIdentifier` from Previews first, when it renders previews too. A Claude subagent shares the session's connection to Xcode, so it needs no approval of its own

If Xcode or the simulator asks for something only the user can give, such as an approval or access to a device, the subagent stops and returns the request, and the session asks the user, recording the wait as AGENTS.md says. It never waits on a prompt the user can't see.

The subagent works in your worktree, at its current state, uncommitted changes included, so it captures the ticket's changes and not `main`. Pass it the worktree's path. Tell it to build and install from there, and not to create a worktree, switch branches or commit. Don't build or test in that worktree while it runs, since two builds into one DerivedData folder collide.

It returns each screenshot's path with a caption and alt text, and says what it verified, what it couldn't, and which checks were previews and which the simulator. Open a few of the screenshots yourself before building the review page, and send the subagent back for any that look wrong.

## Run on simulator

```bash
./Scripts/build.sh        # auto-detects simulator, auto-generates workspace
./Scripts/run.sh          # boots this checkout's simulator, uninstalls the app, installs, launches
```

`run.sh` uninstalls the app first, which erases its data. To keep it, as a dataset load or a Watch check needs, install with `simctl` instead, from this checkout's DerivedData folder, where `./Scripts/build.sh` builds the app and its Watch app:

```bash
P=$(./Scripts/simulators.sh phone --udid)   # this checkout's simulator, created on first use
for d in ~/Library/Developer/Xcode/DerivedData/Tepuy-*; do
  [ "$(/usr/libexec/PlistBuddy -c 'Print :WorkspacePath' "$d/info.plist" 2>/dev/null)" = "$PWD/Tepuy.xcworkspace" ] && PRODUCTS="$d/Build/Products"
done
xcrun simctl install "$P" "$PRODUCTS/Dev-Debug-iphonesimulator/Tepuy.app"
```

App: scheme `Tepuy Dev`, configuration `Dev-Debug`, bundle id `com.hatilustudio.tepuy.dev`.

## Load a dataset

A Dev-Debug build launched with `-dataset <names>` replaces its data in place, before any screen reads it, and reloads the widgets. Nothing is uninstalled, so the widgets, the Health permissions and the Watch's command order stay. Install with `simctl install`, as in Run on simulator, not with `run.sh`, which uninstalls the app first. Then launch:

```bash
P=$(./Scripts/simulators.sh phone --udid)   # this checkout's simulator, created on first use
xcrun simctl launch --terminate-running-process "$P" com.hatilustudio.tepuy.dev -dataset demo
```

Pick the names from `datasets.md`, next to this file: what each dataset loads, how they combine, where their rows and IDs are documented, and what to do when no recipe has the rows a check needs.

- **Wait for the load** before opening a screen. The app logs how long it took, or why it loaded nothing, such as an unknown name:

  ```bash
  xcrun simctl spawn "$P" log show --last 1m --style compact --predicate 'process == "Tepuy" AND category == "DebugDataset"'
  ```

- **What a load saves:** onboarding done (except for `fresh`), the first-visit cards and the review prompt seen, iCloud sync off, and the list filters cleared. To override one for a single launch, add `-<key> <value>`, such as `-hasSeenEffortBasedInfo NO`.
- **Flags:** a load switches off every development flag its dataset doesn't need. To keep one on, launch with `SIMCTL_CHILD_TEPUY_DEVELOPMENT_FLAGS=<name> xcrun simctl launch …`.
- **Later launches** without `-dataset` keep the loaded data. Launching with it again loads the dataset from scratch.
- **A save that fails:** `-failSessionSaves 1` makes the active session's saves throw, to capture the alerts that follow. `datasets.md` has the steps.

## Reach a screen

Tap there from the dashboard, over a dataset, so every check takes the same path through the same rows. The app has no Dev deep links: the ones tried in October 2026 had timing bugs that cost more than the taps they saved.

- **Lists:** the dashboard's Exercises, Routines, History, Insights and Schedule cards open them. To find a Routine or an exercise, pull its list down for the search field and type its name. Names repeat in the starter library, so check you have the right row.
- **Wait about 1.5 s after each tap** before a screenshot, or it can show the screen before the tap.
- **Log race:** a Hyrox Routine's screen has a pencil button beside Start. Neither button shows while a workout is in progress.
- **Progress chart:** an exercise's screen has a chart button at the top right.
- **Goals and Body:** their tabs list every goal and measure; tap one for its screen.
- **A countdown in progress:** load `countdowns`, whose warm-up step and rest before a set are both pending, for the active session's step and rest countdown screens.
- **A workout in progress:** load `live`, which shows in the minimized bar and in Today. The bar opens Welcome Back, and Resume opens the Shoulder Press step. The second set's Record Results opens on the first set's values, and Next moves on to the Plank and Running steps. Add `imperial` for Imperial units, and load `live` again for a fresh workout.
- **The Live Activity:** the first workout started or resumed on a simulator asks "Allow Live Activities from Tepuy Dev?". `simctl privacy` has no service for it, so tap Allow once. The answer lasts while the app stays installed, so dataset loads keep it, but `run.sh`, which uninstalls the app first, asks again. A subagent taps it too, since the user can't see the simulator.

## Inspect

- **Inspect and interact**: use the `rocketsim` skill/CLI to snapshot the accessibility tree, then tap, type, swipe, or capture the simulator. Take a fresh snapshot before acting on element IDs because they are ephemeral.
- **Screenshot fallback**: `xcrun simctl io "$P" screenshot <screenshots>/tepuy-<what>.png`, into the folder the screenshots go to, such as one in the scratchpad, then inspect the image rather than trusting capture success.
- **UI fallback**: if RocketSim cannot expose the required control, use Computer Use on the Simulator window. Prefer a dataset or launch arguments over long click paths.
- **Logs**: `./Scripts/logs.sh` streams console output filtered to the Tepuy process (run in background, reproduce, then stop it).
- **Dynamic Type / dark mode / locale**: `xcrun simctl ui "$P" appearance dark`, `xcrun simctl ui "$P" content_size extra-extra-large`; relaunch with `-AppleLanguages (es)` via `xcrun simctl launch "$P" com.hatilustudio.tepuy.dev -AppleLanguages "(es)"`.

## Watch changes

Check a change to the Watch app, or to how the phone applies the Watch's commands, on this checkout's Watch simulator, paired with its iPhone simulator. `watch.md`, next to this file, has the steps: booting and installing both, the command order a new pair needs once, and reading what the phone applied and saved.

## Checklist for a UI validation pass

1. The changed components' previews (see Previews first), in light **and** dark mode, and at an accessibility text size if the change involves text layout.
2. The changed screen in the simulator, in light **and** dark mode, and one larger Dynamic Type size if the change involves text layout.
3. Empty state, if the change touches a list: load `empty`, or `fresh` for a new install (see Load a dataset).
4. Reduce Motion if the change adds animation (`Settings → Accessibility` on the simulator, or check the code respects `accessibilityReduceMotion`).
5. For a Watch change, each changed Watch screen and state, and what the phone saved (see Watch changes).
6. Report with screenshots, stating what was verified, by previews or in the simulator, and what wasn't.

Never deploy to a real device as part of validation — simulator only (see `deploy-device`).
