#!/bin/bash
# SwiftLint analyzer rules (unused code and imports) on a clean build: `dev analyze`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" analyze "$@"
