# dev-flow Agent Guidance

Behavioral guidelines for coding agents in dev-flow, the shared development flow behind the `dev` command, plus the scripts to use. This repository is the flow's home: a rule here is the rule every project on it follows, and a gate added here reaches every project on its next version bump.

## How to Work

These bias toward caution over speed. For trivial tasks, use judgment.

**1. Think before coding.** Don't assume, don't hide confusion, surface tradeoffs.
State assumptions explicitly and ask when uncertain. If multiple interpretations
exist, present them — don't pick silently. If a simpler approach exists, say so.
If something is unclear, stop and name what's confusing.

**2. Simplicity first.** Minimum code that solves the problem, nothing speculative.
No features beyond what was asked, no abstractions for single-use code, no
unrequested flexibility, no error handling for impossible scenarios. If 200 lines
could be 50, rewrite it.

**3. Surgical changes.** Touch only what you must. Don't "improve" adjacent code,
comments, or formatting; don't refactor what isn't broken; match existing style
even if you'd do it differently. Remove only the imports/variables YOUR changes
orphaned; leave pre-existing dead code (mention it, don't delete it). Every changed
line should trace to the request.

**4. Goal-driven execution.** Define success criteria, then loop until verified.
"Fix the bug" → "write a test that reproduces it, then make it pass." For
multi-step work, state a brief plan with a verify check per step. Strong criteria
let you loop independently.

## Vision

The flow is as deterministic as possible: a rule a script can check is refused by
a script, with a recorded `--reason` escape only where a legitimate exception
exists, shown to the reviewer; an agent remembers only what no script can decide.
The framework carries nothing of any one project: a project's values come from its
`.dev/config.json`, and a skill that needs one reads it through the tool. The spec
is in the `specs/` of the vault folder `./Scripts/config.sh vault` prints. No rule
of the flow lives in an agent's private memory, which no other agent, model family
or computer reads: a rule the developer gives goes into this repository, in its
docs, a skill or a script.

## Development Process

Trunk-based: `main` is always releasable, and every tag is a version a project
pins. The full rules and their reasons are in `Docs/development-process.md`, the
doc every project links, with the dated decisions behind them in its History. The
hard rules:

- A new feature starts with the `grilling` skill, asking one question at a time
  and one topic at a time in place of the skill's rounds, then a plan presented in the
  chat (never enter plan mode), then a spec (`writing-spec` skill), then tickets
  (`writing-tickets` skill), with the developer approving the plan and the ticket
  breakdown. Bug fixes and chores skip this.
- Never commit to `main`. Make each ticket's worktree with `./Scripts/wt.sh new
  <type>/<kebab-slug>`, which cuts the branch from `origin/main` under `.worktrees/`,
  and land it through a PR; `flow.sh start` refuses the main checkout, and another
  branch name or base. Don't stack branches: the next slice starts from `main` after
  the previous PR merges.
  The one file git doesn't track here, the main checkout's `.dev/.env`, sets the vault
  (`DEV_FLOW_VAULT=<the folder of dev-flow's notes>`), and every worktree reads it
  there, so a new worktree needs no sync. When it's missing, ask the developer for
  the folder, then write the line.
- Agents only run locally, on the developer's computer. Never use cloud agents: no cloud
  sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- Every ticket works through the stages in `.dev/config.json` (S1–S10) with
  `./Scripts/flow.sh`. Start it once the worktree is ready: `flow.sh start --model
  <id> [--effort <level>] --ticket <note's path> [--context <spec's path>]`, with your
  session's exact model and, when you can read it, its effort. Claude Code gives
  its effort in `CLAUDE_EFFORT`, which the start reads when `--effort` isn't given. The
  start refuses a ticket whose note isn't `status: ready-for-agent` or gives no `estimate:`. A chore with no
  ticket passes `--no-ticket` and a short note of its why and what done looks like,
  in a file outside the worktree that every review reads, as `--context` instead.
  A start no agents' hook saw is refused with exit 2: run it again by its script's path,
  with its options as plain words, and if that's refused too, ask the developer, and
  pass `--no-hook --reason <what they said>` only on their word. Show
  the developer the checklist it prints at the start and after a run that moves the
  task on, and run `flow.sh` again once the step it stopped at is done: any other
  `task.sh` change prints one line of what it recorded.
- Ask the developer each decision that's theirs as a question with two to four
  options, the recommended first (Claude's `AskUserQuestion`), that stands on its
  own, since the dialog may hide the chat.
- The developer steps in only to answer your questions, make their decisions, and
  review and merge the PR at the end, besides a computer's one-time setup and
  `/compact` after a merge. Never hand them a command to run. A step that's theirs,
  a size past the limit, the repository's settings, a branch's removal or a release,
  is a question, and on their yes run it yourself with `./Scripts/approved.sh --reason
  "<their words>" -- <step>`, which records their words and runs only those steps. A
  subagent hands such a step back to the session.
- Address a worktree by absolute paths and `git -C`, never by a leading `cd` in a
  call that changes files: a shell's directory may not carry over to the next call.
  Write a commit message of several lines to a file in the session's scratchpad and
  commit it with `git commit -F <file>`: the agents' hook doesn't read `$'…'` quotes,
  and denies a git call beside them.
- A task's records in `.dev/tasks/` change only through `task.sh` and the flow's
  scripts: never write them by hand, which the agents' hook denies.
- A review ticket changes no code and runs without `flow.sh`: it works in a
  detached worktree at `origin/main`, records its findings in the ticket's
  Comments, and proposes fix tickets for the developer's approval.
- Design, implementation, fixes and every subagent run on the session's own model
  and effort. Only reviews run on the reviewer `.dev/config.json` sets, of
  another family unless its reason says why the session's own. When the
  session's model or effort changes in the middle of a task, the developer's
  own change or one after a usage limit they said to go on from, record it at
  once with `./Scripts/task.sh switch --model <id> [--effort <level>] --reason
  <why>`.
- A PR's size counts only added lines of logic and infrastructure: Swift, scripts,
  tool config, and the development process: `AGENTS.md`, `Docs/development-process.md`
  and the generic skills in `Skills/`. Tests, other docs, and deleted lines don't
  count; the templates in `Templates/` do, as their copies do in a project. One
  ticket is one PR, estimated at 150–300 counted
  lines, up to 500, the hard limit. Over 300 before any code, or heading past 500,
  stop and propose a split. Past the limit, only the developer approves the size:
  ask them, and on their yes run `./Scripts/approved.sh --reason "<their words>" --
  PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh` in the worktree, which the
  task records, and its checks and pushes pass up to that count. The agents' hook
  denies the variable in a command of your own.
- Nothing here is visual but the flow page, `Docs/development-flow.html`, and no
  candidate takes captures: it's recorded with `task.sh candidate --no-ui --reason
  <why>`, and the reviewer judges the code, the suites and the docs. A candidate
  that changes the flow page also passes `--no-ui-reason <what>`, which `ui.detect`
  requires and the reviewer sees with the match. Here it names what the page shows
  that changed, which the reviewer reads in the diff, rather than what keeps every
  screen the same, as the tool asks of an app.
- Before the PR, the reviewer reviews the work locally: `flow.sh` hands a risky
  task's design to it at S3, and the committed candidate at S7. Ask the developer any
  open question first. When the final gate (S8) passes, open the PR without waiting
  to be asked, with `./Scripts/publish.sh` (`opening-pr` skill), which every later
  push goes through too. Then stop: the developer reviews the PR (S9), and only the
  developer merges.
- Fix the local review's findings without waiting to be asked: Critical and High
  always, Medium unless the developer accepts its risk. Low ones wait, listed in the
  report. Ask the developer before rejecting a finding, accepting a risk, or a fix
  beyond the ticket, and record the answer (`task.sh decide`, and `task.sh decide extend`
  with no finding's id for a fix beyond the ticket that no finding names). Ask them too, whatever
  the finding's severity, before a fix that is a choice between behaviours of the
  product, with accepting its risk as one of the options: the fix they choose goes in
  the return's `--reason`, and in a file the recheck reads (`flow.sh --context`). A
  fix goes back through S4–S7 (`task.sh back S4`). Run at most two rounds of fixes on
  your own.
- A change the developer asks for at S9 that is exactly what they asked goes back with
  `task.sh back S4 --by developer --reason <what they asked>`; one that goes further
  takes `task.sh back S4 --reason <why>` and a `targeted` recheck.
- `flow.sh` records a wait on the developer at each stop for their answer, and the
  command that records the answer ends it. When a started task otherwise pauses
  for the developer's answer in the chat, record it with `task.sh wait start --reason
  <what's asked>` before asking, and `task.sh wait end` once they answer. Push a
  notification to the developer's phone when waiting on them, if you have a push tool.
- When the flow breaks or needs a workaround, at any stage, note it on the task at
  once, for the run's review: `./Scripts/task.sh note "<what happened>"`.
- When the developer says a PR merged, review the run first (`run-review` skill),
  while its record is in the worktree: ask the developer which findings to log
  only when there are some, and record the outcome with `task.sh run-review`. It's
  never a gate: `merged.sh` records a run without it as "not reviewed". Then run
  `./Scripts/merged.sh` in its worktree. It
  checks the merge on GitHub and `origin/main` first, then records S10, which tags
  the merge commit with the version its `CHANGELOG.md` names first and pushes the tag,
  once per version: a release's PR writes its version with `changes.sh release`. Then it
  marks the ticket done in the vault, with its counted size against its estimate,
  and removes the worktree and local branch, then pulls `main` in the main checkout
  when it has `main` checked out. Here, it also writes the release on the
  ticket's task line, "released as X.Y.Z (tagged <date> as `<sha>`, PR #N)", or for
  a release's PR, which has no ticket, on the backlog's `Release: X.Y.Z` line, which
  it ticks. End your reply
  by asking the developer to
  run `/compact`.
- The generic skills (`Skills/process/`, `Skills/apple/`) and the process doc carry
  no project's values: a skill reads them through `./Scripts/config.sh <key>` and
  `./Scripts/simulators.sh`, and a project's specifics from its `.dev/datasets.md`,
  `.dev/platforms.md` and `.dev/skills/<skill>.md`, saying what to do when one is
  absent. They assume no app's architecture either: a skill for one, such as the
  layout of its packages, is each project's own. A skill names one outside its set
  only with what to do without it. `Scripts/tests/test-skills.sh` checks them.
- Every change that a project will see goes in its PR's own file in `Changes/`,
  named after its branch with `-` for `/`, never in `CHANGELOG.md` itself, so no
  merge makes another open PR conflict. Its first line names its kind,
  `Kind: patch`, `Kind: minor` or `Kind: major`: a fix that changes no contract is
  a patch; a stricter gate, or an optional config key whose absence keeps the old
  behavior, a minor version; a change a project must migrate (a renamed, removed
  or required config key, a default a project may rely on, the `.dev/` layout, a
  step's contract, the engine's public API, or a removed skill) a major one, whose
  entry writes out the migration: the commands and config edits, with those that
  must run on the version before, such as copying a removed skill while its link
  still resolves, as commands to run before the bump. Its migration, or that it has
  none, is its `- Migration: …` bullet, which the release moves under the version's
  `### Migration`, leaving out a bare `- Migration: none.`. The entry's bullets follow,
  and a dated decision for the process doc's History goes under a `## History`
  line, as `- **YYYY-MM-DD**: <the decision>`. `task.sh candidate` refuses a
  branch that doesn't add its file, unless `--no-changelog-reason <why>` says why
  it needs none, and one that deletes another PR's, unless it says why, as that
  PR's revert does. A PR that replaces what an unreleased entry says edits that
  entry, which the candidate reads as the release does. A branch that adds its
  file updates what `README.md` and the flow page say of its change: the
  candidate refuses one that changes neither, unless `--no-pages-reason <why>`
  says why neither describes what it changed.
- A release's PR gathers the files with `./Scripts/changes.sh release` on its
  branch: it names the version from the largest kind, writes the entries under it
  in `CHANGELOG.md` in the order their PRs merged, with their migrations after them,
  puts the History entries in the process doc, and deletes the files. Write the version's intro under its heading,
  and pin the version in `Templates/Tool/Package.swift`, which `test-install.sh`
  checks. Between the release PR's candidate and its merge, the developer merges no
  other PR. If one merges anyway, the release goes back to S4: revert its commits,
  merge `origin/main`, run `changes.sh release` again, and write the intro and the
  pin again. `task.sh candidate` and `publish.sh` refuse the release until then,
  and `merged.sh` tags no merge that holds a `Changes/` file. The release runs no
  release checklist (S11–S12): its version is its tag, which `merged.sh` makes on
  the merge, and its PR's run is reviewed at the merge, as a ticket's is.

## Commands

Always use the scripts instead of ad hoc commands. Each runs one command of the
`dev` tool, which `Scripts/dev` builds from this package on first use:
`./Scripts/dev --help` lists the commands.

```bash
swift build                  # Build the package; the S5 check
swift test                   # Run the Swift suites; the S5 check
./Scripts/suites.sh          # Run the bash suites in Scripts/tests/, four at a time; the S5 check, which leaves the Swift suites to swift test
./Scripts/format.sh          # SwiftFormat + Apple swift-format; the S5 check, which fails when it changes a file
bash Scripts/tests/test-names.sh  # The names check; the S5 check right after format, so a name it refuses fails in seconds
./Scripts/lint.sh            # SwiftLint on .swiftlint.yml; the S5 check after format
./Scripts/pr-size.sh         # Added lines of logic and infrastructure vs the 300-line target (fails above 500); the S5 check after lint
./Scripts/approved.sh        # Run a step that's the developer's on their recorded yes: a size past the limit, the repository's settings, a branch's removal, a release
./Scripts/flow.sh            # Advance this worktree's task through its stages, with its reviews
./Scripts/task.sh            # A task's checklist, checks, candidate, findings and decisions
./Scripts/review.sh          # Have the task's reviewer check its design or candidate (flow.sh runs it)
./Scripts/evidence.sh        # Keep a task's captures (unused here: nothing is visual)
./Scripts/publish.sh         # Open or update the PR once the final local gate passes
./Scripts/merged.sh          # Record a merged PR: S10, its ticket done in the vault, its worktree and branch removed
./Scripts/changes.sh         # Gather the PRs' changelog files into a release: changes.sh release
./Scripts/mark-viewed.sh     # Tick a PR's uncounted files as viewed on GitHub (publish.sh runs it)
./Scripts/setup-hooks.sh     # Install the git hooks (pre-commit: no commit on main; pre-push: main, publish's pushes, size limit)
./Scripts/wt.sh              # Make a ticket's worktree from origin/main (new), or pick one and start a session in it
./Scripts/install.sh         # Set a project up on the framework: shims, hooks, skills, doc, templates, AGENTS.md
./Scripts/doctor.sh          # Check a project's setup against the framework version it runs on
./Scripts/config.sh          # Print a value of .dev/config.json: config <key>
```

- Prefix any script with `DEBUG=1` for verbose output.
- Here, `./Scripts/install.sh` writes what derives from this repository: the shims,
  the `process` skills linked into `.agents/skills` and `.claude/skills` from
  `Skills/process/`, and the agents' hooks, which run the main checkout's tool,
  built from `main`, so a ticket's edits to the guard never guard its own session.
  The bootstrap, the git hooks, which run the main checkout's tool too, the doc, the
  templates and this file are the sources themselves. Run it after adding a command
  or a skill, and commit what it writes; `./Scripts/doctor.sh` and `test-install.sh`
  check it.
- The bash suites in `Scripts/tests/` are the acceptance tests: each runs a stand-in
  checkout with copies of the shims against the tool `Scripts/dev engine` builds,
  carrying a sample app's config (`Scripts/tests/config.json`), an iPhone app with a
  Watch app and Kits, so every Apple command has something to run on.
  `test-xcode-project.sh` runs them on a project as Xcode makes it instead, with no
  Kits, workspace or lint config. A new command gets a suite, or cases in the one
  that covers its area.
- Formatting and lint: `./Scripts/format.sh` runs the pair over every Swift file,
  the first S5 check: a run that changes a file fails, so commit what it changed.
  `./Scripts/lint.sh` runs SwiftLint's default rules, less those `.swiftlint.yml`
  turns off with why, the third, after the names check.
