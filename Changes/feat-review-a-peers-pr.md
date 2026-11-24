Kind: minor

- Reviewing a peer's PR is a flow of its own, the second of dev-flow-work's two, with the `reviewing-pr` skill and `peer-review.sh`. It runs no task, stage, timing or reviewer, and the session changes and pushes nothing in the PR's worktree.
- `peer-review.sh start <PR>` makes `.worktrees/pr-<PR>` in the main checkout, detached at the PR's head, and sets it up as `wt.sh new` sets a ticket's up, in a private layer too.
  - It says where the PR left its base, and whether the config's `ui.detect` matches its changes, with the lines it matches: a match means the session builds the PR and checks each changed screen in the simulator.
  - Run again, it brings the worktree to the PR's head as it is now, and names the last review posted and the commits pushed since, or says the branch was rewritten.
- `peer-review.sh post <PR> --comments <file>` posts the comments the developer picked as one review with the `COMMENT` event, under their account, on the commit the worktree is at.
  - The file is JSON: the review's own text, its comments, or both, each comment with its `path`, `line` and `body`, and `"side": "LEFT"` on a line the PR deletes.
  - It never approves and never requests changes, whether an option or the file asks.
  - It posts nothing when a text matches one of the config's `pr.attribution` patterns, and names the comment and the match.
  - It keeps what it posted in the main checkout's `.dev/peer-reviews/<PR>/`, with the commit it was posted on. `.dev/.gitignore` ignores that folder.
- With `pr.noTrace`, `peer-review.sh post` is the one way a comment reaches a PR: its `gh` call is the tool's own, and the hook's denial of an agent's own comment or review names it.
- The block has a "Reviewing a peer's PR" section, in place of its rule for an agent asked to review an open PR, and no longer changes that rule's wording with `pr.noTrace`.
- Migration: run `./Scripts/install.sh`, and commit what it writes where the project tracks it: `Scripts/peer-review.sh`, the links to the `reviewing-pr` skill, the `peer-reviews/` line of `.dev/.gitignore`, and the block. A project that runs a screen with its own scripts says how in `.dev/skills/reviewing-pr.md`.

## History

- **2026-11-24**: Reviewing a peer's PR is one script with two commands, `peer-review.sh start` and `peer-review.sh post`, and the `reviewing-pr` skill. What a review posted is kept in the main checkout's `.dev/peer-reviews/`, so it outlives the PR's worktree, and the post refuses a text that matches `pr.attribution`, as `publish.sh` refuses a PR's body. The developer chose each over the alternative: the worktree made by `wt.sh`, a record in the PR's own worktree, and a text rule with no check.
