#!/bin/bash
# Install the git hooks (pre-commit: no commit on main; pre-push: main, publish's pushes, size limit): `dev setup-hooks`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" setup-hooks "$@"
