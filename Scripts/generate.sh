#!/bin/bash
# Generate the Tuist Xcode workspace: `dev generate`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" generate "$@"
