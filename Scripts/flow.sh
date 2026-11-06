#!/bin/bash
# Advance this worktree's task through its stages, with its reviews: `dev flow`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" flow "$@"
