#!/bin/bash
# Keep a task's preview and simulator captures with the source each shows: `dev evidence`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" evidence "$@"
