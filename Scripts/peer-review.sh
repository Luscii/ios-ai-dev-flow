#!/bin/bash
# Review a peer's PR: its worktree at its head (start), and the picked comments as one review (post): `dev peer-review`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" peer-review "$@"
