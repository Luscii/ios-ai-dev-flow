#!/bin/bash
# Kit dependencies vs the layer rules the config names: `dev kit-deps`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" kit-deps "$@"
