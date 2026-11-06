#!/bin/bash
# SwiftLint (strict): `dev lint`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" lint "$@"
