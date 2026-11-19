#!/bin/bash
# Regression tests for merged.sh: what follows the developer's merge of a task's PR, checked before anything changes
#
# Usage: ./Scripts/tests/test-merged.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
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
if [[ " \$* " == *" mcp list "* ]]; then echo '[]'; exit 0; fi
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && answer_file="\$2"; shift; done
echo '{"type":"thread.started","thread_id":"thread-7"}'
cat "$TMP/answer.json" > "\$answer_file"
EOF
printf '#!/bin/bash\n' > "$TMP/agents/claude"
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID
# Every start runs as Claude Code runs a session of its model, whose agents' hook saw the start (hook_sees) with the
# session's id, never the one that runs this suite
export CLAUDECODE=1
unset CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1 CLAUDE_CODE_SESSION_ID=hook-session-1
mkdir -p "$TMP/bin" "$TMP/fake" "$TMP/after"

# Stand-ins on the PATH. gh answers pr view --json with $TMP/fake/pr-<number>.json, through its --jq filter when
# given one, and without it fails as gh does for a PR it can't find; publish's pr create with the URL in
# $TMP/fake/created, and mark-viewed's api calls with no file to tick. xcrun answers mcp-server status with $TMP/fake/status.json, and without it fails as xcrun
# does for a utility an older Xcode lacks.
cat > "$TMP/bin/gh" <<STUB
#!/bin/bash
case "\$1 \$2" in
  "pr create") cat "$TMP/fake/created"; exit 0 ;;
  "api "*) exit 0 ;;
