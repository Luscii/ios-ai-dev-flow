#!/bin/bash
# Regression tests for suites.sh's choice of the Swift tests it runs: the project's Scripts/Tool when it has
# tests, and none otherwise, as for a thin package without them or in the dev-flow-work repository, whose test check runs
# them, where its bash suites run four at a time
#
# Usage: ./Scripts/tests/test-suites.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copy of the scripts runs, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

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
  (cd "$REPO" && PATH="$TMP/bin:$PATH" ./Scripts/suites.sh "$@" 2>&1)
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
  -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")" -a -n "$(grep -F "Every suite passed" <<< "$output")"

# The tool's tests, when it has them
mkdir -p "$REPO/Scripts/Tool/Tests/ToolTests"
output="$(suites)"
status=$?
expect "A Scripts/Tool with tests runs them there" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "swift test --package-path $REPO/Scripts/Tool" \
  -a -n "$(grep -F "The tool's tests passed" <<< "$output")"

# No Scripts/Tool: no Swift tests, as in dev-flow-work's checkout, whose package's are its test check's
rm -rf "$REPO/Scripts/Tool" "$TMP/calls.log"
output="$(suites)"
status=$?
expect "Without a Scripts/Tool, no Swift tests run" test "$status" -eq 0 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")"

# The dev-flow-work repository itself, told by its Sources/DevFlow/Tool.swift: its test check runs the package's Swift
# tests, so suites.sh doesn't, and its bash suites run four at a time, the largest first, each to its own log,
# reported in their order. The four largest each wait for all four to start, which only four at once pass, and the
# smallest, first by name, refuses to start before them, though its result is read first. Its engine, which suites.sh
# builds before them and stops without, is the suite's own build. It runs as the S5 check it is, whose DEV_FLOW_CHECK
# no suite sees, since a stand-in's slot wait would take it for its own
mkdir -p "$REPO/Sources/DevFlow" "$REPO/Scripts/tests" && echo "// The tool" > "$REPO/Sources/DevFlow/Tool.swift"
mv "$REPO/Scripts/dev" "$REPO/Scripts/dev.bootstrap"
printf '#!/bin/bash\n[ "$1" = engine ] && echo "%s" && exit 0\nexec "$(dirname "$0")/dev.bootstrap" "$@"\n' "$DEV_FLOW_TOOL" \
  > "$REPO/Scripts/dev"
chmod +x "$REPO/Scripts/dev"
cat > "$REPO/Scripts/tests/test-a.sh" <<SUITE
#!/bin/bash
[ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] || { echo "test-a started before the largest"; exit 1; }
[ -z "\${DEV_FLOW_CHECK:-}" ] || { echo "test-a saw DEV_FLOW_CHECK"; exit 1; }
SUITE
for name in b c d e; do
  cat > "$REPO/Scripts/tests/test-$name.sh" <<SUITE
#!/bin/bash
# Larger than test-a: $(printf '%0100d' 0)
touch "$TMP/started-$name"
for _ in \$(seq 50); do [ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] && break; sleep 0.1; done
[ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] || { echo "test-$name ran alone"; exit 1; }
echo "suite $name's log"
[ "$name" != c ]
SUITE
done
output="$(DEV_FLOW_CHECK=suites suites)"
status=$?
expect "In the dev-flow-work repository, four suites run at once, the largest first, reported in their order, and no Swift tests" \
  test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")" \
  -a "$(grep -oE "test-[a-e] (passed|failed)|suite c's log|ran alone|before the largest" <<< "$output")" = "$(printf "test-a passed\ntest-b passed\nsuite c's log\ntest-c failed\ntest-d passed\ntest-e passed")" \
  -a -n "$(grep -F "Script tests failed: test-c" <<< "$output")"

# Suites named run alone, with no Swift tests: two of the five pass where the whole run failed on test-c, the
# started files of that run still there for them to count. A name that is no suite's is refused before any runs
output="$(suites test-a test-d)"
status=$?
expect "Suites named run alone, in their order, with no Swift tests" test "$status" -eq 0 \
  -a "$(grep -oE "test-[a-e] (passed|failed)$" <<< "$output" | tr '\n' ' ')" = "test-a passed test-d passed test-d passed " \
  -a -n "$(grep -F "test-a, test-d passed" <<< "$output")" -a -z "$(grep -F "Swift tests" <<< "$output")"
output="$(suites test-a test-z)"
status=$?
expect "A name that is no suite's is refused before any suite runs, with the suites there are" test "$status" -eq 1 \
  -a -n "$(grep -F "No suite is named test-z: the suites are test-a, test-b, test-c, test-d, test-e" <<< "$output")" \
  -a -z "$(grep -E "test-[a-e] passed" <<< "$output")"

# A suite's input is empty, whatever this run's is: a command that reads it by mistake ends at once, where the open
# input of an agent's background shell would keep it waiting for good. Here this run's is a FIFO nothing writes to
rm "$REPO/Scripts/tests/"test-[a-e].sh
cat > "$REPO/Scripts/tests/test-f.sh" <<'SUITE'
#!/bin/bash
started=$SECONDS
read -r -t 5 _
[ "$((SECONDS - started))" -lt 3 ] || { echo "test-f's input was left open"; exit 1; }
SUITE
mkfifo "$TMP/open-input"
exec 3<> "$TMP/open-input"
output="$(suites <&3)"
status=$?
exec 3>&-
expect "A suite that reads its input finds it empty, in a run whose own input stays open" test "$status" -eq 0 \
  -a -n "$(grep -F "test-f passed" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All suites tests passed"
else
  echo "$failures suites test(s) failed"
  exit 1
fi
