Kind: minor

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
