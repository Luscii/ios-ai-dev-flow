#!/bin/bash
# Print a value of .dev/config.json: config <key>: `dev config`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" config "$@"
