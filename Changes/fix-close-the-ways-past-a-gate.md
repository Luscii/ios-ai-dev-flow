Kind: minor

- `task.sh back <S4|S5|S6> --by developer` is refused after a return of the session's own since the PR's last publish, naming `task.sh back <id> --reason <why>`: that change goes in the same candidate, which the reviewer reads. A second directed return after one, with no return of the session's own between them, still passes.
- The session's own return to S7 or later on a candidate the developer directed takes the candidate's pass: `flow.sh` hands it to the reviewer instead of completing S7.
- The agents' hook denies, in every project, `gh pr ready` (its `--undo` included), `gh pr update-branch`, `gh pr close` with `--delete-branch` and `gh pr review --request-changes`, and through `gh api` marking a PR ready, updating its branch and a review's `REQUEST_CHANGES` event. A returned PR stays a draft at the candidate its review passed until `publish.sh` marks the next ready.
- `dev deploy` runs only as approved.sh's step, `./Scripts/approved.sh --reason "<the developer's words>" -- ./Scripts/dev deploy`, which records their words and sets `DEV_FLOW_APPROVED` to the record's id for the step it runs. Any other call is refused, naming that one, and the agents' hook denies an agent setting `DEV_FLOW_APPROVED`.
- Migration: none for the project's files, since install writes the block's new deploy rule on the bump. A developer who deploys from their own terminal runs `./Scripts/dev deploy` through `approved.sh` too, or the project's deploy command itself.

## History

- **2026-11-17**: From the review of the process at 6.0.0, the developer approved closing three ways past a gate: a change of the session's own passing S7 behind a directed return, an agent marking a returned PR ready or moving its branch, and a deploy run with no record of the developer's yes.
