Kind: patch

- dev-flow-work's own checkout runs no guard. In its main checkout or a worktree of it, the agents' hook, the pre-commit hook and the pre-push hook let every call through, unless the call names a project's checkout too, which is read as before. A project's checkout is guarded as it was.
- dev-flow-work's own `AGENTS.md` says how a change lands here with no task: a worktree, the checks, a `Changes/` file, and a PR opened with `gh pr create`, which the developer approves and merges. A release is a PR like the others, whose merge the agent tags.
- Migration: none.

## History

- **2026-11-23**: dev-flow-work's own work runs under none of the flow's restrictions, which hold only the projects on it: no task, stage, size limit or reviewer in its own checkout, where the hooks let every call through. The developer chose it ("No restrictions here (Recommended)") over the flow's short path, with no design stage, and over the full flow, as dev-flow decided for its own work the same day. This change went through the flow as its last task ("A small chore first (Recommended)"), so that an agent can push the changes that follow, over the developer pushing the first of them themselves.
