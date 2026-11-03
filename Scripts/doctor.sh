#!/bin/bash
# Check a project's setup against the framework version it runs on: `dev doctor`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" doctor "$@"
