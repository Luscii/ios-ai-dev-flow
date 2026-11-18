Kind: minor

- `task.sh classify` refuses a risk given as both `--risk` and `--logic-unchanged`, which turned its own PR's gate off.
- `flow.sh`'s stop on a model or effort the task didn't save holds: while its wait is open, every run stops again with exit 2 until one gives the saved value of the setting it stopped on, or `task.sh switch` records the change.
- `pr-size.sh` refuses `PR_SIZE_OVERRIDE` in a checkout with no task to record the approval, where it passed and recorded nothing.
- `task.sh abandon` takes the worktree's run lock, refuses a ticket's note it can't write before its step runs, naming `task.sh ticket --path`, and runs the after-merge step of the config HEAD commits for a worktree whose start was refused. A step that fails keeps what it did, and a rerun runs it again.
- `task.sh start --release` reads Claude Code's `CLAUDE_EFFORT` without `--effort`, as `flow.sh start` does.
- A task started with `--no-ticket` says so in the run's record and in the reviewer's handoff.
- In dev-flow-work's own checkout, the changelog's and the pages' gates run when S4 completes, which takes their escapes, `--no-changelog-reason` and `--no-pages-reason`, in place of the candidate. A branch that edits another PR's waiting entry has its entry. A `Kind: major` entry's Migration bullet says none, which S6 refuses, only as `changes.sh release` reads it: `none.` alone, on its line or under it. A release's task isn't started there.
- Migration: none.
