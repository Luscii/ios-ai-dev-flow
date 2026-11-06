#!/bin/bash
# Run the process scripts' bash suites and the tool's Swift tests: `dev suites`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" suites "$@"
