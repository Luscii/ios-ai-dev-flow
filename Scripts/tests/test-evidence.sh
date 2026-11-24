#!/bin/bash
# Regression tests for evidence.sh: which source a capture shows, and whether it's current for a candidate
#
# Usage: ./Scripts/tests/test-evidence.sh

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
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in for a ticket's worktree, with its own copy of the scripts, since the tool runs every script
# from the root of its own checkout. Like the repository, it ignores .dev/tasks/.
REPO="$TMP/worktree"
git init --quiet -b chore/hike-screen "$REPO"
REPO="$(cd "$REPO" && pwd -P)" || exit 1
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/evidence.sh" "$REPO/Scripts/"
echo ".dev/tasks/" > "$REPO/.gitignore"
echo "struct HikeScreen {}" > "$REPO/HikeScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Start"
mkdir -p "$TMP/shots"
printf 'png' > "$TMP/shots/hike-light.png"
printf 'png' > "$TMP/shots/hike-dark.png"
EVIDENCE="$REPO/.dev/tasks/chore-hike-screen/evidence"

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
  -a -n "$(grep -F "Keep them with: evidence.sh add <preview|simulator> <image>... --caption <what it shows>" <<< "$output")"

# Previews taken of uncommitted changes are kept with the worktree, its HEAD, and the tree they show
echo "struct HikeSplits {}" > "$REPO/HikeSplits.swift"
output="$(cd "$TMP/shots" && "$REPO/Scripts/evidence.sh" add preview hike-light.png hike-dark.png --caption "Hike screen" 2>&1)"
status=$?
expect "Previews are kept, from paths relative to where the script runs" test "$status" -eq 0 \
  -a -f "$EVIDENCE/1-hike-light.png" -a -f "$EVIDENCE/2-hike-dark.png" \
  -a "$(jq -r '.[1] | "\(.kind) \(.caption) \(.worktree)"' "$EVIDENCE/evidence.json")" = "preview Hike screen $REPO" \
  -a "$(jq -r '.[0].head' "$EVIDENCE/evidence.json")" = "$(git -C "$REPO" rev-parse HEAD)"
expect "Keeping them leaves git's index untouched" test -z "$(git -C "$REPO" diff --cached --name-only)"

# A capture says what it shows, its label on the captures' page, or nothing is kept
output="$(evidence add simulator "$TMP/shots/hike-dark.png")"
status=$?
expect "A capture without a caption is refused, and nothing is kept" test "$status" -ne 0 \
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 2 -a -n "$(grep -F "Give what the images show: evidence.sh add … --caption <text>" <<< "$output")"
printf 'heic' > "$TMP/shots/hike.heic"
output="$(evidence add simulator "$TMP/shots/hike.heic" --caption "Hike screen")"
status=$?
expect "A capture a browser doesn't show is refused, naming it, and nothing is kept" test "$status" -ne 0 \
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 2 -a -n "$(grep -F "A browser doesn't show hike.heic" <<< "$output")"

# Committed as they were, the captures are current for that candidate
CANDIDATE="$(commit "Add the splits")"
output="$(evidence list --candidate "$CANDIDATE")"
status=$?
expect "Captures of uncommitted changes are current for the commit that holds exactly those changes" \
  test "$status" -eq 0 -a "$(grep -c "^current" <<< "$output")" -eq 2

# A change after the capture, such as a reformat, makes them exploratory for the next candidate
echo "struct HikeSplits { }" > "$REPO/HikeSplits.swift"
NEXT="$(commit "Reformat")"
output="$(evidence list --candidate "$NEXT")"
status=$?
[ "$status" -eq 1 ] && [ "$(grep -c "^exploratory" <<< "$output")" -eq 2 ] \
  && grep -q "No capture shows candidate" <<< "$output"
expect "Captures taken before a later change are exploratory, and none current fails" test $? -eq 0

# A simulator screenshot of the new candidate is current for it, and the old previews stay exploratory
output="$(evidence add simulator "$TMP/shots/hike-dark.png" --caption "Hike screen, dark")"
output="$(evidence list --candidate "$NEXT")"
status=$?
[ "$status" -eq 0 ] && [ "$(grep -c "^current" <<< "$output")" -eq 1 ] \
  && grep -q "^current .*simulator  3-hike-dark.png" <<< "$output"
expect "A capture of the new candidate is current beside the exploratory ones" test $? -eq 0

# Without a candidate, captures are checked against the worktree as it is now, uncommitted files included
echo "struct HikeTotals {}" > "$REPO/HikeTotals.swift"
output="$(evidence list)"
status=$?
expect "An untracked file makes every capture exploratory for the worktree now" test "$status" -eq 1 \
  -a "$(grep -c "^exploratory" <<< "$output")" -eq 3
rm "$REPO/HikeTotals.swift"
output="$(evidence list)"
status=$?
expect "With the worktree back at the candidate, its capture is current again" test "$status" -eq 0 \
  -a "$(grep -c "^current" <<< "$output")" -eq 1

# A worktree git can't read: nothing is kept, and nothing is current for it
echo "struct HikeScreen { let total = 0 }" > "$REPO/HikeScreen.swift"
chmod 000 "$REPO/HikeScreen.swift"
output="$(evidence add preview "$TMP/shots/hike-light.png" --caption "Hike screen")"
status=$?
[ "$status" -ne 0 ] && [ "$(jq length "$EVIDENCE/evidence.json")" -eq 3 ] && [ ! -f "$EVIDENCE/4-hike-light.png" ] \
  && grep -q "no capture was kept" <<< "$output"
expect "A capture isn't kept when the worktree's source can't be read" test $? -eq 0
output="$(evidence list)"
status=$?
expect "Nothing is current for a worktree whose source can't be read" test "$status" -eq 1 \
  -a "$(grep -c "^current" <<< "$output")" -eq 0
