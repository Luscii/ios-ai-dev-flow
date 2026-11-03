#!/bin/bash
# Every Kit dependency against the layer rules in Scripts/kit-dependencies.txt: `dev kit-deps`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" kit-deps "$@"
