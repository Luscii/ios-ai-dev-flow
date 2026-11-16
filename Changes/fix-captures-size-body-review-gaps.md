Kind: minor

- `evidence.sh add` and `drop` hold the task's lock from their read of the captures' record to their write, so captures kept at once, by two subagents or calls made in parallel, each keep their entry, id and image, where the last write used to drop the others.
- `task.sh check` takes the worktree's runner lock, as `review.sh` does: run while a background `flow.sh` runs, it's refused, naming the runner, where the two runs used to write one log and each record pointed at it.
- A review run that never finished, as one killed, is listed among the run's anomalies, and a hangup is handled as an interrupt is: the run is recorded as interrupted, and the tool exits 130.
- `approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh --up-to <count>` records the developer's approval whenever the count is past the limit, whatever the size is now, so a yes to 600 given at 450 still holds once the review's fixes pass 500. A count within the limit records nothing, and says so.
- `publish.sh` without `--body` writes `pr-size.sh`'s count in the kept body's Size, so an update after the count changed keeps the developer's edits to the body on GitHub, which passing the body again with `--body` replaced.
- `pr-size.sh` and S4's risk detection fetch `origin/main` before taking the merge base, so a branch pulled after GitHub's "Update branch" is counted against main as it is, and another PR's lines and risks aren't taken for the branch's own. A fetch that fails warns, and the count is taken from the local ref.
- After a push git refused, `flow.sh`'s next stop says so and names the remedy, where it said the PR was "published, but not all of it" and sent the session back to the same refusal. `publish.sh` adopts only an open PR from the repository's own branch, never a fork's of the same name.
- `merged.sh` run again, after a step failed, records S10 and runs the after-merge step once. It reads a bump of the thin package's pin against `main` before the merge, so a rebase merge whose bump is in an earlier copy still installs. A branch git doesn't delete after the worktree's removal no longer skips the pull and the install: the branch is named, and the run exits 1.
- In dev-flow's own repository, a release's merge left untagged warns that its version stays in `CHANGELOG.md` with no tag, pinned by the template, and that the next release is named after it, and asks the developer whether to release that one now.
- A `flow.sh --coverage <targeted|full> --reason <why>` given on a run that stops before S7's review, as the run after S4 does at S6 for the candidate, is kept on the task until a recheck's run takes it, its handoff saying so. A run whose reviewer can't be prepared, as when Codex's MCP listing fails, keeps it for its retry. It used to be dropped without a word.
- At S7's round cap, the stop and `task.sh back`'s refusal say that a fix takes `task.sh decide round`, plus `decide <id> extend` for a finding beyond the ticket, and that `accept` or `reject` decides a finding: `extend` alone left the stop as it was. While the cap holds, the ticket note's stop names the decision a return waits for, rather than `back S1`, which the cap refuses.
- A candidate recorded again on the commit a finding was last seen on counts no failed fix of it, which the checklist shows.
- S8's refusal of a changed diff or captures, for a candidate the developer directed, names `task.sh back S6 --by developer` beside `back S6 --reason`.
- The code review's handoff lists the developer's approvals and their decisions on the design's findings, with their reasons, only the ticket's note the task holds now rather than one `task.sh ticket --path` replaced too, and no idle step's runs.
- A finding whose location names several files, such as `A.swift:12; B.swift:40`, counts each of them for the recheck's coverage.
- `task.sh switch --model <id>` without `--effort` keeps the saved effort when the new model's family takes it.
- `approved.sh` and a size approval end the wait on the developer they answer, as `decide` and `answer` do.
- `flow.sh --help` gives `CLAUDE_EFFORT` as the start's fallback only. A later run whose turn runs at another effort warns, naming `task.sh switch`, without stopping, since Claude Code raises the effort for a single turn.
- A fix the developer asks for after a PR review they asked for, such as another agent's, takes `task.sh back S4 --reason <why>` and a targeted recheck, as AGENTS.md's block says now.
- The process doc and the help say what the code does: a ticket note changed during a review doesn't fail it, as the next step and `publish.sh` stop on it; `review.sh`'s exit 2 is the developer's; a commit after the candidate names `back S5`; every file in `.dev/` counts toward the size; and the `--no-hook` refusal no longer offers a start of the developer's own, which the family gate refuses.
- Migration: none.

## History

- **2026-11-15**: a fix the developer asks for after a PR review they asked for, such as another agent's, takes `task.sh back S4 --reason <why>` and a targeted recheck, as they chose at the S1 of the 4.0.1 audit's fix ticket ("Recheck locally"), since it's the session's reading of the review's findings rather than a change they dictated. They chose it over `back S4 --by developer`, which skips S7's reviewer, and over a rule decided per request.
