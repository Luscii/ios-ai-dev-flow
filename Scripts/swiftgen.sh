#!/bin/bash
# Regenerate LocalizationKit's Strings enum with SwiftGen: `dev swiftgen`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" swiftgen "$@"
