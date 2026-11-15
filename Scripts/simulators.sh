#!/bin/bash
# This checkout's iPhone, Watch and iPad simulators: phone, watch, ipad (--udid for simctl), boot in a free slot (--ipad, --watch), shutdown, delete, and wait for a free slot: `dev simulators`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" simulators "$@"
