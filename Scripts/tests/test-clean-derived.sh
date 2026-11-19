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
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in main checkout with its own copy of the scripts, since the tool runs every script from
# the root of its own checkout, and two worktrees, which get the scripts from the commit
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/clean-derived.sh" "$SCRIPTS/simulators.sh" "$MAIN/Scripts/"
mkdir -p "$MAIN/.dev" && cp "$SCRIPTS/tests/config.json" "$MAIN/.dev/config.json"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$MAIN" worktree add --quiet -b feat/merged "$MAIN/.worktrees/merged"
git -C "$MAIN" worktree add --quiet -b feat/other "$MAIN/.worktrees/other"
# The workspace each checkout generates under Tuist, which names its DerivedData folder
mkdir "$MAIN/Summit.xcworkspace" "$MAIN/.worktrees/merged/Summit.xcworkspace" "$MAIN/.worktrees/other/Summit.xcworkspace"

DERIVED_DATA="$TMP/home/Library/Developer/Xcode/DerivedData"

# derived_data_folder <name> <workspace path>: a DerivedData folder Xcode made for that workspace
derived_data_folder() {
  mkdir -p "$DERIVED_DATA/$1"
  /usr/libexec/PlistBuddy -c "Add :WorkspacePath string $2" "$DERIVED_DATA/$1/info.plist" > /dev/null
}

derived_data_folder Summit-merged "$MAIN/.worktrees/merged/Summit.xcworkspace"
derived_data_folder Summit-other "$MAIN/.worktrees/other/Summit.xcworkspace"
derived_data_folder Summit-main "$MAIN/Summit.xcworkspace"
# The merged worktree's Tuist project and a Kit's package, each opened in Xcode, which gave each a folder of its own;
# the other worktree's project; and a folder whose workspace's path only starts with the merged worktree's
mkdir -p "$MAIN/.worktrees/merged/Summit.xcodeproj" "$MAIN/.worktrees/merged/RaceKit" \
  "$MAIN/.worktrees/other/Summit.xcodeproj" "$MAIN/.worktrees/merged-two/Summit.xcworkspace"
derived_data_folder Summit-merged-project "$MAIN/.worktrees/merged/Summit.xcodeproj"
derived_data_folder RaceKit-merged "$MAIN/.worktrees/merged/RaceKit"
derived_data_folder Summit-other-project "$MAIN/.worktrees/other/Summit.xcodeproj"
derived_data_folder Summit-merged-two "$MAIN/.worktrees/merged-two/Summit.xcworkspace"
mkdir -p "$DERIVED_DATA/ModuleCache.noindex"

# A simctl stand-in whose devices are name|udid lines in $TMP/devices: the merged worktree's phone, Watch
# and iPad, and the main checkout's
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
printf '%s\n' "Summit merged|00000001-0000-0000-0000-000000000000" "Summit merged Watch|00000002-0000-0000-0000-000000000000" \
  "Summit|00000003-0000-0000-0000-000000000000" "Summit merged iPad|00000004-0000-0000-0000-000000000000" > "$TMP/devices"

# clean <checkout>: run that checkout's copy of the script
clean() {
  PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" "$1/Scripts/clean-derived.sh" > "$TMP/output" 2>&1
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

KEPT="ModuleCache.noindex Summit-main Summit-merged-two Summit-other Summit-other-project"
clean "$MAIN/.worktrees/merged"
expect "in a worktree, the folders of every workspace and project in it go, and only those" $? 0 \
  "$KEPT" "Deleted this worktree's DerivedData, RaceKit-merged, Summit-merged, Summit-merged-project"
if grep -qF "Deleted the Summit merged Watch simulator" "$TMP/output" && grep -qF "Deleted the Summit merged simulator" "$TMP/output" \
  && grep -qF "Deleted the Summit merged iPad simulator" "$TMP/output" && [ "$(cut -d '|' -f 1 "$TMP/devices")" = "Summit" ]; then
  pass "and so do its simulators, the iPad with the phone and the Watch"
else
  fail "and so do its simulators, the iPad with the phone and the Watch" "devices left: $(cut -d '|' -f 1 "$TMP/devices" | paste -sd ' ' -)"
fi

clean "$MAIN/.worktrees/merged"
expect "a worktree without a folder deletes nothing" $? 0 "$KEPT" "This worktree has no DerivedData to delete"
grep -qF "no simulators to delete" "$TMP/output" && pass "nor simulators" || fail "nor simulators" ""

clean "$MAIN"
expect "the main checkout refuses, and keeps its folder" $? 1 "$KEPT" "This is the main checkout"
[ "$(cut -d '|' -f 1 "$TMP/devices")" = "Summit" ] && pass "and its simulator" || fail "and its simulator" ""

# With Xcode's DerivedData in a custom location, the build gates are there too, beside their lock files and the
# simulators': clean-derived deletes the worktree's gate, then none of its lock files is left, and another
# checkout's stay. A lock's name has the SHA-256 of what it locks, the gate's of the checkout's path as Foundation
# resolves it, without the /private a temporary folder's real path starts with
CUSTOM="$TMP/custom"
mkdir -p "$TMP/home/Library/Preferences" "$CUSTOM/Summit-merged"
/usr/libexec/PlistBuddy -c "Add :IDECustomDerivedDataLocation string $CUSTOM" \
  "$TMP/home/Library/Preferences/com.apple.dt.Xcode.plist" > /dev/null
/usr/libexec/PlistBuddy -c "Add :WorkspacePath string $MAIN/.worktrees/merged/Summit.xcworkspace" \
  "$CUSTOM/Summit-merged/info.plist" > /dev/null
digest() { printf '%s' "$1" | shasum -a 256 | cut -c1-12; }
GATES="$CUSTOM/dev-flow-gate"
GATE="$GATES/Summit-$(digest "${MAIN#/private}/.worktrees/merged")"
OTHER_GATE="$GATES/Summit-$(digest "${MAIN#/private}/.worktrees/other")"
mkdir -p "$GATE/Build" "$GATE.lock.holders" "$OTHER_GATE.lock.holders" "$GATES/simulator-$(digest "Summit merged").lock.holders"
touch "$GATE.lock" "$OTHER_GATE.lock" "$GATES/simulator-$(digest "Summit merged").lock" \
  "$GATES/simulator-boot-$(digest 00000005-0000-0000-0000-000000000000).lock"
echo "Summit merged|00000005-0000-0000-0000-000000000000" >> "$TMP/devices"
clean "$MAIN/.worktrees/merged"
status=$?
left="$(ls "$GATES" | LC_ALL=C sort | paste -sd ' ' -)"
if [ "$status" -eq 0 ] && [ ! -e "$CUSTOM/Summit-merged" ] && grep -qF "Deleted this worktree's build gate's DerivedData" "$TMP/output" \
  && [ "$left" = "$(basename "$OTHER_GATE").lock $(basename "$OTHER_GATE").lock.holders" ]; then
  pass "With a custom DerivedData location, the worktree's gate goes from there, and none of its lock files is left"
else
  fail "With a custom DerivedData location, the worktree's gate goes from there, and none of its lock files is left" \
    "exit $status, left: $left"
fi

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All clean-derived tests passed"
else
  echo "$failures clean-derived test(s) failed"
  exit 1
fi
