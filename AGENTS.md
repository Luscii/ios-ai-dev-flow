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

## Principles

Every change to the flow is judged against these, and only the developer changes one.

1. **Purpose.** dev-flow-work exists to ship the developer's work on the work project with the least of their attention, at a quality they and their team trust. A rule earns its place only by what it saves or catches in product work.
2. **A change needs a real incident.** A rule, gate, command or config key is added only for something that happened in a real run, written down with its cost: a defect that reached a PR or main, or time lost. An audit's theoretical finding, or a spelling no agent ran, isn't one.
3. **dev-flow-work's own work.** An incident met only while working on dev-flow-work, such as its releases, its `Changes/` files, its flow page or its suites, counts only when a project's run would meet it too. It gets the smallest fix or none, never a new gate.
4. **One batch a month.** Incidents are noted as they happen, then triaged and fixed together before the monthly release. In between, only a blocking defect is fixed: one that stops a product task from reaching its PR with no workaround.
5. **Scripts enforce the gates only.** The gates are the checks, tests with a code change and the size; protecting main; the code review, whose UI half needs captures of a changed screen; the developer's approval of a design whose risk the config gives an `approval`; and no trace of the flow on the team's side, in a project whose config asks for it. Everything else about how an agent works is a text rule, even after an agent broke it.
6. **Commands that do work stay,** such as `wt.sh new`, `flow.sh`, `publish.sh` and `merged.sh`, as long as they refuse nothing beyond the gates. A new one passes the real-incident test too.
7. **The agent records, the developer checks.** A finding left unfixed, or a size past the limit, carries the developer's answer in the agent's words, and the review's report shows it for the merge. A project with `pr.report: "local"` keeps that report off the PR.
8. **The hook guards against an agent's mistakes, not an adversary.** It guards only main, the review that reaches it, and no trace on the team's side. It lets a command it can't read run: a bypass no agent ran isn't a defect.
9. **The developer's attention is the scarce resource.** The developer never runs a command: the agent does every step but approving and merging a PR and marking their own draft PR ready, which are the developer's alone, and a push to `main` counts as a merge. An agent asks up to four decisions in one question, as early as it knows them, and goes on with what doesn't depend on the answers.
10. **For the developer's work project only,** a repository shared with colleagues who don't use the flow, where it runs as a private layer, with Claude Code or Codex as the session's CLI and any reviewer the config names. It has two flows: implementing a ticket, and reviewing a peer's PR. The developer's side projects have their own flow, dev-flow.
11. **Measured monthly.** Each monthly batch compares the median time from a product ticket's start to its PR with the baseline, 94 minutes over the work project's 16 product PRs of 2026-11-11 to 2026-11-23. It also counts flow PRs against product PRs. Worse numbers, or flow PRs above a fifth of product PRs, mean the flow has drifted.
12. **Only the developer changes a principle,** by a decision in a grilling, dated in `Docs/development-history.md`. Every dev-flow-work ticket names its incident, its cost and the principle it serves.

The framework carries nothing of any one project: a project's values come from its `.dev/config.json`, and a skill that needs one reads it through the tool. The specs are in the `specs/` of the vault folder `./Scripts/config.sh vault` prints, this one's in `2026-11-23-2208-principles-and-rebuild-spec`.

## Development Process

Trunk-based: `main` is always releasable, and every tag is a version a project pins.

The rules a project's agents follow aren't in this file. They are the block `Templates/AGENTS.md` gives, with `Templates/AGENTS-apple.md` for an Apple project, which `dev install` writes into each project's AGENTS.md: change a project's rule there. `Docs/development-process.md` is the flow's reference, and `Docs/development-history.md` has the dated decisions behind it.

dev-flow-work's own work runs under none of the flow's restrictions, which hold only the projects on it. Here there is no task, no stage, no size limit and no reviewer. The agents' hook, the pre-commit hook and the pre-push hook let every call in dev-flow-work's own checkout through, unless it names a project's checkout too. Only the rules below hold here.

### Before a change

