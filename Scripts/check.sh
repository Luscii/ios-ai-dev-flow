#!/bin/bash
# The quality gate: SwiftGen, Sourcery, format, lint, Kit dependencies, the script tests, and the PR size: `dev check`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" check "$@"