esac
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
# Its bootstrap runs that install.sh for dev install, as the set-up after a pin bump calls it, and the real bootstrap,
# as dev-real, for every other command
mv "$MAIN/Scripts/dev" "$MAIN/Scripts/dev-real"
cat > "$MAIN/Scripts/dev" <<'STUB'
#!/bin/bash
[ "$1" != install ] || { shift && exec "$(dirname "$0")/install.sh" "$@"; }
exec "$(dirname "$0")/dev-real" "$@"
STUB
chmod +x "$MAIN/Scripts/dev"
mkdir -p "$MAIN/.github" && cp "$SCRIPTS/../Templates/pull_request_template.md" "$MAIN/.github/"
printf '.dev/\n.mcp.json\n' > "$MAIN/.gitignore"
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
    printf '%s\n' "source-project: summit" "---" "" "# Race splits" "" "## What to build" "" "The splits." "" "## Comments"
  } > "$TMP/vault/summit/issues/$1.md"
}
vault() {
  rm -rf "$TMP/vault" && mkdir -p "$TMP/vault/summit/issues"
  printf '%s\n' "# Summit Tasks" "" "## Tasks" "" \
    "- [x] Feature: Race list [[race-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01" \
    "- [ ] Feature: Race splits [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01" \
    "- [ ] Feature: Splits export [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01" \
    > "$TMP/vault/summit/summit-tasks.md"
  ticket race-splits-01-screen 250
  ticket race-splits-02-export 200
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

# bump <version>: the PR's commit that changes the thin package's pin, as a bump to that version does
bump() {
  mkdir -p "$WT/Scripts/Tool"
  echo "// The thin package, pinned to $1" > "$WT/Scripts/Tool/Package.swift"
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
}

# run <script> <args...>: one of the worktree's scripts, which a case's setup needs to pass
run() {
  (cd "$WT" && "./Scripts/$1" "${@:2}" > "$TMP/setup.out" 2>&1) || {
    echo "Setup failed: $*"
    cat "$TMP/setup.out"
    exit 1
  }
}

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder, with
# the suite's session, HOOK_SESSION, which stamps a start's own call in its worktree for the start to find
hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# t <args...>: the worktree's task.sh
t() {
  run task.sh "$@"
}

# start: the worktree's task, a chore's through flow.sh start, after the agents' hook saw it
start() {
  hook_sees "$WT" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/chore.md"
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
  local note="${2-race-splits-01-screen}" context="$TMP/chore.md" ticket="None" size
  [ -z "$note" ] || { context="$TMP/vault/summit/issues/$note.md" && ticket="[[$note]]"; }
  jq --arg note "${note:+$TMP/vault/summit/issues/$note.md}" '.ticket = $note' "$(state_file)" > "$TMP/state.json"
  mv "$TMP/state.json" "$(state_file)"
  t classify routine --reason "Splits on an established screen"
  CHANGES=$((CHANGES + 1))
  printf 'struct RaceSplits {\n  let laps: [Int]\n}\n' > "$WT/Summit/$1-$CHANGES.swift"
  echo "// The splits' tests" > "$WT/SummitTests/$1-${CHANGES}Tests.swift"
  git -C "$WT" add -A
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Splits of $1"
  t stage S4 active
  # In the framework's own checkout, S4 needs the branch's changelog entry, or why it needs none: the slugs used
  # again here would find an earlier case's entry waiting under their name
  if [ -e "$WT/Sources/DevFlow/Tool.swift" ]; then
    t stage S4 completed --no-changelog-reason "The suite's stand-in change"
  else
    t stage S4 completed
  fi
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
  printf '## Ticket\n\n%s\n\n## Why\n\nThe splits\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines of logic and infrastructure\n\n## How to verify\n\nThe suites.\n' \
    "$ticket" "$size" > "$TMP/body.md"
  # The PR GitHub opens, open at the branch's head, which mark-viewed waits for
  answer OPEN "" "$(git -C "$WT" rev-parse HEAD)"
  echo "https://github.com/summit/summit-ios/pull/$NUMBER" > "$TMP/fake/created"
  # REPORT_BLOCKED: a local report's file can't be written, so the first publication stays incomplete, short of S9
  if [ -n "${REPORT_BLOCKED:-}" ]; then
    mkdir -p "$WT/.dev/review/$NUMBER/report.md"
    (cd "$WT" && ./Scripts/publish.sh --title "Race splits" --body "$TMP/body.md" > "$TMP/setup.out" 2>&1)
  else
    run publish.sh --title "Race splits" --body "$TMP/body.md"
    t stage S9 active
  fi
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

# release <version>: the PR's commit that names the version first in its changelog, as a PR that releases does
release() {
  printf '# Changelog\n\n## %s\n\n- Released\n\n%s\n' "$1" "$(sed '1,2d' "$WT/CHANGELOG.md")" > "$WT/CHANGELOG.md"
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Release $1"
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
ready race-splits
snapshot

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
  '[ "$status" -eq 2 ] && says "merged on GitHub (OPEN): run dev merged once the developer merges it" && unchanged'
rm "$TMP/fake/pr-151.json"
output="$(merged)"
status=$?
expect "A PR gh can't find is refused with gh's own error" \
  '[ "$status" -eq 2 ] && says "Could not resolve to a PullRequest with the number of 151" && unchanged'

# A merge commit that isn't on origin/main, as a stale fetch or another PR's answer gives
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff -m "Merged here only" \
  feat/race-splits
answer MERGED "$(git -C "$MAIN" rev-parse HEAD)" "$(git -C "$WT" rev-parse HEAD)"
output="$(merged)"
status=$?
expect "A merge commit missing from origin/main is refused" \
  '[ "$status" -eq 1 ] && says "on origin/main as fetched now: run dev merged again once it fetches" && unchanged'
git -C "$MAIN" checkout --quiet -B main origin/main

# From here on the PR is merged on origin's main, as GitHub merges it
merge
cp "$TMP/fake/pr-151.json" "$TMP/merged-answer.json"

pr_head="$(git -C "$WT" rev-parse HEAD)"
echo "// One more" >> "$WT/Summit/race-splits-$CHANGES.swift"
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "After the PR"
# With a change no commit holds beside it, in a file the commit didn't touch, which neither command may lose
unsaved="SummitTests/race-splits-${CHANGES}Tests.swift"
echo "// Unsaved" >> "$WT/$unsaved"
output="$(merged)"
status=$?
expect "A commit after the PR's head is in no PR, so the branch is kept, naming the commands that keep it and drop it" \
  '[ "$status" -eq 1 ] && says "doesn'"'"'t hold: they'"'"'re in no PR" \
    && says "Ask the developer whether to keep them on a branch of their own, git -C $WT branch <type>/<kebab-slug> && git -C $WT reset --keep $pr_head, or to drop them, git -C $WT reset --keep $pr_head, and run dev merged again. Either keeps the changes no commit holds" \
    && unchanged'
drop="$(sed -n 's/.*or to drop them, \(.*\), and run dev merged again.*/\1/p' <<< "$output")"
git -C "$TMP/origin.git" update-ref -d refs/pull/151/head
output="$(merged)"
status=$?
expect "A head that can't be fetched to compare is refused" \
  '[ "$status" -eq 1 ] && says "couldn'"'"'t be fetched to compare them (pull/151/head)" && unchanged'
eval "$drop"
expect "The drop command, run as printed, takes the branch back to the PR's head and keeps the change no commit holds" \
  '[ "$(git -C "$WT" rev-parse HEAD)" = "$pr_head" ] && grep -qxF "// Unsaved" "$WT/$unsaved"'
git -C "$WT" checkout --quiet -- "$unsaved"
git -C "$MAIN" push --quiet origin "$(git -C "$WT" rev-parse HEAD):refs/pull/151/head"

echo "// A draft" > "$WT/Summit/Draft.swift"
output="$(merged)"
status=$?
expect "A change no commit holds is named, since removing the worktree would lose it" \
  '[ "$status" -eq 1 ] && says "which removing it would lose: ?? Summit/Draft.swift" && unchanged'
rm "$WT/Summit/Draft.swift"

cp "$BACKLOG" "$TMP/backlog.saved"
grep -v "race-splits-01-screen" "$TMP/backlog.saved" > "$BACKLOG"
snapshot
output="$(merged)"
status=$?
expect "A backlog without the ticket's task line is refused" \
  '[ "$status" -eq 1 ] && says "has [[race-splits-01-screen]] as its first link, so the ticket can" && unchanged'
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
expect "Nor does the worktree's own file or 1.6.0's DEV_FLOW_VAULT stand in for it" \
  '[ "$status" -eq 1 ] && says "No vault is set for this clone" && unchanged'
rm "$WT/.dev/.env"
mv "$TMP/env.saved" "$MAIN/.dev/.env"
cp "$TMP/config.json" "$WT/.dev/config.json"

xcode "$WT/Summit.xcworkspace"
output="$(merged)"
status=$?
expect "Xcode with the worktree's workspace open is refused, naming XcodeCloseWorkspace" \
  '[ "$status" -eq 1 ] && says "Xcode has $WT/Summit.xcworkspace open, the worktree" \
    && says "close it with XcodeCloseWorkspace, then run dev merged again" && unchanged'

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
  '[ "$status" -eq 0 ] && says "PR #151 was merged with a merge commit, not squashed as the flow merges: its merge is recorded all the same. The repository'"'"'s GitHub settings allow it: ./Scripts/dev doctor names the ones to change, with the command that changes them" \
    && [ "$(jq -r "[.stages[] | select(.id == \"S9\" or .id == \"S10\") | .status] | join(\" \")" \
    "$TMP/after/feat-race-splits.json")" = "completed completed" ] && grep -qxF "after-merge in $WT" "$TMP/after/calls.log"'
expect "The ticket's task line is ticked with the merge's date, no release in a project, and no other line changes" \
  'ticked race-splits-01-screen && ! grep -q "released as" "$BACKLOG" \
    && grep -qxF -- "- [x] Feature: Race list [[race-list-01-rows]] ⏫ 🆔 rl-01 ✅ 2026-11-01" "$BACKLOG" \
    && grep -qxF -- "- [ ] Feature: Splits export [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01" "$BACKLOG"'
comment="PR #151, merged as \`${MERGE:0:7}\`: $SIZE counted lines against the estimate of 250."
expect "The note is done, with the PR's counted size against its estimate, the count pr-size gave" \
  '[ "$SIZE" = "3" ] && done_with race-splits-01-screen "$comment"'
block="The run's review: not reviewed. Its notes and anomalies:"
NOTE="$TMP/vault/summit/issues/race-splits-01-screen.md"
expect "The run's notes are printed, and kept after the comment under not reviewed, since the worktree goes" \
  'says "Note at S9: The splits suite needed a second run" && grep -qxF "$block" "$NOTE" \
    && grep -qE "^- [0-9T:-]+Z · Note at S9: The splits suite needed a second run$" "$NOTE"'
expect "The worktree and its branch are removed, and the reminder to run /compact comes last" \
  'gone && says "its ticket is done, and its worktree and branch are removed" \
    && [ "$(tail -n 1 <<< "$output")" = "End your reply by asking the developer to run /compact, so the next ticket starts from a short context." ]'

# A note saved with CRLF line endings reads as one saved with LF, its status, estimate, title and Comments heading,
# and keeps its own line endings
clean
NOTE="$TMP/vault/summit/issues/race-splits-01-screen.md"
sed -i '' $'s/$/\r/' "$NOTE"
ready race-crlf race-splits-01-screen 170
merge
output="$(merged)"
status=$?
status_line="$(grep '^status:' "$NOTE" | tr -d '\r')"
crlf_lines="$(grep -c $'\r$' "$NOTE")"
expect "A CRLF note is marked done, with its estimate, under its one Comments heading, keeping its line endings" \
  '[ "$status" -eq 0 ] && ticked race-splits-01-screen && [ "$status_line" = "status: done" ] \
    && grep -qF "against the estimate of 250." "$NOTE" && [ "$(grep -c "^## Comments" "$NOTE")" = "1" ] \
    && [ "$crlf_lines" = "$(wc -l < "$NOTE" | tr -d " ")" ]'

# A squash merge leaves the branch's own commits off main, and counts the same
clean
ready race-squash race-splits-01-screen 152
merge squash
printf '# The hook reads no variables\n' > "$TMP/vault/summit/issues/summit-41-hook-variables.md"
run task.sh run-review --logged "$TMP/vault/summit/issues/summit-41-hook-variables.md"
output="$(merged)"
status=$?
comment="PR #152, merged as \`${MERGE:0:7}\`: 3 counted lines against the estimate of 250."
expect "A squash merge counts the size pr-size gave at the PR's head, and its branch is deleted, as the flow merges" \
  '[ "$status" -eq 0 ] && done_with race-splits-01-screen "$comment" && ticked race-splits-01-screen && gone \
    && ! says "not squashed"'
logged="The run's review: logged [[summit-41-hook-variables]]."
expect "A reviewed run's comment gives the tickets its review logged, and no notes or anomalies" \
  'grep -qxF "$logged" "$NOTE" && ! grep -qF "Its notes and anomalies" "$NOTE"'

# A PR whose head the developer moved past the branch on GitHub holds every commit of the branch, which merged fetches
# to compare: the merge is recorded
clean
ready race-ahead race-splits-01-screen 156
D="$(git -C "$WT" -c user.name=Test -c user.email=test@example.com commit-tree -p HEAD -m "On GitHub" "HEAD^{tree}")"
merge "" "$D"
output="$(merged)"
status=$?
expect "A PR whose head the developer moved past the branch on GitHub is recorded" \
  '[ "$status" -eq 0 ] && ticked race-splits-01-screen && gone'

# A note without an estimate, and an Xcode status that can't be read
clean
ticket race-splits-02-export
ready race-export race-splits-02-export 153
merge
echo '{"mcpServers": {"xcode": {"command": "xcrun", "args": ["mcpbridge"]}}}' > "$WT/.mcp.json"
output="$(merged)"
status=$?
comment="PR #153, merged as \`${MERGE:0:7}\`: 3 counted lines. The ticket gives no estimate (\`estimate:\` in its frontmatter)."
expect "A status that can't be read warns, and the merge goes on" \
  '[ "$status" -eq 0 ] && says "Close it with XcodeCloseWorkspace if it does." && gone'
expect "A note without an estimate gets the size alone, saying so" \
  'done_with race-splits-02-export "$comment" && ticked race-splits-02-export'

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
ready race-step race-splits-01-screen 157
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
ready race-splits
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
expect "The run after it finishes" '[ "$status" -eq 0 ] && ticked race-splits-01-screen && gone'

# A task started before every step had to be given keeps a config with no after-merge, which a start now refuses: its
# merge runs nothing for the step, recorded as a skip, and finishes
clean
ready race-splits
jq 'del(.config.steps["after-merge"])' "$(state_file)" > "$TMP/state.json" && mv "$TMP/state.json" "$(state_file)"
merge
ran="$(grep -c "after-merge in" "$TMP/after/calls.log")"
output="$(merged)"
status=$?
expect "A merge on a config with no after-merge skips it, saying why, and finishes" '[ "$status" -eq 0 ] \
  && says "after-merge skipped: this task'"'"'s config, from before every step had to be given, has none" \
  && [ "$(grep -c "after-merge in" "$TMP/after/calls.log")" = "$ran" ] && ticked race-splits-01-screen && gone'

clean
ready race-splits
merge
git -C "$MAIN" worktree lock "$WT"
output="$(merged)"
status=$?
expect "A worktree git won't remove stops the run, with the ticket done and the worktree kept" \
  '[ "$status" -eq 1 ] && says "once fixed, run dev merged again" && ticked race-splits-01-screen && [ -d "$WT" ]'
git -C "$MAIN" worktree unlock "$WT"
stopped="$(grep -F "The run's review:" "$NOTE")"
run task.sh note "The worktree was locked"
run task.sh run-review --nothing-to-log --reason "the record, with the lock noted."
ran="$(grep -c "after-merge in" "$TMP/after/calls.log")"
output="$(merged)"
status=$?
comment="PR #151, merged as \`${MERGE:0:7}\`: 3 counted lines against the estimate of 250."
expect "The run after it removes the worktree, with one stamp on the line and one comment on the note" \
  '[ "$status" -eq 0 ] && ticked race-splits-01-screen && done_with race-splits-01-screen "$comment" && gone'
expect "and runs the after-merge step, which passed on the run before, no more" \
  '[ "$ran" = "1" ] && [ "$(grep -c "after-merge in" "$TMP/after/calls.log")" = "1" ]'
reviewed="The run's review: nothing to log: the record, with the lock noted."
expect "and writes the run's review again, as recorded since the run that stopped" \
  '[ "$stopped" = "The run'"'"'s review: not reviewed." ] && grep -qxF "$reviewed" "$NOTE" \
    && [ "$(grep -c "The run'"'"'s review:" "$NOTE")" = "1" ]'

# Two tickets merged at once in two worktrees: each run waits for the repository's lock, so neither writes over
# the other's tick
clean
ready race-splits race-splits-01-screen 151
merge
FIRST_WT="$WT"
ready race-export race-splits-02-export 152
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
  '[ "$status" = "0 0" ] && ticked race-splits-01-screen && ticked race-splits-02-export \
    && grep -qx "status: done" "$TMP/vault/summit/issues/race-splits-01-screen.md" \
    && grep -qx "status: done" "$TMP/vault/summit/issues/race-splits-02-export.md" \
    && [ ! -e "$FIRST_WT" ] && [ ! -e "$SECOND_WT" ]'

# In a project too, the main checkout's main is pulled from origin/main, which the next worktree starts from, and a
# merge that changed the thin package's pin runs the main checkout's dev install after the pull, saying so, or the
# pull would run the bump's tool on the version before's skills and doc. The main checkout is behind origin's main,
# as the developer's merge on GitHub leaves it
clean
ready race-pull race-splits-01-screen 170
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
output="$(merged)"
status=$?
expect "A project's main checkout is pulled from origin/main, and a merge that leaves the pin as it was installs nothing" \
  '[ "$status" -eq 0 ] && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ ! -e "$TMP/installs.log" ] && gone'
clean
ready race-bump race-splits-01-screen 171
bump 1.6.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
output="$(merged)"
status=$?
expect "A merge that changed the pin runs the main checkout's install by its bootstrap once it's pulled, saying so" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
  && says "The merge changed Scripts/Tool/Package.swift, so the main checkout is set up again on its pin: $MAIN/Scripts/dev install" \
  && gone'
unbump
# A branch git doesn't delete, once the worktree is removed, is left and named, and the main checkout is pulled and set
# up all the same, since no worktree is left to run merged.sh again in
clean
ready race-kept race-splits-01-screen 173
bump 1.8.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
touch "$MAIN/.git/refs/heads/feat/race-kept.lock"
output="$(merged)"
status=$?
rm -f "$MAIN/.git/refs/heads/feat/race-kept.lock"
expect "A branch git doesn't delete is named, with the main checkout pulled and set up all the same, and exit 1" \
  '[ "$status" -eq 1 ] && [ ! -e "$WT" ] && git -C "$MAIN" rev-parse --verify --quiet refs/heads/feat/race-kept > /dev/null \
    && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
    && says "Its branch is left, as git didn'"'"'t delete it: git -C $MAIN branch -D feat/race-kept" \
    && says "End your reply by asking the developer to run /compact"'
unbump
# A rebase merge whose pin bump is in an earlier copy than the last installs too, as the bump is read against main
# before the merge
clean
ready race-pin-copy race-splits-01-screen 174
bump 1.9.0
echo "struct Later {}" > "$WT/Summit/Later.swift"
git -C "$WT" add -A && git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Later"
BEFORE="$(git -C "$MAIN" rev-parse HEAD)"
merge rebase
git -C "$MAIN" checkout --quiet -B main "$BEFORE"
output="$(merged)"
status=$?
expect "A rebase merge whose pin bump is in an earlier copy runs the main checkout's install" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && [ "$(cat "$TMP/installs.log")" = "install in $MAIN at $MERGE" ] \
  && gone'
unbump
# A main checkout on another branch, or one whose main can't fast-forward, is named with the commands, the install's
# after the pull's, and nothing runs there
clean
ready race-bump-elsewhere race-splits-01-screen 172
bump 1.7.0
merge
git -C "$MAIN" checkout --quiet -b elsewhere HEAD~1
output="$(merged)"
status=$?
expect "A main checkout on another branch is named with the pull and the install to run, and nothing runs" \
  '[ "$status" -eq 0 ] && [ ! -e "$TMP/installs.log" ] && [ "$(git -C "$MAIN" branch --show-current)" = "elsewhere" ] \
    && says "not main, so it wasn'"'"'t pulled: ask the developer whether to switch it to main, and on their yes run git -C $MAIN switch main && git -C $MAIN pull --ff-only origin main && $MAIN/Scripts/dev install" \
    && gone'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D elsewhere
unbump
clean
ready race-bump-diverged race-splits-01-screen 173
bump 1.8.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Here only"
output="$(merged)"
status=$?
expect "A main checkout that can't fast-forward is named with the pull and the install to run, and nothing runs" \
  '[ "$status" -eq 0 ] && [ ! -e "$TMP/installs.log" ] \
    && says "t fast-forward to origin/main, which commits or changes of its own stop: ask the developer how to bring it there" \
    && says "then run git -C $MAIN pull --ff-only origin main && $MAIN/Scripts/dev install" && gone'
unbump

# A private layer's merges are its team's, whatever their method (Docs/options.md): a merge commit there is
# recorded with no warning of it, the main checkout's config being the one that makes the layer private
clean
ready race-layer race-splits-01-screen 158
merge
mkdir -p "$MAIN/.dev" && jq '.install.private = true' "$TMP/config.json" > "$MAIN/.dev/config.json"
output="$(merged)"
status=$?
rm "$MAIN/.dev/config.json"
expect "A private layer's merge commit is recorded with no warning of its method, which is its team's" \
  '[ "$status" -eq 0 ] && ! says "not squashed as the flow merges" && ticked race-splits-01-screen && gone'

# The main checkout has no worktree to remove, for a task started there before the start refused it: one started in
# a worktree, whose state the main checkout takes with its branch
clean
WT="$MAIN/.worktrees/race-main"
SLUG="race-main"
NUMBER=155
git -C "$MAIN" worktree add --quiet -b feat/race-main "$WT" origin/main
mkdir -p "$WT/.dev" && cp "$TMP/config.json" "$WT/.dev/config.json"
start
mkdir -p "$MAIN/.dev/tasks" && cp "$(state_file)" "$MAIN/.dev/tasks/"
git -C "$MAIN" worktree remove --force --force "$WT"
WT="$MAIN"
git -C "$MAIN" checkout --quiet feat/race-main
mkdir -p "$MAIN/.dev" && cp "$TMP/config.json" "$MAIN/.dev/config.json"
jq '.pr = {number: 155, url: "https://github.com/summit/summit-ios/pull/155"} | .ticket = ""' "$(state_file)" \
  > "$TMP/state.json" && mv "$TMP/state.json" "$(state_file)"
answer MERGED "$(git -C "$MAIN" rev-parse origin/main)" "$(git -C "$MAIN" rev-parse HEAD)"
output="$(merged "$MAIN")"
status=$?
expect "A task in the main checkout is refused, with no worktree to remove" \
  '[ "$status" -eq 1 ] && says "This is the main checkout, so there" && [ "$(stage S10)" = "pending" ]'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D feat/race-main
rm -rf "$MAIN/.dev/config.json" "$MAIN/.dev/tasks"

# In the framework's own repository, from here to the end: the merge that tags its changelog's version puts the
# release on the ticket's task line, and pulls the main checkout's main from origin/main, whatever upstream it
# tracks. Its main tracks another remote's here, which is behind, and the main checkout is behind origin's main
mkdir -p "$MAIN/Sources/DevFlow"
echo "// The tool" > "$MAIN/Sources/DevFlow/Tool.swift"
printf '# Changelog\n\n## 1.5.0\n\n- Before\n' > "$MAIN/CHANGELOG.md"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The framework"
git -C "$MAIN" push --quiet origin main
git init --quiet --bare "$TMP/other.git"
git -C "$MAIN" remote add other "$TMP/other.git"
git -C "$MAIN" push --quiet other main
git -C "$MAIN" fetch --quiet other
git -C "$MAIN" branch --quiet --set-upstream-to=other/main main
clean
ready race-release race-splits-01-screen 160
release 1.6.0
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" branch --quiet --set-upstream-to=other/main main
output="$(merged)"
status=$?
order="$(grep -o -F -e "Tagged PR" -e "after-merge passed" <<< "$output" | tr '\n' ' ')"
expect "The framework's merge that tags its version, before the after-merge step, puts the release on the ticket's task line" '[ "$status" -eq 0 ] \
  && says "as 1.6.0 and pushed it" && [ "$order" = "Tagged PR after-merge passed " ] && grep -qxF -- "- [x] Feature: Race splits, released as 1.6.0 (tagged 2026-11-04 as \`${MERGE:0:7}\`, PR #160) [[race-splits-01-screen]] ⏫ 🆔 rs-01 ⛔ rl-01 ✅ 2026-11-04" "$BACKLOG"'
expect "and pulls the main checkout's main from origin/main, not the upstream it tracks" \
  '[ "$(git -C "$MAIN" rev-parse main)" = "$MERGE" ] && gone'

# A merge whose version another merge tagged releases nothing, with a main checkout on another branch left on it
clean
ready race-notes race-splits-02-export 161
merge
git -C "$MAIN" checkout --quiet -b elsewhere
output="$(merged)"
status=$?
expect "A merge that tags no version leaves its task line without a release" '[ "$status" -eq 0 ] \
  && says "PR #161 releases nothing: its merge'"'"'s changelog names 1.6.0, as main'"'"'s did before it" \
  && grep -qxF -- "- [x] Feature: Splits export [[race-splits-02-export|Export]] 🔼 🆔 rs-02 ⛔ rs-01 ✅ 2026-11-04" "$BACKLOG"'
expect "A main checkout on another branch is warned of and left on it, with nothing pulled" \
  'says "The main checkout has elsewhere checked out, not main, so it wasn" \
    && says "t pulled: ask the developer whether to switch it to main, and on their yes run git -C $MAIN switch main" \
    && [ "$(git -C "$MAIN" branch --show-current)" = "elsewhere" ] && [ "$(git -C "$MAIN" rev-parse elsewhere)" = "$MERGE" ] && gone'
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D elsewhere

# The developer renames the version on GitHub, in a commit on the PR's head the branch doesn't have: the merge
# releases the version its merge commit's changelog names, while the worktree's still names 1.6.0, tagged already
clean
ready race-version race-splits-01-screen 165
GIT_INDEX_FILE="$TMP/index" git -C "$WT" read-tree HEAD
blob="$(sed 's/^## 1\.6\.0$/## 1.6.1/' "$WT/CHANGELOG.md" | git -C "$WT" hash-object -w --stdin)"
GIT_INDEX_FILE="$TMP/index" git -C "$WT" update-index --cacheinfo "100644,$blob,CHANGELOG.md"
D="$(git -C "$WT" -c user.name=Test -c user.email=test@example.com commit-tree -p HEAD -m "1.6.1" \
  "$(GIT_INDEX_FILE="$TMP/index" git -C "$WT" write-tree)")"
rm "$TMP/index"
merge "" "$D"
output="$(merged)"
status=$?
expect "A merge whose PR head changed the changelog's version on GitHub releases that version" '[ "$status" -eq 0 ] \
  && says "as 1.6.1 and pushed it" && [ "$(git -C "$TMP/origin.git" rev-parse 1.6.1)" = "$MERGE" ] \
  && grep -qF "released as 1.6.1 (tagged 2026-11-04 as \`${MERGE:0:7}\`, PR #165)" "$BACKLOG" && gone'

# A main with a commit of its own can't fast-forward: the pull warns, and the merge is recorded all the same
clean
ready race-diverged race-splits-01-screen 162
merge
git -C "$MAIN" checkout --quiet -B main HEAD~1
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Here only"
local_main="$(git -C "$MAIN" rev-parse main)"
output="$(merged)"
status=$?
expect "A main checkout that can't fast-forward is warned of and left as it was, with the merge recorded" \
  '[ "$status" -eq 0 ] && says "The main checkout" && says "then run git -C $MAIN pull --ff-only origin main" \
    && [ "$(git -C "$MAIN" rev-parse main)" = "$local_main" ] && ticked race-splits-01-screen && gone'
git -C "$MAIN" checkout --quiet -B main origin/main

# A tag the origin rejects stays here, with the merge recorded, and the next run pushes it rather than making it again
clean
ready race-rejected race-splits-01-screen 163
release 1.7.0
merge
printf '#!/bin/bash\nwhile read -r _ _ ref; do\n  case "$ref" in refs/tags/*) echo "tags are closed" >&2; exit 1 ;; esac\ndone\n' \
  > "$TMP/origin.git/hooks/pre-receive"
chmod +x "$TMP/origin.git/hooks/pre-receive"
output="$(merged)"
status=$?
expect "A tag the origin rejects is left here, with the merge recorded, saying the next run pushes it, and no agent's push" \
  '[ "$status" -eq 1 ] \
  && [ "$(git -C "$MAIN" rev-parse 1.7.0)" = "$MERGE" ] && [ -z "$(git -C "$TMP/origin.git" tag -l 1.7.0)" ] \
  && says "1.7.0 is tagged here but not pushed: record the merge again, which pushes it, or ask the developer to push it" \
  && ! says "git push" && [ "$(stage S10)" = "completed" ] && [ -d "$WT" ]'
rm "$TMP/origin.git/hooks/pre-receive"
output="$(merged)"
status=$?
expect "The next run pushes the tag left here, and finishes" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$TMP/origin.git" rev-parse 1.7.0)" = "$MERGE" ] && says "as 1.7.0 and pushed it" && gone'

# A tag here of another commit is refused, naming the one to delete, and the run after its deletion tags the merge
clean
ready race-retagged race-splits-01-screen 164
release 1.8.0
merge
git -C "$MAIN" tag 1.8.0 "$MERGE~1"
output="$(merged)"
status=$?
expect "A tag here of another commit is refused, naming the one to delete" '[ "$status" -eq 1 ] \
  && [ -z "$(git -C "$TMP/origin.git" tag -l 1.8.0)" ] && says "1.8.0 is tagged here on" \
  && says "delete that tag (git tag -d 1.8.0), then record the merge again" && [ -d "$WT" ]'
git -C "$MAIN" tag -d 1.8.0 > /dev/null
output="$(merged)"
status=$?
expect "The run after its deletion tags the merge" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$TMP/origin.git" rev-parse 1.8.0)" = "$MERGE" ] && says "as 1.8.0 and pushed it" && gone'

# Two PRs cut from one main, a release and a fix, merged in that order: the fix's merge, recorded first, names the
# release's version as its first parent does, so it releases nothing, and the release's own record tags its merge
clean
ready race-ahead race-splits-01-screen 166
release 1.9.0
ahead="$WT"
ready race-behind race-splits-02-export 167
behind="$WT"
WT="$ahead" SLUG=race-ahead NUMBER=166
merge
ahead_merge="$MERGE"
WT="$behind" SLUG=race-behind NUMBER=167
merge
output="$(merged)"
status=$?
expect "The fix merged after a release, recorded first, releases nothing and leaves the version untagged" \
  '[ "$status" -eq 0 ] && says "PR #167 releases nothing" && [ -z "$(git -C "$TMP/origin.git" tag -l 1.9.0)" ] \
    && [ -z "$(git -C "$MAIN" tag -l 1.9.0)" ] && ! grep -F "[[race-splits-02-export" "$BACKLOG" | grep -q "released as" && gone'
WT="$ahead" SLUG=race-ahead NUMBER=166 MERGE="$ahead_merge"
output="$(merged)"
status=$?
expect "The release's own record then tags its merge, not the fix's" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$TMP/origin.git" rev-parse 1.9.0)" = "$ahead_merge" ] \
  && grep -qF "released as 1.9.0 (tagged 2026-11-04 as \`${ahead_merge:0:7}\`, PR #166)" "$BACKLOG" && gone'

