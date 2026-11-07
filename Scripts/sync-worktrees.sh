#!/bin/bash
# Copy the files git doesn't track into the worktrees (sync-worktrees skill): `dev sync-worktrees`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" sync-worktrees "$@"
