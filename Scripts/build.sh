#!/bin/bash
# Build the app: `dev build`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" build "$@"
