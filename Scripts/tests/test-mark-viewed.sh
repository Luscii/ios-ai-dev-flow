#!/bin/bash
# Regression tests for mark-viewed.sh: which files it ticks, and when it waits or refuses
#
# Usage: ./Scripts/tests/test-mark-viewed.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in for the PR's worktree, with its own copy of the scripts, since the tool runs every script
# from the root of its own checkout
REPO="$TMP/worktree"
git init --quiet -b feat/race-screen "$REPO"
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/mark-viewed.sh" "$REPO/Scripts/"
mkdir -p "$REPO/.dev" && cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit --quiet --allow-empty -m "base"
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
OLD_SHA="0123456789abcdef0123456789abcdef01234567"

# A fake gh that records each file it ticks, so nothing reaches GitHub. The files in $TMP/fake hold what gh
# answers: the PR's head, one line per check so that GitHub can catch up after a few, and the PR's files,
# over which it runs the script's own --jq filter with the jq that ships with macOS. The script waits no time
# between its checks of the PR's head (DEV_FLOW_POLL_INTERVAL=0).
mkdir -p "$TMP/bin" "$TMP/fake"
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
echo "gh \$1 \$2" >> "$TMP/calls.log"
# $TMP/fake/fails holds how many calls still answer a 502 first
if [ -s "$TMP/fake/fails" ] && [ "\$(cat "$TMP/fake/fails")" -gt 0 ]; then
  echo "\$(( \$(cat "$TMP/fake/fails") - 1 ))" > "$TMP/fake/fails"
  echo "gh: Bad gateway (HTTP 502)" >&2
  exit 1
fi
case "\$*" in
  "pr view"*)
    head -1 "$TMP/fake/pr-heads"
    if [ "\$(wc -l < "$TMP/fake/pr-heads")" -gt 1 ]; then sed -i '' 1d "$TMP/fake/pr-heads"; fi
    ;;
  *markFileAsViewed*)
    echo "\$*" >> "$TMP/marks.log"
    [ -e "$TMP/fake/tick-fails" ] && exit 1
    for arg in "\$@"; do
      case "\$arg" in p[0-9]*=*) echo "\${arg#*=}" >> "$TMP/ticked.log" ;; esac
    done
    ;;
  *)
    while [ "\$#" -gt 0 ] && [ "\$1" != "--jq" ]; do shift; done
    /usr/bin/jq -r "\$2" "$TMP/fake/files.json"
    ;;
esac
EOF
chmod +x "$TMP/bin/"*

# reset_fakes: a PR at the stand-in's commit, whose files are one of each kind
reset_fakes() {
  rm -f "$TMP/calls.log" "$TMP/marks.log" "$TMP/ticked.log" "$TMP/fake/tick-fails" "$TMP/fake/fails"
  echo "$HEAD_SHA" > "$TMP/fake/pr-heads"
  cat > "$TMP/fake/files.json" <<'JSON'
{"data": {"repository": {"pullRequest": {"id": "PR_kwDO", "files": {"nodes": [
  {"path": "WorkoutSessionKit/Sources/WorkoutSessionKit/Race.swift", "viewerViewedState": "UNVIEWED"},
  {"path": "WorkoutSessionKit/Tests/WorkoutSessionKitTests/RaceTests.swift", "viewerViewedState": "UNVIEWED"},
  {"path": "DataKit/Sources/DataKit/Services/DebugSeed/DebugRacesRecipe.swift", "viewerViewedState": "UNVIEWED"},
  {"path": "LocalizationKit/Sources/LocalizationKit/Generated/Strings.swift", "viewerViewedState": "DISMISSED"},
  {"path": "LocalizationKit/Sources/LocalizationKit/Resources/de.lproj/Localizable.strings", "viewerViewedState": "VIEWED"},
  {"path": "Docs/CloudKitSync.md", "viewerViewedState": "UNVIEWED"},
  {"path": "Scripts/pr-size.sh", "viewerViewedState": "UNVIEWED"},
  {"path": ".agents/skills/race-screen/SKILL.md", "viewerViewedState": "UNVIEWED"},
  {"path": "AGENTS.md", "viewerViewedState": "UNVIEWED"}
], "pageInfo": {"hasNextPage": false, "endCursor": null}}}}}}
JSON
}

# The files it should tick: the uncounted ones not ticked yet, including one a push unticked
EXPECTED_TICKS="WorkoutSessionKit/Tests/WorkoutSessionKitTests/RaceTests.swift
DataKit/Sources/DataKit/Services/DebugSeed/DebugRacesRecipe.swift
LocalizationKit/Sources/LocalizationKit/Generated/Strings.swift
Docs/CloudKitSync.md"

