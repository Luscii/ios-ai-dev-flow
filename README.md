# dev-flow-work

dev-flow-work is a development process for AI coding agents, written as code. It lets Claude Code or Codex work on a project the way a careful team would: every change starts from a ticket, gets built on its own branch, passes the project's own checks, is reviewed by a different AI model, and reaches `main` only when the developer merges its pull request.

The agent doesn't have to remember any of that. It runs `./Scripts/dev flow`, which does every step that needs no one, stops when it's the agent's turn or the developer's, says what comes next, and refuses a step taken out of order.

This repository holds the flow for every project that uses it. A project pins a version, so a rule added here reaches it on its next version bump.

**New here?** Open [`Docs/development-flow.html`](Docs/development-flow.html) in a browser. It follows one ticket through the flow, stop by stop.

## Why it exists

Agents are fast, but they forget instructions, skip steps once a conversation gets long, and can't see their own blind spots. dev-flow-work answers each of those:

- **Scripts, not memory.** A rule a script can check is checked by a script, which refuses what breaks it and names the fix. Where a real exception exists, the refusal has an escape that takes a written reason, and the reviewer sees it.
- **A second pair of eyes.** A model shares its own blind spots, so by default a GPT model reviews what a Claude session builds, and a Claude model reviews what a Codex session builds. A project can name a reviewer of the same family only with a reason, which the PR shows.
- **The developer decides what's theirs.** Agents open pull requests; only the developer merges. Rejecting a review finding, accepting a risk, and approving a PR past the size limit are the developer's calls, and each one is recorded.
- **Small, readable PRs.** One ticket is one PR. Only added lines of logic and infrastructure count toward its size, the process rules and skills included, so tests, other docs and deleted lines are free. The target is 300 lines and the hard limit 500, unless the project's config says otherwise.

## How a change travels

Three roles share the work: the **session** (the agent working the ticket), the **reviewer** (a second model, from another family by default) and the **developer**.

| Stage | What happens | Who |
|---|---|---|
| Before | A feature is grilled, planned, written as a spec and split into tickets. A bug fix or chore goes straight to one ticket. | developer and session |
| S1 | Read the ticket and classify it: routine, or risky (it needs a design) | session |
| S2–S3 | Risky tickets only: write a design, and the reviewer reviews it | session, reviewer |
| S4 | Implement with tests, and commit | session |
| S5 | Run the project's checks on that exact commit | session |
| S6 | Freeze the review candidate: the commit, its diff, its checks and its screenshots | session |
| S7 | The reviewer reviews the candidate. A fix goes back to S4 and comes round again. | reviewer |
| S8 | Final gate: nothing changed since the review, and no finding is left to fix | session |
| PR | `dev publish` opens the PR, with a report of everything above | session |
| S9 | The developer reviews the PR. A change sends the task back, which marks the PR a draft until `dev publish` updates it, so it can't merge at what the task went back from | developer |
| S10 | The developer merges. The session reviews the run for the flow's own problems and for what a skill should have told it, proposing tickets to fix the flow, fix a skill or add one, then `dev merged` records the merge, closes the ticket and cleans up | developer |

A release has a checklist of its own, S11 (release validation) and S12 (deploy and monitor). dev-flow-work's own release runs none: its version is its tag, which `dev merged` makes on the merge.

In a session, a ticket looks like this:

```bash
./Scripts/dev wt new fix/keep-event-names                               # a worktree on a new branch, cut from origin/main; it prints its path
<worktree>/Scripts/dev flow start --model <id> --ticket <note's path>  # every later command runs by the worktree's path, never a cd; it prints the checklist
<worktree>/Scripts/dev flow                                            # run again after each step it stops at; it names the next one
<worktree>/Scripts/dev publish --title <title> --body <file>           # open the PR once the final gate passes
<worktree>/Scripts/dev merged                                          # after the developer merges
```

`./Scripts/dev task status` prints the checklist at any time, and `./Scripts/dev task --help` lists every command a stage needs.

## What it guards

Two kinds of hooks refuse the moves that would damage `main` or skip the flow:

