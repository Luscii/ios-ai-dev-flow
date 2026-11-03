---
name: sync-worktrees
description: Sync gitignored-but-needed files (.env, Config plists, local Claude settings, seed/media assets) from the main worktree into the linked worktrees under .worktrees/. Use when the user says "sync the worktrees", "the worktree is missing its env/config/assets", "copy the ignored files to the worktrees", "set up a new worktree", after creating a worktree, or after changing a secret/config/asset in main that the worktrees also need.
---

# Sync Worktrees

## Overview

Git only checks tracked files into a worktree. Tepuy keeps several
**gitignored-but-required** files in the main checkout (secrets, generated
config with API keys, local Claude settings, and large seed/media assets). A fresh worktree is missing all of them and won't
build or seed until they are copied over.

This skill copies those files from the main worktree into the worktrees under
`.worktrees/`. It is idempotent (rsync — only changed files move) and never
touches build/generated artifacts, which each worktree regenerates itself.

**Announce at start:** "Using the sync-worktrees skill to copy ignored files into the worktrees."

## When to use

- Right after creating a worktree (`git worktree add .worktrees/<name> ...`).
- When a worktree can't build/run because `.env*`, `Config-*.plist`,
  `Media.xcassets`, or `workouts_*.json` are missing.
- After editing a secret, local config, or seed/media asset in main that the
  worktrees should also have.

## How to run

The skill is a thin wrapper around `sync-ignored.sh`, which lives next to this
file and runs the project's tool, `Scripts/tepuy`. A fresh worktree runs the
build another checkout made of the same sources, or builds the tool first, about
half a minute, before the files are copied.
Run it from anywhere inside the repo (it resolves the main worktree from
the shared git dir):

```bash
# Sync every worktree under .worktrees/
.agents/skills/sync-worktrees/sync-ignored.sh

# Sync only specific worktrees
.agents/skills/sync-worktrees/sync-ignored.sh tepuy-feature

# Preview what would change without copying anything
DRY_RUN=1 .agents/skills/sync-worktrees/sync-ignored.sh
```

## What it copies

Maintained as an explicit allowlist, `SyncWorktreesCommand.paths` in
`Scripts/Tool/Sources/TepuyTool/Commands/Utilities.swift` (`sync-ignored.sh` runs
that command of the project's Swift tool), so the behavior is predictable and
never sweeps in junk. Currently:

- `.env.dev`, `.env.prod`, `.netrc`
- `ConfigKit/.../Config-Dev.plist`, `Config-Prod.plist`
- `.claude/settings.local.json`
- Seed data: `DataKit/.../workouts_*.json`
- Media: `WorkoutMediaKit/.../Media.xcassets`

Sources missing from main are reported and skipped, not treated as errors.

## What it does NOT copy

Build/generated output — each worktree creates its own:

- `**/.build/`, `**/.swiftpm/`, `Derived/`, `DerivedData/`
- `*.xcodeproj`, `*.xcworkspace` (run `./Scripts/generate.sh` in the worktree)
- `.DS_Store`, lock files, scratch dirs

## Maintaining the allowlist

When a new gitignored file becomes required across worktrees, add its
main-relative path (globs allowed) to the `paths` list of `SyncWorktreesCommand`
in `Scripts/Tool`. Keep build/generated artifacts out — if a worktree needs
them, regenerate in place instead of syncing.
