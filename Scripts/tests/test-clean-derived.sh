#!/bin/bash
# Regression tests for clean-derived.sh: it deletes the DerivedData and the simulators of the worktree it
# runs in, and nothing else
#
# Usage: ./Scripts/tests/test-clean-derived.sh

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
TMP="$(cd "$TMP" && pwd -P)" || exit 1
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

# clean <checkout> [<argument>...]: run that checkout's copy of the script
clean() {
  PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" "$1/Scripts/clean-derived.sh" "${@:2}" > "$TMP/output" 2>&1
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

# An option it doesn't take is refused before anything is deleted: it has no dry run
clean "$MAIN/.worktrees/merged" --dry-run
expect "an option it doesn't take is refused by name, and nothing is deleted" $? 1 \
  "ModuleCache.noindex Summit-main Summit-merged Summit-other" "Unknown option: --dry-run"
[ "$(wc -l < "$TMP/devices" | tr -d ' ')" = "4" ] && pass "nor a simulator" || fail "nor a simulator" ""

# The build gate's lock, and its holders' records, of each worktree, by the digest of its root: a build's leaves them
GATES="$DERIVED_DATA/dev-flow-gate"
# gate_lock <checkout>: the path of that checkout's gate's lock, by its root as Foundation resolves it, without
# /private
gate_lock() {
  echo "$GATES/Summit-$(printf '%s' "${1#/private}" | shasum -a 256 | cut -c 1-12).lock"
}
mkdir -p "$GATES"
for checkout in "$MAIN/.worktrees/merged" "$MAIN/.worktrees/other"; do
  touch "$(gate_lock "$checkout")"
  mkdir "$(gate_lock "$checkout").holders"
done

clean "$MAIN/.worktrees/merged"
expect "in a worktree, only its own folder goes" $? 0 \
  "ModuleCache.noindex Summit-main Summit-other dev-flow-gate" "Deleted this worktree's DerivedData, Summit-merged"
other="$(gate_lock "$MAIN/.worktrees/other")"
if [ "$(ls -d "$GATES"/* | paste -sd ' ' -)" = "$other $other.holders" ]; then
  pass "and its build gate's lock, with its holders' folder, and not another worktree's"
else
  fail "and its build gate's lock, with its holders' folder, and not another worktree's" "left: $(ls "$GATES" | paste -sd ' ' -)"
fi
if grep -qF "Deleted the Summit merged Watch simulator" "$TMP/output" && grep -qF "Deleted the Summit merged simulator" "$TMP/output" \
  && grep -qF "Deleted the Summit merged iPad simulator" "$TMP/output" && [ "$(cut -d '|' -f 1 "$TMP/devices")" = "Summit" ]; then
  pass "and so do its simulators, the iPad with the phone and the Watch"
else
  fail "and so do its simulators, the iPad with the phone and the Watch" "devices left: $(cut -d '|' -f 1 "$TMP/devices" | paste -sd ' ' -)"
fi

clean "$MAIN/.worktrees/merged"
expect "a worktree without a folder deletes nothing" $? 0 \
  "ModuleCache.noindex Summit-main Summit-other dev-flow-gate" "This worktree has no DerivedData to delete"
grep -qF "no simulators to delete" "$TMP/output" && pass "nor simulators" || fail "nor simulators" ""

clean "$MAIN"
expect "the main checkout refuses, and keeps its folder" $? 1 \
  "ModuleCache.noindex Summit-main Summit-other dev-flow-gate" "This is the main checkout"
[ "$(cut -d '|' -f 1 "$TMP/devices")" = "Summit" ] && pass "and its simulator" || fail "and its simulator" ""

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All clean-derived tests passed"
else
  echo "$failures clean-derived test(s) failed"
  exit 1
fi
