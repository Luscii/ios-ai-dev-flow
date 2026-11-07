# dev-flow

The shared development flow behind the `dev` command: a ticket's stages (requirements and risk, a design and its review when the task is risky, implementation, the local checks, the review candidate, the reviewer's review, the final gate, the PR, the developer's review, the merge), the gates that make each step deterministic, and the generic skills and process doc the coding agents follow. Every project on it pins a version, so a rule or a gate added here reaches each one on its next version bump.

## Layout

- `Sources/TaskEngine`: the task's state, stages, gates, findings and timings, the only writer of a task's state.
- `Sources/DevFlow`: the engine's commands, which read only git, `gh`, the task's state and the project's config: `task`, `flow`, `review`, `evidence`, `publish`, `merged`, `mark-viewed`, `pr-size`, `pre-commit`, `pre-push`, `pre-tool-use`, `setup-hooks`, `wt`, `sync-worktrees`.
- `Sources/DevFlowApple`: the Apple platform's commands: `build`, `test`, `run`, `generate`, `simulators`, `clean`, `clean-derived`, `logs`, `sourcery`, `swiftgen`, `format`, `lint`, `analyze`, `check`, `kit-deps`, `graph`, `local-pipeline`.
- `Sources/dev`: the executable, with both sets of commands, for this repository's own flow.
- `Scripts/`: the `dev` bootstrap, which builds the tool once per version of its sources, the shims (`./Scripts/<command>.sh`), the git hooks, and the bash suites in `tests/`.
- `Templates/`: a project's starting `.dev/config.json` and thin `Tool/` package, the PR template, the dev-flow block of `AGENTS.md`, Codex's guardrails hook, and Xcode's MCP server for both agents of a project with the `apple` set, which install merges among the project's own entries.
- `Skills/`: the generic skills, in two sets a project's config picks from: `process`, for every project, and `apple`, for an Apple app. They read a project's values through `dev config` and its specifics from its `.dev/datasets.md`, `.dev/platforms.md` and `.dev/skills/<skill>.md`.
- `Docs/development-process.md`: the rules of the flow and the reasons for them, which every project links as its own `Docs/development-process.md`.
- `Docs/development-flow.html`: the flow on one page: the stages, who owns each, what each gate refuses, and where a project's own steps are called. Open it in a browser.
- What `dev install` writes from this repository's sources, which it commits: the shims in `Scripts/`, the `process` skills linked into `.agents/skills` and `.claude/skills` from `Skills/process/`, and the agents' hooks in `.claude/settings.json` and `.codex/config.toml`, which run the main checkout's tool, built from `main`.

## A project

A project depends on the package by exact tag through a thin `Scripts/Tool` package (`Templates/Tool/`) whose `dev` executable registers `Tool.commands + Apple.commands` and its own, and keeps its config in `.dev/config.json`: its name, bundle ids, build names (its scheme, configuration and test scheme), platforms, development flags, size rules, sync allowlist, Kit layer rules and skill sets, beside the review settings, checks, risks and checklists the flow reads. `dev install` sets the checkout up on the pinned version (shims, the git hooks and the agents' guardrails hooks, skills, the process doc, the templates and the `AGENTS.md` block), `dev doctor` checks it, and `dev config <key>` gives the skills the project's values. Each clone sets the vault, the folder of the project's notes, in its main checkout's `.dev/.env`, which every worktree reads there. The task's state is saved in `.dev/tasks/`, a PR's review material in `.dev/review/`, and the link to the framework's files at `.dev/framework`, all ignored by git with `.dev/.env`. `DEV_FLOW_PATH=<folder>` builds the thin package against a folder of this repository instead of the tag, to try a change before it's tagged.

## A new computer

What a developer needs before `dev install`, which `dev doctor` then checks where it can:

- Xcode, for an Apple project, with its MCP server permitted to serve the main checkout: `sudo xcrun mcp-server allow-folder <main checkout> --always`.
- `mise` (`brew install mise`), which installs the tools a project pins.
- `gh`, signed in: `gh auth login`.
- The reviewers' command-line tools, signed in: `codex` (`codex login`) and `claude` (`claude auth login`), since each family's work is reviewed by the other's by default. A family another CLI runs needs its two lines in the main checkout's `.dev/.env`, `DEV_FLOW_SHELL_<FAMILY>` and `DEV_FLOW_REVIEW_<FAMILY>` (see Reviews in `Docs/development-process.md`).
- What a reviewer's CLI needs beyond the clean environment a review runs it in, such as a proxy or its config folder: the variables' names in the main checkout's `.dev/.env`, `DEV_FLOW_REVIEWER_ENV="HTTPS_PROXY NO_PROXY CODEX_HOME"`, separated by spaces or commas. `dev doctor` checks the reviewers' sign-in with them.
- The CLI `wt.sh` starts a picked worktree's session in, when it isn't Claude Code: `DEV_FLOW_SESSION=<command>` in the main checkout's `.dev/.env`, such as `DEV_FLOW_SESSION=codex`, run with `bash -c` in the worktree, with the session's name in `DEV_FLOW_SESSION_NAME`.
- Codex's trust of each project's guardrails hook: run `/hooks` in a Codex session in the project and trust `dev pre-tool-use`. Codex runs no project hook until you do, and asks again after the hook's entry changes, so until then a task's start there is refused, since no hook stamps it. Claude Code runs it from the project's settings.
- The `grilling` skill, from github.com/mattpocock/skills, which a feature starts with.
- Each clone's vault, the folder of the project's notes, as a line in its main checkout's `.dev/.env`, which git ignores and every worktree reads: `DEV_FLOW_VAULT=~/Notes/summit`, a whole path from `/` or `~/`.

## Tests

`swift test` runs the engine's and the commands' Swift suites; `Scripts/tests/test-<name>.sh` are the bash acceptance suites, each running a stand-in checkout with copies of the shims against the tool `Scripts/dev engine` builds.