# A release's PR has no ticket: its merge ticks the backlog's Release: line of its version, with its release note
clean
echo "- [ ] Release: 1.10.0, the splits, as PR #168 🔼 🆔 r-1100" >> "$BACKLOG"
ready race-release-line "" 168
release 1.10.0
merge
output="$(merged)"
status=$?
expect "A release's PR, with no ticket, ticks its version's Release: line with its release note" '[ "$status" -eq 0 ] \
  && says "as 1.10.0 and pushed it" && says "Ticked the backlog'"'"'s Release: 1.10.0 line" \
  && grep -qxF -- "- [x] Release: 1.10.0, the splits, as PR #168, released as 1.10.0 (tagged 2026-11-04 as \`${MERGE:0:7}\`, PR #168) 🔼 🆔 r-1100 ✅ 2026-11-04" "$BACKLOG" \
  && ! says "No ticket to mark done" && gone'
under="$(grep -A3 -F -- "- [x] Release: 1.10.0" "$BACKLOG" | tail -n 3)"
expect "and its run's review in bullets under that line, since it has no ticket's note to keep it" \
  '[ "$(head -n 1 <<< "$under")" = "    - The run'"'"'s review: not reviewed. Its notes and anomalies:" ] \
    && sed -n 2p <<< "$under" | grep -qE "^        - [0-9T:-]+Z · Started with --no-ticket, as a chore with no ticket.s gates" \
    && tail -n 1 <<< "$under" | grep -qE "^        - [0-9T:-]+Z · Candidate 1 passed with --no-changelog-reason"'

