---
name: sync-worktrees
description: Copy the gitignored files the config's sync list names (env files, Config plists, seed assets) from the main checkout into worktrees. Use when a worktree lacks one or wasn't made by wt.sh new (which syncs), after one changed in the main checkout, or for "sync the worktrees".
---

# Sync Worktrees

Copy the files git doesn't track that a worktree needs to build and seed, from the main checkout into the worktrees under `.worktrees/`.

- Only changed files move, and only those the config's list names.
- It never copies a file git tracks in the main checkout, nor one that's newer in the worktree, which is the worktree's own edit.

When `.dev/skills/sync-worktrees.md` exists, read it too: the project's own additions to this skill, such as a file it regenerates rather than syncs.

```bash
./Scripts/sync-worktrees.sh                   # every worktree under .worktrees/
./Scripts/sync-worktrees.sh <worktree-name>   # only the worktrees named, each by its folder there or its path
DRY_RUN=1 ./Scripts/sync-worktrees.sh         # what would change, copying nothing
```

- Run it from anywhere in the repository.
- `./Scripts/wt.sh new` already ran it on the worktree it made.
- In a fresh worktree it may first build the tool, about half a minute.

- **What it copies**: the project's `sync` list in `.dev/config.json`, which `./Scripts/config.sh sync` prints: paths from the main checkout, globs allowed.
  - Without the list, or with an empty one, it copies nothing.
  - A source missing from the main checkout is reported and skipped.
- **Keeping the list**: when a new gitignored file becomes required in every worktree, add its path to `sync` in the PR that needs it.
  - Never list build or generated output, which each worktree makes itself: `.build/`, `.swiftpm/`, `Derived/`, `DerivedData/`, a workspace Tuist generates (`./Scripts/generate.sh` makes it in the worktree), `.DS_Store`, lock files or scratch folders.
