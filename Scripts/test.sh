#!/bin/bash
# Run all tests (the config's test scheme) on the checkout's test simulator: `dev test`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" test "$@"