# A release's merge whose worktree git won't remove stops with its line ticked, and the run after it writes the run's
# review under the line again, as recorded since
clean
echo "- [ ] Release: 1.10.1, the fix, as PR #171 🔼 🆔 r-1101" >> "$BACKLOG"
ready race-release-retry "" 171
release 1.10.1
merge
git -C "$MAIN" worktree lock "$WT"
output="$(merged)"
status=$?
under="$(grep -A1 -F -- "- [x] Release: 1.10.1" "$BACKLOG" | tail -n 1)"
expect "A release's merge whose worktree git won't remove stops, its line ticked with its run's review under it" \
  '[ "$status" -eq 1 ] && says "once fixed, run dev merged again" && [ -d "$WT" ] \
    && [ "$under" = "    - The run'"'"'s review: not reviewed. Its notes and anomalies:" ]'
git -C "$MAIN" worktree unlock "$WT"
run task.sh run-review --nothing-to-log --reason "the release's record"
output="$(merged)"
status=$?
release_line="$(grep -F -- "Release: 1.10.1" "$BACKLOG")"
under="$(grep -A2 -F -- "- [x] Release: 1.10.1" "$BACKLOG" | tail -n +2)"
expect "The run after it writes the run's review under the line again, with one stamp on the line" \
  '[ "$status" -eq 0 ] && gone && [ "$(grep -o "✅" <<< "$release_line" | wc -l | tr -d " ")" = "1" ] \
    && [ "$(head -n 1 <<< "$under")" = "    - The run'"'"'s review: nothing to log: the release'"'"'s record." ] \
    && ! grep -qE "not reviewed|^        - " <<< "$under"'

