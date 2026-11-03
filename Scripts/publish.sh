#!/bin/bash
# Open or update the PR once the final local gate passes: `dev publish`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" publish "$@"
