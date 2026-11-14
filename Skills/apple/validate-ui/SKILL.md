---
name: validate-ui
description: Run the app on the iOS Simulator, and on the other platforms the project ships on, and visually verify a feature or UI change — previews first, then screenshots, log streaming, interaction. Use when the developer says "let me see it", "show me how it looks", "does it actually work", "run it and check", "take a screenshot", "check it in the simulator", "try it out", "demo it", or after finishing UI work that should be confirmed in the running app rather than just compiled or unit-tested.
---

# Validate UI Changes

Check a UI change in its previews first, and go to the simulator only for what previews can't show. A preview renders straight from the build, with no install, launch, dataset or navigation; a simulator check costs a run, often a dataset load, and many screenshots. Pick the cheapest tier that answers the question:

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
| Empty, filled and error states a preview defines | The app on the other platforms it ships on, and what one saves for another |

A visual change still reaches the developer as screenshots of each changed screen, on its PR and on the captures' page `publish.sh` writes from them, once the local review has judged them (see the `opening-pr` skill, or the process doc's Task progress, in `Docs/development-process.md`, when the project doesn't install it). An agent with an Artifact tool, as Claude has, presents the page as an Artifact; one without, as Codex, opens it locally (`open <path>`) and gives the developer its path. The page never goes on the PR. Previews settle the components first, so the simulator pass needs fewer rounds.

The project's names come from its config: `./Scripts/config.sh name` is the app's name, which names the workspace, `<name>.xcworkspace`, or the Xcode project, `<name>.xcodeproj`, when there's no workspace, and the process and the simulators. `./Scripts/config.sh scheme`, `configuration` and `devBundleID` print the scheme, the configuration and the bundle id the scripts build, run and install. Below, `<name>`, `<scheme>` and `<devBundleID>` stand for them. Two files of the project's own add what's specific to it: `.dev/datasets.md`, its test data (see Test data), and `.dev/platforms.md`, its platforms beyond the iPhone (see Other platforms). When `.dev/skills/validate-ui.md` exists, read it too: the project's own additions to this skill, such as a permission prompt a check meets.

## Previews first

Xcode's MCP server serves a workspace only from a folder the developer permitted. The main checkout's folder is permitted once, with `sudo xcrun mcp-server allow-folder <main checkout> --always`, and that covers every worktree under its `.worktrees/`, so a new worktree's workspace opens without asking; `xcrun mcp-server status` lists the permitted folders. Connect at the start of a ticket with something to preview, right after setting up the worktree, so a missing permission shows while the developer is still at the computer. A ticket whose criteria involve nothing on screen, such as a version bump, doesn't connect, and `flow.sh start`'s check, below, is where a missing permission shows. When `XcodeOpenWorkspace` answers that Xcode is waiting for the developer's approval, as on a new Mac or after its permissions are reset, push a notification, ask the developer to run that command, which needs `sudo`, and wait for it before `flow.sh start` or anything else, then connect again. `flow.sh start` checks the permission too, and refuses with exit 2 and the command while it's missing. The task hasn't started yet, so this wait isn't recorded. Later in the ticket the developer may be following from the phone, where they can't approve it. The repository's `.mcp.json` and `.codex/config.toml` give Claude and Codex the `xcode` server. Codex's block allows the calls below without asking. Claude asks for each one the developer hasn't allowed in their own settings, so a Claude subagent that meets such a prompt stops and returns it, and the session asks the developer.

