#!/bin/bash
# Regression tests for run.sh's launch options, in a stand-in checkout: an unknown development flag is refused before
# any simulator step. What the options parse to is the tool's LaunchOptions, with its own Swift tests.
#
# Usage: ./Scripts/tests/test-launch-options.sh

set -uo pipefail
# A suite works on its stand-ins alone, whatever started it: none of the variables that name a repository, its objects
# or a config to git, as a hook's process has them, by git's own list of them, which it prints reading no repository,
# and none of the developer's own git config, as a signing key or a hooks path, which can fail a stand-in's set-up
GIT_VARIABLES="$(git rev-parse --local-env-vars)" && [ -n "$GIT_VARIABLES" ] && unset $GIT_VARIABLES || exit 1
export GIT_CONFIG_GLOBAL=/dev/null
# nor a root, a scripts folder or a framework's folder a caller's shell names to the tool, which a stand-in's own tool
# would read before its own
unset DEV_FLOW_ROOT DEV_FLOW_SCRIPTS DEV_FLOW_PATH

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)" && cd "$TMP" || exit 1
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# The stand-in, with its own copy of the scripts and the suites' config, whose flags.type is SummitFlag: its
# sources declare the enum with two flags, outside any Kit, and its tests declare one of their own, independent of
# the real enum's cases. git lists its sources
REPO="$TMP/repo"
mkdir -p "$REPO/Scripts" "$REPO/.dev" "$REPO/App/Sources/Flags" "$REPO/App/Tests"
cp "$SCRIPTS/dev" "$SCRIPTS/run.sh" "$REPO/Scripts/"
cat "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
echo 'enum SummitFlag { case testOnly }' > "$REPO/App/Tests/SummitFlag.swift"
git init --quiet "$REPO"
cat > "$REPO/App/Sources/Flags/SummitFlag.swift" <<'EOF'
/// Local flags. A comment mentioning case notAFlag must not count.
public enum SummitFlag: String, CaseIterable, Sendable {
  /// Alpine hike logging.
  case alpine
  case hikeForm

  var defaultsKey: String {
    "summitFlag.\(rawValue)"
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
  PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="" "$REPO/Scripts/run.sh" "$@" 2>&1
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

expect_rejected "a regex that matches a flag is rejected" --flag 'alp.ne'
expect_rejected "a match-everything regex is rejected" --flag '.*'
expect_rejected "a prefix of a flag is rejected" --flag alpin
expect_rejected "a flag with a suffix is rejected" --flag alpine2
expect_rejected "a name only mentioned in a comment is rejected" --flag notAFlag
expect_rejected "an unknown flag is rejected" --flag unknown
expect_rejected "a missing flag name is rejected" --flag
expect_rejected "another option in place of the name is rejected" --flag --mac
expect_rejected "a test's enum is no flag" --flag testOnly

# A valid flag gets past option parsing and on to the simulator steps
output="$(run_sh --flag alpine --simulator Fake)"
if ! grep -q "Unknown development flag" <<< "$output" && [ -s "$TMP/calls.log" ]; then
  pass "a flag declared outside any Kit is found, and run.sh moves on to the simulator"
else
  fail "a flag declared outside any Kit is found, and run.sh moves on to the simulator" "$output"
fi

# A config that names no development flags has none to turn on
jq 'del(.flags)' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
output="$(run_sh --flag alpine)"
status=$?
if [ "$status" -eq 1 ] && grep -qF 'name their enum in .dev/config.json, as "flags": {"type": <enum>}' <<< "$output" && [ ! -s "$TMP/calls.log" ]; then
  pass "a config without flags refuses --flag, naming flags.type"
else
  fail "a config without flags refuses --flag, naming flags.type" "exit $status, calls: $(cat "$TMP/calls.log" 2>/dev/null)
$output"
fi

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All launch option tests passed"
else
  echo "$failures launch option test(s) failed"
  exit 1
fi