- **The git hooks** refuse a commit on `main`, any push to it, a branch push that `dev publish` didn't make, and a push past the size limit. `--no-verify` is the developer's way around them, for a commit or push of their own. In every checkout, they run the main checkout's tool, built from `main`, as the agents' hook does, so neither a branch's edits nor a build of its own that fails decides its commits' guard.
- **The agents' hook** runs inside Claude Code and Codex before each shell command and file edit, on the main checkout's tool, built from `main`, in every checkout, so a branch's own build never decides its guard. When that tool can't build, the command runs, and the hook tells the agent why. It denies merging, approving, queueing or closing a PR, opening one or editing its title or body outside `dev publish`, any `git push`, which `dev publish` and `dev merged` make from inside the tool, and `git send-pack` or a git alias, writing a branch or a tag through `gh api` or `gh release`, the size override, changing the repository's settings through `gh api repos/<owner>/<repo>` or `gh repo edit`, or deleting, archiving or renaming it, skipping or moving the git hooks, writing or removing a task's records by hand, their checkout's `.dev` and its worktree included, mentioning `@claude` or `@codex` in a `gh` call that writes, `sqlite3` on a simulator's store, `simctl boot` or `bootstatus -b`, and a task's start whose script's path a variable or a command substitution holds, or in Codex a relative path, since it can't tell which worktree the start is in. It reads a command the way the shell would, without running it, and denies one it can't read, or one that names `gh`, `git`, `sqlite3`, `dev approved`, `dev task` or `dev` beside grammar it doesn't read, such as `eval`: each counts as a word of its own or a path's last part, so `gh-pages` names no `gh`, and a path into a `.git` folder names `git`, but for the tool's builds there.

- **dev approved** runs the steps that are the developer's, once they say yes in the chat: a size past the limit, the repository's settings, a branch's removal, a project's release tag, a release of a tag that exists, and a deploy, which `dev deploy` runs only as its step, in the main checkout and only of the commit its release's S11 validated. It records their words on the task, where the checklist, the reviewer and the PR's report show them, and refuses any other step. The agents' hook checks those words, and every decision recorded in the developer's name, against what they typed or answered in the session's current turn, in Claude Code's transcript or Codex's: a reason it finds in none of them is denied, so a paraphrase or a misremembered answer never reaches the record. So the developer steps in only to answer, decide, and review and merge, and never types a command the flow hands them.
- **dev task abandon** drops a started task on the developer's word, when its PR will never merge: it runs the project's after-merge step, as a merge does, removes the worktree and its local branch, and leaves their words on the ticket, which stays ready. It refuses a PR that's open and a branch on `origin`, theirs to remove first, and takes a worktree whose start was refused too, running the after-merge step its committed config names.

The hooks hold only the projects on the flow: in dev-flow-work's own checkout, both let every call through, unless it names a project's checkout too.

The hooks catch an agent's mistake, not an agent set on getting around them. Each one's rule and reason, with what they don't catch, is under "Guardrails" in [`Docs/development-process.md`](Docs/development-process.md).

## What's in this repository

- `Sources/TaskEngine`: the task's state, stages, gates, findings and timings. It is the only writer of a task's state.
- `Sources/DevFlow`: the flow's commands, which read only git, `gh`, the task's state and the project's config: `task`, `flow`, `review`, `evidence`, `publish`, `merged`, `changes` (dev-flow-work's own releases), `mark-viewed`, `pr-size`, `pre-commit`, `pre-push`, `pre-tool-use`, `suites`, `deploy`, `wt`, `sync-worktrees`, `install`, `doctor`, `config`, `approved`.
- `Sources/DevFlowApple`: the commands for Apple projects: `build`, `test`, `run`, `generate`, `simulators`, `clean`, `clean-packages`, `clean-derived`, `logs`, `sourcery`, `swiftgen`, `format`, `lint`, `analyze`, `check`, `kit-deps`, `graph`, `local-pipeline`.
- `Sources/dev`: the executable, with both sets of commands, for this repository's own flow.
- `Scripts/`: the `dev` bootstrap, which builds the tool once per version of its sources; the shims, where `./Scripts/<command>.sh` runs `dev <command>`; the git hooks; and the bash suites in `tests/`.
- `Templates/`: what a project starts from: its `.dev/config.json`, the thin `Tool/` package, the PR template, the dev-flow-work block of `AGENTS.md`, Codex's guardrails hook, and Xcode's MCP server for both agents of a project with the `apple` skill set, which install merges among the project's own entries.
- `Skills/`: the generic skills, in two sets a project's config picks from: `process`, for every project, and `apple`, for an Apple app. They read a project's values through `dev config`, and its specifics from its `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/<skill>.md`.
- `Docs/development-process.md`: every rule of the flow, then the reference of each gate's rule and reason, whose exceptions each refusal names, which every project links as its own `Docs/development-process.md`.
- `Docs/development-flow.html`: the flow explained on one page, with a walk through a ticket's stages. Open it in a browser.
- What `dev install` writes here from this repository's sources, and commits: the shims in `Scripts/`, the `process` skills linked into `.agents/skills` and `.claude/skills` from `Skills/process/`, the block of `AGENTS.md` from `Templates/AGENTS.md`, as a project gets it, the agents' hooks in `.claude/settings.json` and `.codex/config.toml`, which run the main checkout's tool, built from `main`, with Claude's auto memory off, `.dev/.gitignore`, and `.github/pull_request_template.md`, a copy of `Templates/`'s.

