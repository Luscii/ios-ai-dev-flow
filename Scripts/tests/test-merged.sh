#!/bin/bash
# Regression tests for merged.sh: what follows the developer's merge of a task's PR, checked before anything changes
#
# Usage: ./Scripts/tests/test-merged.sh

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
# The tool the stand-ins' copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# Stand-ins for the reviewers' CLIs, which a ticket's start checks this computer can run, and no agent's own shell.
# codex is the reviewer review.sh runs, answering as codex does: its thread on stdout, and $TMP/answer.json in its -o
# file
mkdir -p "$TMP/agents"
cat > "$TMP/agents/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo '{"answer": "OK"}' > "\$2"; shift; done
  exit 0
fi
if [[ " \$* " == *" mcp list "* ]]; then echo '[]'; exit 0; fi
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && answer_file="\$2"; shift; done
echo '{"type":"thread.started","thread_id":"thread-7"}'
cat "$TMP/answer.json" > "\$answer_file"
EOF
cat > "$TMP/agents/claude" <<'CLAUDE'
#!/bin/bash
# The one word a start asks the reviewer for, in Claude's envelope, on the model asked for
[[ " $* " == *" Answer with the one word OK. "* ]] || exit 0
while [ "$#" -gt 0 ]; do [ "$1" != "--model" ] || model="$2"; shift; done
echo "{\"type\": \"result\", \"is_error\": false, \"structured_output\": {\"answer\": \"OK\"}, \"modelUsage\": {\"$model\": {}}}"
CLAUDE
# The pin cases evaluate a real manifest with the real swift, off the Mac's own SwiftPM cache
REAL_SWIFT="$(command -v swift)"
mkdir -p "$TMP/swiftpm"
cat > "$TMP/agents/swift" <<EOF
#!/bin/bash
[ "\$1 \$2" = "package dump-package" ] && TMPDIR="$TMP/swiftpm" exec "$REAL_SWIFT" package --manifest-cache none "\${@:2}"
exec "$REAL_SWIFT" "\$@"
EOF
chmod +x "$TMP/agents/codex" "$TMP/agents/claude" "$TMP/agents/swift"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID
# The merge's date is the developer's own day (MergedTests has the zones): the cases expect the stand-in gh's, in UTC
export TZ=UTC
# Every start runs as Claude Code runs a session of its model
export CLAUDECODE=1
mkdir -p "$TMP/bin" "$TMP/fake" "$TMP/after"

