#!/bin/bash
# Pick a worktree, name the session, and start Claude in it: `dev wt`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" wt "$@"
