Kind: patch
- A review run that fails gives the reviewer's own last error after its exit code, such as `codex exited with 1: You've hit your usage limit ...`, so `flow.sh`'s output, the task's record and `task.sh run-review` say why, where they gave only the exit code. A run with no answer names its log and `run-N.out`, rather than a `run-N.md` that holds nothing. Two runs that fail on different errors no longer count as failing the same way, which starts the next review afresh.
- `flow.sh`'s stop at a step that didn't succeed says "Fix or wait out what it says", since a review can fail on what no fix changes, such as a usage limit.
- The rules and `flow.sh`'s usage say a chore's short note is a file outside the worktree, whose path goes to `--context`, as `flow.sh start` already required, and that every review reads it.
- Migration: none.
