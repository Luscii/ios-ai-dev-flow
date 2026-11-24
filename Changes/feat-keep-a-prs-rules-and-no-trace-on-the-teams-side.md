Kind: minor

- A project that shares its repository with people who don't use the flow keeps its PRs reading like any colleague's, as on 8.0.0. These are back, each off when left out, and `Docs/options.md` documents them:
  - `pr.draft`: `publish.sh` opens a PR as a draft and marks none ready, which stays the developer's.
  - `pr.report: "local"`: the local review's report stays in `.dev/review/<PR>/report.md`, the PR gets only its screenshots and a plain-words Follow-ups section, and `merged.sh` keeps the full report in the ticket's note.
  - `pr.attribution`: `publish.sh` refuses to push when a pattern matches the outgoing body or the message of a commit the branch adds.
  - `pr.noTrace`: the agents' hook denies an agent's `gh pr comment`, `gh pr review`, `gh issue comment`, `gh issue create` and any `gh api` write, read from the main checkout's config.
  - `size.command`: a project's command gives the count for `pr-size.sh`, `publish.sh`, the `pre-push` hook and `merged.sh`.
  - A `NAME=value` in `DEV_FLOW_REVIEWER_ENV` gives a reviewer that value whatever the session has.
  - `DEV_FLOW_FRAMEWORK_VAULT` in a clone's `.dev/.env` wins over the computer's settings file.
- The flow's rules that install writes follow the options: with `pr.draft` they say only the developer marks a PR ready, and with `pr.noTrace` that a review of an open PR gives its findings in the chat.
- In a private layer, the flow's rules say a rule the developer gives goes in the main checkout's `AGENTS.local.md` or its `.dev/skills/` notes. They named the repository's `AGENTS.md`, which there is the team's file.
- These differ from 8.0.0's in what two audits had added to them, which isn't back:
  - `pr.noTrace` reads a command's plain words, as the hook's other denials do. A call it can't read runs, such as one wrapped in `bash -c` or one that names `gh` through a variable.
  - `pr.noTrace` doesn't deny the comment a `gh issue close`, `gh issue reopen` or `gh pr reopen` leaves with `--comment`.
  - With `pr.report: "local"`, `doctor.sh` doesn't fail a PR template that has a `## Screenshots` or `## Follow-ups` heading, since nothing checks a body against the template now. `publish.sh` takes what a body writes under either for its own.
  - With `size.command`, a worktree whose own config gives another command than its task started with isn't told what the other would count.
- Migration: none.
