#!/bin/bash
# Remove the .build folders of the local packages: `dev clean-packages`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" clean-packages "$@"
