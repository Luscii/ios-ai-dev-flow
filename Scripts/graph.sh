#!/bin/bash
# Tuist's dependency graph: `dev graph`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" graph "$@"
