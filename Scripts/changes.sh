#!/bin/bash
# The changelog's entries waiting for a release, one file per PR (dev-flow-work's own checkout): `dev changes`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" changes "$@"