1. **Connect** with `XcodeOpenWorkspace`, passing this worktree's `<name>.xcworkspace`, or its `<name>.xcodeproj` when it has no workspace, by absolute path (under Tuist, run `./Scripts/generate.sh --auto` first if the workspace is missing). Keep the `workspaceIdentifier` it returns and pass it to every later call, so previews render this worktree's sources and not the main checkout's.
2. **Pick the scheme and simulator**: `XcodeSwitchScheme` to `<scheme>`, the app's, since a scheme of test targets alone can't run previews, then `XcodeSwitchRunDestination` to this checkout's simulator, which `./Scripts/simulators.sh phone` names and creates on first use: `<name>` in the main checkout, `<name> <worktree>` in a worktree. Never leave a device as the destination. Xcode reloads an open workspace that `generate.sh` regenerates on its first scheme and some other simulator, so switch both again before the first render after `generate.sh`, and after any script that builds or tests (`build.sh`, `run.sh`, `test.sh` or a check), which run `generate.sh --auto`: after two `test.sh` runs a workspace was found on the test scheme and another project's simulator, and that's the likely cause, though it isn't confirmed.
3. **Render** each changed view's previews with `RenderPreview`: `sourceFilePath` is the file's path in the Xcode project, which `XcodeGlob` with its name gives, such as `**/SettingsView.swift`. A local package's file is under the project's own folder there, such as `<name>/Packages/<package>/Sources/…`, and Xcode refuses its path from the repository's root (`SourceFileNotFoundInProjectError`). `previewDefinitionIndexInFile` picks the `#Preview` in the file, counting from 0. Every simulator render passes `preferredRenderDestination` as `{"identifier": "<UDID>"}`, with the identifier `./Scripts/simulators.sh phone --udid` prints, or `ipad --udid` for an iPad's render: without it Xcode may render on another simulator of the same model, whatever the run destination. Check `renderedDestination.identifier` in each answer, and take again a render that went to another simulator. The first call lists what else it can render: pass `previewVariantOverrides` such as `{"Color Scheme": "Dark Appearance", "Dynamic Type": "AX 5"}`, and `previewLocalizationOverride` such as `de` when the app ships in that language. For an app that ships on the Mac, render the changed views there too, in each `Color Scheme`: `preferredRenderDestination` with `platformName` `macOS`, when the first call lists it among its `renderDestinations`. That's where the Mac's other appearance is checked when no launch argument gives it (see The Mac).
4. **Look** at each `previewSnapshotPath` image yourself; a render without errors can still be wrong. Fix what fails and render again.
5. **Keep** the renders worth showing with `./Scripts/evidence.sh add preview <image>... --caption <what it shows> --sources <path>...`, right after taking them. The caption is required: it labels the capture on the captures' page and gives its alt text on the PR, so images that show different things go in calls of their own. It records the source each one shows, uncommitted changes included, so a review can tell captures of its candidate from earlier ones. `--sources` names the narrowest files, from the worktree's root, whose source renders what they show: the view's own file and those of the views and styles it draws, not a folder that holds them. A capture stays current for a later commit that touches none of them, so a fix to one screen doesn't retake every other one, while one kept with a whole `Sources` folder goes stale on any fix there and is taken again. Keep simulator screenshots the same way, with `simulator`. Captures for the review show the committed candidate, so take them after its last change, formatting included: `task.sh candidate` takes those of its commit, and those whose sources haven't changed since, which the reviewer sees were taken earlier. Without `--sources`, a capture counts only for exactly its commit.

Xcode boots a preview simulator for a render and leaves it booted, holding a slot of the Mac's limit, which the wait for a slot names with when it booted. Every session and project shares it, one per model and runtime, so shut none down: leave them to the wait for a slot. It reads a preview simulator's newest process under its app containers, `XCPreviewAgent` or an app target's own, which Xcode starts again at each render of changed code, as its last render. It shuts down one whose newest process started over an hour ago, or that runs none and booted over an hour ago, and Xcode boots it again at its next render.

A changed component with no preview gets one, written as the project's own preview skill says when it has one: a building block that renders on its own, such as a row, a card, a form field, a control or a chart. A whole screen, with its toolbar, sheets and navigation, or a view that needs many services mocked, gets none, and the simulator checks it instead, as the table above has it. If the connection or a render fails, say so, with the error, and say which simulator check stood in for it: never report a preview check that didn't run. A preview builds into the worktree's DerivedData folder, so don't render while `build.sh` or `test.sh` runs there.

A preview that presents a sheet, such as a view with `.sheet(isPresented: .constant(true))`, doesn't render as the others do (Xcode's MCP server on macOS 27.2). The `Dynamic Type` variant doesn't reach the sheet's content, which comes back at the default size. A snapshot can show the previous render's sheet, or one caught mid-motion: after a change of appearance, on the first render of another preview, and drawn over the next preview's render too. On the Mac the snapshot leaves the sheet out, and is a small image of the view behind it. So render each of its configurations twice in a row and keep the second, after looking at it, and render again while it still shows the earlier sheet. Take the text sizes and the Mac from a preview with nothing presented around the view, adding one when the file has none, and say in the report what no render showed, such as the sheet itself at an accessibility size. A preview of an inspector, or of the view on its own, takes every variant and doesn't lag.

