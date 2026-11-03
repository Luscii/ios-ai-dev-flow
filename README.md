# dev-flow

The shared development flow behind the `dev` command: a ticket's stages (requirements and risk, a design and its review when the task is risky, implementation, the local checks, the review candidate, the other model family's review, the final gate, the PR, Javier's review, the merge), the gates that make each step deterministic, and the generic skills and process doc the coding agents follow. It grew in Tepuy and was copied into five more projects; this repository ends the copies.

## Layout

- `Sources/TaskEngine`: the task's state, stages, gates, findings and timings, the only writer of a task's state.
- `Sources/DevFlow`: the engine's commands, which read only git, `gh`, the task's state and the project's config: `task`, `flow`, `review`, `evidence`, `publish`, `mark-viewed`, `pr-size`, `pre-push`, `setup-hooks`, `wt`, `sync-worktrees`.
- `Sources/DevFlowApple`: the Apple platform's commands: `build`, `test`, `run`, `generate`, `simulators`, `clean`, `clean-derived`, `logs`, `sourcery`, `swiftgen`, `format`, `lint`, `analyze`, `check`, `kit-deps`, `graph`, `local-pipeline`.
- `Sources/dev`: the executable, with both sets of commands, for this repository's own flow.
- `Scripts/`: the `dev` bootstrap, which builds the tool once per version of its sources, the shims (`./Scripts/<command>.sh`), the git hooks, and the bash suites in `tests/`.
- `Templates/`: a project's starting `.dev/config.json`, the review schemas as documents, and the PR template.

## A project

A project depends on the package by exact tag through a thin `Scripts/Tool` package whose `dev` executable registers `Tool.commands + Apple.commands` and its own, and keeps its config in `.dev/config.json`: its name, bundle ids, platforms, size rules, sync allowlist, Kit layer rules, vault folder and skill sets, beside the review settings, checks, risks and checklists the flow reads. The task's state is saved in `.dev/tasks/`, and a PR's review material in `.dev/review/`, both ignored by git.

## Tests

`swift test` runs the engine's and the commands' Swift suites; `Scripts/tests/test-<name>.sh` are the bash acceptance suites, each running a stand-in checkout with copies of the shims against the tool `Scripts/dev engine` builds.
