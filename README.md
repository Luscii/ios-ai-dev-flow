# dev-flow-work

dev-flow-work is a development process for AI coding agents, written as code. It lets Claude Code or Codex work on a project the way a careful team would: every change starts from a ticket, gets built on its own branch, passes the project's own checks, is reviewed by a different AI model, and reaches `main` only when the developer merges its pull request.

The agent doesn't have to remember any of that. It runs `./Scripts/flow.sh`, which does every step that needs no one, stops when it's the agent's turn or the developer's, says what comes next, and refuses a step taken out of order.

This repository holds the flow for every project that uses it. A project pins a version, so a rule added here reaches it on its next version bump.

**New here?** Open [`Docs/development-flow.html`](Docs/development-flow.html) in a browser. It follows one ticket through the flow, stop by stop.

## Switch it on or off

Type one of these in Claude Code or Codex, as the whole message and without a slash:

| Message | What it does |
|---|---|
| `devflow on` | Every rule applies, in every branch and worktree of the repository |
| `devflow off` | DevFlow blocks nothing and the agent ignores its rules, in every branch and worktree |
| `devflow status` | Shows whether it's on |

> **Send the command alone.** With any other word in the message, such as `devflow off please`, nothing is switched: it goes to the agent as a normal message. When it works, the answer comes at once, as "DevFlow is off for this repository."

