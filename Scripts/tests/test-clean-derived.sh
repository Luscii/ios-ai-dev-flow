#!/bin/bash
# Regression tests for clean-derived.sh: it deletes the DerivedData and the simulators of the worktree it
# runs in, and nothing else
#
# Usage: ./Scripts/tests/test-clean-derived.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copies of the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

# A stand-in main checkout with its own copy of the scripts, since the tool runs every script from
# the root of its own checkout, and two worktrees, which get the scripts from the commit
MAIN="$TMP/tepuy-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/clean-derived.sh" "$SCRIPTS/simulators.sh" "$MAIN/Scripts/"
mkdir -p "$MAIN/.dev" && cp "$SCRIPTS/tests/config.json" "$MAIN/.dev/config.json"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$MAIN" worktree add --quiet -b feat/merged "$MAIN/.worktrees/merged"
git -C "$MAIN" worktree add --quiet -b feat/other "$MAIN/.worktrees/other"

DERIVED_DATA="$TMP/home/Library/Developer/Xcode/DerivedData"

# derived_data_folder <name> <workspace path>: a DerivedData folder Xcode made for that workspace
derived_data_folder() {
  mkdir -p "$DERIVED_DATA/$1"
  /usr/libexec/PlistBuddy -c "Add :WorkspacePath string $2" "$DERIVED_DATA/$1/info.plist" > /dev/null
}

derived_data_folder Tepuy-merged "$MAIN/.worktrees/merged/Tepuy.xcworkspace"
derived_data_folder Tepuy-other "$MAIN/.worktrees/other/Tepuy.xcworkspace"
derived_data_folder Tepuy-main "$MAIN/Tepuy.xcworkspace"
mkdir -p "$DERIVED_DATA/ModuleCache.noindex"

# A simctl stand-in whose devices are name|udid lines in $TMP/devices: the merged worktree's phone and
# Watch, and the main checkout's
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
case "\$2 \$3" in
  "list devices")
    echo "== Devices =="
    awk -F'|' '{ print "    " \$1 " (" \$2 ") (Shutdown)" }' "$TMP/devices"
    ;;
  "delete "*) grep -v "|\$3\$" "$TMP/devices" > "$TMP/devices.next"; mv "$TMP/devices.next" "$TMP/devices" ;;
  "shutdown "*) ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/xcrun"
printf '%s\n' "Tepuy merged|00000001-0000-0000-0000-000000000000" "Tepuy merged Watch|00000002-0000-0000-0000-000000000000" \
  "Tepuy|00000003-0000-0000-0000-000000000000" > "$TMP/devices"

# clean <checkout>: run that checkout's copy of the script
clean() {
  PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" "$1/Scripts/clean-derived.sh" > "$TMP/output" 2>&1
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  sed 's/^/    /' "$TMP/output"
  failures=$((failures + 1))
}

# expect <name> <exit status> <expected exit status> <folders left> <text in the output>
expect() {
  local left
  left="$(ls "$DERIVED_DATA" | LC_ALL=C sort | paste -s -d ' ' -)"
  if [ "$2" -eq "$3" ] && [ "$left" = "$4" ] && grep -qF "$5" "$TMP/output"; then
    pass "$1"
  else
    fail "$1" "exit $2, left: $left"
  fi
}

clean "$MAIN/.worktrees/merged"
expect "in a worktree, only its own folder goes" $? 0 \
  "ModuleCache.noindex Tepuy-main Tepuy-other" "Deleted this worktree's DerivedData, Tepuy-merged"
if grep -qF "Deleted the Tepuy merged Watch simulator" "$TMP/output" && grep -qF "Deleted the Tepuy merged simulator" "$TMP/output" \
  && [ "$(cut -d '|' -f 1 "$TMP/devices")" = "Tepuy" ]; then
  pass "and so do its two simulators"
else
  fail "and so do its two simulators" "devices left: $(cut -d '|' -f 1 "$TMP/devices" | paste -sd ' ' -)"
fi

clean "$MAIN/.worktrees/merged"
expect "a worktree without a folder deletes nothing" $? 0 \
  "ModuleCache.noindex Tepuy-main Tepuy-other" "This worktree has no DerivedData to delete"
grep -qF "no simulators to delete" "$TMP/output" && pass "nor simulators" || fail "nor simulators" ""

clean "$MAIN"
expect "the main checkout refuses, and keeps its folder" $? 1 \
  "ModuleCache.noindex Tepuy-main Tepuy-other" "This is the main checkout"
[ "$(cut -d '|' -f 1 "$TMP/devices")" = "Tepuy" ] && pass "and its simulator" || fail "and its simulator" ""

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All clean-derived tests passed"
else
  echo "$failures clean-derived test(s) failed"
  exit 1
fi
