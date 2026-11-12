# Changelog

Versions a project pins by tag. Every change that a project will see waits in its PR's file in `Changes/`, until its release gathers the files here: a fix that changes no contract is a patch; a stricter gate, or an optional config key whose absence keeps the old behavior, a minor version; and a change a project must migrate (a renamed, removed or required config key, a default a project may rely on, the `.dev/` layout, a step's contract, the engine's public API, or a removed skill) a major one, whose entry writes out the migration: the commands and config edits, with those that must run on the version before, such as copying a removed skill while its link still resolves, as commands to run before the bump. The changelog rule in `AGENTS.md` says how a file is written, and how a release gathers them.

## 3.7.0

A limit on the Mac's booted simulators, and the fixes four runs' reviews logged. A task's simulators are shut down while it isn't using them, through a new optional step, `idle`. A test run takes one simulator, its worktree's own, and a script that needs a simulator waits for a free slot across the Mac. A project's test run takes longer for the CPU it saves, about 2.6 times on a suite of 36 test bundles. `flow.sh start` refuses a ticket with no `estimate:`, the flow's `gh` calls name `origin`'s repository in a clone with another remote, a failing `test.sh` says why each test failed, and the `validate-ui` skill gains four steps its runs worked out by hand. A project migrates two things: each ready ticket gets its `estimate:` before its start, and an app adds the `idle` step to its config. The bump's `dev install` rewrites the AGENTS.md block and the PR template, which the bump's PR commits.

- `flow.sh start` refuses a ticket whose note gives no `estimate:` in its frontmatter, as it refuses one that isn't `status: ready-for-agent`, so a ticket is sized, and split when it's too big, before its task starts. A `--no-ticket` start needs none, and an estimate over the size target starts as before.
- In a clone with another remote beside `origin`, such as a fork's `upstream`, every `gh` call the flow makes, `publish.sh`'s, `merged.sh`'s and `mark-viewed.sh`'s, names `origin`'s repository in `GH_REPO`, so the PR opens where the branch was pushed and the clone needs no `gh repo set-default`. `gh` took the other remote's repository before, and opened nothing. An ssh URL's host is the one ssh connects to, so an alias in the ssh config names its real host, as `gh` reads it. A clone with only `origin` runs `gh` as before.
- When `gh` opens or updates no PR, `publish.sh`'s error gives `gh`'s own message as the cause, where it gave none.
- The `writing-tickets` skill says a whole file that moves or is renamed counts only its changed lines, as `pr-size.sh` counts it, and that only code moved out of a file that stays counts every moved line. The count doesn't change.
- A failing `test.sh` says why each test failed. Before its last line it prints "Why the tests failed:", then each failed test with its failure text, the expectation that failed or the issue recorded, read from the result bundle the run left in the checkout's DerivedData. The log of a parallel run named the failed test and never why, so a session read each message from the bundle by hand with `xcrun xcresulttool`. It gives each test's first failure, as the bundle's summary does, and the `run-tests` skill names the command for the rest.
- The run's result bundle stays where xcodebuild's log names it, and a passing run reads none. A failing run with no test failure to list, such as one that didn't compile, prints none, and every failing run exits with xcodebuild's code, as before.
- A task holds no booted simulator while it isn't using one. A config's steps take a new optional step, `idle`, a command or `{"skip": "<why>"}`, or `Scripts/idle.sh` by convention, which the flow runs in a ticket's worktree once `task.sh candidate` records a candidate, at `task.sh wait start`, and at each of `flow.sh`'s stops for the developer. An app gives it `./Scripts/simulators.sh shutdown`, as the config template does.
- `idle` is the one step no stage needs. A project without it runs nothing, and it never runs in the main checkout, the developer's own, where a release task waits. Nothing waits on it: a step that fails, or runs past two minutes, warns and is recorded on the task as a failed step, which the run's review lists, and the candidate is still recorded and the wait still starts.
- `simulators.sh shutdown` shuts down the checkout's simulators that are booted, its iPhone, iPad, Watch and its tests', and creates none. It exits 1 naming any that stays booted, after trying the others.
- `test.sh` runs on one simulator, with xcodebuild's parallel testing clones off, and shuts that simulator down when the run ends if the run booted it: passed, failed, or interrupted. One booted before the run stays booted. A project's test bundles then run one after another, each still running its tests in parallel inside its own process, which costs time where it saves CPU: a suite of 36 bundles took about 165 s where it took 65 s, with a load average of 20 to 56 at its end where it was near 200.
- A worktree's tests run on a test simulator of its own, `<name> <worktree folder> Tests`, created on first use, since no clone keeps two worktrees' runs apart on a shared one. The main checkout keeps `<name> Tests`. `simulators.sh delete` removes a worktree's with its others, so the after-merge step leaves none.
- One test run at a time on a simulator, by its name: a second `test.sh` on it says it's waiting for the first to end, and two first runs started together create one test simulator between them.
- `doctor.sh` warns an app whose config has no `idle` step, with the line to give, and still passes.
- The engine's API gains `Task.idle()`, a time limit on `Steps.run` and `Shell.logged`, and `Shell.duringInterruption(_:environment:limit:)`, a bounded tool for a cleanup an interruption runs, where the other functions hold their caller. Nothing is removed or renamed.
- The Mac takes a set number of booted simulators across every project's sessions, and a script that needs one waits for a free slot. The limit is the Mac's memory in GB over 8, rounded down, and at least 1, so 4 on a 36 GB Mac. `DEV_FLOW_SIMULATORS=<n>` in `~/.config/dev-flow/settings`, a whole number from 1 up, replaces it for that computer, and any other value is refused with the file and its line.
- Every booted or booting simulator counts, whoever booted it, in all three of `simctl`'s sets: the ordinary one, the parallel testing clones' and the previews'. A set `simctl` can't list leaves the count unknown, which is never a free slot, unless that set's folder isn't there.
- `run.sh` and `test.sh` wait for a free slot before they boot a simulator that isn't booted. One already booted, a device and the Mac don't wait. A waiting script says at once, and then once a minute, how many simulators the Mac takes and which hold the slots, and how long it waited when it goes on. After 30 minutes it fails with the holders' names and what to do: note it on the task and ask the developer.
- Counting and booting happen under one lock across the Mac, so two scripts never take the same slot, and simulators boot one at a time. `test.sh` boots its simulator itself, before xcodebuild, and shuts it down when the run ends, also after a boot that fails. `run.sh` fails at once on a boot that fails, where it waited 30 seconds for the simulator first.
- `simulators.sh wait` waits the same way and exits, holding nothing: for a project whose checks are its own scripts, put before them in a check step.
- A preview's render is never held back. Its simulator counts toward the limit once Xcode boots it.
- The block `install.sh` writes for an Apple project says a script may wait for a simulator, and that a wait which fails is noted on the task and taken to the developer, never worked around with `simctl boot`.
- The engine's API gains `Context.computerSetting(_:)`, and `Context.settingsFile` becomes public. Nothing is removed or renamed.
- The `validate-ui` skill's Previews first passes `preferredRenderDestination` with the checkout's simulator's identifier, which `./Scripts/simulators.sh phone --udid` or `ipad --udid` prints, on every simulator render, and checks `renderedDestination.identifier` in each answer. With the run destination on the worktree's simulator, Xcode still rendered on another simulator of the same model.
- The skill's simulator steps cover an iPad's compact width, a narrow window: the drag of the window's bottom-right handle with `DeviceInteractionSynthesize`'s `mt`, the relaunch at that width, and the drag that restores the full size. They also say the set has no `device-interaction` skill, which `DeviceInteractionStartSession`'s answer points to: the calls go to `DeviceInteractionSynthesize` directly.
- The skill's Mac steps launch the app with `-NSRequiresAquaSystemAppearance YES` for light on a Mac in dark, where they said nothing outside an app switches its appearance alone. Dark on a Mac in light stays in previews rendered on the Mac: `-AppleInterfaceStyle Dark` leaves the app in light, checked on macOS 27.2.
- The Mac steps say a `keystroke` or `key code` goes to the frontmost app, whichever process the `tell` names, where they said System Events presses keys in the app's process. They give one `osascript` call per key that sets the app frontmost, checks that it is, sends the key, and answers the frontmost app's name when another app is, and say to check each key's result before the next.
- `flow.sh start`'s refusal of a HEAD with commits of its own names the way to start that branch: `git rebase origin/main`, the setup `wt.sh new` gives a new worktree as the commands to run there, `git reset origin/main`, which keeps the work uncommitted, the start again, and the commit at S4. A HEAD only behind `origin/main` is told `git merge --ff-only origin/main`, as before. What the start refuses doesn't change, and the process doc gives the same way.
- The `writing-tickets` skill says a ticket that adds a folder of demo fixtures `size.uncounted` doesn't name yet is blocked by the PR that adds the folder's line, an earlier ticket or a chore, since the count reads the size rules of the config the task started with.
- The PR template's Flags comment says the section lists the development flags the PR adds, deletes, or whose gate it changes, and that a flag the work only sits behind is named in How to verify. `publish.sh`'s refusal of a Flags section that names a flag the diff doesn't touch says the same. What the check refuses doesn't change.

### Migration

- Give each ready ticket that has none its `estimate:` before its start, as the `writing-tickets` skill estimates one. `grep -l '^status: ready-for-agent' "$(./Scripts/config.sh vault)"/issues/*.md | while IFS= read -r note; do grep -q '^estimate:' "$note" || echo "$note"; done` lists them.
- In an app's `.dev/config.json`, add `"idle": "./Scripts/simulators.sh shutdown"` under `steps`, and commit it. A task keeps the config it started with, so the step runs for the tasks started after that commit. A project that wants no such step writes `"idle": {"skip": "<why>"}`, which silences doctor's warning. Each worktree's first `test.sh` creates its test simulator, and a test run no longer shares `<name> Tests` across worktrees: nothing to do, and the clones xcodebuild made are gone with their runs.
- None. The bump's `dev install` rewrites the AGENTS.md block, which the bump's PR commits. A Mac that should take another number than its memory gives sets `DEV_FLOW_SIMULATORS=<n>` in `~/.config/dev-flow/settings`.
- None. The bump's `dev install` rewrites `.github/pull_request_template.md`, which the bump's PR commits.

## 3.6.0

A gate that keeps dev-flow's own pages current. In dev-flow's checkout, `task.sh candidate` refuses a branch that adds its changelog entry and changes neither the README nor the flow page, unless `--no-pages-reason` says why neither describes it. No project migrates: the gate runs only in dev-flow's own checkout, and a project's checkout refuses the option.

- In dev-flow's own checkout, `task.sh candidate` refuses a branch that adds its changelog entry, a change every project sees, and changes neither `README.md` nor the flow page, `Docs/development-flow.html`. `--no-pages-reason <why>` says why neither page describes what the branch changed. The candidate records the reason, the reviewer's handoff shows it so the reviewer can check it, and the run's review lists it as an anomaly. A branch that adds no entry, a release's among them, needs no page changed, and a project's checkout refuses the option, as it refuses `--no-changelog-reason`.

### Migration

- None. The gate runs only in dev-flow's own checkout.

## 3.5.0

A Kit rule that forbids a dependency, two fixes to the flow's commands, and the developer's answer to a review's questions. `kit-deps.sh` reads a `forbid` line between two Kits. The agents' hook denies a start whose worktree it can't read, rather than letting the start refuse as if no hook ran. A project in a subfolder of its repository reads git's paths from its own folder. `task.sh answer` records the developer's answer for every later review. No project migrates: the bump's `dev install` rewrites the AGENTS.md block and Codex's, and the bump's PR commits what it writes.

