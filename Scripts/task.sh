#!/bin/bash
# A task's checklist, checks, candidate, findings and decisions (--release: S11–S12): `dev task`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" task "$@"
