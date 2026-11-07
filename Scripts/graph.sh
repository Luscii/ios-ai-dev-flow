#!/bin/bash
# Tuist dependency graph: `dev graph`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" graph "$@"
