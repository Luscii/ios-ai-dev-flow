#!/bin/bash
# Regression tests for suites.sh's choice of the Swift tests it runs: the project's Scripts/Tool when it has
# tests, none for a thin package without them, and the package at the root in the dev-flow repository
#
# Usage: ./Scripts/tests/test-suites.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copy of the scripts runs, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

# A stand-in project with its own copy of the scripts, no bash suites of its own, and a swift stand-in that
# logs the package it was asked to test
REPO="$TMP/summit-ios"
mkdir -p "$REPO/Scripts" "$REPO/.dev" "$TMP/bin"
cp "$SCRIPTS/dev" "$SCRIPTS/suites.sh" "$REPO/Scripts/"
cat "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
cat > "$TMP/bin/swift" <<SWIFT
#!/bin/bash
echo "swift \$*" >> "$TMP/calls.log"
SWIFT
chmod +x "$TMP/bin/swift"

suites() {
  rm -f "$TMP/calls.log"
  (cd "$REPO" && PATH="$TMP/bin:$PATH" ./Scripts/suites.sh 2>&1)
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

expect() {
  local name="$1"
  shift
  if "$@"; then
    pass "$name"
  else
    fail "$name" "exit $status
$output
$(cat "$TMP/calls.log" 2> /dev/null)"
  fi
}

# A thin package with no tests, as the template starts: nothing to run, and the suites still pass
mkdir -p "$REPO/Scripts/Tool/Sources/tool"
echo "// the manifest" > "$REPO/Scripts/Tool/Package.swift"
output="$(suites)"
status=$?
expect "A Scripts/Tool with no tests runs none" test "$status" -eq 0 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "The tool has no tests of its own" <<< "$output")" -a -n "$(grep -F "Every suite passed" <<< "$output")"

# The tool's tests, when it has them
mkdir -p "$REPO/Scripts/Tool/Tests/ToolTests"
output="$(suites)"
status=$?
expect "A Scripts/Tool with tests runs them there" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "swift test --package-path $REPO/Scripts/Tool" \
  -a -n "$(grep -F "The tool's tests passed" <<< "$output")"

# The dev-flow repository itself: no Scripts/Tool, and the package at the root has the tests
rm -rf "$REPO/Scripts/Tool"
output="$(suites)"
status=$?
expect "Without a Scripts/Tool, the package at the root is tested" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "swift test --package-path $REPO"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All suites tests passed"
else
  echo "$failures suites test(s) failed"
  exit 1
fi
