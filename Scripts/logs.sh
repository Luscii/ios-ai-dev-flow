#!/bin/bash
# Stream the app's console logs: `dev logs`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" logs "$@"
