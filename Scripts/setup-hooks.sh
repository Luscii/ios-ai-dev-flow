#!/bin/bash
# Install the git hooks (pre-push: size limit, force-push guard): `dev setup-hooks`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" setup-hooks "$@"
