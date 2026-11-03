#!/bin/bash
# A branch's added lines of logic and infrastructure against the PR size target and limit: `dev pr-size`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" pr-size "$@"