## Using dev-flow-work in a project

A project depends on dev-flow-work by exact tag, through a thin Swift package in `Scripts/Tool` (from `Templates/Tool/`). Its `tool` executable, which `Scripts/dev` runs as `dev`, registers the framework's commands (`Tool.commands + Apple.commands`) and any of the project's own. A pin that isn't an exact version, such as a commit, stops install, and `dev doctor` reports it.

To set a project up:

1. From a dev-flow-work checkout at the version you'll pin, copy `Scripts/dev` into the project's `Scripts/`, `Templates/Tool/` to `Scripts/Tool/`, and `Templates/config.json` to `.dev/config.json`, and add `.worktrees/` and `Scripts/Tool/.build/` to the project's `.gitignore`, without which doctor fails.
2. Fill in `.dev/config.json`: the project's name, bundle IDs, build names (scheme, configuration, test scheme and, for UI tests, the UI-test schemes), platforms, development flags, checks, size rules, the files a worktree needs copied in, Kit layer rules and skill sets, beside the review settings, risks and checklists the flow reads.
3. Run `./Scripts/dev install`. It sets the checkout up on the pinned version: the shims, the git hooks and the agents' hooks, `.dev/.gitignore`, the skills, the process doc, the templates, the dev-flow-work block of `AGENTS.md`, and Claude's auto memory off (`autoMemoryEnabled: false`), so no flow rule lives in an agent's private memory. It writes through a symlinked file, and changes nothing when the project has its own file where a shim, a git hook or a skill goes, its own `core.hooksPath`, or no `.dev/config.json`, naming what to move. Running it again changes nothing. It resolves the thin package too, writing `Scripts/Tool/Package.resolved`, which the project commits with the rest, as again after each bump: doctor checks that it resolved the pinned version.
4. Run `./Scripts/dev doctor` to check the setup. Commit what install wrote on a branch of its own, since the hooks install just set up refuse a commit on `main`, push it with `git push --no-verify`, since they pass only `dev publish`'s pushes, and merge its PR.

The project keeps `.dev/` and `Scripts/` at its repository's top, where git runs the hooks from: install and doctor refuse a project in a subfolder, whose hooks would never run. They also refuse an `AGENTS.md` or a `.codex/config.toml` that isn't UTF-8, which install can't merge the flow's block into without losing the project's text: save it as UTF-8.

From then on, `dev config <key>` gives the skills the project's values, and `dev doctor` names whatever is missing or behind. Each clone sets its vault, the folder of the project's notes, in its main checkout's `.dev/.env`, which every worktree reads there, and runs `./Scripts/dev install`, which sets its git hooks up and links it to the framework, before `dev doctor`. A task's state lives in `.dev/tasks/`, a PR's review material in `.dev/review/`, and the link to the framework's files at `.dev/framework`; git ignores all of them, and `.dev/.env`.

To try a change to dev-flow-work in a project before it's tagged, set `DEV_FLOW_PATH=<folder of this repository>`: the thin package then builds against that folder instead of the tag.

A project that shares its repository with people who don't use the flow can run it with none of it tracked, open its PRs as drafts under the team's title format, and count their size its own way: [Docs/options.md](Docs/options.md) has each option, off when left out.

## A new computer

What a developer needs before `dev install`, which `dev doctor` then checks where it can:

- A Swift toolchain, for every project, since `Scripts/dev` builds the tool with it: Xcode, or for a project with no app its Command Line Tools or another Swift toolchain. An Apple project needs Xcode itself, with its MCP server permitted to serve the main checkout: `sudo xcrun mcp-server allow-folder <main checkout> --always`.
- For an Apple app that ships on the Mac, the permissions the `validate-ui` skill's checks there need, which macOS gives the terminal, the app the agent's shell runs in: Screen Recording, Accessibility, and Automation of System Events, in System Settings › Privacy & Security, where Accessibility's list is Device Control and Data Access, called Accessibility on earlier macOS.
- `mise` (`brew install mise`), which installs the tools a project pins.
- `gh`, signed in: `gh auth login`. A clone with another remote beside `origin`, such as a fork's `upstream`, needs no `gh repo set-default`: the flow names `origin`'s repository to `gh`.
- The reviewers' command-line tools, signed in: `codex` (`codex login`) and `claude` (`claude auth login`), since each family's work is reviewed by the other's by default. A family another CLI runs needs two lines in the main checkout's `.dev/.env`, `DEV_FLOW_SHELL_<FAMILY>` and `DEV_FLOW_REVIEW_<FAMILY>` (see "Reviews" in `Docs/development-process.md`).
- Anything a reviewer's CLI needs beyond the clean environment a review runs it in, such as a proxy or a token: the variables' names in the main checkout's `.dev/.env`, separated by spaces or commas, such as `DEV_FLOW_REVIEWER_ENV="HTTPS_PROXY NO_PROXY"`. The config folders the CLIs sign in under, `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, need no line: a review takes them from the session's shell whenever it sets them. `dev doctor` checks the reviewers' sign-in in that environment.
- The CLI `dev wt` starts a picked worktree's session in, when it isn't Claude Code: `DEV_FLOW_SESSION=<command>` in the main checkout's `.dev/.env`, such as `DEV_FLOW_SESSION=codex`. It runs with `bash -c` in the worktree, with the session's name in `DEV_FLOW_SESSION_NAME`.
- Codex's trust of each project's guardrails hook: run `/hooks` in a Codex session in the project and trust `dev pre-tool-use`. Codex runs no project hook until you do, and asks again after the hook's entry changes; until then, a task's start there is refused, since no hook stamps it. Claude Code runs the hook from the project's settings.
- The `grilling` skill, from github.com/mattpocock/skills, which a feature starts with.
- Each clone's vault, the folder of the project's notes, as a line in its main checkout's `.dev/.env`, which git ignores and every worktree reads: `DEV_FLOW_VAULT=~/Notes/summit`, a whole path from `/` or `~/`.
- Optionally, dev-flow-work's own vault folder, where a run's review logs dev-flow-work's findings from any project, once per computer in `~/.config/dev-flow/settings`: `DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-work`, a whole path from `/` or `~/`. The same line in a clone's `.dev/.env` wins over it, even an empty one. Without a folder in the file read, those findings go in the project's backlog. `dev config frameworkVault` prints it, and `dev doctor` notes when it's missing, each naming the file it read.

## Tests

`swift test` runs the engine's and the commands' Swift suites. `Scripts/tests/test-<name>.sh` are the bash acceptance suites: each runs a stand-in checkout, with copies of the shims, against the tool `Scripts/dev engine` builds. `./Scripts/dev suites test-merged` runs the suites named alone, and `./Scripts/dev suites` runs all of them, four at a time and the largest first, each to its own log and with nothing as its input, on the engine it builds before them: each suite writes only inside its own folder, but for SwiftPM's caches, which SwiftPM shares between the runs. The Swift suites are the `test` check's, so `dev suites` doesn't run them again here.

## Learn more

- [`Docs/development-flow.html`](Docs/development-flow.html): the flow explained, one stage at a time.
- [`Docs/development-process.md`](Docs/development-process.md): every rule, then the reference of each gate's rule and reason.
- [`Docs/development-history.md`](Docs/development-history.md): the dated decisions behind the rules, newest first, which only this repository keeps.
- [`AGENTS.md`](AGENTS.md): the rules coding agents follow in this repository: the block every project's AGENTS.md gets, which `dev install` writes here too, between this repository's own sections.
- [`CHANGELOG.md`](CHANGELOG.md): what each version changed, and how to migrate. What the next version will change waits in `Changes/`, one file per PR.