- `kit-deps.sh` reads a `forbid <Kit> <Kit>` line in the Kit rules. It fails when any target of the first Kit depends on the second, whatever their layers allow, and no `exception` lifts it. A `forbid` line that names a Kit with no `Package.swift` fails. A line of a kind the rules don't have, or one missing a word, now fails and names its line number, where before it was ignored and guarded nothing.
- The agents' hook denies a `flow.sh start` or `task.sh start` when a variable or a command substitution holds its script's path, or the folder a `cd` before it moves to, as in `"$W/Scripts/flow.sh" start`. That holds through a wrapper that runs it (`env`, `sudo`, `nohup`, `exec` or a shell) and inside a command substitution, whose `cd` moves only its own subshell. A start that a command only mentions, such as an `echo` argument, passes. Its reason says to run the start by its script's path written out. The hook couldn't tell which worktree to stamp, so the start used to refuse with exit 2, as if no hook ran. An option holding a variable still passes. The start's own refusal, the AGENTS.md block and the process doc now agree on the next step: run the start again by its script's path, and ask the developer when that's refused too.
- In a project kept in a subfolder of its repository, every path the engine reads from git is now from the project's folder, as its config's patterns are, and changes outside that folder are left out. Before, `git diff` and `git log` named their paths from the repository's top, so `check.sh` formatted nothing and passed. The same mismatch affected S4's test check, the risk scan, the size count, publish's lint, the preview sources, targeted coverage, `changes.sh` and the start's check that the config is committed. A project at its repository's root sees no change.
- `task.sh answer <review id> --reason <what the developer answered>` records the developer's answer to a review's questions as theirs, with the questions it answers, ends the wait on them, and sets the stage the questions blocked (S2, S3 or S7) active again. Every later review's handoff, the recheck's and those of the task's later reviews, lists each answer with its questions, so a code review at S7 reads what the developer settled at S3. Before, no command recorded the answer, and it reached the reviewer only through a file the session happened to write. `flow.sh`'s stop at such a block names the command, and `task.sh stage <id> active` no longer lifts a block a review's questions caused: it refuses, naming `task.sh answer`, as `task.sh back` past that stage does, and blocking it again keeps the questions. A block for another cause, such as S7's after two rounds of fixes, lifts as before.

### Migration

- None. `kit-deps.sh` now fails on a Kit rules line of a kind it doesn't have, and every project's rules file uses only known kinds today.
- None. A task blocked on a review's questions before this version has no record of them, so `stage <id> active` still lifts its block.

## 3.4.0

The analyzer on a branch's changed files. `analyze.sh --changed` runs SwiftLint's analyzer rules only on the Swift files a branch changed, so a project can make it one of its checks. No project migrates: the bump's `dev install` rewrites the AGENTS.md block and Codex's, and the bump's PR commits what it writes. A project that wants the check adds it to its `steps.check`.

- `analyze.sh --changed` runs SwiftLint's analyzer rules on the Swift files the branch changed since `origin/main`, after the same clean build, so a project can make the analyzer one of its checks in `steps.check`. A branch that changed no Swift file passes before any build. With no `origin/main`, or when `mise.toml` or `.swiftlint.yml` changed, it runs the full pass and says why. It misses an import orphaned in a file the branch doesn't touch, which `analyze.sh` with no option and `local-pipeline.sh` still find.

## 3.3.1

Two fixes that runs' reviews logged. A review run that fails says why, and the checklist's "earlier results invalidated" counts only what a return really invalidated. No project migrates: the bump's `dev install` rewrites the AGENTS.md block and Codex's, and the bump's PR commits what it writes.

- A review run that fails gives the reviewer's own last error after its exit code, such as `codex exited with 1: You've hit your usage limit ...`, so `flow.sh`'s output, the task's record and `task.sh run-review` say why, where they gave only the exit code. A run with no answer names its log and `run-N.out`, rather than a `run-N.md` that holds nothing. Two runs that fail on different errors no longer count as failing the same way, which starts the next review afresh.
- `flow.sh`'s stop at a step that didn't succeed says "Fix or wait out what it says", since a review can fail on what no fix changes, such as a usage limit.
- The rules and `flow.sh`'s usage say a chore's short note is a file outside the worktree, whose path goes to `--context`, as `flow.sh start` already required, and that every review reads it.
- The checklist's "earlier results invalidated" counts only the results a return really invalidated. A stage the return found active or blocked doesn't count unless it holds a review, and neither does the PR stage's result for the candidate it shows again, so `publish.sh` updating the same candidate during the developer's review shows nothing. The stages' history keeps every entry.

## 3.3.0

The eight findings of 3.2.0's release and rollout, and a design review's Medium findings fixed first. A release lists its migrations together, and `merged.sh` ticks a release's `Release:` line, and a ticket's own task line by the note's title. `pr-size.sh` prints both counts when a branch changes its size rules, `build.sh --products` prints where it builds the app, and the worktree's Xcode workspace opens only for a ticket with something to preview. No project migrates: the bump's `dev install` rewrites the AGENTS.md block and Codex's, and the bump's PR commits what it writes.

- `changes.sh release` moves each file's `- Migration:` bullet out of its entry, and lists the ones that say more than a bare "Migration: none." after the version's entries, under its `### Migration`, in the order their PRs merged. A migration keeps its indented lines, a command block after a blank line included.
- `merged.sh`, on the framework's release PR, which has no ticket, ticks the backlog's `Release: X.Y.Z` line of the version it tags, with "released as X.Y.Z (tagged <date> as `<sha>`, PR #N)" before its signifiers. With no such line, it says so, and the merge is recorded all the same.
- `merged.sh` ticks the ticket's own task line: among those whose first link is the ticket's note, the one that carries the note's title, or the first. A line of another task the ticket closes, which links the note first, stays open.
- `pr-size.sh`, in a worktree whose task counts by the size rules it started with, also prints what the checkout's own `.dev/config.json` counts when its rules differ, which decides nothing, and says when that config can't be read. Its help says which rules count.
- `build.sh --products` prints the folder `build.sh` builds the app into, its build gate's `Build/Products`, and builds nothing. It fails while the gate holds no build verified clean. validate-ui's `simctl` install takes `$PRODUCTS` from it, so it installs the app `build.sh` built, and so do a project's own steps that reuse it, such as a Watch app's.
- The apple set's AGENTS.md block, the process doc and validate-ui open the worktree's Xcode workspace for a ticket with something to preview. A ticket whose criteria involve nothing on screen, such as a version bump, skips it. `flow.sh start` still checks that Xcode permits the folder.
- `flow.sh`'s next step after S8 shows `publish.sh`'s `--ticket` as optional, since it defaults to the task's ticket.
- dev-flow's AGENTS.md and the process doc say that the framework's release runs no release checklist (S11–S12): its version is its tag, made on the merge, and its PR's run is reviewed at the merge.
- `flow.sh` at S3, after a design review with Medium findings, gives the session's turn with revising the design first, `task.sh back S2 --reason <why>`, and the developer's acceptance of the risk as the other way, as S8's step does. It no longer stops with exit 2 or records a wait on the developer, and `review.sh architecture`'s line and its prompt to the reviewer say the same. `task.sh stage S3 completed` still refuses a Medium finding with no `--reason`.

### Migration

- None. A project's bump rewrites its AGENTS.md block with the workspace rule, and a project's own steps that install from validate-ui's `$PRODUCTS` take it from `./Scripts/build.sh --products`.

## 3.2.0

The run's review, and fixes from the rollout of 3.1.0. A task records its run's notes and anomalies, and when a PR merges, the `run-review` skill asks the developer which of the flow's problems to log as `needs-triage` tickets, in dev-flow's backlog or the project's. No project migrates: the bump's `dev install` links the new skill and rewrites the AGENTS.md block and Codex's, and the bump's PR commits what it writes. Optionally, `DEV_FLOW_FRAMEWORK_VAULT` in `~/.config/dev-flow/settings` names the folder of dev-flow's notes on each computer, where a run's review logs dev-flow's findings, and a project can replace its per-Kit `size.uncounted` prefixes with one pattern and drop the Mac's steps from its `.dev/skills/validate-ui.md`.

- Interrupting a run during a check stops everything the check started, including a process it forks while the interruption is under way. Each check leads a process group of its own, as a reviewer run already does, and an interruption stops the whole group, as the old scripts' traps did.
  - It used to signal only the processes `ps` had listed. One forked after the listing, such as a build's next compiler, outlived the runner, and the flow suite's interrupt case failed on a loaded Mac.
  - On Ctrl-C, a check now gets the tool's TERM. Before, the terminal's SIGINT reached it as well.
- dev-flow's changelog entries wait in one file per PR, so a merge no longer makes every other open PR conflict in `CHANGELOG.md` and the process doc's History. In 3.1.0, each of those conflicts cost a merge of `main`, the checks again, and a re-publish.
  - A PR adds `Changes/<branch>.md`, its branch's name with `-` for `/`. Its first line names its kind, `Kind: patch`, `Kind: minor` or `Kind: major`. Its entry follows, and under `## History`, its dated History entries.
  - `changes.sh release`, a command of dev-flow's own checkout:
    - names the version from the largest kind;
    - writes the entries under it in the order their PRs merged into `origin/main`;
    - puts the History entries in the process doc, by date, newest first;
    - deletes the files.
  - In dev-flow's own checkout, `task.sh candidate` refuses a branch that doesn't add its file, or adds one the release couldn't read. `--no-changelog-reason <why>` says why a branch needs none, and the reviewer's handoff shows it. A release's branch needs none.
  - `TaskState.recordCandidate` gains an overload with `changelog:`, beside the signature it keeps.
  - No project migrates: none keeps a changelog, and a project's install writes no `changes.sh`.
- `task.sh note "<what happened>"` records, at once, what broke in the flow or needed a workaround, with the stage and the time, for the run's review. An empty note is refused.
- `task.sh run-review` lists the run's notes and its anomalies, oldest first. The task records the anomalies by itself:
  - the checks, review runs and steps that didn't pass;
  - the returns to S4 that fixed no finding;
  - each reason given to pass a gate: `--no-tests`, `--logic-unchanged`, `--no-hook`, `--shared-pr`, a size approval, `--no-ui-reason`, `--no-preview` and `--no-changelog-reason`;
  - the agents' hook's denials in the task's worktree.
- `task.sh run-review --logged <note>`, once for each ticket note it logged, records the run's review once. `--nothing-to-log --reason <what it looked at>` records a review that logged none.
- Notes, denials and the review's outcome go in the run's log, `.dev/tasks/<task>/run.jsonl`. Each is only appended there, under the log's lock, so no command's save of the task's state writes over them.
- The agents' hook logs each call it denies in a ticket's worktree: one the worktree's folder runs, or that names a path in it. A release, in the main checkout, gets none.
- `merged.sh` prints the run's notes and anomalies. In the ticket's merge comment, after the PR's size, it writes the run's review:
  - the tickets it logged;
  - nothing to log, with what it looked at;
  - or "not reviewed", with the run's notes and anomalies, which the worktree's removal would delete.

  A later run writes the review again. merged.sh never refuses for the review.
- A release's S12, once completed, prints its notes and anomalies, and its record keeps them.
- `DEV_FLOW_FRAMEWORK_VAULT`, in `~/.config/dev-flow/settings`, is optional. It names dev-flow's own vault folder on the computer, where a run's review logs dev-flow's findings from any project. `config.sh frameworkVault` prints it, and `doctor` notes when it's unset or isn't a folder.
- Migration: none.
- The process doc's background-task rule covers a command that can run past about ten seconds, where it said one that takes minutes, which left the agent to guess. It now names the usual ones:
  - `flow.sh` when it runs the S5 checks or a review;
  - an S5 check run on its own: the suites, an app's build and test, and even `format.sh`, `lint.sh`, `swift build` and `swift test`, which take about ten to thirty seconds;
  - `install.sh` and `doctor.sh` when they build the tool;
  - `merged.sh` in an app, whose after-merge step deletes the worktree's DerivedData and simulators.
