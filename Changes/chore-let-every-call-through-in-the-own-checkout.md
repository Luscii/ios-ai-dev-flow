Kind: patch

- dev-flow-work's own checkout runs no guard. In its main checkout or a worktree of it, the agents' hook, the pre-commit hook and the pre-push hook let every call through, unless the call names a project's checkout too, which is read as before. A project's checkout is guarded as it was.
- dev-flow-work's own `AGENTS.md` says how a change lands here with no task: a worktree, the checks, a `Changes/` file, and a PR opened with `gh pr create`, which the developer approves and merges. A release is a PR like the others, whose merge the agent tags.
- Migration: none.
