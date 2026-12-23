Kind: minor

- A branch push and `gh pr create` are held to `publish.sh`, and a push to the size limit, only once the branch's task is started. A branch with no task is off the flow: an agent pushes it and opens its PR as any colleague's. Before, a ticket the developer kept off the flow couldn't get a PR from an agent at all.
- Merging, approving, `gh pr ready`, a push to `main`, `--no-verify`, `core.hooksPath` and `pr.noTrace` are guarded as before, task or not.
- **Known risk:** `flow.sh start` saves the task, and an agent runs it because a written rule says so. No script enforces it. When an agent skips it, the branch looks like one off the flow, and the push and PR rules don't apply.
- Migration: run `./Scripts/dev install`, which writes the rule for a ticket off the flow in the project's rules.

## History

- **2026-12-23**: the push and PR rules hold only a branch whose task is started, at the developer's choice, after a ticket they kept off the flow couldn't get its PR from the agent. They accepted the known risk: the start is a written rule no script enforces, so a skipped one leaves the branch unguarded. The way to close that gap is to have `wt.sh new` mark the branch as a ticket's right away, to be added only when a real incident happens.
