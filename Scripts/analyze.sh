#!/bin/bash
# SwiftLint's analyzer rules on a clean build: `dev analyze`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" analyze "$@"
