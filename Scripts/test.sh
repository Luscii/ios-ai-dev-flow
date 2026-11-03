#!/bin/bash
# Run every test, or a Kit's, on the project's "<name> Tests" simulator: `dev test`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" test "$@"