# With no Release: line of its version, it's refused among the first checks, before its tag, and recorded once the line
# is there
clean
ready race-release-none "" 169
release 1.11.0
merge
snapshot
output="$(merged)"
status=$?
expect "A release's PR with no Release: line of its version is refused before anything changes, naming the line" \
  '[ "$status" -eq 1 ] && says "No task line in $BACKLOG is Release: 1.11.0, the version the merge releases" \
    && [ -z "$(git -C "$TMP/origin.git" tag -l 1.11.0)" ] && unchanged'
echo "- [ ] Release: 1.11.0, the export 🔼 🆔 r-1110" >> "$BACKLOG"
output="$(merged)"
status=$?
expect "and recorded once the line is there" \
  '[ "$status" -eq 0 ] && says "as 1.11.0 and pushed it" && says "Ticked the backlog'"'"'s Release: 1.11.0 line" && gone'

# A clone that names no vault has no backlog to check: the release is recorded, its run's review in the main checkout's
# approved log, which keeps a task's without a ticket
clean
ready race-release-unnamed "" 170
release 1.11.1
merge
mv "$MAIN/.dev/.env" "$TMP/env.saved"
output="$(merged)"
status=$?
mv "$TMP/env.saved" "$MAIN/.dev/.env"
entry="$(tail -n 1 "$MAIN/.dev/approved.log")"
expect "A release in a clone that names no vault is recorded, with its run's review in the approved log" \
  '[ "$status" -eq 0 ] && says "as 1.11.1 and pushed it" && gone \
    && [ "$(jq -r "[.event, .branch, (.pr | tostring)] | join(\" / \")" <<< "$entry")" = "merged / feat/race-release-unnamed / 170" ] \
    && jq -r .review <<< "$entry" | head -n 1 | grep -q "^The run.s review: not reviewed\. Its notes and anomalies:$"'

# GitHub's "Update with rebase" replayed the PR's commits onto a newer main: its head holds the branch's commits as
# copies of the same patches, so the merge is recorded
clean
ready race-rebased race-splits-01-screen 168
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
  '[ "$status" -eq 0 ] && ticked race-splits-01-screen && gone'

