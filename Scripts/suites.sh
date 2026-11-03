#!/bin/bash
# The process scripts' own tests, the bash suites in Scripts/tests/ and the tool's Swift tests: `dev suites`. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" suites "$@"