chmod 644 "$REPO/HikeScreen.swift"
git -C "$REPO" checkout --quiet -- HikeScreen.swift

# A capture that names its sources stays current for a later candidate whose changes touch none of them, and
# turns exploratory once one does
output="$(evidence add simulator "$TMP/shots/hike-light.png" --caption "Hike splits" --sources HikeSplits.swift)"
status=$?
expect "A capture is kept with its sources" test "$status" -eq 0 \
  -a "$(jq -r '.[3].sources | join(",")' "$EVIDENCE/evidence.json")" = "HikeSplits.swift"
echo "struct HikeScreen { }" > "$REPO/HikeScreen.swift"
OTHER="$(commit "Change the screen only")"
output="$(evidence list --candidate "$OTHER")"
status=$?
expect "A capture whose sources a later change didn't touch is current, and says it was taken earlier" \
  test "$status" -eq 0 -a "$(grep -c "^current" <<< "$output")" -eq 1 \
  -a -n "$(grep "^current .*4-hike-light.png  Hike splits  (taken earlier" <<< "$output")" \
  -a -n "$(grep "^exploratory .*3-hike-dark.png" <<< "$output")"
echo "struct HikeSplits {  }" > "$REPO/HikeSplits.swift"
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
  -a "$(jq length "$EVIDENCE/evidence.json")" -eq 4 -a -f "$EVIDENCE/3-hike-dark.png"
output="$(evidence list --candidate "$NEXT")"
status=$?
expect "A dropped capture is listed as dropped, with why, and current no more" test "$status" -eq 1 \
  -a -n "$(grep "^dropped .*3-hike-dark.png .*(dropped, since Taken before the fix)" <<< "$output")" \
  -a "$(grep -c "^current" <<< "$output")" -eq 0

# A list joined with newlines, as zsh passes an unquoted $list, is refused rather than read as one path
output="$(evidence add simulator "$TMP/shots/hike-light.png" --caption "Both" --sources "$(printf 'HikeScreen.swift\nHikeSplits.swift')")"
status=$?
expect "An argument of several lines is refused, and says how to pass them" test "$status" -eq 1 \
  -a -n "$(grep -F 'An argument holds several lines, starting "HikeScreen.swift"' <<< "$output")" \
  -a -n "$(grep -F "so give them one by one" <<< "$output")" -a -z "$(grep -F "xargs" <<< "$output")"
expect "It names the option the value went with, and how a sentence, a file and a list each go" \
  test -n "$(grep -F '"HikeScreen.swift" after --sources. Give a sentence, as --reason'"'"'s, --caption'"'"'s or a note'"'"'s, on one line, a file by its path, and a list one value per argument' <<< "$output")"
output="$(evidence add simulator "$TMP/shots/hike-light.png" --caption "Both" "--sources=$(printf 'HikeScreen.swift\nHikeSplits.swift')")"
expect "One given as --option=value names its option too" \
  test -n "$(grep -F '"--sources=HikeScreen.swift" after --sources. Give a sentence' <<< "$output")"
output="$(evidence add simulator "$(printf '%s\n%s' "$TMP/shots/hike-light.png" "$TMP/shots/hike-dark.png")" --caption "Both")"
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

# A capture kept while another command holds the task's lock waits for it, whoever wins a race: the holder leaves
# its mark right before it lets go, so an add that didn't wait returns before the mark is there
python3 -I -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close()
time.sleep(2); open(sys.argv[3], "w").close()' "$REPO/.dev/tasks/chore-hike-screen.lock" "$TMP/held" "$TMP/released" &
until [ -e "$TMP/held" ]; do sleep 0.1; done
output="$(evidence add simulator "$TMP/shots/at-once-1.png" --caption "Behind the lock")"
status=$?
expect "A capture kept while another command holds the task's lock waits for it" test "$status" -eq 0 \
  -a -e "$TMP/released" -a "$(jq '[.[] | select(.caption == "Behind the lock")] | length' "$EVIDENCE/evidence.json")" -eq 1
wait

# Refusals, by their own message where another check comes first: a caption's, before the image and the sources
output="$(evidence add preview "$TMP/shots/missing.png" --caption "Missing")"
status=$?
expect "Refused: an image that isn't there" test "$status" -ne 0 \
  -a -n "$(grep -F "File not found: $TMP/shots/missing.png" <<< "$output")"
output="$(evidence add preview "$TMP/shots/hike-dark.png" --caption "Hike" --sources Missing.swift)"
status=$?
expect "Refused: a source the worktree doesn't have" test "$status" -ne 0 \
  -a -n "$(grep -F "No Missing.swift in this worktree to name as a source" <<< "$output")"
# Each refused, by the message after its |, when it names one
for refused in "add" "add screenshot $TMP/shots/hike-dark.png|Give the kind of capture, preview or simulator, then the images" \
  "add preview|Give the images to keep" \
  "add preview $TMP/shots/hike-dark.png --sources|--sources needs the files or folders whose source renders the captures" \
  "list --candidate 0000000" "drop" "drop 3" "drop 99 --reason x"; do
  args="${refused%%|*}"
  message="$([[ "$refused" == *"|"* ]] && echo "${refused#*|}")"
  # shellcheck disable=SC2086
  output="$(evidence $args)"
  status=$?
  expect "Refused: evidence.sh $args" test "$status" -ne 0 -a -n "$(grep -F -- "$message" <<< "$output")"
done

if [ "$failures" -gt 0 ]; then
  echo ""
  echo "$failures evidence test(s) failed"
  exit 1
fi
echo ""
echo "All evidence tests passed"