# A branch with a merge of its own, whose changes no patch compares, holds more than the head GitHub rebased: its
# merge's own edit is in no PR, so the worktree stays
clean
ready race-merged-here race-splits-01-screen 169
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

# A project whose report stays off the PR, pr.report "local": the note keeps the full report, quoted under the merge's
# comment, built from the task's record, so it's there with no report file in the worktree
clean
jq '.pr.report = "local"' "$TMP/config.json" > "$TMP/local-report.json"
CONFIG_FILE="$TMP/local-report.json" ready race-local race-splits-01-screen 161
NOTE="$TMP/vault/summit/issues/race-splits-01-screen.md"
expect "With a local report, publish keeps it in the worktree" 'grep -qxF "## Local review" "$WT/.dev/review/161/report.md"'
rm -rf "$WT/.dev/review"
merge
output="$(merged)"
status=$?
expect "The note keeps the full report, quoted under the merge's comment, though the worktree's file is gone" \
  '[ "$status" -eq 0 ] && gone && done_with race-splits-01-screen "PR #161, merged as \`${MERGE:0:7}\`: $SIZE counted lines against the estimate of 250." \
    && grep -qxF "The local review'"'"'s report, kept off the PR:" "$NOTE" && grep -qE "^> Candidate 1, \`[0-9a-f]{7}\`" "$NOTE" \
    && grep -qF "> **Independent review** by" "$NOTE" && grep -qxF "> **Findings**, after 0 rounds of fixes:" "$NOTE"'
expect "Its heading isn't the note's, and the run's review still follows it" \
  '! grep -qF "## Local review" "$NOTE" && [ "$(grep -c "^The run'"'"'s review:" "$NOTE")" = "1" ] \
    && [ "$(tail -n 1 "$NOTE" | cut -c1-17)" != "> **Findings**, a" ]'
# A first publication whose report couldn't be written, merged before any retry: the PR is recorded, so the merge is
# too, and the note still gets the report
clean
REPORT_BLOCKED=1 CONFIG_FILE="$TMP/local-report.json" ready race-blocked race-splits-01-screen 162
expect "A first publication whose report can't be written records its PR, incomplete" \
  '[ "$(jq -r "\"\\(.pr.number) \\(.publications | last | .complete)\"" "$(state_file)")" = "162 false" ] \
    && [ "$(stage PR)" = "active" ] && grep -qF "its report couldn'"'"'t be written" "$TMP/setup.out"'
merge
output="$(merged)"
status=$?
expect "Merged before a retry, it's recorded all the same, with the report in the note" \
  '[ "$status" -eq 0 ] && gone && ticked race-splits-01-screen && grep -qE "^> Candidate 1, " "$NOTE" \
    && grep -qxF "The local review'"'"'s report, kept off the PR:" "$NOTE"'
# Without the option, the note gets no report
clean
ready race-plain race-splits-01-screen 163
merge
output="$(merged)"
status=$?
expect "Without pr.report, the note gets no report" \
  '[ "$status" -eq 0 ] && ! grep -qF "kept off the PR" "$NOTE" && ! grep -q "^> " "$NOTE"'

# A local commit re-applying one the PR reverted, made after GitHub rebased its head and never pushed, is in no PR,
# though git cherry would take it for the head's patch: the worktree stays
clean
ready race-reapplied race-splits-01-screen 170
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
ready race-restored race-splits-01-screen 174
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
ready race-edited race-splits-01-screen 175
for laps in Double Float; do
  sed -i '' "s/let laps: \[[A-Za-z]*\]/let laps: [$laps]/" "$WT/Summit/race-edited-$CHANGES.swift"
  git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Laps as $laps"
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
  '[ "$status" -eq 0 ] && ticked race-splits-01-screen && gone'

# A head the developer reset to an earlier candidate doesn't hold the later one publish.sh pushed, though the task
# records it as pushed: its commit is in no merged PR, so the worktree stays
clean
ready race-dropped race-splits-01-screen 176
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
ready race-readded race-splits-01-screen 177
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

# A release rebased onto main, a copy of each of its commits, is tagged on its last, against the version main named
# before the copies, and said to break the flow's squash merge
clean
ready race-rebase-release race-splits-01-screen 171
release 1.12.0
echo "// The pin" > "$WT/Summit/Pin.swift"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The pin"
merge rebase
output="$(merged)"
status=$?
expect "A release rebased onto main is tagged on its merge, saying the merge isn't the flow's squash" '[ "$status" -eq 0 ] \
  && says "as 1.12.0 and pushed it" && [ "$(git -C "$TMP/origin.git" rev-parse 1.12.0)" = "$MERGE" ] \
  && says "PR #171 was merged by a rebase of its commits, not squashed as the flow merges: its merge is recorded all the same" \
  && gone'

# With the developer's tag.gpgSign, the tag is unsigned, needing no editor or passphrase
clean
ready race-signed race-splits-01-screen 172
release 1.13.0
merge squash
git -C "$MAIN" config tag.gpgSign true
output="$(GIT_EDITOR=false merged)"
status=$?
git -C "$MAIN" config --unset tag.gpgSign
expect "With tag.gpgSign, the tag is made unsigned, with no editor" '[ "$status" -eq 0 ] && says "as 1.13.0 and pushed it" \
  && [ "$(git -C "$TMP/origin.git" cat-file -t 1.13.0)" = "commit" ] && gone'

# A release whose merge holds a changelog file, which a PR merged after it gathered the others, ships without it: it's
# left untagged, naming the file, for the next release to gather, and the record and the cleanup finish
clean
ready race-ungathered race-splits-01-screen 173
release 1.14.0
mkdir -p "$WT/Changes"
printf 'Kind: patch\n\n- Later\n' > "$WT/Changes/fix-later.md"
git -C "$WT" add -A
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A later PR's entry"
merge squash
output="$(merged)"
status=$?
expect "A merge that holds a changelog file isn't tagged, naming it, and its record finishes" '[ "$status" -eq 0 ] \
  && says "PR #173'"'"'s merge names 1.14.0, but holds Changes/fix-later.md, which it didn'"'"'t gather, so 1.14.0 isn'"'"'t tagged. CHANGELOG.md keeps 1.14.0 with no tag, and Templates/Tool/Package.swift pins it, which no project can fetch, and the next dev changes release gathers them as the version after it. Ask the developer whether to release that version now, or to leave 1.14.0 untagged until the next release" \
  && [ -z "$(git -C "$TMP/origin.git" tag -l 1.14.0)" ] && [ -z "$(git -C "$MAIN" tag -l 1.14.0)" ] \
  && ticked race-splits-01-screen && gone'

# A release's merge that brings in a commit tagged elsewhere, as a merge commit of another line's history does, is
# tagged with the version its changelog names, as any release's, and warned about as a merge commit: no tag it
# brought in is pushed, and none stands in for its own
clean
ready race-brought race-splits-01-screen 177
git -C "$MAIN" worktree add --quiet --detach "$TMP/elsewhere" origin/main
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Tagged elsewhere"
git -C "$MAIN" tag 1.14.9 "$(git -C "$TMP/elsewhere" rev-parse HEAD)"
git -C "$MAIN" worktree remove --force "$TMP/elsewhere"
git -C "$WT" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff --no-edit 1.14.9
# The release gathers the changelog file the case before left on main
git -C "$WT" rm --quiet -r Changes
release 1.15.0
merge
output="$(merged)"
status=$?
expect "A merge that brings in a commit tagged elsewhere is tagged with its changelog's version, and warned about as a merge commit" \
  '[ "$status" -eq 0 ] && says "Tagged PR #177'"'"'s merge ${MERGE:0:7} as 1.15.0 and pushed it" \
    && [ "$(git -C "$TMP/origin.git" rev-parse "1.15.0^{commit}")" = "$MERGE" ] \
    && [ -z "$(git -C "$TMP/origin.git" tag -l 1.14.9)" ] \
    && says "PR #177 was merged with a merge commit, not squashed as the flow merges" && gone'