In Codex, trust DevFlow's hooks first, with `/hooks` in the terminal or in the desktop app's **Settings > Hooks**. More in [Docs/options.md](Docs/options.md#switching-devflow-on-and-off).

## Why it exists

Agents are fast, but they forget instructions, skip steps once a conversation gets long, and can't see their own blind spots. dev-flow-work answers each of those:

- **Scripts for the gates.** The checks, a test with each code change, the size, protecting `main`, the code review and the developer's approval of a risky design are refused by a script, which names the fix. How the agent works is a written rule. The flow exists to ship the developer's apps, and grows only for a real incident: its principles, at the top of [`AGENTS.md`](AGENTS.md), decide every change.
- **A second pair of eyes.** A model shares its own blind spots, so by default a GPT model reviews what a Claude session builds, and a Claude model reviews what a Codex session builds. A project can name a reviewer of the same family only with a reason, which the PR shows.
- **The developer decides what's theirs.** Agents open pull requests; only the developer merges. Rejecting a review finding, accepting one left unfixed, and approving a PR past the size limit are the developer's calls, each recorded in the agent's account of what they said, which the PR shows for their check.
- **Small, readable PRs.** One ticket is one PR. Every added line counts toward its size, tests and docs included, and deleted lines are free. The target is 600 lines and the hard limit 1,000, unless the project's config says otherwise.

## How a change travels

Three roles share the work: the **session** (the agent working the ticket), the **reviewer** (a second model, from another family by default) and the **developer**.

| Stage | What happens | Who |
|---|---|---|
| Before | A feature is grilled, planned, written as a spec and split into tickets. A bug fix or chore goes straight to one ticket. | developer and session |
| S1 | Read the ticket and classify it: routine, or risky (it needs a design) | session |
| S2–S3 | Risky tickets only: write a design, which the reviewer reviews. Its findings block nothing: the session revises the design by them | session, reviewer |
| S4 | Implement with tests, and commit | session |
| S5 | Run the project's checks on that exact commit | session |
| S6 | Freeze the review candidate: the commit, its diff and its checks | session |
| S7 | The reviewer reviews the candidate's code, then a changed screen's screenshots, taken once the code's findings are answered. A fix goes back to S4 and comes round again. | reviewer |
| S8 | Final gate: nothing changed since the review, and no finding is left to fix | session |
| PR | `publish.sh` opens the PR, with a report of everything above | session |
| S9 | The developer reviews the PR. A change sends the task back, which marks the PR a draft until `publish.sh` updates it, so it can't merge at what the task went back from | developer |
| S10 | The developer merges. The session reviews the run for the flow's own problems and for what a skill could have told it, then `merged.sh` records the merge, closes the ticket and cleans up | developer |

That is one of dev-flow-work's two flows, implementing a ticket. The other is reviewing a peer's PR: the developer names a colleague's PR, and a session reads it in a detached worktree at its head, checks a changed screen in the simulator, and shows each comment worded as the developer's own. One command posts the ones they pick as a single review, and a recheck reads only the commits pushed since (`reviewing-pr` skill). dev-flow-work's own work runs under none of the flow's restrictions, its hooks letting everything through in its own checkout, and its release runs no checklist: its version is its tag, which the agent pushes on the merge, at most once a month.

In a session, a ticket looks like this:

```bash
./Scripts/wt.sh new fix/keep-event-names                               # a worktree on a new branch, cut from origin/main; it prints its path
<worktree>/Scripts/flow.sh start --model <id> --ticket <note's path>  # every later command names the worktree's path in its own call, never the folder an earlier one left; it prints the checklist
<worktree>/Scripts/flow.sh                                            # run again after each step it stops at; it names the next one
<worktree>/Scripts/publish.sh --title <title> --body <file>           # open the PR once the final gate passes
<worktree>/Scripts/merged.sh                                          # after the developer merges
```

`./Scripts/task.sh status` prints the checklist at any time, and `./Scripts/task.sh --help` lists every command a stage needs.

And a peer's PR like this, with no task:

```bash
./Scripts/peer-review.sh start 57                    # the PR's worktree, .worktrees/pr-57, detached at its head; it prints its path
./Scripts/peer-review.sh post 57 --comments <file>   # the comments the developer picked, as one review under their account
./Scripts/peer-review.sh start 57                    # once the peer pushed again: the commits since that review
```

## What it guards

Two kinds of hooks refuse the moves that would damage `main` or skip the review:

- **The git hooks** refuse a commit on `main`, any push to it, a branch push that `publish.sh` didn't make, and a push past the size limit. `--no-verify` is the developer's way around them, for a commit or push of their own. In every checkout, they run the main checkout's tool, built from `main`, as the agents' hook does, so neither a branch's edits nor a build of its own that fails decides its commits' guard. `wt.sh new` and `merged.sh` bring the main checkout to `origin/main` with a fast-forward, so that tool is the latest `main`'s, and say what to ask the developer when it can't be.
- **The agents' hook** runs inside Claude Code and Codex before each shell command, on the main checkout's tool, built from `main`, in every checkout, so a branch's own build never decides its guard. When that tool can't build, the command runs, and the hook tells the agent why. It denies merging, queueing or approving a PR, by `gh` or `gh api`, opening one or marking it ready outside `publish.sh`, a push or a `gh api` write to `main`, skipping or moving the git hooks, with `--no-verify` or `core.hooksPath`, and setting `DEV_FLOW_PUBLISH`, the marker of `publish.sh`'s push: every other push is the git hooks' to decide. It reads a command's plain words the way the shell would split them, without running it, and lets a command it can't read run, such as one a variable or `eval` holds, since it guards against an agent's mistakes, not an adversary.

- **The developer's steps**, a size past the limit, the repository's settings, a branch's removal, a project's release tag, and a release of a tag that exists, are questions: once they say yes in the chat, the agent runs the step, and a size past the limit with `pr-size.sh --up-to <count> --reason <what they said>`, which the task records and the PR's report shows. So the developer steps in only to answer, decide, and review and merge, and never types a command the flow hands them.

The developer switches all of this off or on for the whole repository ([Switch it on or off](#switch-it-on-or-off)).

The hooks catch an agent's mistake, not an agent set on getting around them. The full list, with the rules no hook checks, is under "Guardrails" in [`Docs/development-process.md`](Docs/development-process.md).

## What's in this repository

- `Sources/TaskEngine`: the task's state, stages, gates, findings and timings. It is the only writer of a task's state.
- `Sources/DevFlow`: the flow's commands, which read only git, `gh`, the task's state and the project's config: `task`, `flow`, `review`, `evidence`, `publish`, `peer-review`, `merged`, `changes` (dev-flow-work's own releases), `pr-size`, `pre-commit`, `pre-push`, `pre-tool-use`, `suites`, `wt`, `sync-worktrees`, `install`, `doctor`, `config`.
- `Sources/DevFlowApple`: the commands for Apple projects: `build`, `test`, `run`, `generate`, `simulators`, `clean`, `clean-packages`, `clean-derived`, `logs`, `sourcery`, `swiftgen`, `format`, `lint`, `analyze`, `check`, `kit-deps`, `graph`, `local-pipeline`.
- `Sources/dev`: the executable, with both sets of commands, for this repository's own flow.
- `Scripts/`: the `dev` bootstrap, which builds the tool once per version of its sources; the shims, where `./Scripts/<command>.sh` runs `dev <command>`; the git hooks; and the bash suites in `tests/`.
- `Templates/`: what a project starts from: its `.dev/config.json`, the thin `Tool/` package, the PR template, the dev-flow-work block of `AGENTS.md`, Codex's guardrails hook, and Xcode's MCP server for both agents of a project with the `apple` skill set, which install merges among the project's own entries.
- `Skills/`: the generic skills, in two sets a project's config picks from: `process`, for every project, and `apple`, for an Apple app. They read a project's values through `dev config`, and its specifics from its `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/<skill>.md`.
- `Docs/development-process.md`: every rule of the flow, then the reference of its commands, refusals and checks, which every project links as its own `Docs/development-process.md`.
- `Docs/development-flow.html`: the flow explained on one page, with a walk through a ticket's stages. Open it in a browser.
- A clone of this repository, such as a fork, gives its `.dev/config.json` its own `project.name`: its worktrees' simulators are named after it, so two clones of one name would share them.
- What `dev install` writes here from this repository's sources, and commits: the shims in `Scripts/`, the `process` skills linked into `.agents/skills` and `.claude/skills` from `Skills/process/`, the agents' hooks in `.claude/settings.json` and `.codex/config.toml`, which run the main checkout's tool, built from `main`, with Claude's auto memory off, `.github/pull_request_template.md`, its copy of the PR template in `Templates/`, and `.dev/.gitignore`.

## Using dev-flow-work in a project

A project depends on dev-flow-work by exact tag, through a thin Swift package in `Scripts/Tool` (from `Templates/Tool/`). Its `tool` executable, which `Scripts/dev` runs as `dev`, registers the framework's commands (`Tool.commands + Apple.commands`) and any of the project's own.

To set a project up:

1. From a dev-flow-work checkout at the version you'll pin, copy `Scripts/dev` into the project's `Scripts/`, `Templates/Tool/` to `Scripts/Tool/`, and `Templates/config.json` to `.dev/config.json`.
2. Fill in `.dev/config.json`: the project's name, the folder its workspace is in when that isn't the root ([Docs/options.md](Docs/options.md)), bundle IDs, build names (scheme, configuration, test scheme and, for UI tests, the UI-test schemes), platforms, development flags, checks, size rules, the files a worktree needs copied in, Kit layer rules and skill sets, beside the review settings, risks and checklists the flow reads.
3. Run `./Scripts/dev install`. It sets the checkout up on the pinned version: the shims, the git hooks and the agents' hooks, `.dev/.gitignore`, the skills, the process doc, the templates, the dev-flow-work block of `AGENTS.md`, and Claude's auto memory off (`autoMemoryEnabled: false`), so no flow rule lives in an agent's private memory. It writes through a symlinked file, and changes nothing when the project has its own file where a shim, a git hook or a skill goes, its own `core.hooksPath`, or no `.dev/config.json`, naming what to move. Running it again changes nothing.
4. Run `./Scripts/dev doctor` to check the setup. Commit what install wrote, `Scripts/Tool/Package.resolved` among it unless the project ignores it, on a branch of its own, since the hooks install just set up refuse a commit on `main`, push it with `git push --no-verify`, since they pass only `publish.sh`'s pushes, and merge its PR.

The project keeps `.dev/` and `Scripts/` at its repository's top, where git runs the hooks from: install and doctor refuse a project in a subfolder, whose hooks would never run, and a repository whose git folder is apart from its checkout, as `git init --separate-git-dir` or a submodule leaves it, where the hooks find no tool. They refuse git hooks of the project's own too, which the flow's would stop, for the developer to move: a `core.hooksPath` that names another folder, and an executable hook in `.git/hooks`. They also refuse an `AGENTS.md` or a `.codex/config.toml` that isn't UTF-8, which install can't merge the flow's block into without losing the project's text: save it as UTF-8.

From then on, `dev config <key>` gives the skills the project's values, and `dev doctor` names whatever is missing or behind. Each clone sets its vault, the folder of the project's notes, in its main checkout's `.dev/.env`, which every worktree reads there. A task's state lives in `.dev/tasks/`, a PR's review material in `.dev/review/`, and the link to the framework's files at `.dev/framework`; git ignores all of them, and `.dev/.env`.

A project that shares its repository with people who don't use the flow can run it as a private layer, with none of it tracked and the team's own git hooks kept. Its PRs can read like any colleague's too: opened as drafts, with the review's report kept off them, no attribution, and no comment, review or issue from an agent. [Docs/options.md](Docs/options.md) has each option, off when left out.

To try a change to dev-flow-work in a project before it's tagged, set `DEV_FLOW_PATH=<folder of this repository>`: the thin package then builds against that folder instead of the tag.

## A new computer

What a developer needs before `dev install`, which `dev doctor` then checks where it can:

- Xcode, for an Apple project, with its MCP server permitted to serve the main checkout: `sudo xcrun mcp-server allow-folder <main checkout> --always`.
- For an Apple app that ships on the Mac, the permissions the `validate-ui` skill's checks there need, which macOS gives the terminal, the app the agent's shell runs in: Screen Recording, Accessibility, and Automation of System Events, in System Settings › Privacy & Security, where Accessibility's list is Device Control and Data Access, called Accessibility on earlier macOS.
- `mise` (`brew install mise`), which installs the tools a project pins.
- `gh`, signed in: `gh auth login`. A clone with another remote beside `origin`, such as a fork's `upstream`, needs no `gh repo set-default`: the flow names `origin`'s repository to `gh`.
- The reviewers' command-line tools, signed in: `codex` (`codex login`) and `claude` (`claude auth login`), since each family's work is reviewed by the other's by default. `dev doctor` checks the sign-in, and each ticket's start asks the reviewer for one word with the model the config names, so an account that can't run that model stops the start. A family another CLI runs needs two lines in the main checkout's `.dev/.env`, `DEV_FLOW_SHELL_<FAMILY>` and `DEV_FLOW_REVIEW_<FAMILY>` (see "Reviews" in `Docs/development-process.md`).
- Anything a reviewer's CLI needs beyond the clean environment a review runs it in, such as a proxy or a token: the variables' names in the main checkout's `.dev/.env`, separated by spaces or commas, such as `DEV_FLOW_REVIEWER_ENV="HTTPS_PROXY NO_PROXY"`. The config folders the CLIs sign in under, `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, need no line: a review takes them from the session's shell whenever it sets them. A `NAME=value` in the line gives the reviewer that value whatever the session has ([Docs/options.md](Docs/options.md)). `dev doctor` checks the reviewers' sign-in in that environment.
- The CLI `wt.sh` starts a picked worktree's session in, when it isn't Claude Code: `DEV_FLOW_SESSION=<command>` in the main checkout's `.dev/.env`, such as `DEV_FLOW_SESSION=codex`. It runs with `bash -c` in the worktree, with the session's name in `DEV_FLOW_SESSION_NAME`.
- Codex's trust of each project's guardrails hook: run `/hooks` in a Codex session in the project and trust `dev pre-tool-use` and `dev user-prompt-submit`, or in the desktop app's **Settings > Hooks**. Codex runs no project hook until you do, and asks again after the hook's entry changes; until then, nothing guards its session's commands. Claude Code runs the hook from the project's settings.
- The `grilling` skill, from github.com/mattpocock/skills, which a feature starts with.
- Each clone's vault, the folder of the project's notes, as a line in its main checkout's `.dev/.env`, which git ignores and every worktree reads: `DEV_FLOW_VAULT=~/Notes/summit`, a whole path from `/` or `~/`.
- Optionally, dev-flow-work's own vault folder, where a run's review logs dev-flow-work's findings from any project, once per computer in `~/.config/dev-flow/settings`: `DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-work`, a whole path from `/` or `~/`. Without it, those findings go in the project's backlog. The same line in a clone's `.dev/.env` wins over the computer's. `dev config frameworkVault` prints it, and `dev doctor` notes when it's missing.
- For work on dev-flow-work itself, the names its tree mustn't hold, once per computer in the same file: `DEV_FLOW_PRIVATE_NAMES=<name>|<project>|\b<Type>\b`, one extended pattern, matched whatever its case. The repository keeps no such list, since the list would name them. `Scripts/tests/test-names.sh` reads every tracked file but the released changelog for it, and checks nothing on a computer that lists none.

## Tests

`swift test` runs the engine's and the commands' Swift suites. `Scripts/tests/test-<name>.sh` are the bash acceptance suites: each runs a stand-in checkout, with copies of the shims, against the tool `Scripts/dev engine` builds. `./Scripts/suites.sh` runs all of them, four at a time and the largest first, each to its own log, with nothing as its input and without this run's `DEBUG`, on the engine it builds before them: each suite writes only inside its own folder, but for SwiftPM's caches, which SwiftPM shares between the runs. The Swift suites are the `test` check's, so `suites.sh` doesn't run them again here.

## Learn more

- [`Docs/development-flow.html`](Docs/development-flow.html): the flow explained, one stage at a time.
- [`Docs/development-process.md`](Docs/development-process.md): every rule, then the reference of each command, refusal and check.
- [`Docs/development-history.md`](Docs/development-history.md): the dated decisions behind the rules, newest first, which only this repository keeps.
- [`AGENTS.md`](AGENTS.md): the flow's principles, and the rules coding agents follow in this repository. The rules a project's agents follow are the block in [`Templates/AGENTS.md`](Templates/AGENTS.md), which install writes into its `AGENTS.md`.
- [`CHANGELOG.md`](CHANGELOG.md): what each version changed, and how to migrate. What the next version will change waits in `Changes/`, one file per PR, a folder that's absent from a release until the next PR merges.
