---
name: sync-worktrees
description: Sync gitignored-but-needed files (.env, Config plists, local Claude settings, seed/media assets) from the main worktree into the linked worktrees under .worktrees/. Use when the developer says "sync the worktrees", "the worktree is missing its env/config/assets", "copy the ignored files to the worktrees", "set up a new worktree", after creating a worktree, or after changing a secret/config/asset in main that the worktrees also need.
---

# Sync Worktrees

## Overview

Git only checks tracked files into a worktree. A project can keep several
**gitignored-but-required** files in the main checkout (secrets, generated
config with API keys, local Claude settings, and large seed/media assets). A fresh worktree is missing all of them and won't
build or seed until they are copied over.

This skill copies those files from the main worktree into the worktrees under
`.worktrees/`. It is idempotent (rsync — only changed files move) and never
touches build/generated artifacts, which each worktree regenerates itself.

When `.dev/skills/sync-worktrees.md` exists, read it too: the project's own additions to this skill, such as a file it regenerates rather than syncs.

**Announce at start:** "Using the sync-worktrees skill to copy ignored files into the worktrees."

## When to use

- On a worktree made another way than `./Scripts/wt.sh new <type>/<slug>`, which
  runs it on the worktree it makes.
- When a worktree can't build/run because a file the allowlist names is missing,
  such as an `.env` file or a Config plist.
- After editing a secret, local config, or seed/media asset in main that the
  worktrees should also have.

## How to run

The skill runs the project's tool through `./Scripts/sync-worktrees.sh`. A fresh
worktree runs the build another checkout made of the same sources, or builds the
tool first, about half a minute, before the files are copied.
Run it from anywhere inside the repo (it resolves the main worktree from
the shared git dir):

```bash
# Sync every worktree under .worktrees/
./Scripts/sync-worktrees.sh

# Sync only specific worktrees
./Scripts/sync-worktrees.sh <worktree-name>

# Preview what would change without copying anything
DRY_RUN=1 ./Scripts/sync-worktrees.sh
```

## What it copies

Maintained as an explicit allowlist, the project's `sync` list in
`.dev/config.json`, paths relative to the main checkout with globs allowed, so
the behavior is predictable and never sweeps in junk.
`./Scripts/config.sh sync` prints it. A project whose config leaves the list
out syncs `.env.dev`, `.env.prod`, `.netrc` and `.claude/settings.local.json`;
an empty list syncs nothing.

Sources missing from main are reported and skipped, not treated as errors.

## What it does NOT copy

Build/generated output — each worktree creates its own:

- `**/.build/`, `**/.swiftpm/`, `Derived/`, `DerivedData/`
- `*.xcodeproj`, `*.xcworkspace` that Tuist generates (run `./Scripts/generate.sh` in the worktree)
- `.DS_Store`, lock files, scratch dirs

## Maintaining the allowlist

When a new gitignored file becomes required across worktrees, add its
main-relative path (globs allowed) to `sync` in `.dev/config.json`, in the PR that
needs it. Keep build/generated artifacts out — if a worktree needs them,
regenerate in place instead of syncing.
