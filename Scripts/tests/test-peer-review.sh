#!/bin/bash
# Regression tests for peer-review.sh, the commands of reviewing a peer's PR: start makes the PR's worktree, detached
# at its head and set up as its own checkout, and tells a recheck the commits pushed since the last review. post posts
# the picked comments as one COMMENT review, against a stand-in gh, and keeps them in the main checkout's .dev/
#
# Usage: ./Scripts/tests/test-peer-review.sh

set -uo pipefail
# A suite works on its stand-ins alone, whatever started it: none of the variables that name a repository, its objects
# or a config to git, as a hook's process has them, by git's own list of them, which it prints reading no repository,
# and none of the developer's own git config, as a signing key or a hooks path, which can fail a stand-in's set-up
GIT_VARIABLES="$(git rev-parse --local-env-vars)" && [ -n "$GIT_VARIABLES" ] && unset $GIT_VARIABLES || exit 1
export GIT_CONFIG_GLOBAL=/dev/null
# nor a root, a scripts folder or a framework's folder a caller's shell names to the tool, which a stand-in's own tool
# would read before its own
unset DEV_FLOW_ROOT DEV_FLOW_SCRIPTS DEV_FLOW_PATH GH_REPO

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)" && cd "$TMP" || exit 1
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)" || exit 1
failures=0
# The tool the stand-ins' copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
mkdir -p "$TMP/fake" "$TMP/bin"

# A stand-in project's main checkout: its scripts committed, a bare origin, and a file git doesn't track that its
# config syncs. Its install.sh and generate.sh stand in for the framework's: each logs where it ran
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts" "$MAIN/.dev" "$MAIN/Summit"
cp "$SCRIPTS/dev" "$SCRIPTS/peer-review.sh" "$MAIN/Scripts/"
printf 'framework\ntasks/\npeer-reviews/\n' > "$MAIN/.dev/.gitignore"
printf '.env.dev\n.worktrees/\n' > "$MAIN/.gitignore"
echo "struct Hike {}" > "$MAIN/Summit/Hike.swift"
jq '.sync = [".env.dev"] | .pr.attribution = ["generated with", "\\bclaude\\b"]' "$SCRIPTS/tests/config.json" \
  > "$MAIN/.dev/config.json"
for step in install generate; do
  printf '#!/bin/bash\necho "%s in $(pwd -P)" >> "%s/calls.log"\n' "$step" "$TMP" > "$MAIN/Scripts/$step.sh"
  chmod +x "$MAIN/Scripts/$step.sh"
done
commit() {
  git -C "$1" add -A && git -C "$1" -c user.name=Test -c user.email=test@example.com commit --quiet -m "$2"
}
commit "$MAIN" "Summit"
git init --quiet --bare -b main "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin main
echo "SUMMIT_API=dev" > "$MAIN/.env.dev"

# A peer's clone, whose branches' heads the origin keeps at refs/pull/<PR>/head, as GitHub does: PR 7 changes a
# screen, and PR 8 a file no screen shows
PEER="$TMP/peer"
git clone --quiet "$TMP/origin.git" "$PEER"
# pull <PR> <branch>: pushes the peer's branch, and points the PR's head at it
pull() {
  git -C "$PEER" push --quiet --force origin "$2" && git -C "$TMP/origin.git" update-ref "refs/pull/$1/head" "$2"
}
git -C "$PEER" switch --quiet -c feat/pace-view
printf 'import SwiftUI\n\nstruct PaceView: View {\n  var body: some View {\n    Text("Pace")\n  }\n}\n' \
  > "$PEER/Summit/PaceView.swift"
commit "$PEER" "Show the pace"
pull 7 feat/pace-view
HEAD7="$(git -C "$PEER" rev-parse HEAD)"
git -C "$PEER" switch --quiet -c docs/notes main
echo "Notes" > "$PEER/NOTES.md"
commit "$PEER" "Add the notes"
pull 8 docs/notes
git -C "$PEER" switch --quiet feat/pace-view

