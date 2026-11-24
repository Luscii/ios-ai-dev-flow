# dev-flow-work Agent Guidance

Behavioral guidelines for coding agents in dev-flow-work, the shared development flow behind the `dev` command, plus the scripts to use. This repository is the flow's home: a rule here is the rule every project on it follows, and a gate added here reaches every project on its next version bump.

## How to Work

These bias toward caution over speed. For trivial tasks, use judgment.

**1. Think before coding.** Don't assume, don't hide confusion, surface tradeoffs.
State assumptions explicitly and ask when uncertain. If multiple interpretations
exist, present them — don't pick silently. If a simpler approach exists, say so.
If something is unclear, stop and name what's confusing.

**2. Simplicity first.** Minimum code that solves the problem, nothing speculative.
No features beyond what was asked, no abstractions for single-use code, no
unrequested flexibility, no error handling for impossible scenarios. If 200 lines
could be 50, rewrite it. A fix prefers removing a special case to adding one, even
at more lines within the size limit: an escape, a mode, a cap, an exception, or a
branch where dev-flow-work and a project differ. Defects sit where two such rules meet,
so a fix that must add one says what it meets.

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
is in the `specs/` of the vault folder `./Scripts/dev config vault` prints.

<!-- dev-flow 8.0.0 -->
## Development Process

Trunk-based: `main` is always releasable. These are the hard rules; `Docs/development-process.md` has each one's details and reasons.

### Starting a ticket

- Put a rule the developer gives in the repository (AGENTS.md, a skill or a script), or in dev-flow-work when it's the flow's, never in an agent's private memory.
- A new feature starts with the `grilling` skill, one question and one topic at a time in place of its rounds, then a plan in the chat (never plan mode), a spec (`writing-spec` skill) and tickets (`writing-tickets` skill). The developer approves the plan and the breakdown. Bug fixes and chores skip this.
- Never commit to `main`. Each ticket gets a worktree from `./Scripts/dev wt new <type>/<kebab-slug>`, cut from `origin/main` under `.worktrees/`, and lands through a PR. Work only there: only a release's task runs in the main checkout, and a subagent works in the worktree of the agent that started it. Don't stack branches: the next slice starts from `main` once the previous PR merges.
- When `./Scripts/dev config vault` finds no vault, ask the developer for the folder of the project's notes, and write `DEV_FLOW_VAULT=<folder>` in the main checkout's `.dev/.env`.
- Once the worktree is ready, start the task: `./Scripts/dev flow start --model <id> [--effort <level>] --ticket <note's path> [--context <spec's path>]`, with the session's exact model and its effort when you can read it (Claude Code's `CLAUDE_EFFORT`, which the start reads, or Codex's config, never a settings file); otherwise pass `--effort` to a later `dev flow` once you know it. A chore with no ticket passes `--no-ticket` and, as `--context`, a file outside the worktree with its why and what done looks like.
- A start refused because no agents' hook saw it: do what its message says, and pass `--no-hook --reason <what the developer said>` only on their word.
- Show the developer the checklist `dev flow` prints at the start and after a run that moves the task on. Run `./Scripts/dev flow` again after each step it stopped at, and first thing in a resumed session.
- A review ticket changes no code and runs without `dev flow`: work in a detached worktree at `origin/main`, write the findings in the ticket's Comments, and propose fix tickets for the developer's approval.

### Working