- Put a rule the developer gives in the repository (this file, a skill or a script), never in an agent's private memory.
- Start a new feature with the `grilling` skill, one question and one topic at a time in place of its rounds. Then give a plan in the chat (never plan mode), write the spec (`writing-spec` skill) and the tickets (`writing-tickets` skill). The developer approves the plan and the breakdown. Bug fixes and chores skip this.
- Name in every ticket the incident it answers, what that cost and the principle it serves (`.dev/skills/writing-tickets.md`).
- When `./Scripts/config.sh vault` finds no vault, ask the developer for the folder of dev-flow-work's notes, and write `DEV_FLOW_VAULT=<folder>` in the main checkout's `.dev/.env`.
- A review ticket changes no code. Work in a detached worktree at `origin/main` (`git worktree add --detach .worktrees/<slug> origin/main`), write the findings in the ticket's Comments, and propose fix tickets for the developer's approval. Remove the worktree once they approve them (`git worktree remove`).

### Working

- Never commit to `main`. Each ticket gets a worktree from `./Scripts/wt.sh new <type>/<kebab-slug>`, cut from `origin/main` under `.worktrees/`, and lands through one PR. Don't stack branches: the next ticket starts from `main` once the previous PR merges.
- Name a worktree's file by an absolute path, by `git -C`, or after a `cd <absolute path> &&` of the call's own. A path that relies on the directory an earlier call left can land an edit in the main checkout.
- Run every subagent on the session's own model and effort (Claude's Agent tool: leave `model` unset, and pass `effort`).
- Run a command that can take over about ten seconds as a background task where the CLI has one (Claude's `run_in_background`), and wait for its notification: the checks below, `install.sh` and `doctor.sh`.
- Ask each decision that's the developer's as a question that stands on its own, with two to four options, the recommended first (Claude's `AskUserQuestion`). Ask up to four in one ask, as soon as you know them, and go on with what doesn't depend on the answers. A grilling stays one question and one topic at a time.
- Never hand the developer a command to run. A step that's theirs, such as the repository's settings or a branch's removal, is a question, and on their yes you run it.
- While you wait on the developer, push a notification if you have a push tool (Claude's `PushNotification`).
- Agents only run locally: no cloud sessions, no agents in GitHub Actions, and no `@codex` or `@claude` mentions.
- Never route around a script's refusal: do what it names, or ask the developer.

### Nothing of any one project

- The generic skills (`Skills/process/`, `Skills/apple/`), the templates and the process doc carry no project's values and assume no app's architecture. `Scripts/tests/test-skills.sh` checks them.
- A skill reads a project's values through `./Scripts/config.sh <key>` and `./Scripts/simulators.sh`, and its specifics from `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/<skill>.md`. It says what to do when one is absent.
- A skill names a skill outside its set only with what to do without it.
- No tracked file names a person, a project, a studio or one app's types, in code, comments, fixtures or text. The suites' sample app is invented. `Scripts/tests/test-names.sh` reads the names to refuse from this computer, `DEV_FLOW_PRIVATE_NAMES` in `~/.config/dev-flow/settings`, since a list kept here would name them. A computer that lists none checks none.

### The checks and the PR

- Run dev-flow-work's checks before you push: `./Scripts/format.sh`, `bash Scripts/tests/test-names.sh`, `./Scripts/lint.sh`, `swift build`, `swift test` and `./Scripts/suites.sh`.
- Put every change a project will see in the PR's own file, `Changes/<branch, with - for />.md`, never in `CHANGELOG.md`. A PR that replaces what an unreleased entry says edits that entry.
  - Its first line is its kind:
    - `Kind: patch` for a fix that changes no contract;
    - `Kind: minor` for a stricter gate, or an optional config key whose absence keeps the old behavior;
    - `Kind: major` for a change a project must migrate: a renamed, removed or required config key, a default a project may rely on, the `.dev/` layout, a step's contract, the engine's public API, or a removed skill.
  - Its bullets follow, one of them `- Migration: …`, or `- Migration: none.` when a project has nothing to do.
  - A major change's Migration gives the commands and the config edits in the order a project runs them. A config edit that `dev install` reads, such as a size, comes before the install that writes from it.
  - For each name it removes or renames, a command's, an option's or a key's, the Migration gives the search a project runs over every file it tracks (`git grep -n <name>`) and over its notes.
  - A step that must run on the version before, such as copying a removed skill while its link still resolves, is a command to run before the bump.
  - A dated decision goes under a `## History` line, as `- **YYYY-MM-DD**: <the decision>`, which the release moves to `Docs/development-history.md`.
- Update `README.md` and the flow page, `Docs/development-flow.html`, where they describe the change.
- Commit, push the branch and open its PR with `gh pr create`.
- Approving and merging the PR are the developer's alone, as a rule no script checks.
- Asked to review an open PR: change and push nothing, and post your findings as one review with the `COMMENT` event.

### After the merge

Once the developer says a PR merged:

1. Tick the ticket's task line and set its note `status: done`, as `writing-tickets` says under "Done".
2. Remove the worktree and its branch.
3. Pull `main` in the main checkout.
4. End your reply by asking the developer to run `/compact`.

### Releases

- Release at most once a month, with the month's batch of flow work before it. In between, fix only a blocking defect: one that stops a product task from reaching its PR with no workaround.
- A release is a PR like the others, whose `Release: X.Y.Z` line is in the backlog (`roadmap` skill).
  - Its branch runs `./Scripts/changes.sh release`, then writes the version's intro under its heading in `CHANGELOG.md` and pins the version in `Templates/Tool/Package.swift`.
  - Between its last commit and its merge, the developer merges no other PR. If one merges anyway, revert the release's commits, merge `origin/main`, run `changes.sh release` again, and write the intro and the pin again.
  - Once it merges, tick its line, tag the merge commit on `origin/main` as `X.Y.Z`, and push the tag.

## Commands

Use the scripts, never ad hoc commands. Each runs a command of the `dev` tool, which `Scripts/dev` builds from this package on first use. Prefix any script with `DEBUG=1` for verbose output.

```bash
./Scripts/format.sh               # SwiftFormat + Apple swift-format; the first check
bash Scripts/tests/test-names.sh  # The names check, right after format, so a name it refuses fails in seconds
./Scripts/lint.sh                 # SwiftLint on .swiftlint.yml
swift build                       # Build the package
swift test                        # Run the Swift suites
./Scripts/suites.sh               # Run the bash suites in Scripts/tests/, four at a time, without the Swift suites
./Scripts/wt.sh                   # Make a ticket's worktree from origin/main (new), or pick one and start a session in it
./Scripts/install.sh              # Write what derives from this repository: the shims, the process skills, the agents' hooks, and core.hooksPath for the git hooks
./Scripts/doctor.sh               # Check the setup against the framework version it runs on
./Scripts/config.sh               # Print a value of .dev/config.json: config <key>
./Scripts/changes.sh              # Gather the PRs' changelog files into a release: changes.sh release
```

- The flow's own commands, such as `flow.sh`, `task.sh`, `review.sh`, `publish.sh`, `merged.sh` and `pr-size.sh`, are what this repository builds for the projects. `./Scripts/dev --help` lists them. Nothing of dev-flow-work's own work goes through them: the suites run them on stand-in checkouts.
- `format.sh` fails a run that changes a file: commit what it changed. When Apple swift-format can't read what SwiftFormat wrote, it puts every file back as the run found it and names the files SwiftFormat had changed. `lint.sh` runs SwiftLint's default rules, less those `.swiftlint.yml` turns off, each with why.
- Run `install.sh` after adding a command or a skill, or changing the PR's template, and commit what it writes: `doctor.sh` and `test-install.sh` check it. Here it writes only the shims, the `process` skills linked from `Skills/process/` into `.agents/skills` and `.claude/skills`, the agents' hooks, `.github/pull_request_template.md`, its copy of `Templates/pull_request_template.md`, and `.dev/.gitignore`. The bootstrap, the git hooks, the doc, the other templates and this file are the sources themselves.
- The agents' hooks and the git hooks run the main checkout's tool, built from `main`, so a ticket's edits to the guard never guard its own session.
- The bash suites in `Scripts/tests/` are the acceptance tests. Each runs a stand-in checkout, with copies of the shims, against the tool `Scripts/dev engine` builds, on a sample app's config (`Scripts/tests/config.json`, an iPhone app with a Watch app and Kits). `test-xcode-project.sh` runs them on a project as Xcode makes it, with no Kits, workspace or lint config.
- A new command gets a suite, or cases in the one that covers its area.
