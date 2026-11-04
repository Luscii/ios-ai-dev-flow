#!/bin/bash
# Record a merged PR: S10, its ticket done in the vault, its worktree and branch removed: `dev merged`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" merged "$@"