mark_viewed() {
  env PATH="$TMP/bin:$PATH" DEV_FLOW_POLL_INTERVAL=0 "$REPO/Scripts/mark-viewed.sh" "$@" 2>&1
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# A PR with one file of each kind: it ticks the uncounted files, and leaves the logic, the infrastructure,
# the development process, and the file already ticked, in one call that marks each file
reset_fakes
output="$(mark_viewed 67)"
status=$?
ticked="$(cat "$TMP/ticked.log" 2>/dev/null)"
if [ "$status" -eq 0 ] && [ "$ticked" = "$EXPECTED_TICKS" ] && [ "$(wc -l < "$TMP/marks.log" | tr -d ' ')" = "1" ] \
  && grep -qF 'f3: markFileAsViewed(input: {pullRequestId: $id, path: $p3})' "$TMP/marks.log" \
  && grep -q "ticked 4 files as viewed, leaving 4 of logic and infrastructure" <<< "$output"; then
  pass "It ticks the uncounted files that aren't ticked yet, in one call"
else
  fail "It ticks the uncounted files that aren't ticked yet, in one call" "exit $status, ticked:
$ticked
$output"
fi

# Right after a push, GitHub still has the PR's previous head: it waits until GitHub catches up
reset_fakes
printf '%s\n%s\n%s\n' "$OLD_SHA" "$OLD_SHA" "$HEAD_SHA" > "$TMP/fake/pr-heads"
output="$(mark_viewed 67)"
status=$?
ticked="$(cat "$TMP/ticked.log" 2>/dev/null)"
if [ "$status" -eq 0 ] && [ "$ticked" = "$EXPECTED_TICKS" ] && [ "$(grep -c "^gh pr view" "$TMP/calls.log")" -eq 3 ]; then
  pass "It waits for GitHub to take in the push"
else
  fail "It waits for GitHub to take in the push" "exit $status, ticked:
$ticked
$output"
fi

# The worktree's commit never reaches the PR, as when it wasn't pushed: refused before it ticks anything
reset_fakes
echo "$OLD_SHA" > "$TMP/fake/pr-heads"
output="$(mark_viewed 67)"
status=$?
if [ "$status" -eq 1 ] && grep -q "PR #67 is at 0123456, but this worktree is at ${HEAD_SHA:0:7}" <<< "$output" \
  && [ ! -e "$TMP/ticked.log" ]; then
  pass "A commit the PR doesn't have is refused"
else
  fail "A commit the PR doesn't have is refused" "exit $status
$output"
fi

# No PR number: refused before anything runs
reset_fakes
output="$(mark_viewed)"
status=$?
if [ "$status" -eq 1 ] && [ ! -e "$TMP/calls.log" ]; then
  pass "A missing PR number is refused"
else
  fail "A missing PR number is refused" "exit $status
$output"
fi

# GitHub refuses a tick: the script fails, naming the file
reset_fakes
touch "$TMP/fake/tick-fails"
output="$(mark_viewed 67)"
status=$?
if [ "$status" -eq 1 ] && grep -q "Couldn't tick WorkoutSessionKit/Tests/WorkoutSessionKitTests/RaceTests.swift" <<< "$output"; then
  pass "A tick GitHub refuses fails the script"
else
  fail "A tick GitHub refuses fails the script" "exit $status
$output"
fi

# GitHub answers a 502 once: the call is tried again, and the files are ticked
reset_fakes
echo 1 > "$TMP/fake/fails"
output="$(mark_viewed 67)"
status=$?
ticked="$(cat "$TMP/ticked.log" 2>/dev/null)"
if [ "$status" -eq 0 ] && [ "$ticked" = "$EXPECTED_TICKS" ] && [ "$(grep -c "^gh pr view" "$TMP/calls.log")" -eq 2 ] \
  && grep -q "GitHub answered gh: Bad gateway (HTTP 502); trying again" <<< "$output"; then
  pass "A call GitHub answers with a 502 is tried again"
else
  fail "A call GitHub answers with a 502 is tried again" "exit $status, ticked:
$ticked
$output"
fi

# GitHub answers a 502 three times: the script gives up, showing what gh said
reset_fakes
echo 3 > "$TMP/fake/fails"
output="$(mark_viewed 67)"
status=$?
if [ "$status" -eq 1 ] && [ "$(grep -c "^gh pr view" "$TMP/calls.log")" -eq 3 ] && [ ! -e "$TMP/ticked.log" ] \
  && grep -q "^gh: Bad gateway (HTTP 502)$" <<< "$output"; then
  pass "A call GitHub answers with a 502 three times fails the script"
else
  fail "A call GitHub answers with a 502 three times fails the script" "exit $status
$output"
fi

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All mark-viewed tests passed"
else
  echo "$failures mark-viewed test(s) failed"
  exit 1
fi
