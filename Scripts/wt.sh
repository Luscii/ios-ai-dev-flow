#!/bin/bash
# Make a ticket's worktree from origin/main (new), or pick one and start a session in it: `dev wt`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" wt "$@"
