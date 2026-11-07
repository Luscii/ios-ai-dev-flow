#!/bin/bash
# Tick a PR's uncounted files as viewed on GitHub (publish runs it): `dev mark-viewed`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" mark-viewed "$@"
