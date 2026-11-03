#!/bin/bash
# Clean, generate, check, build, test, and analyze: `dev local-pipeline`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" local-pipeline "$@"
