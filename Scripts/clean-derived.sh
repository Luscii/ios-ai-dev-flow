#!/bin/bash
# Delete this worktree's DerivedData and simulators, before removing the worktree: `dev clean-derived`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" clean-derived "$@"
