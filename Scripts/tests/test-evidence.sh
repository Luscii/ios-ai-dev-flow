#!/bin/bash
# Regression tests for evidence.sh: which source a capture shows, and whether it's current for a candidate
#
# Usage: ./Scripts/tests/test-evidence.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in for a ticket's worktree, with its own copy of the scripts, since the tool runs every script
# from the root of its own checkout. Like the repository, it ignores .dev/tasks/.
REPO="$TMP/worktree"
git init --quiet -b chore/race-screen "$REPO"
REPO="$(cd "$REPO" && pwd -P)"
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/evidence.sh" "$REPO/Scripts/"
echo ".dev/tasks/" > "$REPO/.gitignore"
echo "struct RaceScreen {}" > "$REPO/RaceScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Start"
mkdir -p "$TMP/shots"
printf 'png' > "$TMP/shots/race-light.png"
printf 'png' > "$TMP/shots/race-dark.png"
EVIDENCE="$REPO/.dev/tasks/chore-race-screen/evidence"

evidence() {
  (cd "$REPO" && ./Scripts/evidence.sh "$@" 2>&1)
}

commit() {
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "$1"
  git -C "$REPO" rev-parse HEAD
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# expect <name> <condition...>: passes when the condition holds, and shows the last output otherwise
expect() {
  local name="$1"
  shift
  if "$@"; then
    pass "$name"
  else
    fail "$name" "exit $status
$output"
  fi
}

# With none kept, the list names how to keep one, its required caption included
output="$(evidence list)"
status=$?
expect "A list with no capture kept names evidence.sh add with its caption" test "$status" -eq 1 \
  -a -n "$(grep -F "Keep them with: dev evidence add <preview|simulator> <image>... --caption <what it shows>" <<< "$output")"

# Previews taken of uncommitted changes are kept with the worktree, its HEAD, and the tree they show
echo "struct RaceSplits {}" > "$REPO/RaceSplits.swift"
output="$(cd "$TMP/shots" && "$REPO/Scripts/evidence.sh" add preview race-light.png race-dark.png --caption "Race screen" 2>&1)"
status=$?
expect "Previews are kept, from paths relative to where the script runs" test "$status" -eq 0 \
  -a -f "$EVIDENCE/1-race-light.png" -a -f "$EVIDENCE/2-race-dark.png" \
  -a "$(jq -r '.[1] | "\(.kind) \(.caption) \(.worktree)"' "$EVIDENCE/evidence.json")" = "preview Race screen $REPO" \
  -a "$(jq -r '.[0].head' "$EVIDENCE/evidence.json")" = "$(git -C "$REPO" rev-parse HEAD)"
expect "Keeping them leaves git's index untouched" test -z "$(git -C "$REPO" diff --cached --name-only)"

# A capture says what it shows, its label on the captures' page, or nothing is kept
output="$(evidence add simulator "$TMP/shots/race-dark.png")"
status=$?
expect "A capture without a caption is refused, and nothing is kept" test "$status" -ne 0 \
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 2 -a -n "$(grep -F "Give what the images show: dev evidence add … --caption <text>" <<< "$output")"
printf 'heic' > "$TMP/shots/race.heic"
output="$(evidence add simulator "$TMP/shots/race.heic" --caption "Race screen")"
status=$?
expect "A capture a browser doesn't show is refused, naming it, and nothing is kept" test "$status" -ne 0 \
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 2 -a -n "$(grep -F "A browser doesn't show race.heic" <<< "$output")"

# Committed as they were, the captures are current for that candidate
CANDIDATE="$(commit "Add the splits")"
output="$(evidence list --candidate "$CANDIDATE")"
status=$?
expect "Captures of uncommitted changes are current for the commit that holds exactly those changes" \
  test "$status" -eq 0 -a "$(grep -c "^current" <<< "$output")" -eq 2

# A change after the capture, such as a reformat, makes them exploratory for the next candidate
echo "struct RaceSplits { }" > "$REPO/RaceSplits.swift"
NEXT="$(commit "Reformat")"
output="$(evidence list --candidate "$NEXT")"
status=$?
[ "$status" -eq 1 ] && [ "$(grep -c "^exploratory" <<< "$output")" -eq 2 ] \
  && grep -q "No capture shows candidate" <<< "$output"
expect "Captures taken before a later change are exploratory, and none current fails" test $? -eq 0

# A simulator screenshot of the new candidate is current for it, and the old previews stay exploratory
output="$(evidence add simulator "$TMP/shots/race-dark.png" --caption "Race screen, dark")"
output="$(evidence list --candidate "$NEXT")"
status=$?
[ "$status" -eq 0 ] && [ "$(grep -c "^current" <<< "$output")" -eq 1 ] \
  && grep -q "^current .*simulator  3-race-dark.png" <<< "$output"
expect "A capture of the new candidate is current beside the exploratory ones" test $? -eq 0

# Without a candidate, captures are checked against the worktree as it is now, uncommitted files included
echo "struct RaceTotals {}" > "$REPO/RaceTotals.swift"
output="$(evidence list)"
status=$?
expect "An untracked file makes every capture exploratory for the worktree now" test "$status" -eq 1 \
  -a "$(grep -c "^exploratory" <<< "$output")" -eq 3
rm "$REPO/RaceTotals.swift"
output="$(evidence list)"
status=$?
expect "With the worktree back at the candidate, its capture is current again" test "$status" -eq 0 \
  -a "$(grep -c "^current" <<< "$output")" -eq 1

# A worktree git can't read: nothing is kept, and nothing is current for it
echo "struct RaceScreen { let total = 0 }" > "$REPO/RaceScreen.swift"
chmod 000 "$REPO/RaceScreen.swift"
output="$(evidence add preview "$TMP/shots/race-light.png" --caption "Race screen")"
status=$?
[ "$status" -ne 0 ] && [ "$(jq length "$EVIDENCE/evidence.json")" -eq 3 ] && [ ! -f "$EVIDENCE/4-race-light.png" ] \
  && grep -q "no capture was kept" <<< "$output"
expect "A capture isn't kept when the worktree's source can't be read" test $? -eq 0
output="$(evidence list)"
status=$?
expect "Nothing is current for a worktree whose source can't be read" test "$status" -eq 1 \
  -a "$(grep -c "^current" <<< "$output")" -eq 0
chmod 644 "$REPO/RaceScreen.swift"
git -C "$REPO" checkout --quiet -- RaceScreen.swift

# A capture that names its sources stays current for a later candidate whose changes touch none of them, and
# turns exploratory once one does
output="$(evidence add simulator "$TMP/shots/race-light.png" --caption "Race splits" --sources RaceSplits.swift)"
status=$?
expect "A capture is kept with its sources" test "$status" -eq 0 \
  -a "$(jq -r '.[3].sources | join(",")' "$EVIDENCE/evidence.json")" = "RaceSplits.swift"
echo "struct RaceScreen { }" > "$REPO/RaceScreen.swift"
OTHER="$(commit "Change the screen only")"
output="$(evidence list --candidate "$OTHER")"
status=$?
expect "A capture whose sources a later change didn't touch is current, and says it was taken earlier" \
  test "$status" -eq 0 -a "$(grep -c "^current" <<< "$output")" -eq 1 \
  -a -n "$(grep "^current .*4-race-light.png  Race splits  (taken earlier" <<< "$output")" \
  -a -n "$(grep "^exploratory .*3-race-dark.png" <<< "$output")"
echo "struct RaceSplits {  }" > "$REPO/RaceSplits.swift"
TOUCHED="$(commit "Change the splits")"
output="$(evidence list --candidate "$TOUCHED")"
status=$?
expect "A capture whose sources a later change touched is exploratory" test "$status" -eq 1 \
  -a "$(grep -c "^current" <<< "$output")" -eq 0

# A capture the session drops, such as one taken before the fix, keeps its entry, its image and why, and is no
# candidate's from then on: with the current ones of a candidate dropped, it has none
output="$(evidence drop 3 4 --reason "Taken before the fix")"
status=$?
expect "Captures are dropped with their reason, keeping their entries and images" test "$status" -eq 0 \
  -a "$(jq -r '[.[2,3].dropped.reason] | unique | join(",")' "$EVIDENCE/evidence.json")" = "Taken before the fix" \
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 4 -a -f "$EVIDENCE/3-race-dark.png"
output="$(evidence list --candidate "$NEXT")"
status=$?
expect "A dropped capture is listed as dropped, with why, and current no more" test "$status" -eq 1 \
  -a -n "$(grep "^dropped .*3-race-dark.png .*(dropped, since Taken before the fix)" <<< "$output")" \
  -a "$(grep -c "^current" <<< "$output")" -eq 0

# A list joined with newlines, as zsh passes an unquoted $list, is refused rather than read as one path
output="$(evidence add simulator "$TMP/shots/race-light.png" --caption "Both" --sources "$(printf 'RaceScreen.swift\nRaceSplits.swift')")"
status=$?
expect "An argument of several lines is refused, and says how to pass them" test "$status" -eq 1 \
  -a -n "$(grep -F 'An argument holds several lines, starting "RaceScreen.swift"' <<< "$output")" \
  -a -n "$(grep -F "xargs" <<< "$output")"
expect "It names the option the value went with, and how a sentence, a file and a list each go" \
  test -n "$(grep -F '"RaceScreen.swift" after --sources. Give a sentence, as --reason'"'"'s, --caption'"'"'s or a note'"'"'s, on one line, a file by its path, and a list one value per argument' <<< "$output")"
output="$(evidence add simulator "$TMP/shots/race-light.png" --caption "Both" "--sources=$(printf 'RaceScreen.swift\nRaceSplits.swift')")"
expect "One given as --option=value names its option too" \
  test -n "$(grep -F '"--sources=RaceScreen.swift" after --sources. Give a sentence' <<< "$output")"
output="$(evidence add simulator "$(printf '%s\n%s' "$TMP/shots/race-light.png" "$TMP/shots/race-dark.png")" --caption "Both")"
status=$?
expect "One that follows no option reads as before" test "$status" -eq 1 \
  -a -n "$(grep -F '.png". Give a sentence' <<< "$output")" -a -z "$(grep -F " after " <<< "$output")"

# Captures kept at once, as by two subagents, each keep their entry, under an id of their own, with their own image:
# each add holds the task's lock from its read of the record to its write
before="$(jq length "$EVIDENCE/evidence.json")"
for n in 1 2 3 4 5 6 7 8; do
  printf 'png%s' "$n" > "$TMP/shots/at-once-$n.png"
  (cd "$REPO" && ./Scripts/evidence.sh add simulator "$TMP/shots/at-once-$n.png" --caption "At once $n" > /dev/null 2>&1) &
done
wait
mismatched=0
while IFS=$'\t' read -r caption file; do
  [ "$(cat "$EVIDENCE/$file")" = "png${caption#At once }" ] || mismatched=$((mismatched + 1))
done < <(jq -r '.[] | select(.caption | startswith("At once")) | "\(.caption)\t\(.file)"' "$EVIDENCE/evidence.json")
expect "Captures kept at once each keep their entry and id, with their own image" \
  test "$(jq length "$EVIDENCE/evidence.json")" -eq $((before + 8)) \
  -a "$(jq '[.[].id] | unique | length' "$EVIDENCE/evidence.json")" -eq $((before + 8)) \
  -a "$(jq '[.[] | select(.caption | startswith("At once"))] | length' "$EVIDENCE/evidence.json")" -eq 8 \
  -a "$mismatched" -eq 0

# Refusals
for args in "add" "add screenshot $TMP/shots/race-dark.png" "add preview" "add preview $TMP/shots/missing.png" \
  "add preview $TMP/shots/race-dark.png --sources" "add preview $TMP/shots/race-dark.png --sources Missing.swift" \
  "list --candidate 0000000" "drop" "drop 3" "drop 99 --reason x"; do
  # shellcheck disable=SC2086
  output="$(evidence $args)"
  status=$?
  expect "Refused: evidence.sh $args" test "$status" -ne 0
done

if [ "$failures" -gt 0 ]; then
  echo ""
  echo "$failures evidence test(s) failed"
  exit 1
fi
echo ""
echo "All evidence tests passed"
