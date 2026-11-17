#!/bin/bash
# This checkout's iPhone, Watch and iPad simulators: phone, watch, ipad (--udid for simctl), boot (--ipad, --watch), shutdown and delete: `dev simulators`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" simulators "$@"