## Run it in a subagent

When the check is part of a ticket and your tool has subagents (Claude's Agent tool), run the simulator work in one, on the session's model and effort, as AGENTS.md sets for every subagent. One ticket's check can take hundreds of screenshots. In a subagent they stay out of the implementing conversation, so every later turn there stays smaller and faster. Give the subagent:

- what changed, and each screen and state to capture, with the flags to turn on
- the matrix, built from the ticket's acceptance criteria, item by item: every text size, device and appearance a criterion names, for every item it covers. Add the default text size for any layout change, since a layout fixed for large sizes can regress there. Check the brief against the ticket, not memory: a gap the reviewer finds costs a whole round of fixes
- the sources to give each capture with `--sources`
- where to save the screenshots, such as a folder in the scratchpad
- the paths of `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/validate-ui.md` when the check needs them
- to drive the simulator with Xcode's DeviceInteraction tools and `xcrun simctl` alone, as Inspect says, never the iOS Simulator MCP tool, whose request for access to the worktree's simulator is a prompt the developer can't answer from the phone. A subagent that edited a Kit checks its compile with `./Scripts/build.sh --kit <Kit>`, which builds into the Kit's own folder, not the worktree's DerivedData
- to shut no simulator down: a wait for a slot that names this checkout's own among the holders goes back to the session, which frees them with `./Scripts/simulators.sh shutdown` once no check of the checkout is running
- the `workspaceIdentifier` from Previews first, when it renders previews too. A Claude subagent shares the session's connection to Xcode, so it needs no approval of its own

If Xcode or the simulator asks for something only the developer can give, such as an approval or access to a device, the subagent stops and returns the request, and the session asks the developer, recording the wait as AGENTS.md says. It never waits on a prompt the developer can't see.

The subagent works in your worktree, at its current state, uncommitted changes included, so it captures the ticket's changes and not `main`. Pass it the worktree's path. Tell it to build and install from there, and not to create a worktree, switch branches or commit. Don't build or test in that worktree while it runs, since two builds into one DerivedData folder collide.

It returns each screenshot's path with a caption and alt text, and says what it verified, what it couldn't, and which checks were previews and which the simulator. Open a few of the screenshots yourself before keeping them, and send the subagent back for any that look wrong.

## Run on simulator

```bash
./Scripts/build.sh        # auto-detects simulator, auto-generates workspace
./Scripts/run.sh          # boots this checkout's simulator, uninstalls the app, installs, launches
./Scripts/run.sh --flag <name>   # with a development flag on
```

The flow shuts this checkout's simulators down once a task's candidate is recorded and at each stop of `flow.sh` for the developer, when the project's `idle` step is `./Scripts/simulators.sh shutdown`, but not at a wait recorded in the chat with `task.sh wait start`: a check that resumes after either boots its simulator again with `run.sh` or `./Scripts/simulators.sh boot`, never with `simctl boot`.

The session shuts them down once a simulator check is done at any other time, a subagent's included, and no other check of the checkout is running, with `./Scripts/simulators.sh shutdown`: a booted simulator holds one of the Mac's slots, and the checkout's next `test.sh` waits for a free one, up to 30 minutes. A subagent shuts none down.

`run.sh` boots a simulator that isn't booted only once the Mac has a free slot of its limit on booted simulators, and waits for one, saying which simulators hold the slots. Let it wait, unless it names this checkout's own among them: the session frees those with `./Scripts/simulators.sh shutdown` once no check here is using them, and a subagent returns the wait to it. When the wait fails, after 30 minutes, note it on the task (`./Scripts/task.sh note`) and ask the developer, and never boot the simulator with `simctl boot` instead. `./Scripts/simulators.sh boot` boots this checkout's simulator, its iPad with `boot --ipad`, or the phone and its paired Watch in one turn with `boot --watch`, waiting for a slot as `run.sh` does, never with `simctl boot`: for a check of a system app, one in dev-flow's own checkout, or an install that keeps the app's data. A preview's render needs no slot: ask for no wait before one.

`run.sh` uninstalls the app first, which erases its data. To keep it, as a dataset load or a check across launches needs, boot the simulator and install with `simctl` instead, from the folder `./Scripts/build.sh` builds the app into, which `./Scripts/build.sh --products` prints. A project's own steps reuse `$PRODUCTS`, such as a Watch app's:

```bash
N=$(./Scripts/config.sh name)
P=$(./Scripts/simulators.sh phone --udid)   # this checkout's simulator, created on first use
PRODUCTS=$(./Scripts/build.sh --products)   # fails until build.sh has built here
./Scripts/simulators.sh boot                # in a free slot, as run.sh boots it
xcrun simctl install "$P" "$PRODUCTS/$(./Scripts/config.sh configuration)-iphonesimulator/$N.app"
xcrun simctl launch --terminate-running-process "$P" "$(./Scripts/config.sh devBundleID)"
```

A check a ticket's criteria give the iPad runs on this checkout's iPad simulator, an iPad Pro that `./Scripts/simulators.sh ipad` names and creates on first use, `<name> iPad` in the main checkout and `<name> <worktree> iPad` in a worktree, and that the worktree's clean-up deletes with its others: `./Scripts/run.sh --simulator "$(./Scripts/simulators.sh ipad)"`, or `P=$(./Scripts/simulators.sh ipad --udid)` in the commands above.

To launch it with a development flag on without `run.sh`, pass the flag in the variable the app reads at launch, named after the config's prefix (`./Scripts/config.sh environmentPrefix`): `SIMCTL_CHILD_<prefix>_DEVELOPMENT_FLAGS=<name> xcrun simctl launch …`.

## Test data

Every check takes its rows from the same place, so it can be repeated and reviewed:

- **When `.dev/datasets.md` exists**, the app loads named test data in place, and the file says how: the launch argument, what each dataset loads and how they combine, where their rows and IDs are documented, how to tell a load finished, and what a load leaves set. Pick the datasets there, install with `simctl install` as in Run on simulator, since `run.sh` uninstalls the app first, and launch with the file's argument. When no dataset has the rows a check needs, the same PR adds or extends one, as the file says, and lists it there.
- **When it doesn't exist**, the app has no datasets yet: every `run.sh` starts from an empty store, and a check that needs rows types them in through the app. The first ticket whose check needs rows no screen can enter adds the mechanism, a Dev build launched with named recipes that load their rows in place, and writes `.dev/datasets.md`. Leave no hand-made rows behind in a store the developer keeps, whether typed into the app or set with sqlite3.

## Reach a screen

Tap there from the app's first screen, so every check takes the same path through the same rows. `.dev/datasets.md`, when it exists, says how to reach the screens its datasets fill.

- **Wait about 1.5 s after each tap** before a screenshot, or it can show the screen before the tap.
- **A permission**: grant it before the launch with `xcrun simctl privacy "$P" grant <service> <devBundleID>`, for calendar, contacts, location, photos, media-library, microphone, motion, reminders or siri, so no prompt shows. Notifications and Health have no grant: tap through their prompt in the subagent, at its button's hit point, since the hierarchy lists a system alert's buttons, and say so in the report. To see one again, `xcrun simctl privacy "$P" reset all <devBundleID>` brings back Calendar's and Health's prompts, but not the notifications prompt: that comes back only after `xcrun simctl uninstall "$P" <devBundleID>`, a restart of the simulator through the scripts (`./Scripts/simulators.sh shutdown`, then `./Scripts/run.sh`), and a new install, which `run.sh` makes. Without it, the app's first request for notifications is denied with no prompt.

## Inspect

Drive the simulator with Xcode's DeviceInteraction tools, through its MCP server, and `xcrun simctl` alone.

- **A session** starts with `DeviceInteractionStartSession` on this checkout's simulator's UDID, `$P`, never a device's, and only once `run.sh` or `./Scripts/simulators.sh boot` booted it, since the tool boots one that isn't, around the Mac's limit. Its answer says to load a `device-interaction` skill, which isn't installed: call `DeviceInteractionSynthesize` directly, with the commands below. End the session with `DeviceInteractionEndSession` once done, since an open one costs. One that answers "Session doesn't exist anymore" had ended already, and nothing is left to end. Codex's block allows the three without asking, and a Claude developer allows them in their own settings' `permissions.allow`, as `mcp__xcode__DeviceInteractionStartSession`, `mcp__xcode__DeviceInteractionSynthesize` and `mcp__xcode__DeviceInteractionEndSession`, so a check doesn't stop at each call.
- **Each `DeviceInteractionSynthesize` call** with the session's key runs one command, or none to only read, and returns a screenshot and the UI hierarchy, a system alert's included, each element with its hit point (Xcode 27.2):
  - `t <x> <y>` taps at a hit point from the latest hierarchy, never a position guessed from a screenshot, and flips a SwiftUI `Toggle` too;
  - `mt` touches through positions, for a swipe or a scroll: `mt [680 1000] 0.5 [680 400] 0.3` scrolls a list up (see An iPad's compact width);
  - `sender keyboard kbd <text>` types into the field that has the focus, as the call's last command, with `\u{000A}` for Return;
  - `w <seconds>` waits.
- **Screenshots** come from `xcrun simctl io "$P" screenshot <screenshots>/<what>.png`, at the device's full resolution, into the folder the screenshots go to, such as one in the scratchpad: inspect the image rather than trusting capture success. DeviceInteraction's are at 1x, for reading the screen.
- **Face ID**: enroll a face with `xcrun simctl spawn "$P" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1`, then `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit.enrollmentChanged`. While the app's Face ID prompt shows, `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.match` passes it, and `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.nomatch` fails it, with an alert the hierarchy lists.
- **What nothing drives**: a control by its label, only at its hit point; the Face ID prompt itself, which no hierarchy lists; and a live view of the simulator. Say in the report what a check couldn't reach, and prefer a dataset or launch arguments over long click paths.
- **Rotate** with DeviceInteraction too: `orientation landscapeLeft`, and `orientation portrait` back, since the orientation holds after the session ends. Xcode 27.2 has no Simulator app, and DeviceHub, which replaces it, ignores the Simulator's `DevicePreferences`.
- **An iPad's compact width** is a narrow window, which DeviceInteraction gives too: drag the window's bottom-right handle with `DeviceInteractionSynthesize`'s `mt`, a touch through positions in brackets, each followed by the seconds it takes to reach the next, or after the last, the seconds it holds before lifting. On an iPad Pro 13-inch simulator in portrait, on iPadOS 27.2, `mt [1018 1362] 0.5 [800 1362] 0.6 [400 1362] 1.0 [400 1362] 0.4` gives a 375 pt window. On another simulator, orientation or version, the handle is about 14 pt inside the window's bottom-right corner, which the latest hierarchy gives. Relaunch the app at that width, with `xcrun simctl launch --terminate-running-process` as in Run on simulator, to see what it opens on. Restore the full size after, since the window's size holds as the orientation does: `mt [690 1362] 0.5 [850 1362] 0.6 [1031 1374] 1.0 [1031 1374] 0.4` there.
- **Logs**: `./Scripts/logs.sh` streams the checkout's simulator's console output filtered to the app's process, or the Mac's with `--mac` (run in background, reproduce, then stop it).
- **Dynamic Type / dark mode / locale**: `xcrun simctl ui "$P" appearance dark`, `xcrun simctl ui "$P" content_size extra-extra-large`; relaunch with `-AppleLanguages (es)` via `xcrun simctl launch "$P" "<devBundleID>" -AppleLanguages "(es)"`, once the app ships in that language.

## Other platforms

`./Scripts/config.sh platforms` lists the platforms the app ships on. Check a change on each one whose screens it touches, and on the iPhone for what one saves for another. The Mac's steps are below.

- **When `.dev/platforms.md` exists**, it has what's the project's own on each platform: the screenshots and appearances each takes, and what to read back afterwards. A Watch's check boots this checkout's iPhone with its paired Watch, which `./Scripts/simulators.sh watch` names, with `./Scripts/simulators.sh boot --watch`, two slots in one turn, never with `simctl boot`.
- **When it doesn't exist** and the config lists a platform beyond the iPhone and the Mac, boot its simulator with the scripts, a Watch with `boot --watch`, install its app from `$PRODUCTS` with `xcrun simctl install` on its UDID, which `./Scripts/simulators.sh watch --udid` gives a Watch, take the screenshots as on the simulator, and add the steps the check needed to `.dev/platforms.md` in the same PR.

### The Mac

The Mac's steps need three permissions of the terminal, the app the agent's shell runs in, which only the developer gives, at the computer: Screen Recording for the screenshots, and Accessibility and Automation of System Events for clicks, keys and window sizes. In System Settings › Privacy & Security, Accessibility's switches are under Device Control and Data Access, the list earlier macOS calls Accessibility. `./Scripts/doctor.sh` warns of each one the terminal lacks, without asking for any: run it at the start of a ticket whose check reaches the Mac, while the developer is still at the computer, as Previews first connects to Xcode then. A step that needs one waits on macOS's prompt, which the developer may not see from the phone: an `osascript` call to System Events waits two minutes, then fails with -1712. So ask the developer to allow what doctor names first, recording the wait as AGENTS.md says, and leave out what stays unallowed, saying so in the report.

```bash
./Scripts/build.sh --mac
A=$(./Scripts/run.sh --mac | sed -n 's/^.*App path: //p')   # opens the built app, and gives the bundle it opened
B=$(./Scripts/config.sh devBundleID)   # the Dev build's bundle id, its Mac app's too
# The instance opened from that bundle, once it's up (0 before), since run.sh leaves an older one running
P=$(osascript -l JavaScript -e "ObjC.import('AppKit'); var a = \$.NSRunningApplication.runningApplicationsWithBundleIdentifier('$B'), p = 0; for (var i = 0; i < a.count; i++) { if (a.objectAtIndex(i).bundleURL.path.stringByResolvingSymlinksInPath.js === \$('$A').stringByResolvingSymlinksInPath.js) { p = a.objectAtIndex(i).processIdentifier; } } p")
# Its front window, from the window server, which needs no permission
W=$(osascript -l JavaScript -e "ObjC.import('CoreGraphics'); ObjC.deepUnwrap(ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(\$.kCGWindowListOptionOnScreenOnly, 0))).find(function (w) { return w.kCGWindowOwnerPID === $P && w.kCGWindowLayer === 0; }).kCGWindowNumber")
screencapture -o -l "$W" <screenshots>/mac-<what>.png    # Screen Recording
# A narrow window, through System Events: Accessibility and Automation
osascript -e "tell application \"System Events\" to tell (first process whose unix id is $P) to set size of window 1 to {700, 600}"
```

Check the default window size, a narrow one, the sidebar collapsed where the screen has one, and the menus and keyboard shortcuts the change touches. System Events clicks a menu in that process (`click menu item …`), but a `keystroke` or `key code` goes to the frontmost app, whichever process the `tell` names, and with other sessions on the Mac another app can take the front between two steps. So each key goes in one `osascript` call that sets the app frontmost, checks that it is, and only then sends the key, and answers the frontmost app's name when another app is:

```bash
osascript -e "tell application \"System Events\"
  set frontmost of (first process whose unix id is $P) to true
  delay 0.6
  set f to first process whose frontmost is true
  if unix id of f is not $P then return \"NOT FRONT: \" & name of f
  key code 123 using command down   -- ⌘←
  return \"sent\"
end tell"
```

Check each key's result, such as the window's title, before the next, and send again a key that answered `NOT FRONT`. Keep the screenshots as the simulator's, with `./Scripts/evidence.sh add simulator <image>... --caption "<what it shows, on the Mac>" --sources <path>...`. The app shows the Mac's own appearance, and no step switches the developer's whole Mac. On a Mac in dark, a launch argument gives the running app in light, which shows what a preview can't, such as the app's accent color: quit the instance `run.sh` opened (`kill "$P"`), open the bundle again with the argument after the app's others, `open -n "$A" --args -NSRequiresAquaSystemAppearance YES`, and find `P` and `W` again. No argument gives dark on a Mac in light, where `-AppleInterfaceStyle Dark` leaves the app in light (macOS 27.2), so that direction is checked in previews rendered on the Mac (see Previews first).

## Checklist for a UI validation pass

1. The changed components' previews (see Previews first), in light **and** dark mode, on the Mac too when the app ships there, and at an accessibility text size if the change involves text layout.
2. The changed screen in the simulator, in light **and** dark mode, and one larger Dynamic Type size if the change involves text layout.
3. Empty state, if the change touches a list: the empty dataset `.dev/datasets.md` names, or a fresh install when there's none.
4. Reduce Motion if the change adds animation (`Settings → Accessibility` on the simulator, or check the code respects `accessibilityReduceMotion`).
5. Each other platform's changed screens and states, and what it saved for another (see Other platforms).
6. Report with screenshots, stating what was verified, by previews or in the simulator, and what wasn't.

Never deploy to a real device as part of validation — simulator only (see `deploy-device`).
