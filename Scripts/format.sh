#!/bin/bash
# SwiftFormat + Apple swift-format: `dev format`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" format "$@"
