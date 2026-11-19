Kind: major

- `run.sh --no-icloud` is removed, with the engine's public `LaunchOptions.noICloud`: it set one app's `<prefix>_DISABLE_ICLOUD`. `run.sh --keep-data` installs over the app a simulator has, with no uninstall first, so the app keeps its data, from the build `run.sh` takes, the newest of the gate's and Xcode's. The `validate-ui` skill installs with it, where it gave a `simctl install` of the gate's build, which could be older than an edit.
- `clean-derived.sh` deletes the DerivedData folder of every workspace and Xcode project in the worktree that Xcode opened, such as a Tuist project's `.xcodeproj` beside its workspace, where it deleted the workspace's alone.
- `evidence.sh list` names what records a capture kept after the candidate, at the task's stage: `task.sh candidate` while S6 is active, `task.sh stage S6 active` then `task.sh candidate` before S7 begins, and `task.sh back S6` after. It named the return at every stage, which the engine refuses before S7 begins.
- The public-API detectors, `publicAPI` and `publicProtocols`, read only the counted Swift, as `kits` does, so a change in a generated file, an uncounted fixture or a snapshot shows no risk.
- The flow's own choice of a recheck's coverage reads the open findings' locations, so a file named by a finding fixed in an earlier round no longer makes a later fix targeted.
- `approved`'s summary, which every project's AGENTS.md commands table shows, names a deploy.
- The Apple commands' help gives `<Kit>` and `"<simulator>"` where it named one app's Kits and an iPhone, and `run.sh --flag`'s no longer says how one app keeps a flag. `test-skills.sh` reads `Sources/DevFlowApple` for one app's names too.
- Skills:
  - `opening-pr` checks for a conflict first, gives `task.sh decide <id> <accept|reject>` in full at the round cap, and pushes a notification at an exit 2.
  - `writing-tickets` takes a narrowed note with `task.sh classify` at S1, or by the return the stop names later.
  - `run-review` tells a project's release, a task in the main checkout, from dev-flow-work's, a chore reviewed at its merge, and says a chore's review goes in the main checkout's `.dev/approved.log`.
  - `release-notes` and `bump-version` take the notes' folder from `.dev/skills/release-notes.md`, asking the developer when it names none.
  - `validate-ui` no longer counts `run.sh` among the scripts that run `generate.sh`.
- Templates: the PR template's Size comment holds under `pr.report: "local"`; the Apple block's SwiftData rule is for a project that stores its data with it; Codex's Apple config approves `XcodeCloseWorkspace`, which `merged.sh` and an abandon need.
- Docs: the flow page's S1, S3 and S8 cards say what the process doc says, and its Getting started has the `.gitignore` lines and each clone's setup: the vault, `./Scripts/dev install`, Codex's `/hooks` and `dev doctor`. The README says every project needs a Swift toolchain to build the tool, and that each clone runs `dev install`.
- Migration:
  - A project that ran `run.sh --no-icloud`, or whose own command reads `LaunchOptions.noICloud`, sets its variable in a command of its own.
  - A project whose release notes are in `Docs/AppStore/ReleaseNotes/` names that folder in `.dev/skills/release-notes.md`, or the `release-notes` skill asks the developer for it once.

## History

- **2026-11-18**: `test.sh --ui` runs the Watch's UI tests while the iPhone's test simulator is still booted, which replaces the 2026-11-12 choice "Stop before the Watch": the stop served the limit on booted simulators that 6.0.0 removed.
