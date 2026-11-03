#!/bin/bash
# Run the app on a simulator or a device: `dev run`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" run "$@"