# Stand-ins on the PATH. gh answers pr view --json with $TMP/fake/pr-<number>.json, through its --jq filter when
# given one, and without it fails as gh does for a PR it can't find, keeping a body it is given in $TMP/fake/body.md and running $TMP/fake/during-view first, what a case
# does while GitHub answers; publish's pr create with the URL in
# $TMP/fake/created. xcrun answers mcp-server status with $TMP/fake/status.json, and without it fails as xcrun
# does for a utility an older Xcode lacks.
cat > "$TMP/bin/gh" <<STUB
#!/bin/bash
for ((i = 1; i < \$#; i++)); do
  body=\$((i + 1))
  [ "\${!i}" != "--body-file" ] || cp "\${!body}" "$TMP/fake/body.md"
done
case "\$1 \$2" in
  "pr create") cat "$TMP/fake/created"; exit 0 ;;
esac
[ ! -e "$TMP/fake/during-view" ] || bash "$TMP/fake/during-view" > /dev/null 2>&1
if [ ! -e "$TMP/fake/pr-\$3.json" ]; then
  echo "GraphQL: Could not resolve to a PullRequest with the number of \$3. (repository.pullRequest)" >&2
  exit 1
fi
if [ "\${6:-}" = "--jq" ]; then
  jq -r "\$7" "$TMP/fake/pr-\$3.json"
else
  cat "$TMP/fake/pr-\$3.json"
fi
STUB
cat > "$TMP/bin/xcrun" <<STUB
#!/bin/bash
if [ ! -e "$TMP/fake/status.json" ]; then
  echo "xcrun: error: unable to find utility \"mcp-server\", not a developer tool or in PATH" >&2
  exit 72
fi
cat "$TMP/fake/status.json"
STUB
# The project's after-merge step: it keeps the task's state as S10 left it, logs where it ran, and fails on demand
cat > "$TMP/after-merge" <<STUB
cp .dev/tasks/*.json "$TMP/after/"
echo "after-merge in \$(pwd -P)" >> "$TMP/after/calls.log"
[ ! -e "$TMP/fake/during-step" ] || bash "$TMP/during-step"
[ ! -e "$TMP/fake/step.sh" ] || bash "$TMP/fake/step.sh"
[ ! -e "$TMP/fake/fail-after-merge" ]
STUB
# What a case does while the step runs, as a session goes on meanwhile: a note, and a call the agents' hook denies in
# the worktree
cat > "$TMP/during-step" <<'STUB'
./Scripts/task.sh note "Noted while after-merge ran" > /dev/null
python3 -I -c 'import json, os; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
  "session_id": "s1", "cwd": os.getcwd(), "tool_input": {"command": "git push --no-verify"}}))' \
  | "$DEV_FLOW_TOOL" pre-tool-use 2> /dev/null
exit 0
STUB
chmod +x "$TMP/bin/gh" "$TMP/bin/xcrun"
export PATH="$TMP/bin:$PATH"

# A stand-in project's main checkout with its scripts committed and a bare origin. Its .dev/ and .mcp.json are
# files git ignores here, so each worktree gets its own config, and the agents' config doesn't dirty it. Its
# .dev/.env sets the vault, which every worktree reads there, until a case says otherwise
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/flow.sh" "$SCRIPTS/task.sh" "$SCRIPTS/merged.sh" "$SCRIPTS/pr-size.sh" "$SCRIPTS/review.sh" \
  "$SCRIPTS/publish.sh" "$MAIN/Scripts/"
# Its install.sh stands in for the framework's: it logs where it ran, and on which commit
cat > "$MAIN/Scripts/install.sh" <<STUB
#!/bin/bash
echo "install in \$(pwd -P) at \$(git rev-parse HEAD)" >> "$TMP/installs.log"
STUB
chmod +x "$MAIN/Scripts/install.sh"
mkdir -p "$MAIN/.github" && cp "$SCRIPTS/../Templates/pull_request_template.md" "$MAIN/.github/"
printf '.dev/\n.mcp.json\nPackage.resolved\n.build/\n' > "$MAIN/.gitignore"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Summit"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin main
mkdir -p "$MAIN/.dev" && echo "DEV_FLOW_VAULT=$TMP/vault/summit" > "$MAIN/.dev/.env"
jq --arg after "$TMP/after-merge" '.sync = []
  | .steps.check = [{name: "build", command: "true"}] | .steps["after-merge"] = "bash \($after)"' \
  "$SCRIPTS/tests/config.json" > "$TMP/config.json"
echo '{"summary": "The candidate", "code": {"summary": "The code", "findings": []},
  "ui": {"summary": "The UI", "findings": []}, "earlier": [], "questions": []}' > "$TMP/answer.json"
# The reviewers' context for a chore, which has no ticket
printf '# Splits\n\nA chore with no ticket.\n' > "$TMP/chore.md"

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# expect <name> <condition>: passes when the condition, a command line, holds, and shows the last output otherwise
expect() {
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "exit $status
$output"
  fi
}

says() {
  grep -qF -- "$1" <<< "$output"
}

# The vault's stand-in: the backlog the config's vault names, and two tickets' notes with their estimates
ticket() {
  {
    printf '%s\n' "---" "date: 2026-11-03" "tags: [summit, issue]" "type: task" "status: ready-for-agent"
    [ -z "${2:-}" ] || echo "estimate: $2"
    printf '%s\n' "source-project: summit" "---" "" "# Hike splits" "" "## What to build" "" "The splits." "" "## Comments"
  } > "$TMP/vault/summit/issues/$1.md"
}
vault() {
  rm -rf "$TMP/vault" && mkdir -p "$TMP/vault/summit/issues"
  printf '%s\n' "# Summit Tasks" "" "## Tasks" "" \
    "- [x] Feature: Hike list [[hike-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01" \
    "- [ ] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01" \
    "- [ ] Feature: Splits export [[hike-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01" \
    > "$TMP/vault/summit/summit-tasks.md"
  ticket hike-splits-01-screen 250
  ticket hike-splits-02-export 200
}
BACKLOG="$TMP/vault/summit/summit-tasks.md"

# clean: no worktree or branch left by the case before, a fresh vault, and no stand-in answers
clean() {
  local worktree branch
  for worktree in "$MAIN/.worktrees"/*; do
    [ ! -d "$worktree" ] || git -C "$MAIN" worktree remove --force --force "$worktree"
  done
  git -C "$MAIN" worktree prune
  for branch in $(git -C "$MAIN" for-each-ref --format='%(refname:short)' refs/heads/feat/); do
    git -C "$MAIN" branch --quiet -D "$branch"
  done
  rm -rf "$TMP/fake" "$TMP/after" "$TMP/installs.log" && mkdir -p "$TMP/fake" "$TMP/after"
  vault
}

# resolved <version> <revision>: a resolve's pin of dev-flow-work, as SwiftPM writes Package.resolved
resolved() {
  jq -n --arg version "$1" --arg revision "$2" '{pins: [{identity: "dev-flow-work", state: {$revision, $version}}]}'
}

# pin <checkout> <version>: the thin package's manifest there, pinned to that version, with the main checkout as
# install left it on 1.0.0: the framework's checkout, .dev/framework linked to it, and the resolve's pin of its
# commit, all of which git ignores as a project's does
pin() {
  local checkout="$MAIN/Scripts/Tool/.build/checkouts/dev-flow-work"
  mkdir -p "$1/Scripts/Tool"
  printf '// swift-tools-version: 6.0\nimport PackageDescription\n\nlet package = Package(\n  name: "Tool",\n  dependencies: [.package(url: "https://example.com/dev-flow-work", exact: "%s")]\n)\n' \
    "$2" > "$1/Scripts/Tool/Package.swift"
  if [ ! -d "$checkout" ]; then
    git init --quiet "$checkout"
    git -C "$checkout" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "1.0.0"
  fi
  ln -sfn "$checkout" "$MAIN/.dev/framework"
  resolved 1.0.0 "$(git -C "$checkout" rev-parse HEAD)" > "$MAIN/Scripts/Tool/Package.resolved"
}

# bump <version>: the PR's commit that changes the thin package's pin, as a bump to that version does
bump() {
  pin "$WT" "$1"
  git -C "$WT" add -A
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Move to $1"
}

# unbump: origin's main and the main checkout's without the thin package again, so the next worktree, with no
# framework linked, isn't refused its checks as a project install never set up
unbump() {
  git -C "$MAIN" checkout --quiet -B main origin/main
  git -C "$MAIN" rm --quiet -r Scripts/Tool
  git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "No thin package"
  git -C "$MAIN" push --quiet origin main
  rm -rf "$MAIN/Scripts/Tool" "$MAIN/.dev/framework"
}

# run <script> <args...>: one of the worktree's scripts, which a case's setup needs to pass
run() {
  (cd "$WT" && "./Scripts/$1" "${@:2}" > "$TMP/setup.out" 2>&1) || {
    echo "Setup failed: $*"
    cat "$TMP/setup.out"
    exit 1
  }
}

# t <args...>: the worktree's task.sh
t() {
  run task.sh "$@"
}

# start: the worktree's task, a chore's through flow.sh start
start() {
  run flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/chore.md"
}

# ready <slug> [note] [number]: a ticket's worktree on feat/<slug>, fresh from origin/main as wt new makes it, its
# task started on the note ("" for none) and taken to the developer's review: a counted change and its test, files of their
# own in each case so a slug used again still changes something, the checks, the candidate, review.sh's review, the
# final gate, and PR <number> opened by publish.sh. CONFIG_FILE is the config it starts with, and SIZE is pr-size's
# count of its head.
CHANGES=0
ready() {
  SLUG="$1"
  WT="$MAIN/.worktrees/$1"
  NUMBER="${3:-151}"
  git -C "$MAIN" fetch --quiet origin main
  git -C "$MAIN" worktree add --quiet -b "feat/$1" "$WT" origin/main
  mkdir -p "$WT/.dev" "$WT/Summit" "$WT/SummitTests"
  cp "${CONFIG_FILE:-$TMP/config.json}" "$WT/.dev/config.json"
  start
  local note="${2-hike-splits-01-screen}" context="$TMP/chore.md" ticket="None" size
  [ -z "$note" ] || { context="$TMP/vault/summit/issues/$note.md" && ticket="[[$note]]"; }
  jq --arg note "${note:+$TMP/vault/summit/issues/$note.md}" '.ticket = $note' "$(state_file)" > "$TMP/state.json"
  mv "$TMP/state.json" "$(state_file)"
  t classify routine --reason "Splits on an established screen"
  CHANGES=$((CHANGES + 1))
  printf 'struct HikeSplits {\n  let legs: [Int]\n}\n' > "$WT/Summit/$1-$CHANGES.swift"
  echo "// The splits' tests" > "$WT/SummitTests/$1-${CHANGES}Tests.swift"
  git -C "$WT" add -A
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Splits of $1"
  t stage S4 active
  t stage S4 completed
  t stage S5 active
  t check
  t stage S5 completed
  t stage S6 active
  t candidate --no-ui --reason "Only the model changed"
  t stage S7 active
  run review.sh code --context "$context"
  t stage S7 completed
  t stage S8 active
  t stage S8 completed
  size="$(cd "$WT" && ./Scripts/pr-size.sh 2>&1 | grep -oE '[0-9]+ / [0-9]+' | head -n 1)"
  printf '## Ticket\n\n%s\n\n## Why\n\nThe splits\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines\n\n## How to verify\n\nThe suites.\n' \
    "$ticket" "$size" > "$TMP/body.md"
  # The PR GitHub opens, open at the branch's head
  answer OPEN "" "$(git -C "$WT" rev-parse HEAD)"
  echo "https://github.com/summit/summit-ios/pull/$NUMBER" > "$TMP/fake/created"
  run publish.sh --title "Hike splits" --body "$TMP/body.md"
  t stage S9 active
  SIZE="${size%% *}"
}

state_file() {
  echo "$WT/.dev/tasks/feat-$SLUG.json"
}

stage() {
  jq -r --arg id "$1" '.stages[] | select(.id == $id) | .status' "$(state_file)"
}

# answer <state> [merge commit] [head]: what gh says of the PR
answer() {
  jq -n --arg state "$1" --arg merge "${2:-}" --arg head "${3:-}" '{state: $state,
    mergeCommit: (if $merge == "" then null else {oid: $merge} end),
    mergedAt: (if $state == "MERGED" then "2026-11-04T12:00:00Z" else null end), headRefOid: $head}' \
    > "$TMP/fake/pr-$NUMBER.json"
}

# merge [squash|rebase] [head]: the PR merged on origin's main as GitHub merges it, with a merge commit, squashed, or
# rebased, a copy of each of its commits, and gh saying so. Its head is the branch's, or the one given, which GitHub
# keeps as refs/pull/<number>/head
merge() {
  local head
  head="${2:-$(git -C "$WT" rev-parse HEAD)}"
  git -C "$MAIN" push --quiet origin "+$head:refs/pull/$NUMBER/head"
  git -C "$MAIN" fetch --quiet origin main
  git -C "$MAIN" merge --quiet --ff-only origin/main
  if [ "${1:-}" = squash ]; then
    git -C "$MAIN" merge --quiet --squash "$head" > /dev/null
    git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Splits of $SLUG (#$NUMBER)"
  elif [ "${1:-}" = rebase ]; then
    for commit in $(git -C "$MAIN" rev-list --reverse "$(git -C "$MAIN" merge-base HEAD "$head")..$head"); do
      git -C "$MAIN" -c user.name=Test -c user.email=test@example.com cherry-pick "$commit" > /dev/null
    done
  else
    git -C "$MAIN" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff \
      -m "Merge pull request #$NUMBER from summit/feat/$SLUG" "$head"
  fi
  git -C "$MAIN" push --quiet origin main
  MERGE="$(git -C "$MAIN" rev-parse HEAD)"
  answer MERGED "$MERGE" "$head"
}

# xcode [workspace]...: Xcode's MCP server running with those workspaces open, as Xcode 27.2's WorkspaceStatus
# encodes them, and the project's agents given its server
xcode() {
  echo '{"mcpServers": {"xcode": {"command": "xcrun", "args": ["mcpbridge"]}}}' > "$WT/.mcp.json"
  jq -n --arg main "$MAIN" '{openWorkspaces: [$ARGS.positional[] | {displayName: "Summit", path: .,
    activeSchemeName: "Summit Dev"}], permission: {enabled: true, permittedFolders: [{id: "1", subtreeRoot: $main}]},
    running: true}' --args "$@" > "$TMP/fake/status.json"
}

merged() {
  (cd "${1:-$WT}" && ./Scripts/merged.sh 2>&1)
}

# snapshot, untouched: the vault's files, the backlog when there is one, as the last snapshot saw them
snapshot() {
  cat "$BACKLOG" "$TMP/vault/summit/issues/"*.md > "$TMP/vault.before" 2> /dev/null
}

untouched() {
  { cat "$BACKLOG" "$TMP/vault/summit/issues/"*.md 2> /dev/null || true; } | cmp -s - "$TMP/vault.before"
}

# unchanged: nothing recorded: S10 still pending, the vault untouched, and the worktree and its branch there
unchanged() {
  [ "$(stage S10)" = "pending" ] && untouched && [ -d "$WT" ] \
    && git -C "$MAIN" rev-parse --verify --quiet "refs/heads/feat/$SLUG" > /dev/null
}

# gone: the worktree and its branch removed from the main checkout
gone() {
  [ ! -e "$WT" ] && ! git -C "$MAIN" rev-parse --verify --quiet "refs/heads/feat/$SLUG" > /dev/null \
    && ! git -C "$MAIN" worktree list | grep -qF "$WT"
}

# ticked <note>: its task line ticked, with one stamp, the merge's date, at its end
ticked() {
  local line
  line="$(grep -F "[[$1" "$BACKLOG")"
  [[ "$line" == "- [x] "*" ✅ 2026-11-04" ]] && [ "$(grep -o '✅' <<< "$line" | wc -l | tr -d ' ')" = "1" ]
}

# done_with <note> <comment>: the note's status done, and the comment its Comments' one merge
done_with() {
  local file="$TMP/vault/summit/issues/$1.md"
  grep -qx "status: done" "$file" && ! grep -q "ready-for-agent" "$file" && grep -qxF -- "$2" "$file" \
    && [ "$(grep -c '^### 2026-11-04 — Merged$' "$file")" = "1" ]
}

# The refusals, on one worktree: a refusal changes nothing, so each case starts where the one before left it
clean
ready hike-splits
snapshot

for argument in 151 --dry-run; do
  output="$(cd "$WT" && ./Scripts/merged.sh "$argument" 2>&1)"
  status=$?
  expect "merged.sh given $argument, which it doesn't take, refuses it by name, exit 1, with nothing changed" \
    '[ "$status" -eq 1 ] && says "Unknown $([ "$argument" = 151 ] && echo argument || echo option): $argument" && unchanged'
done
cp "$(state_file)" "$TMP/saved.json"
jq 'del(.pr)' "$TMP/saved.json" > "$(state_file)"
output="$(merged)"
status=$?
expect "A task with no PR has no merge to record" '[ "$status" -eq 1 ] && says "This task has no PR" && unchanged'
cp "$TMP/saved.json" "$(state_file)"

answer OPEN
output="$(merged)"
status=$?
expect "A PR GitHub shows open waits on the developer, exit 2, with nothing changed" \
  '[ "$status" -eq 2 ] && says "merged on GitHub (OPEN): run merged.sh once the developer merges it" && unchanged'
rm "$TMP/fake/pr-151.json"
output="$(merged)"
status=$?
expect "A PR whose state gh couldn't read is a failure, exit 1, with gh's own error, not a PR the developer hasn't merged" \
  '[ "$status" -eq 1 ] && says "PR #151'"'"'s state couldn'"'"'t be read from GitHub (GraphQL: Could not resolve to a PullRequest with the number of 151" \
    && says "run merged.sh again once gh answers" && ! says "merged on GitHub" && unchanged'

# A merge commit that isn't on origin/main, as a stale fetch or another PR's answer gives
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff -m "Merged here only" \
  feat/hike-splits
answer MERGED "$(git -C "$MAIN" rev-parse HEAD)" "$(git -C "$WT" rev-parse HEAD)"
output="$(merged)"
status=$?
expect "A merge commit missing from origin/main is refused" \
  '[ "$status" -eq 1 ] && says "on origin/main as fetched now: run merged.sh again once it fetches" && unchanged'
git -C "$MAIN" checkout --quiet -B main origin/main

# From here on the PR is merged on origin's main, as GitHub merges it
merge
cp "$TMP/fake/pr-151.json" "$TMP/merged-answer.json"

echo "// One more" >> "$WT/Summit/hike-splits-$CHANGES.swift"
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "After the PR"
output="$(merged)"
status=$?
expect "A commit after the PR's head is in no PR, so the branch is kept" \
  '[ "$status" -eq 1 ] && says "doesn'"'"'t hold: they'"'"'re in no PR" && says "Ask the developer what becomes of them" && unchanged'
git -C "$TMP/origin.git" update-ref -d refs/pull/151/head
output="$(merged)"
status=$?
expect "A head that can't be fetched to compare is refused" \
  '[ "$status" -eq 1 ] && says "couldn'"'"'t be fetched to compare them (pull/151/head)" && unchanged'
git -C "$WT" checkout --quiet -B feat/hike-splits HEAD~1
git -C "$MAIN" push --quiet origin "$(git -C "$WT" rev-parse HEAD):refs/pull/151/head"

echo "// A draft" > "$WT/Summit/Draft.swift"
output="$(merged)"
status=$?
expect "A change no commit holds is named, since removing the worktree would lose it" \
  '[ "$status" -eq 1 ] && says "which removing it would lose: ?? Summit/Draft.swift" && unchanged'
rm "$WT/Summit/Draft.swift"

cp "$BACKLOG" "$TMP/backlog.saved"
grep -v "hike-splits-01-screen" "$TMP/backlog.saved" > "$BACKLOG"
snapshot
output="$(merged)"
status=$?
expect "A backlog without the ticket's task line is refused" \
  '[ "$status" -eq 1 ] && says "has [[hike-splits-01-screen]] as its first link, so the ticket can" && unchanged'
rm "$BACKLOG"
snapshot
output="$(merged)"
status=$?
expect "A backlog that can't be read is refused as such" \
  '[ "$status" -eq 1 ] && says "backlog can" && says "be read: $BACKLOG" && [ ! -e "$BACKLOG" ] && unchanged'
cp "$TMP/backlog.saved" "$BACKLOG"
snapshot

mv "$MAIN/.dev/.env" "$TMP/env.saved"
output="$(merged)"
status=$?
expect "A clone without its vault file is refused, naming the line to write in the main checkout's" '[ "$status" -eq 1 ] \
  && says "No vault is set for this clone: write DEV_FLOW_VAULT=<the folder of the project'"'"'s notes, from / or ~/> in $MAIN/.dev/.env, which git ignores" \
  && unchanged'
echo "DEV_FLOW_VAULT=$TMP/vault/summit" > "$WT/.dev/.env"
output="$(export DEV_FLOW_VAULT="$TMP/vault"; merged)"
status=$?
expect "Nor does the worktree's own file, or 1.6.0's DEV_FLOW_VAULT, stand in for it" \
  '[ "$status" -eq 1 ] && says "No vault is set for this clone" && unchanged'
rm "$WT/.dev/.env"
mv "$TMP/env.saved" "$MAIN/.dev/.env"
cp "$TMP/config.json" "$WT/.dev/config.json"

xcode "$WT/Summit.xcworkspace"
output="$(merged)"
status=$?
expect "Xcode with the worktree's workspace open is refused, naming XcodeCloseWorkspace" \
  '[ "$status" -eq 1 ] && says "Xcode has $WT/Summit.xcworkspace open, the worktree" \
    && says "close it with XcodeCloseWorkspace, then run merged.sh again" && unchanged'

answer OPEN
echo "// A draft" > "$WT/Summit/Draft.swift"
output="$(merged)"
status=$?
expect "Every problem is named at once" '[ "$status" -eq 2 ] && says "Nothing was recorded:" \
  && says "merged on GitHub (OPEN)" && says "?? Summit/Draft.swift" && says "Xcode has $WT/Summit.xcworkspace open" \
  && unchanged'
rm "$WT/Summit/Draft.swift"
cp "$TMP/merged-answer.json" "$TMP/fake/pr-151.json"

# The whole sequence on a merge commit, with another checkout's workspace open in Xcode, and a note of the run
xcode "$MAIN/Summit.xcworkspace"
run task.sh note "The splits suite needed a second run"
output="$(merged)"
status=$?
expect "The merge is recorded, completing the developer's review, and after-merge runs in the worktree" \
  '[ "$status" -eq 0 ] && says "PR #151 was merged with a merge commit, not squashed as the flow merges: its merge is recorded all the same. The repository'"'"'s GitHub settings allow it: ./Scripts/doctor.sh names the ones to change, with the command that changes them" \
    && [ "$(jq -r "[.stages[] | select(.id == \"S9\" or .id == \"S10\") | .status] | join(\" \")" \
    "$TMP/after/feat-hike-splits.json")" = "completed completed" ] && grep -qxF "after-merge in $WT" "$TMP/after/calls.log"'
expect "The ticket's task line is ticked with the merge's date, and no other line changes" \
  'grep -qxF -- "- [x] Feature: Hike splits [[hike-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04" "$BACKLOG" \
    && grep -qxF -- "- [x] Feature: Hike list [[hike-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01" "$BACKLOG" \
    && grep -qxF -- "- [ ] Feature: Splits export [[hike-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01" "$BACKLOG"'
comment="PR #151, merged as \`${MERGE:0:7}\`: $SIZE counted lines against the estimate of 250."
expect "The note is done, with the PR's counted size against its estimate, the count pr-size gave" \
  '[ "$SIZE" = "4" ] && done_with hike-splits-01-screen "$comment"'
block="The run's review: not reviewed. Its notes and anomalies:"
NOTE="$TMP/vault/summit/issues/hike-splits-01-screen.md"
expect "The run's notes are printed, and kept after the comment under not reviewed, since the worktree goes" \
  'says "Note at S9: The splits suite needed a second run" && grep -qxF "$block" "$NOTE" \
    && grep -qE "^- [0-9T:-]+Z · Note at S9: The splits suite needed a second run$" "$NOTE"'
expect "The worktree and its branch are removed, and the reminder to run /compact comes last" \
  'gone && says "its ticket is done, and its worktree and branch are removed" \
    && [ "$(tail -n 1 <<< "$output")" = "End your reply by asking the developer to run /compact, so the next ticket starts from a short context." ]'

# A note saved with CRLF line endings reads as one saved with LF, its status, estimate, title and Comments heading,
# and keeps its own line endings
clean
NOTE="$TMP/vault/summit/issues/hike-splits-01-screen.md"
sed -i '' $'s/$/\r/' "$NOTE"
ready hike-crlf hike-splits-01-screen 170
merge
output="$(merged)"
status=$?
status_line="$(grep '^status:' "$NOTE" | tr -d '\r')"
crlf_lines="$(grep -c $'\r$' "$NOTE")"
expect "A CRLF note is marked done, with its estimate, under its one Comments heading, keeping its line endings" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && [ "$status_line" = "status: done" ] \
    && grep -qF "against the estimate of 250." "$NOTE" && [ "$(grep -c "^## Comments" "$NOTE")" = "1" ] \
    && [ "$crlf_lines" = "$(wc -l < "$NOTE" | tr -d " ")" ]'

# A note changed since the task last took it, as when the developer edits it and merges: the merge is recorded all
# the same, and the change is no anomaly of the run's
clean
ready hike-note hike-splits-01-screen 171
merge
jq '.ticketSha = "0000"' "$(state_file)" > "$TMP/state.json" && mv "$TMP/state.json" "$(state_file)"
output="$(merged)"
status=$?
expect "A ticket's note changed since the task took it refuses nothing, and isn't among the run's anomalies" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && ! says "note was found changed" \
    && ! grep -qF "note was found changed" "$NOTE"'

# A squash merge leaves the branch's own commits off main, and counts the same
clean
ready hike-squash hike-splits-01-screen 152
merge squash
printf '# The hook reads no variables\n' > "$TMP/vault/summit/issues/summit-41-hook-variables.md"
run task.sh run-review --logged "$TMP/vault/summit/issues/summit-41-hook-variables.md"
output="$(merged)"
status=$?
comment="PR #152, merged as \`${MERGE:0:7}\`: 4 counted lines against the estimate of 250."
expect "A squash merge counts the size pr-size gave at the PR's head, and its branch is deleted, as the flow merges" \
  '[ "$status" -eq 0 ] && done_with hike-splits-01-screen "$comment" && ticked hike-splits-01-screen && gone \
    && ! says "not squashed"'
logged="The run's review: logged [[summit-41-hook-variables]]."
expect "A reviewed run's comment gives the tickets its review logged, and no notes or anomalies" \
  'grep -qxF "$logged" "$NOTE" && ! grep -qF "Its notes and anomalies" "$NOTE"'

# A finding the developer accepted, right but not fixed here, holds nothing: the merge is recorded, and the comment
# names no ticket for it. left: an open High finding of the code's review, as review.sh records one. followup <note>:
# a ticket as the run's review writes it, the note and its task line
left() {
  jq '.findings = [{id: "F1", status: "open", severity: "High", part: "code", location: "Summit/Hike.swift:1",
    evidence: "The splits re-sort", expected: "They sort once", remedy: "Sort them on load", route: "implementation",
    decision: null, notes: [], attempts: 0}]' "$(state_file)" > "$TMP/state.json"
  mv "$TMP/state.json" "$(state_file)"
}
followup() {
  printf '# The splits re-sort\n' > "$TMP/vault/summit/issues/$1.md"
  echo "- [ ] Triage: The splits re-sort [[$1]] 🆔 $1" >> "$BACKLOG"
}
clean
ready hike-accepted hike-splits-01-screen 181
left
t decide F1 accept --reason "The sync ticket's"
merge
output="$(merged)"
status=$?
expect "A finding the developer accepted holds no merge, and a skipped review's comment names no ticket for it" \
  '[ "$status" -eq 0 ] && gone && ticked hike-splits-01-screen && grep -qxF "The run'"'"'s review: not reviewed." "$NOTE"'

# A whole run with both decisions. A design finding is accepted, and the task, returned to S1, is classified routine
# with it open. The code's review then finds a High routed to the design, which the developer accepts, a Medium the
# session fixes, and a Low nobody fixes. The PR's report and the checklist give each, the run's review lists them, and
# merged.sh links the tickets the review wrote
clean
SLUG=hike-whole
WT="$MAIN/.worktrees/$SLUG"
NUMBER=184
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b "feat/$SLUG" "$WT" origin/main
mkdir -p "$WT/.dev" "$WT/Summit" "$WT/SummitTests"
cp "$TMP/config.json" "$WT/.dev/config.json"
start
jq --arg note "$NOTE" '.ticket = $note' "$(state_file)" > "$TMP/state.json" && mv "$TMP/state.json" "$(state_file)"
t classify design --risk sync --reason "The splits sync"
printf '# Design\nThe splits sync.\n' > "$TMP/design.md"
t design "$TMP/design.md"
t stage S2 completed
t stage S3 active
cp "$TMP/answer.json" "$TMP/answer.saved"
echo '{"summary": "The design", "findings": [{"id": "", "severity": "Medium", "location": "design.md:1",
  "evidence": "The cache outlives the hike", "expected": "It ends with it", "remedy": "Empty it at the finish"}],
  "earlier": [], "questions": []}' > "$TMP/answer.json"
run review.sh architecture --context "$NOTE"
t decide F1 accept --reason "The cache's own ticket"
t back S1 --reason "The splits need no design after all"
t classify routine --reason "Splits on an established screen"
printf 'struct HikeSplits {\n  let legs: [Int]\n}\n' > "$WT/Summit/whole.swift"
echo "// The splits' tests" > "$WT/SummitTests/wholeTests.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Splits of the whole run"
# candidate: the commit through its checks to a candidate at S7
candidate() {
  t stage S4 completed
  t stage S5 active
  t check
  t stage S5 completed
  t stage S6 active
  t candidate --no-ui --reason "Only the model changed"
  t stage S7 active
}
# found <severity> [route] [id]: a code finding of the review's answer
found() {
  jq -nc --arg severity "$1" --arg route "${2:-implementation}" --arg id "${3:-}" '{id: $id, severity: $severity,
    location: "Summit/whole.swift:1", evidence: "The splits re-sort", expected: "They sort once",
    remedy: "Sort them on load", route: $route}'
}
t stage S4 active
candidate
echo "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The code\",
  \"findings\": [$(found High design), $(found Medium), $(found Low)]},
  \"ui\": {\"summary\": \"The UI\", \"findings\": []}, \"earlier\": [], \"questions\": []}" > "$TMP/answer.json"
(cd "$WT" && ./Scripts/review.sh code --context "$NOTE" > "$TMP/setup.out" 2>&1)
output="$(cd "$WT" && ./Scripts/task.sh back S4 --reason "Fix F3" 2>&1)"
status=$?
expect "A High routed to the design on a routine task stops for S1, naming the developer's decisions" \
  '[ "$status" -ne 0 ] && says "F2 change the design, so the fix starts from S1" \
    && says "Or the developer decides each: task.sh decide <id> <accept|reject> --reason <what they said>"'
t decide F2 accept --reason "The sync ticket's"
t back S4 --reason "Fix F3"
echo "// sorted on load" >> "$WT/Summit/whole.swift"
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Sort the splits on load"
candidate
echo "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The code\", \"findings\": [$(found Low "" F4)]},
  \"ui\": {\"summary\": \"The UI\", \"findings\": []}, \"questions\": [],
  \"earlier\": [{\"id\": \"F3\", \"status\": \"fixed\", \"note\": \"They sort on load\"},
    {\"id\": \"F2\", \"status\": \"remains\", \"note\": \"Accepted by the developer\"},
    {\"id\": \"F4\", \"status\": \"remains\", \"note\": \"Still there\"}]}" > "$TMP/answer.json"
run review.sh code --context "$NOTE" --coverage targeted --reason "Only the splits' sort changed"
cp "$TMP/answer.saved" "$TMP/answer.json"
expect "The fix went through S4 on a task still routine, and the accepted findings wait on nothing" \
  '[ "$(jq -r ".classification.design" "$(state_file)")" = "false" ] \
    && [ "$(jq -r "[.findings[] | \"\(.id) \(.status)\"] | join(\", \")" "$(state_file)")" = "F2 open, F3 fixed, F4 open" ]'
t stage S7 completed
t stage S8 active
t stage S8 completed
size="$(cd "$WT" && ./Scripts/pr-size.sh 2>&1 | grep -oE '[0-9]+ / [0-9]+' | head -n 1)"
printf '## Ticket\n\n[[hike-splits-01-screen]]\n\n## Why\n\nThe splits\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines\n\n## How to verify\n\nThe suites.\n' \
  "$size" > "$TMP/body.md"
answer OPEN "" "$(git -C "$WT" rev-parse HEAD)"
echo "https://github.com/summit/summit-ios/pull/$NUMBER" > "$TMP/fake/created"
run publish.sh --title "Hike splits" --body "$TMP/body.md"
t stage S9 active
accepted="Accepted by the developer"
where='`Summit/whole.swift:1`: The splits re-sort.'
expect "The PR's report gives each decision with what the developer said, and the Low as unfixed" \
  'grep -qxF -- "- F2 High, code, $where $accepted: The sync ticket'"'"'s." "$TMP/fake/body.md" \
    && grep -qxF -- "- F3 Medium, code, $where Fixed: They sort on load." "$TMP/fake/body.md" \
    && grep -qxF -- "- F4 Low, code, $where Unfixed: Sort them on load." "$TMP/fake/body.md" \
    && grep -qxF -- "- F1 Medium, design, \`design.md:1\`: The cache outlives the hike. $accepted: The cache'"'"'s own ticket." "$TMP/fake/body.md"'
output="$(cd "$WT" && ./Scripts/task.sh status 2>&1)"
expect "and so does the checklist" \
  'says "  F2 High code · Summit/whole.swift:1 · $accepted: The sync ticket'"'"'s" \
    && says "  F3 Medium code · Summit/whole.swift:1 · fixed" \
    && says "  F1 Medium design · design.md:1 · $accepted: The cache'"'"'s own ticket"'
merge
output="$(cd "$WT" && ./Scripts/task.sh run-review 2>&1)"
expect "run-review lists both accepted findings and the Low left, by id, to offer the developer" \
  'says "The findings the run leaves, each accepted one and each Low to offer the developer to log:" \
    && says "- F2 High code · Summit/whole.swift:1 · accepted by the developer: The sync ticket'"'"'s" \
    && says "- F1 Medium design · design.md:1 · accepted by the developer: The cache'"'"'s own ticket" \
    && says "- F4 Low code · Summit/whole.swift:1 · left unfixed: Sort them on load"'
followup summit-50-cache
followup summit-51-sync
followup summit-52-low
run task.sh run-review --logged "$TMP/vault/summit/issues/summit-50-cache.md" \
  --logged "$TMP/vault/summit/issues/summit-51-sync.md" --logged "$TMP/vault/summit/issues/summit-52-low.md"
output="$(merged)"
status=$?
expect "merged.sh records the run, and the done ticket links the tickets the review logged" \
  '[ "$status" -eq 0 ] && gone && ticked hike-splits-01-screen && grep -qxF "The run'"'"'s review: logged [[summit-50-cache]], [[summit-51-sync]], [[summit-52-low]]." "$NOTE"'

# A PR whose head the developer moved past the branch on GitHub holds every commit of the branch, which merged fetches
# to compare: the merge is recorded
clean
ready hike-ahead hike-splits-01-screen 156
D="$(git -C "$WT" -c user.name=Test -c user.email=test@example.com commit-tree -p HEAD -m "On GitHub" "HEAD^{tree}")"
merge "" "$D"
output="$(merged)"
status=$?
expect "A PR whose head the developer moved past the branch on GitHub is recorded" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && gone'

# A note without an estimate, and an Xcode status that can't be read
clean
ticket hike-splits-02-export
ready hike-export hike-splits-02-export 153
merge
echo '{"mcpServers": {"xcode": {"command": "xcrun", "args": ["mcpbridge"]}}}' > "$WT/.mcp.json"
output="$(merged)"
status=$?
comment="PR #153, merged as \`${MERGE:0:7}\`: 4 counted lines. The ticket gives no estimate (\`estimate:\` in its frontmatter)."
expect "A status that can't be read warns, and the merge goes on" \
  '[ "$status" -eq 0 ] && says "Close it with XcodeCloseWorkspace if it does." && gone'
expect "A note without an estimate gets the size alone, saying so" \
  'done_with hike-splits-02-export "$comment" && ticked hike-splits-02-export'

# A chore that started without a ticket leaves the vault alone
clean
ready chore-splits "" 154
merge
snapshot
output="$(merged)"
status=$?
expect "A task without a ticket marks nothing in the vault" \
  '[ "$status" -eq 0 ] && says "No ticket to mark done" && untouched && gone'

# A note and a denial while the after-merge step runs, which saves the state it loaded before the step: the run's log,
# which no save of the state writes over, keeps both for the ticket's note
clean
ready hike-step hike-splits-01-screen 157
merge
touch "$TMP/fake/during-step"
output="$(merged)"
status=$?
rm "$TMP/fake/during-step"
denied="· The agents' hook denied git push --no-verify at S10: "
expect "A note and a denial logged while the after-merge step runs are in the ticket's note" \
  '[ "$status" -eq 0 ] && gone && grep -qE "· Note at S10: Noted while after-merge ran$" "$NOTE" \
    && grep -qF "$denied" "$NOTE"'

# A step that fails stops there; the run after the fix redoes what's done without doing it twice
clean
ready hike-splits
merge
snapshot
touch "$TMP/fake/fail-after-merge"
output="$(merged)"
status=$?
expect "An after-merge that fails stops before the vault, with the merge recorded and the worktree kept" \
  '[ "$status" -eq 1 ] && says "after-merge at S10 exited with 1" && [ "$(stage S10)" = "completed" ] && untouched \
    && [ -d "$WT" ]'
rm "$TMP/fake/fail-after-merge"
output="$(merged)"
status=$?
expect "The run after it finishes" '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && gone'

# A merge with no after-merge step is recorded, and stops there, before the vault, naming the convention script: a
# task started before the start refused such a config, as its record is here once the step is taken out of it
clean
ready hike-splits
jq 'del(.config.steps["after-merge"])' "$(state_file)" > "$TMP/no-after-merge.json"
cp "$TMP/no-after-merge.json" "$(state_file)"
merge
snapshot
output="$(merged)"
status=$?
expect "A merge with no after-merge step is refused the step, and still recorded" '[ "$status" -eq 1 ] \
  && says "This task'"'"'s config has no after-merge step" && [ "$(stage S10)" = "completed" ] && untouched && [ -d "$WT" ]'

clean
ready hike-splits
merge
git -C "$MAIN" worktree lock "$WT"
output="$(merged)"
status=$?
expect "A worktree git won't remove stops the run, with the ticket done and the worktree kept" \
  '[ "$status" -eq 1 ] && says "once fixed, run merged.sh again" && ticked hike-splits-01-screen && [ -d "$WT" ]'
git -C "$MAIN" worktree unlock "$WT"
stopped="$(grep -F "The run's review:" "$NOTE")"
run task.sh note "The worktree was locked"
run task.sh run-review --nothing-to-log --reason "the record, with the lock noted"
ran="$(grep -c "after-merge in" "$TMP/after/calls.log")"
output="$(merged)"
status=$?
comment="PR #151, merged as \`${MERGE:0:7}\`: 4 counted lines against the estimate of 250."
expect "The run after it removes the worktree, with one stamp on the line and one comment on the note" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && done_with hike-splits-01-screen "$comment" && gone'
expect "and runs the after-merge step, which passed on the run before, no more" \
  '[ "$ran" = "1" ] && [ "$(grep -c "after-merge in" "$TMP/after/calls.log")" = "1" ]'
reviewed="The run's review: nothing to log: the record, with the lock noted."
expect "and writes the run's review again, as recorded since the run that stopped" \
  '[ "$stopped" = "The run'"'"'s review: not reviewed." ] && grep -qxF "$reviewed" "$NOTE" \
    && [ "$(grep -c "The run'"'"'s review:" "$NOTE")" = "1" ]'

# Two tickets merged at once in two worktrees: each run waits for the repository's lock, so neither writes over
# the other's tick
clean
ready hike-splits hike-splits-01-screen 151
merge
FIRST_WT="$WT"
ready hike-export hike-splits-02-export 152
merge
SECOND_WT="$WT"
snapshot
LOCK="$MAIN/.git/dev-flow-merged.lock"
perl -MFcntl=:flock -e 'open(my $fh, ">>", $ARGV[0]) or die; flock($fh, LOCK_EX) or die; truncate($fh, 0);
  syswrite($fh, "$$\n"); sleep 30' "$LOCK" &
HOLDER=$!
for _ in $(seq 50); do
  [ "$(cat "$LOCK" 2> /dev/null)" = "$HOLDER" ] && break
  sleep 0.1
done
(cd "$FIRST_WT" && exec ./Scripts/merged.sh > "$TMP/first.out" 2>&1) &
FIRST=$!
(cd "$SECOND_WT" && exec ./Scripts/merged.sh > "$TMP/second.out" 2>&1) &
SECOND=$!
for _ in $(seq 100); do
  grep -q "Waiting for merged in another worktree (process $HOLDER)" "$TMP/first.out" \
    && grep -q "Waiting for merged in another worktree (process $HOLDER)" "$TMP/second.out" && break
  sleep 0.1
done
output="$(cat "$TMP/first.out" "$TMP/second.out")"
status=0
expect "Both runs wait for the lock the other holds, having changed nothing" \
  '[ "$(grep -c "Waiting for merged in another worktree (process $HOLDER)" <<< "$output")" = "2" ] && untouched \
    && [ -d "$FIRST_WT" ] && [ -d "$SECOND_WT" ]'
kill "$HOLDER"
wait "$HOLDER" 2> /dev/null
wait "$FIRST"
first=$?
wait "$SECOND"
second=$?
output="$(cat "$TMP/first.out" "$TMP/second.out")"
status="$first $second"
expect "Once it's released, each runs in turn, and both tickets end ticked once and done" \
  '[ "$status" = "0 0" ] && ticked hike-splits-01-screen && ticked hike-splits-02-export \
    && grep -qx "status: done" "$TMP/vault/summit/issues/hike-splits-01-screen.md" \
    && grep -qx "status: done" "$TMP/vault/summit/issues/hike-splits-02-export.md" \
    && [ ! -e "$FIRST_WT" ] && [ ! -e "$SECOND_WT" ]'

# In a project too, the main checkout's main is pulled from origin/main, which the next worktree starts from, and one
# the pull leaves behind its thin package's pin runs its install.sh, saying so, or the pull would run the bump's tool
# on the version before's skills and doc: its last resolve of another version, or its link to the framework's files
# not the pinned checkout's. The main checkout is behind origin's main, as the developer's merge on GitHub leaves it
clean
ready hike-pull hike-splits-01-screen 170
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
output="$(merged)"
status=$?
expect "A project's main checkout is pulled from origin/main, and a merge that leaves the pin as it was installs nothing" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ ! -e "$TMP/installs.log" ] && gone'
clean
ready hike-bump hike-splits-01-screen 171
bump 1.6.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
output="$(merged)"
status=$?
expect "A merge that changed the pin runs the main checkout's install.sh once it's pulled, saying so" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
  && says "The main checkout isn'"'"'t set up for its pin, so it is set up again: $MAIN/Scripts/install.sh" \
  && gone'
unbump
# The pin decides, not the merge's commits: one that edits the manifest and leaves its pin at the version the main
# checkout is set up for installs nothing
clean
ready hike-same-pin hike-splits-01-screen 176
bump 1.0.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
output="$(merged)"
status=$?
expect "A merge that changes the manifest and leaves its pin, which the main checkout is set up for, installs nothing" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ ! -e "$TMP/installs.log" ] && gone'
unbump
# A bump that commits its resolve too leaves the manifest and the resolve agreeing after the pull: the main checkout
# whose build folder was cleaned, so its link to the framework's files dangles, installs all the same
clean
ready hike-locked hike-splits-01-screen 177
pin "$WT" 3.0.0
resolved 3.0.0 2222222222222222222222222222222222222222 > "$WT/Scripts/Tool/Package.resolved"
git -C "$WT" add -f Scripts/Tool
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Move to 3.0.0, with its resolve"
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
rm -rf "$MAIN/Scripts/Tool/.build"
output="$(merged)"
status=$?
expect "A bump that commits its resolve, pulled where the link to the framework's files dangles, runs install.sh" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] \
    && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] && gone'
unbump
# and so does a bump pulled where the resolve's file is gone, with the version before's checkout and its link left:
# nothing says the checkout is the pin's
clean
ready hike-unresolved hike-splits-01-screen 179
bump 1.9.5
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
rm "$MAIN/Scripts/Tool/Package.resolved"
output="$(merged)"
status=$?
expect "A bump pulled where the resolve is gone and the old checkout still linked runs install.sh" \
  '[ "$status" -eq 0 ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] && gone'
unbump
# and so does one whose link an earlier DEV_FLOW_PATH left, with its pin and its pinned checkout as they were
clean
ready hike-override hike-splits-01-screen 178
bump 1.0.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
mkdir -p "$TMP/override" && ln -sfn "$TMP/override" "$MAIN/.dev/framework"
output="$(merged)"
status=$?
expect "A main checkout whose link an earlier override left, its pin as it was, runs install.sh too" \
  '[ "$status" -eq 0 ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] && gone'
unbump
# The bump's PR merged first, and its merged.sh hasn't run: another PR's, whose own commits leave the pin alone, pulls
# the bump in with its merge, and installs, since the pin decides, whichever PR's merge brought it in
clean
ready hike-bump-other hike-splits-01-screen 175
BEFORE="$(git -C "$MAIN" rev-parse HEAD)"
pin "$MAIN" 2.0.0
git -C "$MAIN" add Scripts/Tool/Package.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Move to 2.0.0 (#174)"
git -C "$MAIN" push --quiet origin main
merge
git -C "$MAIN" checkout --quiet -B main "$BEFORE"
output="$(merged)"
status=$?
expect "A bump another PR's merge brought in, pulled with this one's, runs the main checkout's install.sh too" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] \
    && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] && gone'
unbump
# A branch git doesn't delete, once the worktree is removed, is left and named, and the main checkout is pulled and set
# up all the same, since no worktree is left to run merged.sh again in
clean
ready hike-kept hike-splits-01-screen 173
bump 1.8.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
touch "$MAIN/.git/refs/heads/feat/hike-kept.lock"
output="$(merged)"
status=$?
rm -f "$MAIN/.git/refs/heads/feat/hike-kept.lock"
expect "A branch git doesn't delete is named, with the main checkout pulled and set up all the same, and exit 1" \
  '[ "$status" -eq 1 ] && [ ! -e "$WT" ] && git -C "$MAIN" rev-parse --verify --quiet refs/heads/feat/hike-kept > /dev/null \
    && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
    && says "Its branch is left, as git didn'"'"'t delete it: git -C $MAIN branch -D feat/hike-kept" \
    && says "End your reply by asking the developer to run /compact"'
unbump
# A rebase merge whose pin bump is in an earlier copy than the last installs too, as the pin decides
clean
ready hike-pin-copy hike-splits-01-screen 174
bump 1.9.0
echo "struct Later {}" > "$WT/Summit/Later.swift"
git -C "$WT" add -A && git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Later"
BEFORE="$(git -C "$MAIN" rev-parse HEAD)"
merge rebase
git -C "$MAIN" checkout --quiet -B main "$BEFORE"
output="$(merged)"
status=$?
expect "A rebase merge whose pin bump is in an earlier copy runs the main checkout's install.sh" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
  && gone'
unbump
# A main checkout on another branch, or one whose main can't fast-forward, is named with the commands, the install's
# after the pull's, and nothing runs there
clean
ready hike-bump-elsewhere hike-splits-01-screen 172
bump 1.7.0
merge
git -C "$MAIN" checkout --quiet -b elsewhere HEAD~1
output="$(merged)"
status=$?
expect "A main checkout on another branch is named with the pull and the install to run, and nothing runs" \
  '[ "$status" -eq 0 ] && [ ! -e "$TMP/installs.log" ] && [ "$(git -C "$MAIN" branch --show-current)" = "elsewhere" ] \
    && says "not main, so it wasn'"'"'t pulled: ask the developer whether to switch it to main, and on their yes run git -C $MAIN switch main && git -C $MAIN pull --ff-only origin main && $MAIN/Scripts/install.sh" \
    && gone'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D elsewhere
unbump
clean
ready hike-bump-diverged hike-splits-01-screen 173
bump 1.8.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Here only"
output="$(merged)"
status=$?
expect "A main checkout that can't fast-forward is named with the pull and the install to run, and nothing runs" \
  '[ "$status" -eq 0 ] && [ ! -e "$TMP/installs.log" ] \
    && says "t fast-forward to origin/main, which commits or changes of its own stop: ask the developer how to bring it there" \
    && says "then run git -C $MAIN pull --ff-only origin main && $MAIN/Scripts/install.sh" && gone'
unbump

# The main checkout has no worktree to remove, for a task started there before the start refused it: one started in
# a worktree, whose state the main checkout takes with its branch
clean
WT="$MAIN/.worktrees/hike-main"
SLUG="hike-main"
NUMBER=155
git -C "$MAIN" worktree add --quiet -b feat/hike-main "$WT" origin/main
mkdir -p "$WT/.dev" && cp "$TMP/config.json" "$WT/.dev/config.json"
start
mkdir -p "$MAIN/.dev/tasks" && cp "$(state_file)" "$MAIN/.dev/tasks/"
git -C "$MAIN" worktree remove --force --force "$WT"
WT="$MAIN"
git -C "$MAIN" checkout --quiet feat/hike-main
mkdir -p "$MAIN/.dev" && cp "$TMP/config.json" "$MAIN/.dev/config.json"
jq '.pr = {number: 155, url: "https://github.com/summit/summit-ios/pull/155"} | .ticket = ""' "$(state_file)" \
  > "$TMP/state.json" && mv "$TMP/state.json" "$(state_file)"
answer MERGED "$(git -C "$MAIN" rev-parse origin/main)" "$(git -C "$MAIN" rev-parse HEAD)"
output="$(merged "$MAIN")"
status=$?
expect "A task in the main checkout is refused, with no worktree to remove" \
  '[ "$status" -eq 1 ] && says "This is the main checkout, so there" && [ "$(stage S10)" = "pending" ]'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D feat/hike-main
rm -rf "$MAIN/.dev/config.json" "$MAIN/.dev/tasks"

# The main checkout's main is pulled from origin/main, whatever upstream it tracks. Its main tracks another remote's
# from here to the end, which is behind, and the main checkout is behind origin's main
git init --quiet --bare "$TMP/other.git"
git -C "$MAIN" remote add other "$TMP/other.git"
git -C "$MAIN" push --quiet other main
git -C "$MAIN" fetch --quiet other
git -C "$MAIN" branch --quiet --set-upstream-to=other/main main
clean
ready hike-upstream hike-splits-01-screen 160
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" branch --quiet --set-upstream-to=other/main main
output="$(merged)"
status=$?
expect "The main checkout's main is pulled from origin/main, not the upstream it tracks" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && gone'

# A main checkout on another branch is left on it
clean
ready hike-notes hike-splits-02-export 161
merge
git -C "$MAIN" checkout --quiet -b elsewhere
output="$(merged)"
status=$?
expect "A main checkout on another branch is warned of and left on it, with nothing pulled" \
  '[ "$status" -eq 0 ] && says "The main checkout has elsewhere checked out, not main, so it wasn" \
    && says "t pulled: ask the developer whether to switch it to main, and on their yes run git -C $MAIN switch main" \
    && [ "$(git -C "$MAIN" branch --show-current)" = "elsewhere" ] && [ "$(git -C "$MAIN" rev-parse elsewhere)" = "$MERGE" ] && gone'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D elsewhere

# A main with a commit of its own can't fast-forward: the pull warns, and the merge is recorded all the same
clean
ready hike-diverged hike-splits-01-screen 162
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Here only"
local_main="$(git -C "$MAIN" rev-parse main)"
output="$(merged)"
status=$?
expect "A main checkout that can't fast-forward is warned of and left as it was, with the merge recorded" \
  '[ "$status" -eq 0 ] && says "The main checkout" && says "then run git -C $MAIN pull --ff-only origin main" \
    && [ "$(git -C "$MAIN" rev-parse main)" = "$local_main" ] && ticked hike-splits-01-screen && gone'
git -C "$MAIN" checkout --quiet -B main origin/main

# GitHub's "Update with rebase" replayed the PR's commits onto a newer main: its head holds the branch's commits as
# copies of the same patches, so the merge is recorded
clean
ready hike-rebased hike-splits-01-screen 168
echo "// Newer" > "$MAIN/Newer.swift"
git -C "$MAIN" add Newer.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Newer main"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
for commit in $(git -C "$WT" rev-list --reverse "$(git -C "$WT" merge-base HEAD origin/main~1)..HEAD"); do
  git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick --quiet "$commit" > /dev/null
done
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A head GitHub rebased, with the branch's commits as the same patches, records the merge" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && gone'

# A branch with a merge of its own, whose changes no patch compares, holds more than the head GitHub rebased: its
# merge's own edit is in no PR, so the worktree stays
clean
ready hike-merged-here hike-splits-01-screen 169
base="$(git -C "$WT" rev-parse HEAD~1)"
side_blob="$(echo "// The side" | git -C "$WT" hash-object -w --stdin)"
own_blob="$(echo "// Only in the merge" | git -C "$WT" hash-object -w --stdin)"
GIT_INDEX_FILE="$TMP/index" git -C "$WT" read-tree "$base"
GIT_INDEX_FILE="$TMP/index" git -C "$WT" update-index --add --cacheinfo "100644,$side_blob,Side.swift"
side="$(git -C "$WT" -c user.name=Test -c user.email=test@example.com commit-tree -p "$base" -m "The side" \
  "$(GIT_INDEX_FILE="$TMP/index" git -C "$WT" write-tree)")"
GIT_INDEX_FILE="$TMP/index" git -C "$WT" read-tree HEAD
GIT_INDEX_FILE="$TMP/index" git -C "$WT" update-index --add --cacheinfo "100644,$side_blob,Side.swift"
GIT_INDEX_FILE="$TMP/index" git -C "$WT" update-index --add --cacheinfo "100644,$own_blob,Unpublished.swift"
local_merge="$(git -C "$WT" -c user.name=Test -c user.email=test@example.com commit-tree -p HEAD -p "$side" \
  -m "Merge the side" "$(GIT_INDEX_FILE="$TMP/index" git -C "$WT" write-tree)")"
rm "$TMP/index"
own="$(git -C "$WT" rev-parse HEAD)"
git -C "$WT" reset --quiet --hard "$local_merge"
echo "// Newest" > "$MAIN/Newest.swift"
git -C "$MAIN" add Newest.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Newest main"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick --quiet "$own" "$side" > /dev/null
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A branch whose own merge holds an edit the rebased head lacks keeps its worktree" '[ "$status" -eq 1 ] \
  && says "they'"'"'re in no PR, so merged keeps the branch" && [ "$(stage S10)" = "pending" ] && [ -d "$WT" ]'

# A local commit re-applying one the PR reverted, made after GitHub rebased its head and never pushed, is in no PR,
# though git cherry would take it for the head's patch: the worktree stays
clean
ready hike-reapplied hike-splits-01-screen 170
echo "// Reverted" > "$WT/Summit/Reverted.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Add Reverted"
git -C "$WT" -c user.name=Test -c user.email=test@example.com revert --no-edit HEAD > /dev/null
echo "// Later" > "$MAIN/Later.swift"
git -C "$MAIN" add Later.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Later main"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
for commit in $(git -C "$WT" rev-list --reverse "$(git -C "$WT" merge-base HEAD origin/main~1)..HEAD"); do
  git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick "$commit" > /dev/null
done
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
git -C "$WT" -c user.name=Test -c user.email=test@example.com cherry-pick "$(git -C "$WT" rev-parse HEAD~1)" > /dev/null
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A local commit re-applying one the rebased head reverted keeps its worktree" '[ "$status" -eq 1 ] \
  && says "they'"'"'re in no PR, so merged keeps the branch" && [ "$(stage S10)" = "pending" ] && [ -d "$WT" ]'

# A local commit restoring a file the PR deleted, which their common base holds, made after GitHub rebased the head and
# never pushed, is in no PR either, though a merge of the two would cancel it: replayed on the head, it changes its tree
clean
echo "// Kept" > "$MAIN/Kept.swift"
git -C "$MAIN" add Kept.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Kept"
git -C "$MAIN" push --quiet origin main
ready hike-restored hike-splits-01-screen 174
git -C "$WT" rm --quiet Kept.swift
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Drop Kept"
echo "// Rebased onto" > "$MAIN/Rebased.swift"
git -C "$MAIN" add Rebased.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Main moves on"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
for commit in $(git -C "$WT" rev-list --reverse "$(git -C "$WT" merge-base HEAD origin/main~1)..HEAD"); do
  git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick "$commit" > /dev/null
done
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
git -C "$WT" -c user.name=Test -c user.email=test@example.com revert --no-edit HEAD > /dev/null
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A local commit restoring a file the rebased head deleted keeps its worktree" '[ "$status" -eq 1 ] \
  && says "they'"'"'re in no PR, so merged keeps the branch" && [ "$(stage S10)" = "pending" ] && [ -d "$WT" ]'

# A head GitHub rebased holds the commits publish.sh pushed as their copies: two of them that edit one line in turn,
# whose first would conflict with the head if replayed on it again, leave nothing in no PR, so the merge is recorded
clean
ready hike-edited hike-splits-01-screen 175
for legs in Double Float; do
  sed -i '' "s/let legs: \[[A-Za-z]*\]/let legs: [$legs]/" "$WT/Summit/hike-edited-$CHANGES.swift"
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Legs as $legs"
done
# publish.sh's next push of them, as the task records it
jq --arg commit "$(git -C "$WT" rev-parse HEAD)" '.publications += [{pr: 175, commit: $commit, complete: true}]' \
  "$(state_file)" > "$TMP/state.json"
mv "$TMP/state.json" "$(state_file)"
echo "// Edited onto" > "$MAIN/Edited.swift"
git -C "$MAIN" add Edited.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Main moves on again"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
for commit in $(git -C "$WT" rev-list --reverse "$(git -C "$WT" merge-base HEAD origin/main~1)..HEAD"); do
  git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick "$commit" > /dev/null
done
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A rebased head holding every pushed commit, two of them editing one line in turn, records the merge" \
  '[ "$status" -eq 0 ] && ticked hike-splits-01-screen && gone'

# A head the developer reset to an earlier candidate doesn't hold the later one publish.sh pushed, though the task
# records it as pushed: its commit is in no merged PR, so the worktree stays
clean
ready hike-dropped hike-splits-01-screen 176
earlier="$(git -C "$WT" rev-parse HEAD)"
echo "// Pushed, then dropped" > "$WT/Summit/Dropped.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A later candidate"
jq --arg commit "$(git -C "$WT" rev-parse HEAD)" '.publications += [{pr: 176, commit: $commit, complete: true}]' \
  "$(state_file)" > "$TMP/state.json"
mv "$TMP/state.json" "$(state_file)"
merge "" "$earlier"
output="$(merged)"
status=$?
expect "A head reset to an earlier candidate, dropping a later pushed one, keeps its worktree" '[ "$status" -eq 1 ] \
  && says "they'"'"'re in no PR, so merged keeps the branch" && [ "$(stage S10)" = "pending" ] && [ -d "$WT" ]'

# A branch that added a file, reverted it and added it again, all pushed, whose head GitHub rebased and the developer
# then dropped the last copy from: git cherry would take the last commit for the copy of the first, which it repeats,
# but the head's copies match the branch's commits only up to the revert, so the worktree stays
clean
ready hike-readded hike-splits-01-screen 177
for step in Add Revert Again; do
  if [ "$step" = Revert ]; then rm "$WT/Summit/Readded.swift"; else echo "// Readded" > "$WT/Summit/Readded.swift"; fi
  git -C "$WT" add -A
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Readded: $step"
done
jq --arg commit "$(git -C "$WT" rev-parse HEAD)" '.publications += [{pr: 177, commit: $commit, complete: true}]' \
  "$(state_file)" > "$TMP/state.json"
mv "$TMP/state.json" "$(state_file)"
echo "// Readded onto" > "$MAIN/Readded.swift"
git -C "$MAIN" add Readded.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Main moves on once more"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet --detach "$TMP/rebased" origin/main
for commit in $(git -C "$WT" rev-list --reverse "$(git -C "$WT" merge-base HEAD origin/main~1)..HEAD~1"); do
  git -C "$TMP/rebased" -c user.name=Test -c user.email=test@example.com cherry-pick "$commit" > /dev/null
done
rebased="$(git -C "$TMP/rebased" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/rebased"
merge "" "$rebased"
output="$(merged)"
status=$?
expect "A rebased head that dropped the copy of a re-applied commit keeps its worktree" '[ "$status" -eq 1 ] \
  && says "they'"'"'re in no PR, so merged keeps the branch" && [ "$(stage S10)" = "pending" ] && [ -d "$WT" ]'

# A PR rebased onto main, a copy of each of its commits, is said to break the flow's squash merge, and recorded
clean
ready hike-rebase-merge hike-splits-01-screen 171
echo "// The pin" > "$WT/Summit/Pin.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The pin"
merge rebase
output="$(merged)"
status=$?
expect "A PR rebased onto main is recorded, saying the merge isn't the flow's squash" '[ "$status" -eq 0 ] \
  && says "PR #171 was merged by a rebase of its commits, not squashed as the flow merges: its merge is recorded all the same" \
  && ticked hike-splits-01-screen && gone'

# A private layer's merges are its team's, whatever their method (Docs/options.md): a rebase there is recorded with
# no warning of it, the main checkout's config being the one that makes the layer private
clean
ready hike-layer hike-splits-01-screen 172
echo "// The layer" > "$WT/Summit/Layer.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The layer"
merge rebase
mkdir -p "$MAIN/.dev" && jq '.install.private = true' "$TMP/config.json" > "$MAIN/.dev/config.json"
output="$(merged)"
status=$?
rm "$MAIN/.dev/config.json"
expect "A private layer's rebased PR is recorded with no warning of its method, which is its team's" \
  '[ "$status" -eq 0 ] && ! says "not squashed as the flow merges" && ticked hike-splits-01-screen && gone'

# A project whose report stays off the PR, pr.report "local" (Docs/options.md): the note keeps the full report, quoted
# under the merge's comment, built from the task's record, so it's there with no report file in the worktree
clean
jq '.pr.report = "local"' "$TMP/config.json" > "$TMP/local-report.json"
CONFIG_FILE="$TMP/local-report.json" ready hike-local hike-splits-01-screen 173
NOTE="$TMP/vault/summit/issues/hike-splits-01-screen.md"
expect "With a local report, publish keeps it in the worktree" 'grep -qxF "## Local review" "$WT/.dev/review/173/report.md"'
rm -rf "$WT/.dev/review"
merge
output="$(merged)"
status=$?
expect "The note keeps the full report, quoted under the merge's comment, though the worktree's file is gone" \
  '[ "$status" -eq 0 ] && gone && ticked hike-splits-01-screen \
    && grep -qxF "The local review'"'"'s report, kept off the PR:" "$NOTE" && grep -qE "^> Candidate 1, \`[0-9a-f]{7}\`" "$NOTE" \
    && grep -qF "> **Independent review** by" "$NOTE" && grep -qxF "> **Findings**, after 0 rounds of fixes:" "$NOTE"'
expect "Its heading isn't the note's, and the run's review still follows it" \
  '! grep -qF "## Local review" "$NOTE" && [ "$(grep -c "^The run'"'"'s review:" "$NOTE")" = "1" ] \
    && [ "$(tail -n 1 "$NOTE" | cut -c1-17)" != "> **Findings**, a" ]'
# Without the option, the note gets no report
clean
ready hike-plain hike-splits-01-screen 174
merge
output="$(merged)"
status=$?
expect "Without pr.report, the note gets no report" \
  '[ "$status" -eq 0 ] && ! grep -qF "kept off the PR" "$NOTE" && ! grep -q "^> " "$NOTE"'

# A project's size.command gives the merged PR's size too, counted from the merge's first parent
clean
printf '#!/bin/bash\necho "$DEV_FLOW_SIZE_BASE" > "%s/size.base"\necho 7\n' "$TMP" > "$TMP/size.sh"
jq --arg command "bash $TMP/size.sh" '.size.command = $command' "$TMP/config.json" > "$TMP/size-command.json"
CONFIG_FILE="$TMP/size-command.json" ready hike-counted hike-splits-01-screen 175
merge
output="$(merged)"
status=$?
expect "With size.command, the note's size is the command's count, from the merge's first parent" \
  '[ "$status" -eq 0 ] && gone && grep -qF "PR #175, merged as \`${MERGE:0:7}\`: 7 counted lines" "$NOTE" \
    && [ "$(cat "$TMP/size.base")" = "$MERGE^1" ]'

echo
if [ "$failures" -eq 0 ]; then
  echo "All merged tests passed."
else
  echo "$failures merged test(s) failed."
  exit 1
fi
