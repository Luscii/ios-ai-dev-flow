#!/bin/bash
# Run SwiftGen for each swiftgen.yml, at the root or in a top-level folder: `dev swiftgen`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" swiftgen "$@"
