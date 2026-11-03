#!/bin/bash
# Regression tests for run.sh's launch options: an unknown development flag is refused before any simulator
# step. What the options parse to is the tool's LaunchOptions, with its own Swift tests.
#
# Usage: ./Scripts/tests/test-launch-options.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

# A DevelopmentFlag source with two flags, independent of the real enum's cases
FIXTURE="$TMP/DevelopmentFlag.swift"
cat > "$FIXTURE" <<'EOF'
/// Local flags. A comment mentioning case notAFlag must not count.
public enum DevelopmentFlag: String, CaseIterable, Sendable {
  /// Hyrox race logging.
  case hyrox
  case raceForm

  var defaultsKey: String {
    "developmentFlag.\(rawValue)"
  }
}
EOF

# Fake xcrun and open that only record being called, so run.sh never touches a simulator
mkdir -p "$TMP/bin"
for tool in xcrun open; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/calls.log"\n' "$tool" "$TMP" > "$TMP/bin/$tool"
  chmod +x "$TMP/bin/$tool"
done

run_sh() {
  rm -f "$TMP/calls.log"
  PATH="$TMP/bin:$PATH" DEVELOPMENT_FLAG_SOURCE="$FIXTURE" "$SCRIPTS/run.sh" "$@" 2>&1
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# expect_rejected <name> <args...>: run.sh exits 1 before calling xcrun or open
expect_rejected() {
  local name="$1"
  shift
  local output status
  output="$(run_sh "$@")"
  status=$?
  if [ "$status" -eq 1 ] && grep -q "Unknown development flag" <<< "$output" && [ ! -s "$TMP/calls.log" ]; then
    pass "$name"
  else
    fail "$name" "exit $status, calls: $(cat "$TMP/calls.log" 2>/dev/null)
$output"
  fi
}

expect_rejected "a regex that matches a flag is rejected" --flag 'hyr.x'
expect_rejected "a match-everything regex is rejected" --flag '.*'
expect_rejected "a prefix of a flag is rejected" --flag hyro
expect_rejected "a flag with a suffix is rejected" --flag hyrox2
expect_rejected "a name only mentioned in a comment is rejected" --flag notAFlag
expect_rejected "an unknown flag is rejected" --flag unknown
expect_rejected "a missing flag name is rejected" --flag
expect_rejected "another option in place of the name is rejected" --flag --no-icloud

# A valid flag gets past option parsing and on to the simulator steps
output="$(run_sh --flag hyrox --simulator Fake)"
if ! grep -q "Unknown development flag" <<< "$output" && [ -s "$TMP/calls.log" ]; then
  pass "run.sh accepts a known flag and moves on to the simulator"
else
  fail "run.sh accepts a known flag and moves on to the simulator" "$output"
fi

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All launch option tests passed"
else
  echo "$failures launch option test(s) failed"
  exit 1
fi
