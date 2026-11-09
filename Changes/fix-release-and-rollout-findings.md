Kind: minor
- `changes.sh release` moves each file's `- Migration:` bullet out of its entry, and lists the ones that say more than a bare "Migration: none." after the version's entries, under its `### Migration`, in the order their PRs merged. A migration keeps its indented lines, a command block after a blank line included.
- `merged.sh`, on the framework's release PR, which has no ticket, ticks the backlog's `Release: X.Y.Z` line of the version it tags, with "released as X.Y.Z (tagged <date> as `<sha>`, PR #N)" before its signifiers. With no such line, it says so, and the merge is recorded all the same.
- `merged.sh` ticks the ticket's own task line: among those whose first link is the ticket's note, the one that carries the note's title, or the first. A line of another task the ticket closes, which links the note first, stays open.
- `pr-size.sh`, in a worktree whose task counts by the size rules it started with, also prints what the checkout's own `.dev/config.json` counts when its rules differ, which decides nothing, and says when that config can't be read. Its help says which rules count.
- `build.sh --products` prints the folder `build.sh` builds the app into, its build gate's `Build/Products`, and builds nothing. It fails while the gate holds no build verified clean. validate-ui's `simctl` install takes `$PRODUCTS` from it, so it installs the app `build.sh` built, and so do a project's own steps that reuse it, such as a Watch app's.
- The apple set's AGENTS.md block, the process doc and validate-ui open the worktree's Xcode workspace for a ticket with something to preview. A ticket whose criteria involve nothing on screen, such as a version bump, skips it. `flow.sh start` still checks that Xcode permits the folder.
- `flow.sh`'s next step after S8 shows `publish.sh`'s `--ticket` as optional, since it defaults to the task's ticket.
- dev-flow's AGENTS.md and the process doc say that the framework's release runs no release checklist (S11–S12): its version is its tag, made on the merge, and its PR's run is reviewed at the merge.
- Migration: none. A project's bump rewrites its AGENTS.md block with the workspace rule, and a project's own steps that install from validate-ui's `$PRODUCTS` take it from `./Scripts/build.sh --products`.

## History

- **2026-11-09**: the eight findings of 3.2.0's release and rollout, which the developer triaged into one fix ("One ticket, all eight"):
  - a release lists its files' migrations together under the version's `### Migration`, leaving out a bare "none" ("One Migration list"), since in 3.2.0's changelog each file's closing "Migration: none." read as a change of its own;
  - the framework's release PR, which has no ticket, gets "released as" on its `Release:` line from `merged.sh`, since 3.1.0's and 3.2.0's were ticked by hand;
  - the framework's release runs no release checklist ("None runs"), since its config skips both of its steps and its PR's run is reviewed at its merge;
  - the worktree's Xcode workspace opens only for a ticket with something to preview ("Only when there's a preview"), since the six 3.2.0 bumps opened it for nothing, or departed from the rule;
  - `merged.sh` finds the ticket's line by the note's title ("By the note's title"), since in one project's backlog another task's line linked the note first;
  - `pr-size.sh` prints both counts when a branch changes its size rules ("Print both counts"), since checking new rules took a scratch clone with no task in three bumps;
  - `build.sh --products` prints where it builds ("A command prints the folder"), since validate-ui's snippet looked for the app in the checkout's own DerivedData, and `build.sh` builds into its gate's.
