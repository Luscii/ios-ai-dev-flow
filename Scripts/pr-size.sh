#!/bin/bash
# Added lines, every file's, vs the size target (fails above the limit): `dev pr-size`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" pr-size "$@"