- The `run-review` skill, in the process set, reviews a run of the flow from its notes and anomalies. It tells dev-flow's problems from those of the project's own process, asks the developer which to log only when there are findings, and writes each one chosen as a `needs-triage` ticket in the backlog that owns its fix:
  - dev-flow's, the folder `config.sh frameworkVault` prints;
  - or the project's. A dev-flow finding goes there too when the computer names no folder for dev-flow's notes, marked as dev-flow's.

  It then records the outcome with `task.sh run-review`.
- `writing-tickets` has the `needs-triage` status. No agent starts such a ticket: its task line reads `Triage:`, and the frontier skips it. The developer triages it into `ready-for-agent`, with its criteria and estimate, or drops it.
- The process doc's "The run's review", the AGENTS.md block, `opening-pr` and the flow page give the rules:
  - the agent notes a flow problem at once with `task.sh note`;
  - it reviews the run before `merged.sh` when the developer says a PR merged, and a release's run once its S12 completes;
  - it asks only with findings;
  - the review never holds up the merge's record.
- `task.sh run-review` refuses a value given without its own `--logged`, so no logged ticket goes unrecorded. Its help, its hint and its errors say to give one for each note.
- Migration: none. Run `./Scripts/dev install` after the bump, for the skill's links and the AGENTS.md block.
- A checkout with no simulator of its own, nor "<name>" to copy, takes the first iPhone of the newest iOS runtime that has one by its device type, where it looked for "iPhone" in the names. On a Mac whose iPhones were all named after projects, every build, test and run stopped with "No iPhone simulator found".
  - With no iPhone simulator on the Mac, the checkout creates its own, "<name>" or "<name> <worktree folder>", as the newest iOS runtime's newest iPhone.
  - A runtime made for one device, such as a foldable's, has the general runtime's version, and comes after it: its device isn't taken for the checkout's iPhone.
- `simulators.sh ipad` prints the checkout's iPad simulator, "<name> iPad" in the main checkout and "<name> <worktree folder> iPad" in a worktree, with `--udid` for its id. It's created on first use as the newest iOS runtime's newest iPad Pro. `simulators.sh delete`, and so `clean-derived.sh`, deletes it with the worktree's phone and Watch. validate-ui says when to use it.
- Migration: none.
- An entry of `size.uncounted` can be a pattern, `{"pattern": "<pattern>"}`, which leaves out of the size every path it matches. The pattern is matched over the path from the root, as `size.tests` is, so one entry covers every Kit's folder, such as `{"pattern": "^[A-Za-z]+Kit/SourceryTemplates/"}`. In 3.1.0, a project listed each Kit's folder as its own prefix, and a new Kit's folder counted until someone added its line.
  - A string entry is still a path prefix, as before. `mark-viewed` ticks what a pattern leaves out, as it does what a prefix leaves out.
  - `task.sh start` refuses an entry that's neither a string nor `{"pattern": …}` with a pattern that compiles, which would leave nothing out.
  - `Project` gains `uncountedPatterns`, beside the `uncounted` prefixes it keeps.
- Migration: none. A project that lists a folder for each Kit can replace them with one pattern.
- `doctor` checks a pinned checkout against its pin before anything reads the framework's files, and a checkout behind it is the one problem it names, with its fix, `./Scripts/dev install`. A bump pulled without install runs the new version's tool on the version before's checkout, and doctor used to stop on a file that version lacks, as "The framework at …/checkouts/dev-flow has no Scripts/hooks/pre-merge-commit", before its own check of the checkout, which names the fix, could run.
- `merged.sh` pulls the main checkout's `main` from `origin/main` in a project too, when the checkout has `main` checked out, as it did only in dev-flow's own. After a merge that changed `Scripts/Tool/Package.swift`, the thin package's pin, it then runs the main checkout's `install.sh`, saying so, so a session started there reads the new version's skills and process doc, not only its tool.
  - A main checkout on another branch, or whose `main` can't fast-forward, is a warning with the commands to run, the install's included.
- S5's `task.sh check` refuses, in a project and before any check runs, a commit that doesn't hold what `dev install` writes from its config and framework, such as the AGENTS.md block after a check added to `steps.check` without install, naming each file and `./Scripts/dev install`. A pinned checkout behind its pin, or a thin package with no framework linked, is refused the same way. Before, the next worktree's install put the difference in another ticket's PR.
- Migration: none. The bump's own install brings a project's committed setup up to its config, such as an AGENTS.md block that lists fewer checks than `steps.check`, and its PR commits the change.
- validate-ui works on Xcode 27.2, which has no Simulator app:
  - It rotates a simulator with Xcode's DeviceInteraction, `DeviceInteractionSynthesize` with `orientation landscapeLeft`. DeviceHub, which replaces the Simulator app, ignores the Simulator's `DevicePreferences`, and RocketSim can't rotate.
  - Where RocketSim reads nothing, as on an iPad Pro simulator, whose `elements` come back empty on a 0×0 canvas, it taps at positions from DeviceInteraction's hierarchy, in place of Computer Use on the Simulator window.
  - It gives `RenderPreview` a file by its path in the Xcode project, which `XcodeGlob` gives. Xcode refuses a local package's file by its path from the repository's root, with `SourceFileNotFoundInProjectError`. Codex's block approves `XcodeGlob` with the other calls of a preview check.
  - It asks for the narrowest `--sources` that render a capture, the view's file and those of what it draws. A capture kept with a whole `Sources` folder goes stale on any fix there.
- validate-ui's Other platforms has the Mac's steps, which each project's `.dev/skills/validate-ui.md` carried: build, run, a screenshot of the app's window, window sizes, menus and keys, and how to keep a screenshot, with `evidence.sh add simulator`.
  - They take the instance `run.sh --mac` opened, by the bundle path it prints and `./Scripts/config.sh devBundleID`, since `run.sh` leaves an older one running. Its window comes from the window server, which needs no permission.
  - The steps name the three permissions they need of the terminal, which only the developer gives: Screen Recording for `screencapture`, and Accessibility and Automation of System Events for clicks, keys and window sizes.
  - The running app shows the Mac's own appearance, and previews rendered on the Mac check the other one. Nothing outside an app switches its appearance alone on macOS 27.2, and the projects' `defaults write -g AppleInterfaceStyle Dark` changed the developer's whole Mac.