- Every stage you own, design, implementation, fixes and UI validation, and every subagent you start run on the session's own model and effort (Claude's Agent tool: leave `model` unset, and pass `effort`). Only reviews run on the config's reviewer. When the model or effort changes mid-task, by the developer's change or going on after a usage limit at their word, record it at once: `./Scripts/dev task switch --model <id> [--effort <level>] --reason <why>`.
- Ask each decision that's the developer's as one question that stands on its own, with two to four options, the recommended first (Claude's `AskUserQuestion`), one decision at a time.
- The developer steps in only to answer your questions, make their decisions, and review and merge the PR, besides a computer's one-time setup and `/compact` after a merge. Never hand them a command to run: a step that's theirs, such as a size past the limit, the repository's settings, a branch's removal, a GitHub release or a deploy, is a question, and on their yes run it with `./Scripts/dev approved --reason "<their words>" -- <step>`.
- A `--reason` that records the developer's words quotes them exactly, from the turn they gave them in: a part of a message they typed, an option they picked or a note they added. The agents' hook denies one it finds in none of them, for `dev approved`, with its `PR_SIZE_OVERRIDE`, and for `dev task`'s `abandon`, `answer`, `approve`, `decide`, a stage's skip and a release's S12 completion: ask them again, never paraphrase. A subagent hands such a call back to the session.
- A task the developer drops before its PR merges is abandoned on their word: `./Scripts/dev task abandon --reason <their words>` in its worktree removes the worktree and its local branch, and leaves their words on the ticket, which stays ready. It refuses a PR that's open and a branch on `origin`, theirs to remove first.
- When a started task pauses for the developer's answer outside a `dev flow` stop, run `./Scripts/dev task wait start --reason <what's asked>` before asking, and `dev task wait end` once they answer. While you wait on them, at a stop or for the PR's review (S9), push a notification if you have a push tool (Claude's `PushNotification`).
- Address a worktree by absolute paths and `git -C`, never by a leading `cd` in a call that changes files. Commit a message of several lines from a file in the session's scratchpad, `git commit -F <file>`: the agents' hook can't read `$'…'` quotes.
- Run a command that can take over about ten seconds as a background task where the CLI has one (Claude's `run_in_background`), and wait for its notification: `dev flow`, an S5 check run alone, `dev install`, `dev doctor`, and an app's `dev merged` and `dev task abandon`.
- Never route around a hook's denial or a script's refusal: do what it names, or ask the developer. A task's records in `.dev/tasks/` change only through `dev task` and the flow's scripts.
- Note on the task at once, `./Scripts/dev task note "<what happened>"`, when the flow breaks or needs a workaround, and when you learn what a skill should say: a skill that was wrong or silent, or the developer's correction of how the project does something. The run's review proposes the skill's change, so leave it out of the task's PR, unless the developer asks to have a rule written down, which goes in the repository at once.
- Agents only run locally: no cloud sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- One ticket is one PR, estimated at 150–300 counted lines, and it can land up to 500, the hard limit. Over 300 before any code, or heading past 500, stop and propose a split. Only added lines of logic and infrastructure count (`./Scripts/dev pr-size`), never tests, fixtures, generated files or other docs. Never squeeze code to fit a number. Past the limit, only the developer approves: ask them for a count with room for the review's fixes, and on their yes run `./Scripts/dev approved --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>` in the worktree.

### Review and the PR

- Before the PR, the task's reviewer reviews locally: `dev flow` hands it a risky task's design at S3 and the candidate at S7. Fix its findings without waiting to be asked: Critical and High always, Medium unless the developer accepts its risk. Low ones wait, listed in the PR's report.
- Ask the developer first, and record their answer with `dev task decide`, before you reject a finding, accept a risk, or fix beyond the ticket, with `dev task decide extend` and no finding's id for a fix that no finding names. Whatever the severity, ask too before a fix that chooses between the product's behaviours, with its remedies as the options, and accepting the risk too for a Medium finding, and put their choice in the return's `--reason` and in a file the recheck reads (`dev flow --context <file>`).
- A fix goes back through S4–S7 (`dev task back S4 --reason <why>`), with new captures when a screen changes, and a design's revision through S2–S3 (`dev task back S2 --reason <why>`), while its finding keeps S3 active. Run at most two rounds of fixes on your own: if the third review still needs action, stop and show the developer what's left.
- Ask any open question first. Once the final gate (S8) passes, open the PR without waiting to be asked: `./Scripts/dev publish` (`opening-pr` skill), which every later push goes through too. Then stop: the developer reviews the PR (S9), and only the developer merges.
- A change the developer asks for at S9 goes back as any other after the PR opens: `dev task back S4 --reason <what they asked, or why>`. The checks run, a visual change gets new captures, and the reviewer rechecks the changes since the last candidate it reviewed, each such change a round of fixes. The return marks the PR a draft, which GitHub doesn't merge, and is refused while GitHub can't be reached; where GitHub takes no draft, it goes on and warns that the PR can merge until the next publish: tell the developer. `dev publish` marks it ready with the next candidate, as it does every PR it updates.
- Asked to review an open PR: work in its worktree, read its `.dev/review/<PR number>/` first, check the diff against the project's vision and a visual change against its design guidelines, change and push nothing, and post your findings as one review with the `COMMENT` event.

### After the merge

- When the developer says a PR merged, review the run first, the flow's problems and the skills' lessons (`run-review` skill), then run `./Scripts/dev merged` in the worktree, and end your reply by asking the developer to run `/compact`.
- A release has its own S11–S12 checklist (`dev task start --release <version>`): S12 completes on the developer's words (`dev task stage S12 completed --release <version> --reason <their words>`), and the run is reviewed once it does.

### This project's files

- The generic skills, `Docs/development-process.md` and this block are dev-flow-work's, which `dev install` links or writes: never edit them here, since a change to one is a dev-flow-work PR. The project's additions to a skill go in `.dev/skills/<skill>.md`, and what several skills share in `.dev/datasets.md` and `.dev/platforms.md`. A skill only this project has is a folder in `.agents/skills`, linked from `.claude/skills` (`../../.agents/skills/<skill>`).

## Commands

Use the project's commands, never ad hoc build, test or format commands: they run the pinned toolchain. Each is a command of `Scripts/Tool`, the project's thin package on dev-flow-work, which its bootstrap runs as `./Scripts/dev <command>`, the same in every layout. `./Scripts/dev --help` lists them, and `./Scripts/dev doctor` checks the setup.

```bash
./Scripts/dev flow           # Advance this worktree's task through its stages, with its reviews
./Scripts/dev task           # A task's checklist, checks, candidate, findings and decisions (--release: S11–S12)
./Scripts/dev review         # Have the task's reviewer check its design or candidate
./Scripts/dev evidence       # Keep a task's preview and simulator captures with the source each shows
./Scripts/dev publish        # Open or update the PR once the final local gate passes
./Scripts/dev merged         # Record a merged PR: S10, its ticket done in the vault, its worktree and branch removed
./Scripts/dev changes        # The changelog's entries waiting for a release, one file per PR (dev-flow-work's own checkout)
./Scripts/dev mark-viewed    # Tick a PR's uncounted files as viewed on GitHub (publish runs it)
./Scripts/dev pr-size        # Added lines of logic and infrastructure vs the size target (fails above the limit)
./Scripts/dev approved       # Run a step that's the developer's on their recorded yes: a size past the limit, the repository's settings, a branch's removal, a release, a deploy
./Scripts/dev suites         # Run the process scripts' bash suites and the tool's Swift tests
./Scripts/dev wt             # Make a ticket's worktree from origin/main (new), or pick one and start a session in it
./Scripts/dev sync-worktrees # Copy the files git doesn't track into the worktrees (sync-worktrees skill)
./Scripts/dev install        # Set a project up on the framework: shims, hooks, skills, doc, templates, AGENTS.md
./Scripts/dev doctor         # Check a project's setup against the framework version it runs on
./Scripts/dev config         # Print a value of .dev/config.json: config <key>
./Scripts/dev generate       # Generate the Tuist Xcode workspace
./Scripts/dev build          # Build the app
./Scripts/dev test           # Run all tests (the config's test scheme) on the checkout's test simulator
./Scripts/dev run            # Run the app on a simulator or device
./Scripts/dev sourcery       # Regenerate Sourcery mocks
./Scripts/dev swiftgen       # Run SwiftGen for each swiftgen.yml, at the root or in a top-level folder
./Scripts/dev check          # Quality gate: SwiftGen, Sourcery, format, lint, Kit dependencies, script tests, PR size
./Scripts/dev kit-deps       # Kit dependencies vs the layer rules the config names
./Scripts/dev format         # SwiftFormat + Apple swift-format
./Scripts/dev lint           # SwiftLint (strict)
./Scripts/dev analyze        # SwiftLint analyzer rules (unused code and imports) on a clean build
./Scripts/dev clean          # Deep clean local build artifacts
./Scripts/dev clean-packages # Remove .build folders from local Swift packages
./Scripts/dev clean-derived  # Delete this worktree's DerivedData and simulators, before removing the worktree
./Scripts/dev simulators     # This checkout's iPhone, Watch and iPad simulators: phone, watch, ipad (--udid for simctl), boot (--ipad, --watch), shutdown and delete
./Scripts/dev local-pipeline # Clean, generate, check, build, test, and analyze
./Scripts/dev graph          # Tuist dependency graph
./Scripts/dev logs           # Stream the app's console logs
```

- Prefix any command with `DEBUG=1` for verbose output.
- The S5 checks, which `dev flow` runs on the candidate's commit and whose results S8 reads: format (`./Scripts/format.sh`), names (`bash Scripts/tests/test-names.sh`), lint (`./Scripts/lint.sh`), size (`./Scripts/pr-size.sh`), build (`swift build`), test (`swift test`), suites (`./Scripts/suites.sh`). `./Scripts/dev task check <name>` runs one again.
- The flow runs the project's steps (`steps` in `.dev/config.json`) itself, but for a deploy, which is the developer's: on their yes, run `./Scripts/dev approved --reason "<their words>" -- ./Scripts/dev deploy --release <version>` in the main checkout, which ships only the commit the release's S11 validated. The agents' hook denies the deploy step run any other way.
<!-- /dev-flow -->

## Here in dev-flow-work

The block above is every project's, which install writes here as it does there, from `Templates/AGENTS.md` and this repository's config: edit the template, never the block. `main` is always releasable, and every tag is a version a project pins. `Docs/development-history.md` has the dated decisions behind the rules.

dev-flow-work's own work runs under none of the flow's restrictions, which hold only the projects on it. Here there is no task, no stage, no size limit and no reviewer, and the agents' hook, the pre-commit hook and the pre-push hook let every call in this checkout through, unless it names a project's checkout too. So the block's Development Process isn't how a change lands here. These rules are:

- Never commit to `main`. Each change gets a worktree from `./Scripts/dev wt new <type>/<kebab-slug>`, and lands through one PR.
- Run the checks before you push: `./Scripts/dev format`, `bash Scripts/tests/test-names.sh`, `./Scripts/dev lint`, `swift build`, `swift test` and `./Scripts/dev suites`.
- Add the PR's `Changes/` file, as below, and update `README.md` and the flow page, `Docs/development-flow.html`, where they describe the change.
- Commit, push the branch and open its PR with `gh pr create`. Approving and merging the PR are the developer's alone, as a rule no script checks.
- Once the developer says a PR merged: tick the ticket's task line and set its note `status: done`, remove the worktree and its branch, pull `main` in the main checkout, and end your reply by asking the developer to run `/compact`.
- The generic skills (`Skills/process/`, `Skills/apple/`), the templates and the process doc carry no project's values and assume no app's architecture. A skill reads a project's values through `./Scripts/dev config <key>` and `./Scripts/dev simulators`, and its specifics from `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/<skill>.md`, saying what to do when one is absent; it names a skill outside its set only with what to do without it. `Scripts/tests/test-skills.sh` checks them.
- Every change a project will see goes in its PR's own file, `Changes/<branch, with - for />.md`, never in `CHANGELOG.md`. A PR that replaces what an unreleased entry says edits that entry.
  - Its first line is its kind: `Kind: patch` for a fix that changes no contract; `Kind: minor` for a stricter gate, or an optional config key whose absence keeps the old behavior; `Kind: major` for a change a project must migrate: a renamed, removed or required config key, a default a project may rely on, the `.dev/` layout, a step's contract, the engine's public API, or a removed skill.
  - Its bullets follow, one of them `- Migration: …`, naming what a project does beyond the bump's `./Scripts/dev install`, which every bump runs, or `- Migration: none.` when nothing remains, as for a change that reaches a project only through what install writes: the block, a skill, the hooks or the PR template. A major change's gives the commands and config edits, with those that must run on the version before, such as copying a removed skill while its link still resolves, as commands to run before the bump, in a bullet that starts `Before the bump`, which the release lists first: a `- Migration:` with no text on its line gives each step as a bullet under it.
  - A dated decision goes under a `## History` line, as `- **YYYY-MM-DD**: <the decision>`, which the release moves to `Docs/development-history.md`.

Of the block's other rules, three read otherwise here:

- **This project's files** are this repository's sources: edit the generic skills in `Skills/`, the process doc in `Docs/` and the block's template in `Templates/` here. Install links the skills from `Skills/`, and the doc is the file itself.
- **The tool** is this repository's own package, which `Scripts/dev` builds from its sources on first use, with no thin package or pin, and no app for the table's Apple commands to build, test or run: `swift build` and `swift test`, S5's `build` and `test` checks, build and test it, so `dev suites` runs only the bash suites.
- **A release** is a PR like the others, from `./Scripts/dev wt new chore/release-<x-y-z>`, whose `Release: X.Y.Z` line is in the backlog. Its branch runs `./Scripts/dev changes release`, then writes the version's intro under its heading in `CHANGELOG.md` and pins the version in `Templates/Tool/Package.swift`. Between its last commit and its merge, the developer merges no other PR. If one merges anyway, revert the release's commits, merge `origin/main`, run `dev changes release` again, and write the intro and the pin again. Once it merges, tick its line, tag the merge commit on `origin/main` as `X.Y.Z`, and push the tag.

### Commands here

- `dev format` exits 0 after it changes a file, and its S5 check fails on the change: commit what it changed. When Apple swift-format can't read what SwiftFormat wrote, it puts every file back as the run found it and names the files SwiftFormat had changed. `dev lint` runs SwiftLint's default rules, less those `.swiftlint.yml` turns off, each with why.
- Run `dev install` after adding a command or a skill, or editing `Templates/AGENTS.md`, and commit what it writes; S5, `dev doctor` and `test-install.sh` check it. Here it writes only the shims, the `process` skills linked from `Skills/process/` into `.agents/skills` and `.claude/skills`, the block of this file, the agents' hooks, `.dev/.gitignore`, and `.github/pull_request_template.md`, a copy of the template's: the bootstrap, the git hooks, the doc and the other templates are the sources themselves. The agents' hooks and the git hooks run the main checkout's tool, built from `main`, as in every project, so a ticket's edits to the guard never guard its own session.
- The bash suites in `Scripts/tests/` are the acceptance tests: each runs a stand-in checkout, with copies of the shims, against the tool `Scripts/dev engine` builds, on a sample app's config (`Scripts/tests/config.json`, an iPhone app with a Watch app and Kits). `test-xcode-project.sh` runs them on a project as Xcode makes it, with no Kits, workspace or lint config. A new command gets a suite, or cases in the one that covers its area.