git -C "$MAIN" tag -d 1.14.9 > /dev/null

# abandon <words>: the worktree's task.sh abandon, on the developer's words
abandon() {
  (cd "$WT" && ./Scripts/task.sh abandon --reason "$1" 2>&1)
}

# A task the developer drops, whose PR will never merge: task.sh abandon runs its after-merge step, then removes its
# worktree and local branch on their words, once what it pushed is gone. A PR that's open, the branch on origin and
# Xcode with the worktree's workspace open each refuse it, with nothing run or removed
clean
ready race-dropped race-splits-01-screen 181
NOTE="$TMP/vault/summit/issues/race-splits-01-screen.md"
xcode "$WT/Summit.xcworkspace"
output="$(abandon "Drop it")"
status=$?
rm "$WT/.mcp.json" "$TMP/fake/status.json"
expect "An abandon is refused while the PR is open, the branch is on origin and Xcode has the workspace open, naming each" \
  '[ "$status" -eq 1 ] && says "Nothing was removed:" && says "PR #181 is open: closing it is the developer'"'"'s" \
    && says "The branch feat/race-dropped is on origin: its removal is the developer'"'"'s" \
    && says "./Scripts/dev approved --reason \"<their words>\" -- git push origin --delete feat/race-dropped" \
    && says "Xcode has $WT/Summit.xcworkspace open, the worktree'"'"'s workspace, and keeps its DerivedData in use: close it with XcodeCloseWorkspace, then run dev task abandon again" \
    && [ -d "$WT" ] && ! grep -q "Task abandoned" "$NOTE" && [ ! -e "$TMP/after/calls.log" ]'
answer CLOSED "" "$(git -C "$WT" rev-parse HEAD)"
output="$(abandon "Drop it")"
status=$?
expect "and with the PR closed, while the branch is still on origin" '[ "$status" -eq 1 ] && ! says "PR #181" \
  && says "The branch feat/race-dropped is on origin" && [ -d "$WT" ]'
# An origin that doesn't answer leaves whether the branch is there unknown, so nothing goes
git -C "$MAIN" remote set-url origin "$TMP/missing.git"
output="$(abandon "Drop it")"
status=$?
git -C "$MAIN" remote set-url origin "$TMP/origin.git"
expect "and while origin doesn't answer, since whether the branch is there isn't known" '[ "$status" -eq 1 ] \
  && says "Couldn'"'"'t read origin'"'"'s branches, so whether feat/race-dropped is there isn'"'"'t known" && [ -d "$WT" ]'
# The branch removed on origin's side, as on GitHub or from another clone, which leaves its ref in this clone: the
# commits that go are counted against origin as fetched now, so the branch's own commit is among them
git -C "$TMP/origin.git" update-ref -d refs/heads/feat/race-dropped
[ -n "$(git -C "$MAIN" rev-parse --verify --quiet refs/remotes/origin/feat/race-dropped)" ] || {
  echo "Setup failed: the clone has no stale ref of the branch"
  exit 1
}
echo "// Not committed" > "$WT/Summit/Draft.swift"
# An after-merge step that fails stops it, before anything is recorded or removed
touch "$TMP/fake/fail-after-merge"
output="$(abandon "Drop it, we start over")"
status=$?
rm "$TMP/fake/fail-after-merge"
expect "An after-merge step that fails stops the abandon, with nothing recorded or removed" \
  '[ "$status" -eq 1 ] && says "after-merge at S9 exited with 1" && [ -d "$WT" ] && ! grep -q "Task abandoned" "$NOTE" \
    && [ "$(wc -l < "$TMP/after/calls.log")" -eq 1 ]'
output="$(abandon "Drop it, we start over")"
status=$?
expect "Once both are gone, it runs the step again, says what goes, removes the worktree and the branch, and leaves the words on the ticket, still ready" \
  '[ "$status" -eq 0 ] && grep -qxF "after-merge in $WT" "$TMP/after/calls.log" && [ "$(wc -l < "$TMP/after/calls.log")" -eq 2 ] \
    && says "With the worktree go 1 commit(s) that aren'"'"'t on origin, and the changes no commit holds: ?? Summit/Draft.swift" \
    && says "The task is abandoned, and its worktree and branch are removed" && gone \
    && grep -qxF "> Drop it, we start over" "$NOTE" && grep -q "^### .* — Task abandoned on feat/race-dropped$" "$NOTE" \
    && grep -qxF "status: ready-for-agent" "$NOTE" && grep -qF -- "- [ ] Feature: Race splits [[race-splits-01-screen]]" "$BACKLOG"'

# The ticket, left ready, started again on the same branch the same day and dropped again: the note keeps both
# reasons, each under its own comment
ready race-dropped race-splits-01-screen 185
answer CLOSED "" "$(git -C "$WT" rev-parse HEAD)"
git -C "$MAIN" push --quiet origin --delete feat/race-dropped
output="$(abandon "Dropped again, for good")"
status=$?
expect "A second abandon of the same branch on the same day records its own words, beside the first's" \
  '[ "$status" -eq 0 ] && gone && grep -qxF "> Drop it, we start over" "$NOTE" && grep -qxF "> Dropped again, for good" "$NOTE" \
    && [ "$(grep -c "^### .* — Task abandoned on feat/race-dropped$" "$NOTE")" = 2 ]'

# A merged PR's task is merged.sh's to record, never abandoned
clean
ready race-merged race-splits-01-screen 182
merge squash
output="$(abandon "Drop it")"
status=$?
expect "A merged PR's task isn't abandoned, naming merged.sh" '[ "$status" -eq 1 ] && [ -d "$WT" ] \
  && says "PR #182 is merged, so its task isn'"'"'t abandoned: ./Scripts/dev merged records it"'

# A ticket's note that can't be written, as one moved in the vault, refuses the abandon before its step runs, naming
# task.sh ticket --path, and so does another runner holding the worktree's lock, as a background flow.sh does
clean
ready race-held race-splits-01-screen 185
answer CLOSED "" "$(git -C "$WT" rev-parse HEAD)"
git -C "$MAIN" push --quiet origin --delete feat/race-held
NOTE="$TMP/vault/summit/issues/race-splits-01-screen.md"
mv "$NOTE" "$TMP/moved.md"
output="$(abandon "Drop it")"
status=$?
mv "$TMP/moved.md" "$NOTE"
expect "An abandon whose ticket's note can't be written is refused before its step runs, naming task.sh ticket --path" \
  '[ "$status" -eq 1 ] && says "Nothing was removed:" \
    && says "The ticket'"'"'s note can'"'"'t be written: $NOTE. A note moved or renamed in the vault is pointed at with ./Scripts/dev task ticket --path <note> --reason <why>" \
    && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ]'
# The note is replaced whole in its folder, so a folder that can't be written refuses it too
chmod a-w "$(dirname "$NOTE")"
output="$(abandon "Drop it")"
status=$?
chmod u+w "$(dirname "$NOTE")"
expect "and so is one whose note's folder can't be written, though the note can" \
  '[ "$status" -eq 1 ] && says "The ticket'"'"'s note can'"'"'t be written: $NOTE" && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ]'
python3 -I -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); f.truncate(0); f.write("dev flow (process 4242)\n")
f.flush(); print("held", flush=True); time.sleep(20)' "$WT/.dev/tasks/flow.lock" > "$TMP/held" &
holder=$!
until grep -q held "$TMP/held" 2> /dev/null; do sleep 0.1; done
output="$(abandon "Drop it")"
status=$?
kill "$holder" 2> /dev/null
wait "$holder" 2> /dev/null
expect "and so is one while another runner holds the worktree's lock, naming it" \
  '[ "$status" -eq 1 ] && says "dev flow (process 4242) is already advancing this worktree'"'"'s task. One runs at a time." \
    && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ]'

