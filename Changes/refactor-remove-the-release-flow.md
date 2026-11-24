Kind: major

- The release flow is gone, so dev-flow-work has two flows: implementing a ticket, S1–S10, and reviewing a peer's PR. A release runs no checklist. Removed with it:
  - the `release` checklist and its stages, S11 and S12;
  - `task.sh start --release <version>` and `--release` on every other `task.sh` command, which now refuses it as an unknown option;
  - the `validate-release` and `deploy` steps;
  - `dev deploy`.
- `task.sh start` refuses, naming `flow.sh start`, which starts every task.
- A config that still names `checklists.release`, `steps.validate-release` or `steps.deploy` starts a ticket's task as one that names none of them: nothing reads them.
- The checklist's first line no longer names the task's kind: `<task> (started <time>)`.
- The block names the two flows, each with where it starts. The Apple rules keep what they say of a release, with the upload no longer named S12, and the `bump-version`, `release-notes` and `deploy-device` skills are as they were.
- The engine's public API loses what told a release from a ticket: `TaskState.start` and `TaskState.validate` take no `kind`, `TaskState.stageIDs` is the ticket's list, and `TaskState.kind`, `TaskState.isTicket` and `DeployCommand` are gone.
- Migration:
  - Before the bump, end every release's task in flight. Its record, `.dev/tasks/release-<version>.json` in the main checkout, is read by nothing after it: remove it with `rm -rf .dev/tasks/release-*`.
  - In `.dev/config.json`, delete `checklists.release`, `steps.validate-release` and `steps.deploy`.
  - Run `./Scripts/install.sh`, and commit what it writes where the project tracks it: the block, and `Scripts/task.sh`'s comment.
  - A project's own `Scripts/validate-release.sh` or `Scripts/deploy.sh` stays its own script, which no command of the flow runs.
  - Search every file the project tracks, its notes, its `.dev/` with its `skills/`, and its AGENTS.md outside the block, for each removed name, and update what still names one: `git grep -n -e '--release' -e S11 -e S12 -e validate-release -e 'dev deploy' -e 'checklists\.release'`.
