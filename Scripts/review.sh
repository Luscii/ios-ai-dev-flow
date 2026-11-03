#!/bin/bash
# Have the other family review this task's design or candidate: `dev review`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" review "$@"