# A fake gh, so nothing reaches GitHub. pr view answers with every PR's base and title, and api, the one write, keeps
# its call and its input, and answers with the review's URL, or fails when $TMP/fake/post-fails says so
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
echo "\$*" >> "$TMP/gh.log"
case "\$*" in
  "pr view "*" --json baseRefName,title") echo '{"baseRefName": "main", "title": "Show the pace"}' ;;
  "api --method POST repos/{owner}/{repo}/pulls/"*"/reviews --input "*)
    if [ -e "$TMP/fake/post-fails" ]; then echo '{"message": "Unprocessable Entity"}'; echo "gh: Line must be part of the diff (HTTP 422)" >&2; exit 1; fi
    while [ "\$1" != "--input" ]; do shift; done
    cp "\$2" "$TMP/posted.json"
    echo '{"id": 1, "html_url": "https://github.com/example/summit-ios/pull/7#pullrequestreview-1"}'
    ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# review <args...>: the stand-in's peer-review.sh, run from the main checkout, or from the checkout REVIEW_FROM names
review() {
  (cd "${REVIEW_FROM:-$MAIN}" && ./Scripts/peer-review.sh "$@" 2>&1)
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

# posts: how many reviews reached the fake gh
posts() {
  grep -c "^api " "$TMP/gh.log" 2> /dev/null || true
}

# start
for arguments in "" "pace-view" "7 8"; do
  output="$(review start $arguments)"
  status=$?
  expect "start refuses \"$arguments\", naming the PR's number" test "$status" -eq 1 -a ! -e "$MAIN/.worktrees" \
    -a -n "$(grep -F "Name the PR by its number" <<< "$output")"
done
output="$(review)"
status=$?
expect "peer-review.sh with no command names its two" test "$status" -eq 1 \
  -a -n "$(grep -F "peer-review.sh takes start or post" <<< "$output")"

output="$(review start 7)"
status=$?
PR7="$MAIN/.worktrees/pr-7"
expect "start makes the PR's worktree at .worktrees/pr-<PR>, detached at the PR's head" test "$status" -eq 0 \
  -a "$(git -C "$PR7" rev-parse HEAD 2> /dev/null)" = "$HEAD7" -a -z "$(git -C "$PR7" branch --show-current 2> /dev/null)"
expect "It sets it up as wt.sh new does: the files the config syncs, then its install and its generate" \
  test "$(cat "$PR7/.env.dev" 2> /dev/null)" = "SUMMIT_API=dev" -a "$(cat "$TMP/calls.log" 2> /dev/null)" = "install in $PR7
generate in $PR7"
expect "It starts no task, makes no branch, and prints the worktree's path last" test ! -e "$PR7/.dev/tasks" \
  -a ! -e "$MAIN/.dev/tasks" -a "$(git -C "$MAIN" branch --list | wc -l)" -eq 1 -a "$(tail -n 1 <<< "$output")" = "$PR7"
expect "It names the PR, where it left its base, and the changed lines ui.detect matches" test \
  -n "$(grep -F "PR #7, Show the pace: $PR7, detached at ${HEAD7:0:7}" <<< "$output")" \
  -a -n "$(grep -F "It left main at $(git -C "$MAIN" rev-parse --short=7 origin/main): git diff" <<< "$output")" \
  -a -n "$(grep -F "ui.detect matches" <<< "$output" | grep -F "so check each screen it changes in the simulator")" \
  -a -n "$(grep -F "+  var body: some View {" <<< "$output")" -a -z "$(grep -F "was posted" <<< "$output")"

output="$(review start 8)"
status=$?
expect "A PR whose changes ui.detect doesn't match needs no screen checked" test "$status" -eq 0 \
  -a -n "$(grep -F "ui.detect matches none of its changes" <<< "$output")"

: > "$TMP/calls.log"
output="$(REVIEW_FROM="$PR7" review start 7)"
status=$?
expect "start again, from the worktree itself and with no push since, leaves it as it is, set up once" test "$status" -eq 0 \
  -a "$(git -C "$PR7" rev-parse HEAD)" = "$HEAD7" -a ! -s "$TMP/calls.log" -a "$(tail -n 1 <<< "$output")" = "$PR7"

mkdir -p "$MAIN/.worktrees/pr-9"
output="$(review start 9)"
status=$?
expect "A folder in the worktree's place that isn't one is refused, and git moves nothing in the main checkout" \
  test "$status" -eq 1 -a -n "$(grep -F "isn't a worktree" <<< "$output")" \
  -a "$(git -C "$MAIN" branch --show-current)" = "main"
rmdir "$MAIN/.worktrees/pr-9"

# post
cat > "$TMP/comments.json" <<'EOF'
{
  "body": "Two small things, otherwise it reads well.",
  "comments": [
    {"path": "Summit/PaceView.swift", "line": 5, "body": "Should this go through the strings file?"},
    {"path": "Summit/Hike.swift", "line": 1, "side": "LEFT", "body": "Is this still used?"}
  ]
}
EOF
for option in --approve --request-changes --event=APPROVE; do
  output="$(review post 7 --comments "$TMP/comments.json" "$option")"
  status=$?
  expect "post refuses $option: the verdict is the developer's" test "$status" -eq 1 -a "$(posts)" -eq 0 \
    -a -n "$(grep -F "approving a PR or requesting changes is the developer's alone" <<< "$output")"
done
jq '.event = "REQUEST_CHANGES"' "$TMP/comments.json" > "$TMP/verdict.json"
output="$(review post 7 --comments "$TMP/verdict.json")"
status=$?
expect "and a file that asks for another event than COMMENT" test "$status" -eq 1 -a "$(posts)" -eq 0 \
  -a -n "$(grep -F "approving a PR or requesting changes is the developer's alone" <<< "$output")"
echo '{"body": " ", "comments": []}' > "$TMP/empty.json"
output="$(review post 7 --comments "$TMP/empty.json")"
status=$?
expect "A file with no comment and no text posts nothing" test "$status" -eq 1 -a "$(posts)" -eq 0 \
  -a -n "$(grep -F "nothing to post" <<< "$output")"
jq '.comments[1].line = 0 | del(.comments[0].path)' "$TMP/comments.json" > "$TMP/malformed.json"
output="$(review post 7 --comments "$TMP/malformed.json")"
status=$?
expect "A comment without its path, or with no line, is named by its place, and nothing is posted" test "$status" -eq 1 \
  -a "$(posts)" -eq 0 -a -n "$(grep -F "Comment 1 needs a path" <<< "$output")" \
  -a -n "$(grep -F "Comment 2 needs a path" <<< "$output")"
jq '.comments[0].body += " Generated with a model." | .body = "Claude found two things."' "$TMP/comments.json" \
  > "$TMP/attributed.json"
output="$(review post 7 --comments "$TMP/attributed.json")"
status=$?
expect "A text that matches one of pr.attribution's patterns posts nothing, naming the comment and the match" \
  test "$status" -eq 1 -a "$(posts)" -eq 0 \
  -a -n "$(grep -F "The comment on Summit/PaceView.swift:5 matches the attribution pattern \"generated with\": \"Generated with\"" <<< "$output")" \
  -a -n "$(grep -F "The review's text matches the attribution pattern" <<< "$output")"
output="$(review post 12 --comments "$TMP/comments.json")"
status=$?
expect "A PR with no worktree is sent to start" test "$status" -eq 1 -a "$(posts)" -eq 0 \
  -a -n "$(grep -F "make it with peer-review.sh start 12" <<< "$output")"
touch "$TMP/fake/post-fails"
output="$(review post 7 --comments "$TMP/comments.json")"
status=$?
expect "A review GitHub refuses says so with gh's own words, and keeps no record" test "$status" -eq 1 \
  -a -n "$(grep -F "GitHub didn't take the review" <<< "$output")" -a -n "$(grep -F "HTTP 422" <<< "$output")" \
  -a ! -e "$MAIN/.dev/peer-reviews/7/1.json" -a -z "$(ls "$MAIN/.dev/peer-reviews/7" 2> /dev/null)"
rm "$TMP/fake/post-fails" "$TMP/gh.log"

output="$(REVIEW_FROM="$PR7" review post 7 --comments "$TMP/comments.json")"
status=$?
expect "post sends the comments as one review, to the PR's reviews" test "$status" -eq 0 -a "$(posts)" -eq 1 \
  -a -n "$(grep -F "api --method POST repos/{owner}/{repo}/pulls/7/reviews --input" "$TMP/gh.log")" \
  -a -n "$(grep -F "Posted 2 comment(s) on PR #7 as one review" <<< "$output")" \
  -a -n "$(grep -F "https://github.com/example/summit-ios/pull/7#pullrequestreview-1" <<< "$output")"
expect "with the COMMENT event, on the commit the worktree is at, each comment on its file, line and side" test \
  "$(jq -r '[.event, .commit_id, .body] | join("|")' "$TMP/posted.json")" = "COMMENT|$HEAD7|Two small things, otherwise it reads well." \
  -a "$(jq -c '.comments | map([.path, .line, .side])' "$TMP/posted.json")" = '[["Summit/PaceView.swift",5,"RIGHT"],["Summit/Hike.swift",1,"LEFT"]]'
RECORD="$MAIN/.dev/peer-reviews/7/1.json"
expect "It keeps what it posted in the main checkout's .dev/, with its commit, where git tracks nothing of it" test \
  "$(jq -r '[.commit, .url, (.comments | length | tostring), .comments[0].body] | join("|")' "$RECORD" 2> /dev/null)" \
  = "$HEAD7|https://github.com/example/summit-ios/pull/7#pullrequestreview-1|2|Should this go through the strings file?" \
  -a -n "$(jq -r .posted "$RECORD" 2> /dev/null | grep -E '^20[0-9-]+T[0-9:]+Z$')" \
  -a "$(ls "$MAIN/.dev/peer-reviews/7")" = "1.json" -a -z "$(git -C "$MAIN" status --porcelain)" \
  -a -z "$(git -C "$PR7" status --porcelain)"

# A recheck: the peer pushes again, and start brings the worktree to the new head and names the commits since
echo "// Paced" >> "$PEER/Summit/PaceView.swift"
commit "$PEER" "Read the pace from the strings file"
pull 7 feat/pace-view
NEXT7="$(git -C "$PEER" rev-parse HEAD)"
: > "$TMP/calls.log"
output="$(review start 7)"
status=$?
expect "After a push, start brings the worktree to the PR's new head, and sets it up again" test "$status" -eq 0 \
  -a "$(git -C "$PR7" rev-parse HEAD)" = "$NEXT7" -a -z "$(git -C "$PR7" branch --show-current)" \
  -a "$(cat "$TMP/calls.log")" = "install in $PR7
generate in $PR7"
expect "and tells the recheck the review posted, by its record, and the commits pushed since" test \
  -n "$(grep -F "A review of 2 comment(s) was posted on ${HEAD7:0:7}: $RECORD" <<< "$output")" \
  -a -n "$(grep -F "1 commit(s) were pushed since: git diff ${HEAD7:0:7} HEAD" <<< "$output")" \
  -a -n "$(grep -F "${NEXT7:0:7} Read the pace from the strings file" <<< "$output")"
echo '{"comments": [{"path": "Summit/PaceView.swift", "line": 8, "body": "Thanks, that reads better."}]}' \
  > "$TMP/second.json"
output="$(review post 7 --comments "$TMP/second.json")"
status=$?
expect "A second review is kept beside the first, on the commit it was posted on" test "$status" -eq 0 \
  -a "$(jq -r .commit "$MAIN/.dev/peer-reviews/7/2.json" 2> /dev/null)" = "$NEXT7" \
  -a "$(jq -r .commit "$RECORD")" = "$HEAD7"
output="$(review start 7)"
status=$?
expect "start reads the last review posted, and says when no commit was pushed since" test "$status" -eq 0 \
  -a -n "$(grep -F "A review of 1 comment(s) was posted on ${NEXT7:0:7}: $MAIN/.dev/peer-reviews/7/2.json" <<< "$output")" \
  -a -n "$(grep -F "No commit was pushed since" <<< "$output")"
# A branch the peer rewrote no longer holds the commit the review was posted on
git -C "$PEER" reset --quiet --hard main
echo "struct PaceView {}" > "$PEER/Summit/PaceView.swift"
commit "$PEER" "Show the pace, again"
pull 7 feat/pace-view
output="$(review start 7)"
status=$?
expect "A branch rewritten since the review is read whole again" test "$status" -eq 0 \
  -a "$(git -C "$PR7" rev-parse HEAD)" = "$(git -C "$PEER" rev-parse HEAD)" \
  -a -n "$(grep -F "Its branch was rewritten since, and ${NEXT7:0:7} is no longer in it" <<< "$output")"

# What the session left changed in the worktree, against its rule, stops the move to the new head
echo "struct PaceView { let pace = 0 }" > "$PEER/Summit/PaceView.swift"
commit "$PEER" "Keep the pace"
pull 7 feat/pace-view
echo "// The session's edit" > "$PR7/Summit/PaceView.swift"
BEFORE="$(git -C "$PR7" rev-parse HEAD)"
output="$(review start 7)"
status=$?
expect "A worktree with a change of the session's stays where it is, and start says to put it back" test "$status" -eq 1 \
  -a "$(git -C "$PR7" rev-parse HEAD)" = "$BEFORE" -a -n "$(grep -F "a peer's review changes nothing there" <<< "$output")"

output="$(review --help)"
status=$?
expect "--help prints the usage of both commands" test "$status" -eq 0 \
  -a -n "$(grep -F "Usage: peer-review.sh start <PR>" <<< "$output")" \
  -a -n "$(grep -F "peer-review.sh post <PR> --comments <file>" <<< "$output")"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All peer-review.sh tests passed"