- `doctor` warns, for a project the apple set ships on the Mac, of each of Screen Recording, Accessibility and Automation of System Events that the terminal lacks, with where in System Settings to allow it: Accessibility's list there is Device Control and Data Access, which earlier macOS calls Accessibility. It reads macOS's answers without a prompt, and launches System Events hidden, since macOS answers for a running app only.
- `ui.detect` reads the changes outside `Scripts/` and `.dev/`, the flow's tooling, which no screen shows. A candidate whose changes match only there needs no capture and no `--no-ui-reason`. In 3.1.0, every migration's candidate stopped on the old engine's deleted Swift under `Scripts/Tool`, where a line such as `state.timingsText(…)` matched the template's `Text\(`. A match elsewhere, a deleted line included, still counts.
- Migration: none. A project can drop the Mac's steps from its `.dev/skills/validate-ui.md`, keeping what's its own, and its bump's install writes Codex's block with `XcodeGlob`.
- `merged.sh` ticks the ticket's own task line: the first whose first link is the ticket's note, as the `writing-tickets` skill writes it after the title. It took the first task line that links the note, open or ticked, so a ticked to-do of the developer's whose answer linked the note left the ticket's own line open. A backlog with no such line is refused before anything changes, as one with no line was.
- The `contracts` risk's `publicAPI` detector leaves a stored property's value out of its signature when it declares its type: the lines inside the brackets its `=` opens, binding by binding, while a line one closes on, where another binding may start, still counts. A change to the entries of a list such as the engine's `Tool.commands` or `Apple.commands`, a command's summary or a new command, read as a change to the engine's public API, since the list's brackets kept the signature open. A property whose type is inferred keeps its value in its signature, since the value gives the type.
- `writing-tickets`: a ticket's acceptance criteria name its own outcome, never what the flow requires of every PR, such as its checks passing, or its `Changes/` file in the framework's own checkout, and a criterion that asks for what the process has since replaced follows the process, with a Comment saying so. A task line's first link is the ticket's note, which `merged.sh` finds it by.
- Migration: none. A backlog line that links another note before the ticket's own, which the `writing-tickets` skill never writes, gets the ticket's link first.
- `writing-tickets`: the developer may triage a needs-triage ticket combined with others into one new ticket, beside into `ready-for-agent` and dropped, as its Combining written tickets says. A needs-triage note it replaces gets a bullet in the new note's What to build that links it, where its what happened and evidence stay, and the comments carried from it end their headings with `(from [[<note>]])`. The new note's criteria and estimate are the ones the developer approves at the triage, since a needs-triage note has none. The process doc's run review names the outcome.
- Migration: none.
- `flow.sh start`'s usage says `--ticket` takes the ticket note's path: `--ticket <note's path> --context <spec's path>`. It says so in the AGENTS.md block, the process doc, the README, the flow page, and the commands' usage and next-step lines. A start whose `--ticket` has no note at its path is refused with `--ticket needs a note's path: no note is at <path>`. A `--context` with no file at its path, in `flow.sh` or `review.sh`, is refused with `--context needs a file's path: no file is at <path>`. A note given by its name thus shows the path it was read as.
- Migration: none.
- `writing-tickets`: a ticket triaged into `ready-for-agent` links the spec of the area its fix changes, in `spec:` and `Spec:` as its step 2 writes them. When no spec covers that area, it has neither line. The start's usage in the AGENTS.md block reads `--ticket <note's path> [--context <spec's path>]`, and the process doc passes the ticket's spec as context when the ticket links one.
- Migration: none.

## 3.1.0

Fixes from the audit of 3.0.0. No project migrates: `dev install` rewrites the AGENTS.md block and writes the new git hook, and a project that copied the template config before keeps its own steps.

- `merged.sh` tags a merge with the version its changelog names first only when its first parent's names another, so only the merge that brings the version in releases it. A fix merged after a release and recorded first was tagged with the release's version. A heading such as `## 2.0.0-beta.1` names no version.
- `publish.sh` updates a PR whose body GitHub's editor saved with `\r\n` line endings, keeping its sections and screenshots, where it refused it as missing every heading.
- The title rule also refuses `perf:`, `build:`, `ci:`, `style:`, `revert:` and `tests:`, and a space before the colon.
- `merged.sh` records a merge whose PR head holds the branch's commits as the same patches, as after GitHub's "Update with rebase", where it said they were in no PR.
- The report's neutralizing leaves no `@claude` or `@codex` behind several `@`.
- The size count, publish's Size, the pre-push hook and `mark-viewed.sh` read the size rules from the config the task started with, as every gate does, so a branch's own edit of them applies from its next task on. A checkout without a task reads its own.
- `build.sh`, the zero-warnings gate, builds into a DerivedData folder of its own per checkout, under `~/Library/Developer/Xcode/DerivedData/dev-flow-gate/`, and keeps it only while its last build left no warning. An incremental build lists only the warnings of the files it recompiles, so a warned file that Xcode, `test.sh` or the previews had compiled passed the gate. A worktree's first gate build, and the one after a build that failed, warned or was interrupted, is a full build. One gate build runs at a time per checkout. `run.sh` launches the app built last, the gate's or Xcode's, and on the Mac a copy of the gate's. `clean-derived.sh` and `clean.sh` delete the gate's folder.
- `generate --auto` regenerates when a Swift file git lists is added, removed or renamed, whatever glob takes it in, one a helper builds by interpolation included, and when `Workspace.swift`, `Tuist/Package.swift` or a file in `Tuist/ProjectDescriptionHelpers/` changes. An edit of a file's contents still regenerates nothing.
- `check --all` runs Sourcery for every top-level folder with a `.sourcery.yml`, as the incremental pass does, not only the Kits.
- `kit-deps` reads Project.swift's test targets as `tuist dump project` evaluates the manifest, so a target a helper names is checked. Without Tuist, a test target whose name isn't a literal fails the check, naming it. A dependency list is read past a condition's nested brackets, and a `.target(name:)` among a target's dependencies no longer reads as a target.
- A code review's answer is recorded only while S7 is active, and an architecture review's while S3 is, so a return to an earlier stage during the review no longer leaves the task stuck with a blocked S7 behind an active S4.
- A reviewer's answer with a blank question is malformed. `[""]` read as no question while the engine counted one, so S7 was neither blocked nor completable, and `flow.sh` ran the review again and again.
- A reviewer run, and Codex's MCP listing, that passes 30 minutes is stopped and recorded as failed, "timed out after 30 minutes", for the next `flow.sh` to retry. It used to hold the task's lock until interrupted.
- The start and `doctor` refuse two checks with the same name, of which only the first ran while both passed, and a check with an empty command.
- The start refuses a config without `risks`, with which no ticket could leave S1: `{}` names none.
- A config number past `Int`'s range reads as no number, where it crashed the tool.
- Completing S4 replaces an earlier completion's `--no-tests` and `--shared-pr` reasons. Recording a merge completes a blocked S9. A run's end is recorded on that run, not the review's last one.
- The timings count the PR stage's time after a publish that left it active, and a return from a block to the same stage is no new visit.
- The hint in a worktree without a task names `flow.sh start --ticket <note> | --no-ticket`, which records the ticket and checks it's ready, or `task.sh start --release` for a release. A design changed after its review names `task.sh back S2` first, and S6 says when a check failed on the same commit rather than that HEAD moved.
- Shell gains `stream(…, timeout:)` and `capture(…, timeout:)`, and TaskEngine `finishRun(reviewID:run:…)`, beside the signatures they keep.
- The gates read git the same whatever the developer's git config says. Every git call the tools parse runs with colors off and a patch's `a/` and `b/` prefixes, and a parsed or saved patch with no external diff driver, so `color.ui=always` no longer hides every changed line from risk detection, and the reviewer's diffs carry no color codes. The dirty checks see untracked files under `status.showUntrackedFiles=no`.
- The changed and untracked paths are read NUL-separated, so a path with a quote, a backslash or a tab is no longer quoted past the detectors.
- A diff of a file with Windows line endings yields every hunk, and a ticket note with them starts.
- `review.sh --context` and `task.sh design <file>` read a relative path from the folder the script runs in, as `flow.sh`, `evidence.sh` and `publish.sh` do.
- `task.sh --release <version> <command>`, as the process doc and the AGENTS.md block wrote it, works: `--release` reads the same before the command as after it.
- The AGENTS.md block names each check by its name, which `task.sh check <name>` takes, with its command, and says S8 reads S5's results.
- The process doc and the steps' comment say S8 reads the checks' results on the commit rather than running them again. They name a task's file as its branch with `/` turned into `-`, and `--body` as a file, and point dev-flow's own checkout at `Templates/pull_request_template.md`, as the `opening-pr` skill does.
- `validate-ui` says only Codex's block allows Xcode's calls without asking, and what a Claude subagent does at a prompt.
- `dev deploy --help` names `dev deploy`.
- `wt.sh new` syncs a pattern at the root, such as `.env*`, which it joined to an empty folder as `/.env.dev` and failed on, skipping install and generate.
- The bootstrap hashes the sources again after a build, and caches and runs nothing when they changed during it, saying to run the command again. A build of mixed sources could be cached under the earlier hash, for the main checkout's hooks to run.
- The bootstrap keeps the 20 builds used last rather than built last, so the main checkout's, which every hook runs, is never evicted by worktree builds.
- `config.sh size.target`, `size.limit` and `sync` print the engine's defaults, 300, 500 and none, when the config leaves them out, where they exited 1 for the skills that call them.
- Install refuses a file whose dev-flow markers don't pair, naming it and writing nothing. An opening marker without its closing one made it append a second block, which the next install swallowed the project's own text into.
- `Templates/config.json` skips `validate-release` and `deploy`, with reasons that say to replace them, so a fresh project's first release completes S11.
- The agents' hook denies an assignment of `PR_SIZE_OVERRIDE` or `DEV_FLOW_PUBLISH` behind any wrapper, as `nohup env …`, `exec env …`, `xargs env …`, `mise exec -- env …` or `sudo -E NAME=…`, which it let through.
- It follows a `cd` or `pushd` after `{`, `if`, `then`, `do`, `while`, `until` or `!` into a task's records, which it missed.
- A `.dev/tasks/` in a folder that exists without a `.dev/config.json`, such as a test fixture's, holds no task's records, so it's written freely. A folder that doesn't exist yet still counts, as the hook fails closed.
- `(( … ))` is arithmetic, whose `<<` shifts, not a heredoc that swallowed the rest of the command, unless it holds a substitution, whose commands are read as any others.
- A `gh api` call naming a merge or an approval passes when it's plainly a read: no method, field or input option in any spelling, and not GraphQL, whose reads and writes share one form. A REST read of a PR's merge or review state, such as `--jq .merged`, passes, as the developer chose. A GraphQL one is denied, and `gh pr view --json` reads the same.
- A `pre-merge-commit` hook refuses a merge commit on `main` or `master`, for which git runs no pre-commit. `dev install` and `./Scripts/setup-hooks.sh` install it.
- A simulator is found by its whole name, followed by its UDID as `simctl` lists it, so "Summit race" no longer matches "WildSummit race" or "Summit race (archive)". `simulators.sh delete` could delete another project's simulator, and `test.sh` take "QuickNotes Tests" for "Notes Tests".
- A worktree is told from the main checkout by absolute git paths, so the main checkout of a project kept in a subfolder of its repository no longer reads as a worktree, whose `clean-derived.sh` deleted its DerivedData. Its worktrees' simulators are named after each worktree's folder, where all of them shared the subfolder's.
- With no "<name>" simulator to copy, a worktree creates one of its own like the newest runtime's first iPhone, where every worktree ran on that one iPhone. The main checkout still uses it.
- `build.sh --device` reads only the connected devices, not those under "Devices Offline".
- The DerivedData lookup reads every folder's `info.plist`, so it finds a project whose name has spaces, a checkout reached through a symlink, and Xcode's custom DerivedData location. When it finds none, `clean-derived.sh` names the location and the workspace it searched.
- The Watch simulator is the newest Series, the largest case among them, where it took the oldest.
- `clean.sh` stays out of a git submodule, whose tracked `Package.resolved` it deleted.
- `logs.sh` streams the log of the checkout's simulator, where the app logs, and the Mac's for a Mac-only app or with `--mac`.
- `review.sh code -h` and `review.sh architecture --help` show the usage and exit 0, where they failed on `-h` as an unknown option.
- A Claude reviewer's run counts as its configured model only by the whole id, or the id with a date suffix as earlier Claude models report it, so a reviewer configured as `claude-opus-5` no longer passes a run on `claude-opus-5-5`.
- `flow.sh start` saves the task with its ticket in one write, so an interrupt can't leave a task without the ticket, which no later run can record.
- The process doc says a command that takes minutes, such as the suites or a `flow.sh` that runs a review, runs as a background task where the CLI has one, such as Claude's `run_in_background`, and the agent waits for its notification.

## 3.0.0

The final review's fixes: every gate holds on every path, an Apple project on Xcode's defaults builds and tests with no app's names, the agents' hook fails closed for any CLI, and dev-flow's own checkout runs the hooks and skills it ships. Defaults change, so a project on 2.2.0 migrates as below.

### The engine's gates

- Removed: `task.sh reviewed` and `task.sh published`. A code review's answer is recorded only by `review.sh`'s own run, which the engine checks is running on the last candidate. A PR is recorded only by `publish.sh`.
- A ticket's stages go in order. Only S2–S3, by a routine classification, and S7, by the developer's decision, are skipped.
- S4 records the tree it completed on. S5's completion and the candidate refuse another, and `flow.sh` takes such a commit back through S4 by itself, at S5 as at S6. A task started on 2.2.0 that's past S4 goes back through S4 once at S5 or S6. A return to S4 within a fix already routed, as the flow's own after a late commit, isn't routed again.
- `task.sh stage` refuses S9's completion and S10: `merged.sh` records the merge.
- The start refuses a `.dev/config.json` that differs from the one HEAD commits, when HEAD commits one, and one the gates can't read: `steps.check`, each step's entry, and the checklist's ids and their order. `DEV_FLOW_CONFIG` is gone.
- A started task's missing step names the convention script, since an edit to `.dev/config.json` doesn't reach the config it keeps.
- The stages' titles follow the current config.
- `#Preview` is read at a line's start, so a mention in a string or a comment declares no preview.
- Every review gets the task's saved context, the ticket included, however it's run.
- A capped review's block of S7 is a stage event, so the timings count it as waiting on the developer.
- A first publish that stopped before the PR opened leaves "Open the PR" as the next step, not an update of PR #0.
- TaskEngine's API loses `ReviewAnswer`, `JSON.orNull`, `JSON.double` and `JSON.of`. `setStage` loses `candidate:` and gains `tree:`. `next` gains `tree:`. `task stage --candidate` is gone.

### The size and the developer's approval

- An approved oversize PR is recorded once. The developer runs `PR_SIZE_OVERRIDE="<reason>" ./Scripts/pr-size.sh` in the worktree. Any size check their variable reaches records on the task, as `sizeApprovals`, the reason, the count, the limit, and the commit it counted with its base. Every later size check of the task passes up to that count: an app's `check.sh`, `publish.sh` and the `pre-push` hook. A count past it needs their approval again. The checklist, the reviewer's handoff and the PR's Local review section show it. `publish.sh` checks the size before it changes anything. A check that records an approval under `task.sh check` or `flow.sh` keeps it. The agents' hook still denies the variable in an agent's command, and its denial names the command. No project migrates. A task started on 2.2.0 has no approval until the developer's next run.
- The size rules carry no app's layout. `size.tests`, `size.counted` and `size.snapshots` are patterns over the changed paths: the tests and their helpers, what counts whatever its kind, and the frozen snapshots left out. `TestSupportKit/` is no longer a test folder, and `.txt` files under `Sources/` no longer count, unless the config says so. `size.frozenSnapshots` is read no more.
  - Its migration is below: `snapshots` in place of `frozenSnapshots`, and `tests` and `counted` where the project relied on 2.2.0's rules.
  - `task.sh start` refuses a size pattern that doesn't compile.
  - The gates read them from the config the task started with: S4's test rule, and the detectors of a substantial change across Kits and of a shared service contract, so a branch's own edit of its size rules can't loosen its S4. The size count, mark-viewed and publish's Size read the checkout's config, as before.
- The AGENTS.md block takes the size target and limit from the config, and the process doc and the PR template name the keys in place of 300 and 500. The PR template gives no app's ticket, commands or checks. Install rewrites the block and the template (the migration below).
- The git hooks' refusals say `--no-verify` is the developer's, for a commit or push of their own, and that an agent stops and tells them.
- `publish.sh` pushes with `--force-if-includes`, which needs git 2.30, so a commit the developer added on GitHub isn't overwritten after an ordinary fetch. A refused push says what to do.
- A body that `publish.sh` refuses changes nothing in the task.
- A mark-viewed failure inside `publish.sh` leaves the PR published and the review material written, and names `./Scripts/mark-viewed.sh <PR>` to run once GitHub shows the push.
- `merged.sh` records a merge whose PR head holds every commit of the branch, as when the developer added commits on GitHub. It fetches `pull/<n>/head` to compare them. The framework's tag and its task line's release read the version from the merge commit's `CHANGELOG.md`, not the worktree's.

### Apple projects

- The Apple commands build any Xcode project. Their build names come from `.dev/config.json`'s `project`, with Xcode's defaults: `scheme` (the app's name), `configuration` (`Debug`), `testScheme` (that scheme) and `devBundleID` (`bundleID`). `build`, `test`, `run` and `analyze` use them in place of the `<name> Dev` scheme, `Dev-Debug`, `AllTests` and `<bundleID>.dev`.
- They build the workspace, `<name>.xcworkspace`, or the Xcode project, `<name>.xcodeproj`, when there's no workspace, and `run` and `clean-derived` find that one's DerivedData. A checkout with neither is refused, naming both, where it was told to run `generate.sh`.
- `test` no longer passes `-testLanguage en -testRegion NL`. The test scheme's or test plan's language and region apply, as they do in Xcode, so a project whose tests need them sets them there.
- A Mac-only app, whose platforms list `macos` and not `ios`, builds, tests, runs and analyzes on the Mac unless it's given a device or a simulator. `analyze.sh` now takes `--mac` and `--device`, which it used to parse and ignore.
- `test.sh --kit` without a Tuist `Project.swift` is refused, saying that `--kit` reads its `allTestTargets`.
- `config.sh scheme`, `configuration`, `testScheme` and `devBundleID` print the names the commands use. `validate-ui`, `deploy-device` and `run-tests` read them there, and name `<name>.xcodeproj` beside the workspace.
- `bump-version` and `release-notes` find the `MARKETING_VERSION` build setting wherever the project sets it.
- `project.packageAtRoot`, and `Project`'s `hasWatch` and `hasMac`, which nothing read, are gone. DevFlowApple's API loses `Xcode.configuration`, for `ctx.project.configuration`, and `Xcode.checkWorkspace` and `requireWorkspace`, for `Xcode.requireContainer`. `Simulators.Target.parse` takes the context last.
- `check` passes a project that lacks what an Apple app on the old defaults has: it skips the Kit dependency check with no `*Kit/Package.swift` and no rules file, and refuses Kits without their rules, naming the file and `kitDependencies`. Its failure names no project's skill.
- `lint`, `format` and `analyze` pass a config only when the checkout has it, since SwiftLint and SwiftFormat refuse a `--config` naming no file. Without `.swiftlint.yml`, SwiftLint's defaults lint the files `format.sh` formats, since its own walk takes in hidden folders and `Generated/`; `.swiftlint-tests.yml` adds a pass only when it's there; and `analyze`, whose analyzer rules `.swiftlint.yml` turns on, is skipped.
- `check` fails when SwiftGen or Sourcery fails, where it warned and went on. `swiftgen` runs for each `swiftgen.yml` at the root or in a top-level folder, where it read only `LocalizationKit/swiftgen.yml`. A change to a root `.sourcery.yml` runs Sourcery for the root package in check's incremental pass.
- `clean` deletes the workspace and the Xcode project only with Tuist's `Project.swift` at the root, and only what git doesn't track, so a project's own Xcode project, a pinned `Package.resolved` and a package's committed schemes stay. It no longer runs `tuist clean`, which clears the caches every checkout shares: the developer runs it. `local-pipeline` runs `generate --auto`, which skips without a `Project.swift`. `format` formats a `Project.swift` or `Tuist.swift` outside a Tuist app, where it left out every file of those names.
- `clean`, `clean-packages`, `format` and `local-pipeline` stay in their checkout. `clean` deletes this checkout's DerivedData, found as `clean-derived` finds it, where it deleted every checkout's, and no walk enters a hidden folder, so a main checkout's runs leave its worktrees in `.worktrees/` alone. `local-pipeline` no longer quits Xcode: close the checkout's workspace first (`XcodeCloseWorkspace`).
- `flags` in `.dev/config.json`, `{"type": <enum>, "gate": <call>}`, names the development flags. Publish's Flags rule reads the enum's cases and the gate's calls from the task's saved config, and `run.sh --flag` finds the enum's cases in any Swift file git lists outside tests. Without `flags`, publish has no Flags rule and `--flag` refuses. `task.sh start` refuses a `flags` without both. `DEVELOPMENT_FLAG_SOURCE` is gone.
- The detectors of a substantial change across several Kits and of a shared service contract read every package: the folder with a `Package.swift` whose `Sources/` holds the path, the root's included, in the checkout or at the base, so a package the branch deletes whole is still one. An app target's `Sources/`, with no manifest, is in none.
- The template config carries no app's paths: its `schema` and `sync` risks detect SwiftData's and CloudKit's API, its `ui.detect` takes UIKit's and AppKit's views too, and it names the convention's `flags`.
- DevFlow's `PublishLint` and its `flagCases(in:type:)` are public. DevFlowApple's `LaunchOptions.flagNames(_:)` replaces `source` and `flagNames(in:_:)`, and `FormatCommand.isFormatted` takes the context.

### The agents' hook

- The agents' hook fails closed. Its shell reader reads words, quotes, substitutions, redirections and heredocs whose delimiter is a plain or quoted word, and no longer tables each tool's options, so an option's value that spells an option counts as it, as in `git commit -m --no-verify`. A call naming `gh`, `git`, `sqlite3`, `PR_SIZE_OVERRIDE` or `DEV_FLOW_PUBLISH` beside grammar it doesn't read is denied, its reason naming the grammar and the fix: a `case` statement, ANSI-C quotes, a heredoc whose delimiter has quotes or escapes inside it or never comes, `eval`, a shell's `-c` or stdin, and `env -S`. A name spelled in escapes, as `$'\x67h'`, is no longer decoded.
- It denies `gh pr edit` with a title or body, which change through `publish.sh --title <title> --body <file>`; a `gh api` call naming a merge or an approval; and `core.hooksPath` set for a git command, with `-c` or `--config-env`, or by `git config`. Reading the setting passes.
- A Monitor command reaches the hook as its own call under a matcher that names Monitor, and the hook reads its command. A WebSocket watch, which runs no shell, passes.
- A task's records are guarded: the hook denies Claude Code's Write, Edit, MultiEdit and NotebookEdit under a worktree's `.dev/tasks/`, a Codex `apply_patch` that adds, updates, deletes or moves a file there, and a shell's redirect, `tee`, `cp` or `mv` into it, pointing at `task.sh`. A patch it can't read is denied. Install's Claude Code matcher becomes `Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit`, and 2.2.0's entry under `Bash` gives way to it, so the hook runs once a call; doctor names settings without it. Codex's becomes `^(Bash|apply_patch)$`, which Codex asks once per project to trust.
- The start refuses, with exit 2, a call no agents' hook stamped: the hook stamps each start it lets through in the worktree the start's script is in, `.dev/tasks/hook-stamp.json`, and the start takes the stamp. `flow.sh start` and `task.sh start` take `--no-hook --reason <why>` for a CLI without hooks or a start the developer runs, which the task records as `hook.none` and the checklist, the reviewer's handoff and the PR's report show. A start the hook saw refuses `--no-hook`.
- The stamp carries the session whose hook wrote it, the input's `session_id`, and the start matches it with its own, from the variable its CLI sets: Claude Code's `CLAUDE_CODE_SESSION_ID`, and Codex's `CODEX_SESSION_ID`, its root session's in every thread. So a stamp that a hooked command left without running the start passes no other session's start.
- `Task.start(model:effort:)` is `start(model:effort:call:noHook:)`, with the start's own call and `--no-hook`'s reason.

### The session and the reviewer

- `dev install` merges the flow's entries into the agents' configs among the project's own, where it wrote both files whole: Xcode's MCP server into `.mcp.json`'s servers, and a dev-flow block into `.codex/config.toml`, between `# <!-- dev-flow <version> -->` and `# <!-- /dev-flow -->`, after the project's own keys, with the guardrails' hook and, for the Apple set, Xcode's tables. Install and doctor refuse a `.mcp.json` whose servers aren't a JSON object, and a `.codex/config.toml` with the flow's entries outside its block, as 2.2.0 wrote the file, before anything is written. `Templates/mcp.json` is `Templates/mcp-apple.json`, and Xcode's tables move from `codex-config.toml` to `codex-apple.toml`.
- Xcode's MCP server, and the AGENTS.md block's Apple rules, go to a project whose `project.skills` lists `apple`, where they went to every project. So a project without it is no longer asked for Xcode's permission at its start or by doctor, and `flow.sh start` warns of Xcode's bridge, the agents' configs and gh's `--attach` only where the project's agents use Xcode's MCP server.
- The Apple rules carry the Apple set's own: Apple's Human Interface Guidelines and the patterns of Apple's apps, a choice that differs from Apple's, and a release's App Store steps. The process doc's Vision and design and its release steps name no app's vision or store: the project's vision is its AGENTS.md's Vision, or `Docs/vision.md` when it has one.
- The reviewer's prompts follow the project: the vision in `Docs/vision.md` when it has one, and its AGENTS.md's Vision otherwise; a visual candidate's captures against the HIG and the `ux-design` skill's audit checklist where that skill is installed, and against the design guidelines AGENTS.md names otherwise; and a design's module boundaries, data and storage, where they named Kits and sync.
- `DEV_FLOW_REVIEWER_ENV`, in the main checkout's `.dev/.env`, names the variables a reviewer gets beyond the clean environment's `HOME`, `PATH`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR` and `LANG`, by spaces or commas, such as a proxy's or `CODEX_HOME`, with their values in the session's shell. Without it every reviewer gets the seven, as before. `dev doctor` checks `codex`'s and `claude`'s sign-in in that environment, where a review runs them, and names the key.
- `DEV_FLOW_SESSION=<command>`, in the main checkout's `.dev/.env`, is the CLI `wt.sh`'s picker starts a session in, run with `bash -c` in the worktree, with the session's name in `DEV_FLOW_SESSION_NAME`. Without it the picker starts Claude Code, `claude --name <name>`, as before.
- `flow.sh start` reads the effort the built-in CLI that runs its shell gives, as `Agents.builtIn` names it: Claude Code's `CLAUDE_EFFORT`, while `CLAUDECODE` is set and this computer names no other variable for the claude family. Before, any shell that set `CLAUDECODE` was read.
- `evidence.sh drop <id>... --reason <why>` leaves captures out of every candidate recorded from then on, keeping each one's entry, image and caption with why: `list` shows it dropped, with its reason, a candidate records the dropped captures of its source as `ui.dropped`, and the reviewer's handoff names each, with its image and why. `task.sh candidate` refuses a capture of the commit's source that an earlier version kept without a caption or in a format a browser doesn't show, naming each and `evidence.sh drop`, where it left them behind.
- A review's copy of a context file starts with a hash of the file's path, so two files of one name keep a copy each.
- `Templates/architecture-review.schema.json` and `code-review.schema.json`, which nothing read, are gone: `review.sh` writes the schemas `ReviewSchemas.swift` holds.

### dev-flow's own checkout and the docs

- `dev install` and `dev doctor` work in dev-flow's own checkout. It gets the shims, the `process` skills linked from its own `Skills/process/`, and the agents' hooks, which run the main checkout's tool, built from `main`, so a ticket's edits to the guard never guard its own session. Its doc, bootstrap, git hooks, templates and hand-written AGENTS.md stay as they are. Before, install wrote a project's items there and stopped at the doc.
- A project's own file where one of the framework's links goes stops install before anything is written, naming each such file. Before, install stopped partway, at the first.
- A risk's detectors take `{"publicAPI": true}`, for a change to a public declaration's signature in a package's `Sources/` as the base has it, a public extension's members and a public enum's cases included, an attribute inserted that attaches to one, or a case declaration inserted into an existing public enum, at its own depth. A new declaration doesn't show it. A `"pattern"` beside the detectors is a pattern as a `detect` is, and `task.sh start` refuses one that doesn't compile. dev-flow's own `contracts` risk detects with both, and `modules` with any change across the engine and the Apple layer.
- Checks and steps run under `caffeinate -i` when the Mac has it, so it doesn't sleep through them.
- A config without `sync` syncs nothing, where it synced `.env.dev`, `.env.prod`, `.netrc` and `.claude/settings.local.json`. The template's list is empty.
- The developer's role by its value before 1.6.0 no longer reads as `developer`, in a config, a saved task or a `--by`, and doctor no longer names it.
- `Shell.capture` and `Context.capture` lose `input:`, which nothing passed.
- The thin package's template pins the version it ships with, `3.0.0`, and `test-install.sh` checks each release's.
- The flow page lists the hooks, part 1's gates and the start's reviewer check, and says a reviewer may be of the session's own family and that `verify-ui` captions its images.
- The process doc names no CLI's tool as the only way to ask the developer, nor a model to switch to. The AGENTS.md block links a project's own skill for both agents, and says S5 runs the checks on the candidate's commit. The versioning rule names no `dev migrate`, which no command provides, and counts a changed default, a step's contract and the engine's public API among what a project migrates.

### Migration from 2.2.0

Before the bump, on 2.2.0:

- Run `./Scripts/dev doctor`, and rename to `developer` in `.dev/config.json` each stage it warns is owned by the developer's role before 1.6.0. Finish, on 2.2.0, any task started before 1.6.0 and never saved since. 3.0.0 no longer reads that value, and its doctor no longer names it.

The bump, in one commit. Its own task started on 2.2.0 and keeps its saved config, so none of 3.0.0's new start checks apply to it, and its S5 builds and tests with the commit's own config:

- Pin `exact: "3.0.0"` in `Scripts/Tool/Package.swift`.
- Before any script runs on 3.0.0, move the thin package's own commands off the API 3.0.0 removes or changes, since `Scripts/dev` builds `Scripts/Tool` before it runs any command, install's included: `ReviewAnswer`, `JSON.orNull`, `JSON.double`, `JSON.of`, `setStage(candidate:)` and `next` without `tree:`; `CountedFiles.isTest(_:)`, now `isTest(_:project:)`, `Task.untestedSources()`, now `untestedSources(_:)` with the task's state, and `Project.frozenSnapshots`, which gives way to `tests`, `counted` and `snapshots`; `Xcode.requireContainer` for `requireWorkspace` and `checkWorkspace`, `ctx.project.configuration` for `Xcode.configuration`, and `Simulators.Target.parse(…, ctx)`; `FormatCommand.isFormatted(_:_:)`, with the context, and `LaunchOptions.flagNames(_:)`, for `source` and `flagNames(in:_:)`; `Task.start(model:effort:)`, now `start(model:effort:call:noHook:)` with the start's own call and `--no-hook`'s reason; `Shell.capture` and `Context.capture` without `input:`.
- Before `./Scripts/dev install`, delete `.codex/config.toml`, which 2.2.0 wrote whole (`git rm .codex/config.toml`): install refuses it otherwise, naming the fix, since its tables would be defined twice. A project that kept its own settings there removes only the flow's tables and hook.
- Run `./Scripts/dev install`, the first script on 3.0.0, and commit what it writes: the AGENTS.md block, with the size target and limit from the config, the Apple rules only when `project.skills` lists `apple`, and the commands table's new summaries; the PR template; `.codex/config.toml`'s dev-flow block, for which Codex may ask to trust the hook again (`/hooks`); the `xcode` server merged into `.mcp.json`, for the Apple set; and the guard's Claude Code entry under `Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit`, in place of 2.2.0's `Bash` one. A project without `apple` removes the `xcode` server earlier versions wrote to `.mcp.json`.
- In the commit that bumps the pin, since S5's build and test read the commit's config, write into `.dev/config.json` the defaults the project relied on:
  - Its build names, under `project`, when it's on the old defaults: `"scheme": "<name> Dev"`, `"configuration": "Dev-Debug"`, `"testScheme": "AllTests"` and `"devBundleID": "<bundleID>.dev"`. The app the Apple layer came from writes these four, with its own name and bundle id. A project on Xcode's defaults writes none.
  - Its size rules: `"snapshots": "^<folder>/(.*/)?(?!Schema_)[A-Za-z]+_[0-9]+_[0-9]+_[0-9]+\\.swift$"` in place of `"frozenSnapshots": "<folder>/"`, which keeps 2.2.0's count; `"tests": "^TestSupportKit/"` for a project with that folder; and `"counted": "/Sources/.*\\.txt$"` for one whose `.txt` files under `Sources/` are logic.
  - Its development flags: `"flags": {"type": "DevelopmentFlag", "gate": "isEnabled("}` for a project that has them, which publish's Flags rule and `run.sh --flag` read.
  - Nothing for its test locale: the test scheme's or test plan's language and region apply. The app the layer came from already sets them on its test scheme.
  - Its sync list, when its config has no `sync` and relied on the four files the default synced: `"sync": [".env.dev", ".env.prod", ".netrc", ".claude/settings.local.json"]`, or those of them it has.
  - `packageAtRoot` may go.
- Fix what 3.0.0's start refuses: checklists whose ids aren't the engine's, in its order, a step that's neither a command nor a skip with its reason, a size pattern that doesn't compile, and a `flags` without its type and its gate.
- Move a project's own scripts and docs off what 3.0.0 removes from the command line: `task.sh reviewed`, `published`, `stage S9 completed`, `stage S10` and `stage --candidate`, to `review.sh`, `publish.sh` and `merged.sh`, and the variables `DEV_FLOW_CONFIG` and `DEVELOPMENT_FLAG_SOURCE`.
- A project without `.swiftlint.yml` or `.swiftformat`, whose check failed on 2.2.0, runs `./Scripts/format.sh` once and commits what it changes, or adds the files. A project whose SwiftGen or Sourcery fails fixes it: `check` now fails on it.
After the bump merges:

- Pull `main` in the main checkout before the next start: a session that runs from it runs its agents' hook, and only a 3.0.0 hook stamps a start, with its session's id. In Codex, trust the changed hook once per project (`/hooks`), since install changed its entry, its block and its matcher, `^(Bash|apply_patch)$`: until it's trusted Codex runs no hook, so each start is refused with exit 2, unless it takes `--no-hook --reason <what the developer said>`.
- Close the checkout's workspace in Xcode before `./Scripts/local-pipeline.sh`, which no longer quits Xcode.
- A task started on 2.2.0 and still open goes on. Its next S5 or S6 goes back through S4 once, which records the tree. It publishes without the Flags rule, since its saved config has no `flags`, and it has no size approval until the developer's next run. A visual candidate with captures an earlier version kept without a caption, or in a format a browser doesn't show, drops them with `evidence.sh drop <id>... --reason <why>`.

The app the Apple layer came from writes, in the bump's `.dev/config.json`, its four build names, with its own name and bundle id; `snapshots` for its frozen-snapshot folder, `tests` for its test-helper package and `counted` for its prompts; and its `flags`. Nothing for its sync list, since its config lists its own, and nothing for its test locale, which its test scheme sets.

## 2.2.0

The captures' page for any agent: the flow writes the page of a visual change's captures, and an agent without an Artifact tool opens it locally.

- `publish.sh` writes a visual candidate's captures' page, `.dev/review/<PR number>/index.html`, from the captures the candidate recorded: previews first, each image a file of its own under `captures/`, labelled with its caption, which is also its alt text, and its capture id. The page is self-contained and works in light and dark at a phone's width, so any browser opens it and Claude publishes it as an Artifact as it is. Each publish writes it afresh, so it never shows an earlier candidate's captures, and a candidate that changes no screen leaves none. Publish prints its path.
- `--artifact` is gone, with the check that the agent's page showed every image in its folder: no agent writes the page.
- Every capture has a caption, its label on the page, and is a PNG, JPEG, GIF or WebP, which every browser shows: `evidence.sh add` refuses one without `--caption`, or a HEIC or TIFF, and `task.sh candidate` refuses a candidate whose `verify-ui` step leaves an image that `captions.json` doesn't caption, or one in another format, taking none of its captures in. A capture an earlier version kept without either stays behind when a candidate is recorded, named with how to keep it again.
- The `opening-pr` and `validate-ui` skills, the process doc and the AGENTS.md block say what the developer gets: the page as an Artifact when the agent has an Artifact tool, as Claude does, and otherwise opened locally, with its path. It never goes on the PR.
- A project migrates only its `verify-ui` step, which none has yet: it writes `captions.json` beside its images, `{"<file>": "<caption>"}`, or `task.sh candidate` refuses them. No config key, `.dev/` layout or skill changes. An agent that still passes `--artifact` gets `Unknown option: --artifact`, and the skills that come with this version no longer give it.

## 2.1.0

A reviewer from any family: a family can be any model's, reviewing through Claude Code, Codex or a project's script, and the reviewer can be of the session's own family when the config says why.

- How a computer runs a family's models is its own, as the vault is: built in, Claude Code for `claude` (its shell sets `CLAUDECODE`, and it reviews with `claude -p`) and Codex for `gpt` (`CODEX_THREAD_ID`, `codex exec`). For a family another CLI runs, the main checkout's `.dev/.env` gives `DEV_FLOW_SHELL_<FAMILY>=<variable>` and `DEV_FLOW_REVIEW_<FAMILY>=<command>`, the family's name in capitals.
- A review command other than `claude` and `codex` is a project's script, run with `bash -c` from the worktree's root, in a clean environment, whose program the start checks it can run: it gets the review in `DEV_FLOW_REVIEW_PROMPT`, `_MODEL`, `_EFFORT`, `_SCHEMA`, `_RESULT` and `_SESSION`, writes its answer to the result file, and may print `session: <id>` for a later run to continue. Its answer is checked as the adapters' are. "Reviews" in the process doc has the contract.
- A task saves the review command at its start, as `reviewCommand`, and `task.sh switch` reads it again with the reviewer. A task started before 2.1.0 keeps its family's built-in. A review continues its reviewer's session only through the command that started it.
- A reviewer of the session's own family, the same model included, needs `reason` beside its model and effort in the config. The task saves it, and the checklist, the reviewer's handoff and the PR's Local review section show it. Before, the engine and doctor refused one.
- `task start`, and so `flow start`, checks the session's shell for any family: another family's variable set, or the model's own family's missing or unset, is refused, naming the `.dev/.env` line when this computer names none. A GPT model now needs the `CODEX_THREAD_ID` Codex sets, where any shell without `CLAUDECODE` passed before. For a ticket it also refuses, before saving anything, a reviewer this computer has no command for, or one that can't run, which `flow start` checked only after saving.
- `.dev/.env`'s values lose one matching pair of outer quotes, and keep any other, so a command keeps its own quoting. Before, every quote at either end went.
- `dev doctor` takes a same-family reviewer with its reason, and warns only of the review commands the config's reviewers use: an adapter signed out, a script that can't run, or a family with none on this computer.
- The docs, the AGENTS.md block, the skills and the commands' summaries say "the reviewer" where they said "the other family".

## 2.0.0

Skills any project can use: the skills that assume one app's architecture leave the framework, and the ones that stay carry no app's names.

- The ten skills built on the Kit architecture are no longer dev-flow's, since the flow runs none of them and a project's layout stays in the project. They are `adding-view`, `adding-service`, `adding-preview`, `adding-mocked-protocol`, `dependency-injection` and `package-folder-structure` from `process`, and `adding-kit-package`, `swiftdata-models`, `localization` and `adding-feature-flag` from `apple`. A project that uses them keeps its own copies.
- `run-tests`, `ux-design` and `validate-ui` move from `process` to `apple`. `process` holds what every project uses: `opening-pr`, `roadmap`, `sync-worktrees`, `writing-spec` and `writing-tickets`.
- The skills that stay name no app:
  - neutral examples replace the original app's;
  - `roadmap` has no premium marker, and `bump-version` no timestamp build number;
  - `deploy-device` says `<udid>` in place of a device's id;
  - `opening-pr` and `writing-tickets` read the size target and limit from the config, and `opening-pr` reads the checks from it too, in place of an app's list;
  - a skill that names one outside its set says what to do without it.
- `config.sh checks` prints the checks S5 runs, `steps.check`, one `name: command` line each, as `opening-pr` and `run-tests` tell agents to run it. Before, it exited 1 in every project.
- `dev install` removes its links to skills no configured set holds, whether a later version removed the skill or the config no longer lists its set, and says which. `dev doctor` names them.
- The process doc and the AGENTS.md block name the removed skills as the project's own, when it has them. The block's rule that a plan changing a screen is designed with `ux-design` moves to its Apple rules.
- `test-skills.sh` fails on the Kits, types and lint rules of the original app's architecture, on a device's id, and on a skill that names one outside its set with nothing to do without it.
- Migration: a project that uses any of the ten keeps them as its own skills. Before the bump, while the links still resolve, copy each one in place of its links, from the project's root:

  ```bash
  for skill in adding-feature-flag adding-kit-package adding-mocked-protocol adding-preview adding-service \
    adding-view dependency-injection localization package-folder-structure swiftdata-models; do
    [ -L ".agents/skills/$skill" ] || continue
    rm ".agents/skills/$skill" && cp -R .dev/framework/Skills/*/"$skill" ".agents/skills/$skill"
    chmod -R u+w ".agents/skills/$skill"
    ln -sfn "../../.agents/skills/$skill" ".claude/skills/$skill"
  done
  ```

  The `chmod` makes the copies the project's to edit, since SwiftPM's checkout is read-only. The copies are of the version the project pins. A project pinned before 1.6.0, whose skills say the user where 1.6.0 and later say the developer, copies 1.9.0's instead: `git clone --quiet --depth 1 --branch 1.9.0 https://github.com/javierjosefernandes/dev-flow.git "$TMPDIR/dev-flow-1.9.0"` first, then the loop with `"$TMPDIR/dev-flow-1.9.0/Skills"/*/"$skill"` in place of `.dev/framework/Skills/*/"$skill"`.

  Then bump the pin and run `./Scripts/dev install`. It leaves the copies alone, moves the links of `run-tests`, `ux-design` and `validate-ui` into the `apple` set, and removes the links of any skill the sets no longer hold. The copies still read the project's `.dev/skills/<skill>.md` notes, which can also be folded into them. A project that lists only `process` adds `apple` to `project.skills` to keep `run-tests`, `ux-design` and `validate-ui`. There's no `dev migrate` step, since the copies come from the version before, which the bump replaces. A project that uses none of the ten needs nothing more than the install.

## 1.9.0

The guardrails' hooks, which refuse the moves that damage `main` or publish outside the flow, for both model families.

- A `pre-commit` hook refuses a commit on `main` or `master`.
- The `pre-push` hook refuses any push to `main` or `master`, a fast-forward included, where it refused only a force push before. It refuses a branch push `publish.sh` didn't make, too: publish sets `DEV_FLOW_PUBLISH` for its one push. Tags pass, and so does deleting another branch. `--no-verify` remains the developer's way around both git hooks.
- `dev install` writes the agents' hook, which runs `dev pre-tool-use` before each shell command. It's in Claude Code's `.claude/settings.json`, merged with the project's own keys and hooks, and in Codex's `.codex/config.toml`. It counts Claude's hook as there only under a matcher that covers `Bash`, as a synchronous command hook with no `if` condition. A settings file it can't read, or one that sets `disableAllHooks`, stops install before anything is written. `dev doctor` reports a missing hook, and those settings.
- The agents' check denies an assignment of `DEV_FLOW_PUBLISH`, as it denies `PR_SIZE_OVERRIDE`. The suites clear the marker from their environment.
- Only the developer sets `PR_SIZE_OVERRIDE`, by running the push themselves: `PR_SIZE_OVERRIDE="<reason>" ./Scripts/publish.sh …`, which pr-size's hint now names in place of a `git push` the hook refuses.
- The process doc's Guardrails section says what each hook refuses, how the agents' hook fails, and its limits.
- Migration: run `./Scripts/dev install` after the bump. It writes the pre-commit hook, the Claude hook and the Codex config, and re-sorts `.claude/settings.json`'s keys once. Each developer then trusts the Codex hook once with `/hooks` in a Codex session in the project. Their own branch pushes outside publish take `--no-verify`.

## 1.8.0

The agents' guardrails check, `dev pre-tool-use`. No project runs it yet: the guardrails' hooks, in a later version, will run it before each shell command, Claude Code's and Codex's alike.

- It reads a `PreToolUse` call on stdin, in the shape Claude Code and Codex both give it. It denies, with exit 2 and its reason on stderr:
  - `gh pr merge` and `gh pr review --approve`;
  - `gh pr create`, or its alias `gh pr new`;
  - an assignment of `PR_SIZE_OVERRIDE`;
  - `--no-verify` on a `git commit` or `git push`, and `-n` on a commit;
  - `sqlite3` on a simulator's store.
- It reads a command as the shell splits it, without running it:
  - quoted words stay whole;
  - command substitutions are read wherever they run;
  - single quotes and a heredoc with a quoted delimiter are literal;
  - an option's value is no flag;
  - a heredoc ends at its exact delimiter.

  So a commit message, a review body or a heredoc that only mentions a move passes.
- A shell call it can't read is denied, since it can't tell whether the call is allowed. A call to another tool passes.
- `dev install` writes no shim for it.
- A code review's answer may leave out an earlier finding the developer decided, accepted or rejected, when it remains, and the finding stays as they decided it. Before, every such answer failed, since the check wanted it listed again and reviewers don't re-raise a decided finding.
- Migration: none.

## 1.7.0

The vault in a file each clone keeps, which git ignores, in place of 1.6.0's shell variable.

- Each clone sets the folder of the project's notes in its main checkout's `.dev/.env`: `DEV_FLOW_VAULT=<the folder>`, a whole path from `/` or `~/`, with `~/` read from the home folder. Every worktree reads the main checkout's file, so nothing is synced and `wt new` is unchanged.
- `config vault`, `merged` and `dev doctor` read it. With no vault, `config vault` exits 1 and `merged` records nothing, each naming the line to write and the file it goes in; `dev doctor` warns of it, and of a vault folder that doesn't exist on this computer.
- `dev install` ignores `.dev/.env` in the `.dev/.gitignore` it writes.
- 1.6.0's `DEV_FLOW_VAULT` in the environment, and a config's `project.vault` as a folder under it, no longer read. A `project.vault` that's a whole path, as configs named it before 1.6.0, still reads when the file doesn't set the vault, and `dev doctor` warns of any `project.vault` to move into the file. The template config no longer has the key.
- Migration: none required. Run `./Scripts/dev install` after the bump, for `.dev/.gitignore` and the AGENTS.md block. Then write the vault's line in the main checkout's `.dev/.env` and remove `project.vault` from the config, which `dev doctor` warns of until then.

## 1.6.0

A flow any developer runs on any computer: no person's or project's name, the vault each computer sets, what a new computer needs, and the rules an agent's memory held, in the repository. Nothing migrates.

- The developer, in place of one person's name, in every message of the engine and the commands, the reviewer's prompts and handoff, the PR report, the process doc, the AGENTS.md block, the skills, the PR template, the flow page and this changelog. "The user" became the developer where it means the person the agents work for.
- The stages' owner and the actor `flow.sh` stops on are `developer`, and `task back --by developer` records a change the developer asked for. A config, a saved task or a `--by` that still says the person's name reads as `developer` (until 3.0.0), and `dev doctor` warns of a config's stage still owned by it.
- `project.vault` names the project's folder under `DEV_FLOW_VAULT`, the folder each computer keeps its projects' notes under, exported in `~/.zshenv`. A path from `/` or `~/` still reads whole. `config vault` and `merged` read it so, and refuse a folder under the variable while it isn't set. `dev doctor` warns of an unset variable, of a vault folder that doesn't exist on this computer, and of a whole path.
- `dev doctor` warns of what this computer lacks for the flow that it can check: `mise`, and `gh`, `codex` and `claude` signed in, and Xcode's permission for the main checkout when the project's agents use its MCP server. The README lists what a new computer needs.
- `flow.sh start` reads Claude Code's `CLAUDE_EFFORT` when `--effort` isn't given.
- `merged`, in the framework's own repository, writes "released as X.Y.Z (tagged <date> as `<sha>`, PR #N)" on the task line of a merge that tags a version. It also pulls the main checkout's `main` from `origin/main` when the checkout has `main` checked out, and warns otherwise.
- The process doc and the AGENTS.md block say how a decision is asked, that a worktree is addressed by absolute paths and `git -C`, how a review ticket runs, that grilling asks one question at a time, and that no rule lives in an agent's memory. The `writing-tickets` skill estimates from a measured draft.
- A suite, `test-names.sh`, fails on a person's or a project's name in the tree.

## 1.5.0

- `flow.sh` records a wait on the developer when it stops for their answer, with the stop's reason:
  - It records one at a stage that's neither blocked nor their own, such as an approval, a Medium design finding, or a fix beyond the ticket.
  - It records none at a blocked stage, or at S9 and S10, which the timings count as waiting on them already.
  - A wait already open is kept.
  - The command that records their answer ends it: `task decide`, `task approve`, `task stage S3 completed --reason`, `task stage <id> active` after a block, `task switch`, and `task back`. `flow.sh`'s own record of an effort the session read ends nothing.
  - `task wait start` and `wait end` by hand still record a question asked in the chat.
- `flow.sh` warns on every run once a task is two days old without a PR.
- A risk takes an optional `ownPR`: the only path prefixes its PR may touch.
  - While the changes show the risk, and the classification didn't keep its logic, `task stage S4 completed` refuses a change on any other path.
  - The escape is `--shared-pr <why>`. It's recorded on S4 with the paths, shown in the checklist and the reviewer's handoff, and kept by `flow.sh`'s own return to S4 while the paths outside are the same.
- A risk's `detect` can be detectors as well as a pattern:
  - `{"kits": K, "lines": L}` for more than L counted lines in the `Sources/` of each of at least K Kits, the top-level folders named like a Kit;
  - `{"publicProtocols": true}` for a hunk inside a `public protocol` declaration in a Kit's `Sources/`, tests left out. A declaration's range takes in its attributes on the lines above. It runs to the end of the file where a `/*` or a `"""` in it hides its extent.
  - `--logic-unchanged` applies to both.
- `task start` refuses a risk's `detect` that's neither a pattern that compiles nor detectors it knows, and an `ownPR` that isn't a list of paths.
- The template config gives `schema` an `ownPR`, `kits` the detect `{"kits": 3, "lines": 40}`, and `contracts` `{"publicProtocols": true}`.
- Migration: none. Run `./Scripts/dev install` after the bump for the AGENTS.md block. Each key is optional, and a config without it keeps the old behavior. Before giving `schema` an `ownPR`, narrow its `detect` to the schema itself: a pattern matching a whole models folder shows the risk for any change there, and S4 would refuse every one of those PRs that touches a view.

## 1.4.0

- `merged`, with its shim `Scripts/merged.sh`, does in one run what follows the developer's merge of a task's PR, in its worktree. It first checks, changing nothing and naming every problem at once:
  - `gh pr view` shows the PR merged, exit 2 otherwise;
  - its merge commit is on `origin/main` after a fetch;
  - the branch is exactly the PR's head, with nothing uncommitted;
  - it runs in a linked worktree;
  - the ticket's task line is in the backlog of the config's vault (`<vault>/<vault folder>-tasks.md`);
  - when `.mcp.json` or `.codex/config.toml` names `mcpbridge`, `xcrun mcp-server status` lists no workspace open under the worktree, or it names `XcodeCloseWorkspace`. A status that can't be read, including an entry without the `path` of Xcode 27.2's `WorkspaceStatus`, is a warning.
- Then `merged`:
  - records S10, with what `task stage S10 completed` runs after it;
  - ticks the ticket's task line with `✅ <merge date>`;
  - sets the note's `status: done`;
  - appends `### <merge date> — Merged` to the note's Comments, with the PR's counted size against the note's frontmatter `estimate:`, or the size alone without one;
  - removes the worktree and the local branch from the main checkout;
  - prints the reminder to run `/compact`.
- A run after a failure redoes each step without doing it twice. One run at a time per repository: another waits for its lock, `dev-flow-merged.lock` in the shared git folder.
- A ticket note's frontmatter gives `estimate: <counted lines>`, which the `writing-tickets` template now writes.
- The framework's merge tag, from `task stage S10 completed` and `merged`, changes in three ways:
  - origin's tags that can't be read are refused, rather than read as none;
  - a tag left here by a failed push is pushed;
  - a tag here on another commit is refused.
- `PRSizeCommand.count` takes the base it counts from, `origin/main` by default.
- Migration: none. Run `./Scripts/dev install` after the bump for the new shim and the AGENTS.md block, give new tickets `estimate:`, and finish a merged PR with `./Scripts/merged.sh`.

## 1.3.0

- `wt new <type>/<slug>` makes a ticket's worktree, from any checkout: it fetches `origin/main`, adds `.worktrees/<slug>` on the new branch from it, copies in the files the worktree's own config syncs, runs the worktree's `install.sh` in a project, which links `.dev/framework` on the worktree's own pin so its skills and process doc resolve, and its `generate.sh --auto` when it has one, and prints the worktree's path last. It refuses a type outside `feat`, `fix`, `chore`, `refactor`, `docs`, `test`, a slug that isn't kebab-case, a folder that exists, and a fetch that fails. A step that fails after the worktree is added leaves it, naming the command that finishes the setup.
- `task start`, and so `flow start`, refuses before saving anything, naming every problem at once: a Claude model when `CLAUDECODE` is unset, or another family's model when it's set; and for a ticket's task, a branch outside `<type>/<kebab-slug>`, a HEAD that isn't `origin/main`'s head after a fetch (or a fetch that fails), a linked worktree missing a path of the config's `sync` that the main checkout has, and, when `.mcp.json` or `.codex/config.toml` names `mcpbridge`, a main checkout that `xcrun mcp-server status` doesn't list as permitted, exit 2 with the `sudo xcrun mcp-server allow-folder` command. A status that can't be read is a warning. A release's start checks the family only.
- `generate --auto` generates nothing in a project without `Project.swift`, such as a package, and `sync-worktrees` says there's nothing to sync instead of listing the worktree when no file of its list exists.
- Migration: none. Make each ticket's worktree with `./Scripts/wt.sh new <type>/<slug>`, as `dev install` writes in `AGENTS.md`, and start its task before committing.

## 1.2.0

- `flow start` takes the task's ticket: `--ticket <note>`, a note whose frontmatter says `status: ready-for-agent`, which the task records and keeps for every review, so it needs no `--context` of its own, or `--no-ticket` for a chore with none, which still gives its short note with `--context`. It refuses neither or both, and any other status, before saving anything; a later run refuses either. `publish --ticket` defaults to the recorded note and refuses another one. A task started before 1.2.0, or with `task.sh start`, records no ticket, and `publish` uses `--ticket` as given.
- `publish` refuses, before anything is pushed and naming every problem at once: a title with a type prefix (`feat:`, `fix(scope):`, `chore:`, `refactor:`, `docs:`, `test:`) or a trailing period, the given one or, on an update without `--title`, the PR's own; a body missing a `## ` heading of the PR template (the project's `.github/pull_request_template.md`, or the framework's); an HTML comment left anywhere but the report's two markers; a Size whose first number isn't `pr-size`'s count of the candidate, so an update after the count changed passes a new `--body`; a Ticket that doesn't name the recorded note, or isn't None for `--no-ticket`; a Schema change that doesn't start with No or Yes, or says No while the classification has the `schema` risk and Yes while it hasn't; a Flags that says None while the diff adds or removes a `DevelopmentFlag` case, read from the enum's declaration at the base and the candidate, or names a flag while the diff neither does that nor changes a Swift line outside tests calling `isEnabled(`; and a `claude.ai/artifact` or `claude.ai/code/artifact` link or an `@claude` or `@codex` mention, in any case. The report's quotes of the review and the screenshots' alt text are neutralized, so a reviewer's words can't block a PR.
- A visual candidate needs `--artifact <folder>` on every publish, with an `index.html` that references every image file in the folder by its path there.
- `pr-size`'s count is `PRSizeCommand.count`, which `publish` shares.
- Migration: none. Start a task with `--ticket <note>` or `--no-ticket`, as `dev install` writes in `AGENTS.md`, and pass the artifact for a visual candidate.

## 1.1.0

- `task candidate` and `publish` fetch `origin/main` and merge it with the branch in memory (`git merge-tree`, git 2.38 or later), and refuse a branch that conflicts with it, naming the files, before anything is recorded or pushed. A fetch that fails refuses too. There is no escape: merge or rebase on `origin/main`.
- `ui.detect` in `.dev/config.json`, optional: a pattern over the changed paths and the changed Swift lines outside tests, like a risk's `detect`. When it matches, `task candidate --no-ui` is refused unless `--no-ui-reason <what keeps every screen the same>`, which stands for the reason when `--reason` is absent. `task start` refuses a `ui.detect` that doesn't compile. The template carries an Apple app's pattern; a project without one keeps today's `--no-ui`. Migration: none; add `ui.detect` to have the gate, such as `/Views/|View\.swift$|\.strings$|\.xcstrings$|some View|#Preview|Text\(|Label\(` and the project's Watch, widget and design-system folders.
- A visual candidate needs, for each Swift file changed since the base that has `#Preview`, a `preview` capture whose `--sources` names the file or its folder, or `--no-preview --reason <why>`. Captures a `verify-ui` command takes in name no sources yet, so such a project escapes with `--no-preview`.
- `task stage S4 completed` refuses a change to Swift outside tests, deletions included, with no test added or changed (a deleted test doesn't count), unless `--no-tests --reason <why>`, recorded on S4 with the files it covers. A test is what the size count leaves out as one. `flow.sh`'s own return to S4 after a late commit keeps the reason while that commit touches no other Swift outside tests.
- The reviewer's handoff shows each escape for the reviewer to check: the no-tests reason with its files, the UI override with what `ui.detect` matched, and the changed files with previews that the preview captures cover, or don't and why. The checklist shows S4's on its line.
- Risk detection reads the changed Swift lines without the diff's `---`/`+++` file headers, which it used to read as changed lines.

## 1.0.1

- `publish` pushes with `--force-with-lease`: a candidate rebased on `main`, as the `opening-pr` skill does before the PR when the branch conflicts, replaces the PR's branch on its own, as long as the branch is where the worktree last saw it; a branch someone pushed to since is refused, with nothing published. It used to push without a lease, so a rebased candidate was refused as non-fast-forward and needed a force push by hand first.
- `mark-viewed` tries a `gh` call that GitHub answers with a 502, 503 or 504 again, up to three times in all, instead of giving up on the first, which left a PR's uncounted files unticked.
- `dev suites` runs no `swift test` for a `Scripts/Tool` with no `Tests`, as the template starts, and says the tool has no tests; it used to run the project's root package then, as it does in the dev-flow repository.
- `Scripts/tests/test-task.sh` passes from a project's pinned checkout, which SwiftPM keeps read-only: its stand-in's config is written instead of copied with the checkout's mode.

## 1.0.0

- `Docs/development-flow.html` shows the flow on one page: the stages in order, who owns each, what each gate refuses, and where the project's own steps are called.
- The flow calls the project's own scripts as its steps, under `steps` in `.dev/config.json` or as `Scripts/<step>.sh` by convention: `check` (the list S5 and S8 run, which replaces `checks`), `verify-ui` (run by `task candidate` on a visual candidate with `DEV_FLOW_CANDIDATE` and `DEV_FLOW_CAPTURES`, whose images under `previews/` and `simulator/` become the candidate's captures once the worktree still holds exactly the commit), `after-merge` (run once `task stage S10 completed` records the merge, never un-recording it), `validate-release` (run before `task stage S11 completed --release` completes) and `deploy` (the new `dev deploy`, run only when the developer asks, with no shim over the project's `Scripts/deploy.sh`). A step is a command or `{"skip": "<why>"}`; a stage that needs one the project neither supplies nor skips refuses and names the fix, every skip's reason is recorded on the task and listed in the reviewer's handoff with the steps, and `dev doctor` checks each configured step can run and that a project with platforms has `verify-ui` or skips it. Migration: move `checks` under `steps.check`.
- In the framework repository, recording a merge (`task stage S10 completed`) tags the PR's merge commit with the version the changelog names first and pushes the tag, once per version, with `gh` naming the commit, before `after-merge` runs: a tag that fails stops before the cleanup. A merge GitHub doesn't show yet is recorded untagged, and recording it again tags it.
- The generic skills and the process doc live in the framework: `Skills/process/` (`opening-pr`, `validate-ui`, `sync-worktrees`, `writing-spec`, `writing-tickets`, `ux-design`, `adding-preview`, `adding-view`, `adding-service`, `adding-mocked-protocol`, `dependency-injection`, `package-folder-structure`, `run-tests` and `roadmap`, which replaces each project's `<name>-roadmap`), `Skills/apple/` (`adding-feature-flag`, `adding-kit-package`, `swiftdata-models`, `localization`, `bump-version`, `release-notes`, `deploy-device`) and `Docs/development-process.md`, which `dev install` links into a project. They carry no project's values: a skill reads them with `dev config <key>` and `dev simulators`, and a project's specifics from its own files in `.dev/`: `datasets.md` (its test data) and `platforms.md` (its platforms beyond the iPhone), which several skills share, and `skills/<skill>.md`, the project's additions to one skill, such as its components, rules and examples. Each says what to do when its file is absent. A project adopting them moves what its copies say of its own into those files.
- `dev config <key>` prints a value that starts with `~`, such as the vault folder, with the home folder in its place, so a command can use it quoted.
- The size counts the framework's `Skills/` as the development process, like a project's `.agents/`, so `mark-viewed` leaves the skills for review.
- `dev install` sets a project up on the framework it runs on, and again after a version bump: the link `.dev/framework` to the framework's files (the pinned checkout `Scripts/Tool/.build/checkouts/dev-flow`, resolved when it's missing, or the folder `DEV_FLOW_PATH` names), the bootstrap and the shims in `Scripts/`, the git hooks, the skills of the configured sets linked into `.agents/skills` and `.claude/skills` through that link, `Docs/development-process.md`, the PR template, `.mcp.json`, `.codex/config.toml`, and the dev-flow block of `AGENTS.md` between `<!-- dev-flow <version> -->` and `<!-- /dev-flow -->`, from `Templates/AGENTS.md` and the commands table. Everything outside the block is the project's, and a second run changes nothing. `dev doctor` checks the setup against the version and names each problem, reporting the version against the latest tag and an override in use; `dev config <key>` prints a value of `.dev/config.json` for the skills. A version is what the framework's `CHANGELOG.md` names first.
- `DEV_FLOW_PATH=<folder>` makes a project's bootstrap build its thin package against that folder of the framework's sources instead of the pinned tag, with its sources in the build's hash, to try a change before it's tagged. `Templates/Tool/` is the thin package a project starts from, whose product is `tool`, since a `dev` of its own would clash with the framework's in one package graph.
- The Codex reviewer runs with no MCP server: its plugins off (`--disable plugins`) and each server its config files list disabled by name, verified through `codex mcp list` before the review starts. It used to disable the `xcode` server alone, which Codex refuses in a repository whose `.codex/config.toml` doesn't define it.
- `dev suites` (`./Scripts/suites.sh`) runs the bash suites in `Scripts/tests/` and the tool's Swift tests, as `check` does when anything under `Scripts/` changed; the dev-flow repository runs it as one of its checks, with `swift build` and `swift test`, through its own `.dev/config.json` and `AGENTS.md`.
- The flow, extracted from the copies of one project's tool its projects carried, as two products, `DevFlow` (the engine) and `DevFlowApple` (the Apple platform commands), merged with the variants the five copies carried (`--mac`, a package at the repository root, no Watch), reading the project's values from `.dev/config.json`, with the task's state in `.dev/tasks/` and a PR's review material in `.dev/review/`. No behavior changed.