# A task with no ticket leaves the words in the main checkout's log of approved steps. A removal git refuses, as of a
# locked worktree, stops the abandon after its step, which a rerun at the same stage doesn't run again, while a merge
# after it, the developer having changed their mind, runs it at S10
clean
ready race-chore "" 183
answer CLOSED "" "$(git -C "$WT" rev-parse HEAD)"
git -C "$MAIN" push --quiet origin --delete feat/race-chore
git -C "$MAIN" worktree lock "$WT"
output="$(abandon "Drop the chore")"
status=$?
expect "A task with no ticket leaves the developer's words in the main checkout's approved log, and a removal git refuses keeps the worktree" \
  '[ "$status" -eq 1 ] && says "Couldn'"'"'t remove the worktree" && [ -d "$WT" ] && [ "$(wc -l < "$TMP/after/calls.log")" -eq 1 ] \
    && [ "$(tail -n 1 "$MAIN/.dev/approved.log" | jq -r "[.event, .branch, .stage, .reason] | join(\" / \")")" = "abandon / feat/race-chore / S9 / Drop the chore" ]'
output="$(abandon "Drop the chore")"
status=$?
expect "A rerun at the same stage doesn't run the step again" \
  '[ "$status" -eq 1 ] && says "Couldn'"'"'t remove the worktree" && [ "$(wc -l < "$TMP/after/calls.log")" -eq 1 ]'
git -C "$MAIN" worktree unlock "$WT"
merge squash
output="$(merged)"
status=$?
entry="$(tail -n 1 "$MAIN/.dev/approved.log")"
expect "A merge after it runs the step at S10, and keeps the run's review of a task with no ticket in the approved log" \
  '[ "$status" -eq 0 ] && gone && [ "$(wc -l < "$TMP/after/calls.log")" -eq 2 ] \
    && [ "$(jq -r "[.event, .branch, (.pr | tostring)] | join(\" / \")" <<< "$entry")" = "merged / feat/race-chore / 183" ] \
    && jq -r .review <<< "$entry" | head -n 1 | grep -q "^The run.s review: not reviewed\."'

# Nothing to abandon without a reason, or in the main checkout
clean
ready race-kept race-splits-01-screen 184
output="$(cd "$WT" && ./Scripts/task.sh abandon 2>&1)"
status=$?
expect "An abandon with no reason is refused, asking for the developer's words" '[ "$status" -eq 1 ] && [ -d "$WT" ] \
  && says "Record what the developer said: dev task abandon --reason <the developer'"'"'s words>"'
output="$(cd "$MAIN" && ./Scripts/task.sh abandon --reason "Drop it" 2>&1)"
status=$?
expect "The main checkout has no worktree to abandon" '[ "$status" -eq 1 ] && says "This is the main checkout, so there'"'"'s no worktree to remove"'

# A worktree whose start was refused, here as no agents' hook saw it, saved no task, and leaves its records in
# .dev/tasks/, which the hook keeps an agent from removing: it's abandoned after the same refusals, running the
# after-merge step of the config HEAD commits, unrecorded, with the words in the main checkout's approved log
clean
SLUG=race-unstarted
WT="$MAIN/.worktrees/$SLUG"
git -C "$MAIN" worktree add --quiet -b "feat/$SLUG" "$WT" origin/main
mkdir -p "$WT/.dev" && cp "$TMP/config.json" "$WT/.dev/config.json"
(cd "$WT" && ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/chore.md" > /dev/null 2>&1)
[ ! -e "$(state_file)" ] && [ -n "$(ls -A "$WT/.dev/tasks")" ] || {
  echo "Setup failed: the refused start saved a task, or left no records"
  exit 1
}
git -C "$MAIN" push --quiet origin "feat/$SLUG"
output="$(abandon "Drop it, it never started")"
status=$?
expect "A worktree with no saved task is refused while its branch is on origin, with no step run" \
  '[ "$status" -eq 1 ] && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ] \
  && says "The branch feat/race-unstarted is on origin: its removal is the developer'"'"'s"'
git -C "$MAIN" push --quiet origin --delete "feat/$SLUG"
# The stand-in's .dev/ is one git ignores, so HEAD commits no config to read the step from: nothing runs or goes
output="$(abandon "Drop it, it never started")"
status=$?
expect "and while HEAD commits no config to read its after-merge step from, with nothing run" \
  '[ "$status" -eq 1 ] && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ] \
    && says "HEAD commits no .dev/config.json that parses, so the after-merge step a worktree with no task runs from it can'"'"'t run"'
git -C "$WT" add -f .dev/config.json
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The config"
# A step that fails keeps what it did, here its logged call, and stops the abandon with nothing removed or recorded
touch "$TMP/fake/fail-after-merge"
output="$(abandon "Drop it, it never started")"
status=$?
rm "$TMP/fake/fail-after-merge"
expect "Its after-merge step runs, and one that fails keeps the worktree, its branch and the step's log, recording nothing" \
  '[ "$status" -eq 1 ] && says "after-merge at the abandon exited with 1" \
    && says "Nothing was removed, and what the step did stays: dev task abandon runs it again" \
    && [ -d "$WT" ] && git -C "$MAIN" rev-parse --verify --quiet "feat/$SLUG" > /dev/null \
    && [ "$(wc -l < "$TMP/after/calls.log")" -eq 1 ] && ls "$WT"/.dev/tasks/*/steps/*-after-merge.log > /dev/null 2>&1 \
    && ! grep -qs "feat/race-unstarted" "$MAIN/.dev/approved.log"'
output="$(abandon "Drop it, it never started")"
status=$?
expect "and a rerun runs it again, then abandons it, with the words in the main checkout's approved log" \
  '[ "$status" -eq 0 ] && gone && [ "$(wc -l < "$TMP/after/calls.log")" -eq 2 ] \
    && [ "$(tail -n 1 "$TMP/after/calls.log")" = "after-merge in $WT" ] \
    && [ "$(tail -n 1 "$MAIN/.dev/approved.log" | jq -r "[.event, .branch, (.stage | tostring), .reason] | join(\" / \")")" = "abandon / feat/race-unstarted / null / Drop it, it never started" ]'
# A branch whose config HEAD commits malformed refuses it with nothing run, though the working copy's parses, and one
# that commits a config that parses runs its step, whatever the working copy holds
clean
SLUG=race-committed
WT="$MAIN/.worktrees/$SLUG"
git -C "$MAIN" worktree add --quiet -b "feat/$SLUG" "$WT" origin/main
mkdir -p "$WT/.dev" && echo "{" > "$WT/.dev/config.json"
git -C "$WT" add -f .dev/config.json
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A broken config"
cp "$TMP/config.json" "$WT/.dev/config.json"
output="$(abandon "Drop it, its config broke")"
status=$?
expect "A worktree with no saved task whose HEAD commits a malformed config is refused, with nothing run" \
  '[ "$status" -eq 1 ] && [ -d "$WT" ] && [ ! -e "$TMP/after/calls.log" ] \
    && says "HEAD commits no .dev/config.json that parses"'
git -C "$WT" add -f .dev/config.json
git -C "$WT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The config"
for broken in "{" ""; do
  if [ -n "$broken" ]; then echo "$broken" > "$WT/.dev/config.json"; else rm "$WT/.dev/config.json"; fi
  touch "$TMP/fake/fail-after-merge"
  output="$(abandon "Drop it, its config broke")"
  status=$?
  rm "$TMP/fake/fail-after-merge"
  expect "A worktree with no saved task runs the step its committed config names, with the working copy's ${broken:+malformed}${broken:-deleted}" \
    '[ "$status" -eq 1 ] && says "after-merge at the abandon exited with 1" && [ -d "$WT" ] \
      && [ "$(tail -n 1 "$TMP/after/calls.log")" = "after-merge in $WT" ]'
done
output="$(abandon "Drop it, its config broke")"
status=$?
expect "and is abandoned once it passes" '[ "$status" -eq 0 ] && gone'

echo
if [ "$failures" -eq 0 ]; then
  echo "All merged tests passed."
else
  echo "$failures merged test(s) failed."
  exit 1
fi
