#!/bin/bash
# Deep clean the local build artifacts: `dev clean`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" clean "$@"
