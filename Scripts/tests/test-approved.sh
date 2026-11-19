#!/bin/bash
# Regression tests for approved.sh: a step run on the developer's recorded yes, its record on the task or in the main
# checkout's log, its exit status, what it refuses before anything runs, and the agents' hook around it. Its grammar,
# case by case, is in Tests/DevFlowTests/ApprovedTests.swift
#
# Usage: ./Scripts/tests/test-approved.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'chmod -R u+w "$TMP" 2> /dev/null; rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# Stand-ins for the reviewers' CLIs, which a ticket's start checks this computer can run
mkdir -p "$TMP/agents" "$TMP/bin"
printf '#!/bin/bash\n[[ " $* " == *" mcp list "* ]] && echo "[]"\nexit 0\n' > "$TMP/agents/codex"
printf '#!/bin/bash\n' > "$TMP/agents/claude"
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1

# A main checkout with its origin, and a ticket's worktree, feat/approved-test, whose task the hook saw start
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)"
mkdir -p "$MAIN/Scripts" "$MAIN/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/approved.sh" "$MAIN/Scripts/"
cp "$SCRIPTS/tests/config.json" "$MAIN/.dev/config.json"
printf '.dev/\nScripts/\n' >> "$MAIN/.git/info/exclude"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b feat/approved-test "$TMP/worktree" origin/main
REPO="$(cd "$TMP/worktree" && pwd -P)"
mkdir -p "$REPO/Scripts/hooks" "$REPO/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/approved.sh" "$SCRIPTS/flow.sh" "$SCRIPTS/task.sh" "$SCRIPTS/pr-size.sh" "$REPO/Scripts/"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$REPO/Scripts/hooks/"
git -C "$REPO" config core.hooksPath Scripts/hooks
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"
STATE="$REPO/.dev/tasks/feat-approved-test.json"
LOG="$MAIN/.dev/approved.log"

# The fake gh logs each call, and its step's name says what it does: fail, sleep as its own process, lock the task's
# records while it runs, or take its time and exit with a status of its own
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
echo "\$*" >> "$TMP/gh.log"
case "\$*" in
  "release delete fails"*) exit 3 ;;
  "release delete sleeps"*) echo \$\$ > "$TMP/child.pid"; exec sleep 30 ;;
  "release delete locks"*) chmod a-w "$REPO/.dev/tasks"; exit 0 ;;
  "release delete slow"*) sleep 2; exit 11 ;;
  "release delete quick"*) sleep 0.3; exit 12 ;;
esac
exit 0
EOF
chmod +x "$TMP/bin/gh"
touch "$TMP/gh.log"

hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# The session's transcript as Claude Code writes it, where the developer typed their yes
printf '%s\n' '{"type": "user", "origin": {"kind": "human"}, "message": {"role": "user", "content": "Yes, go up to 650"}}' \
  > "$TMP/transcript.jsonl"

# hook <agent id, or empty for the session's own call> <command>: the agents' hook given a Bash call in the worktree,
# with the session's transcript
hook() {
  python3 -I -c 'import json, sys
call = {"hook_event_name": "PreToolUse", "tool_name": "Bash", "session_id": "s", "cwd": sys.argv[1],
  "transcript_path": sys.argv[4], "tool_input": {"command": sys.argv[3]}}
call.update({"agent_id": sys.argv[2]} if sys.argv[2] else {})
print(json.dumps(call))' "$REPO" "$1" "$2" "$TMP/transcript.jsonl" | "$DEV_FLOW_TOOL" pre-tool-use 2>&1
}

# approved <folder> <args...>: the folder's own approved.sh, with the fake gh first on the PATH
approved() {
  local folder="$1"
  shift
  (cd "$folder" && env PATH="$TMP/bin:$PATH" ./Scripts/approved.sh "$@" 2>&1)
}

# in_background <name> <folder> <args...>: approved.sh as its own process, whose id the shim's exec makes the tool's
in_background() {
  local name="$1" folder="$2"
  shift 2
  (cd "$folder" && exec env PATH="$TMP/bin:$PATH" ./Scripts/approved.sh "$@") > "$TMP/$name.log" 2>&1 &
}

# the child's process, once the fake gh has started as it
child() {
  for _ in $(seq 100); do
    [ -s "$TMP/child.pid" ] && break
    sleep 0.1
  done
  cat "$TMP/child.pid" 2> /dev/null
}

state() {
  jq -r "$1" "$STATE"
}

calls() {
  wc -l < "$TMP/gh.log" | tr -d ' '
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

expect() {
  local name="$1"
  shift
  if "$@"; then
    pass "$name"
  else
    fail "$name" "exit ${status:-}
${output:-}"
  fi
}

printf '# Chore\n\nRemove the leftover branch.\n' > "$TMP/ticket.md"
start=("$REPO/Scripts/flow.sh" start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")
hook_sees "$REPO" "${start[@]}" > /dev/null
if ! env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" "${start[@]}" > "$TMP/start.log" 2>&1; then
  echo "FAIL: the task didn't start"
  sed 's/^/    /' "$TMP/start.log"
  exit 1
fi

# A step on the task: recorded before it runs, with its id, its stage and the developer's words, then its status
output="$(approved "$REPO" --reason "Yes, delete the release" -- gh release delete v1 --yes)"
status=$?
expect "a step a yes allows runs, and the task records it with the developer's words and its status" \
  test "$status" -eq 0 -a "$(state '.approved[0] | "\(.id) \(.stage) \(.status) \(.reason)"')" = "A1 S1 0 Yes, delete the release" \
  -a "$(state '.approved[0].command | join(" ")')" = "gh release delete v1 --yes" \
  -a "$(tail -1 "$TMP/gh.log")" = "release delete v1 --yes"
output="$("$REPO/Scripts/task.sh" status 2>&1)"
expect "the checklist shows the step, as the reviewer's handoff does" \
  grep -qF "Ran on the developer's yes at S1: \`gh release delete v1 --yes\`, exit 0: Yes, delete the release" <<< "$output"

output="$(approved "$REPO" --reason "Yes" -- gh release delete fails --yes)"
status=$?
expect "a step that fails exits with its status, which the task records" \
  test "$status" -eq 3 -a "$(state '.approved[1] | "\(.id) \(.status)"')" = "A2 3"

before="$(calls)"
output="$(approved "$REPO" --reason "Yes" -- gh pr merge 1)"
status=$?
expect "a step no yes allows is refused before anything runs or is recorded" \
  test "$status" -eq 1 -a "$(state '.approved | length')" = "2" -a "$(calls)" = "$before" \
  -a -n "$(grep -F "dev approved runs only the steps a developer's yes allows" <<< "$output")"
output="$(approved "$REPO" --reason " " -- gh release delete v1)"
status=$?
expect "an empty reason is refused" test "$status" -eq 1 -a -n "$(grep -F "it's empty" <<< "$output")"
output="$(approved "$REPO" -- gh release delete v1)"
status=$?
expect "a step without the developer's words is refused" \
  test "$status" -eq 1 -a -n "$(grep -F "Give the developer's words and the step" <<< "$output")" -a "$(calls)" = "$before"

# A branch's removal, through the pre-push hook, which lets a deletion through
git --git-dir="$TMP/origin.git" update-ref refs/heads/feat/old "$(git -C "$MAIN" rev-parse HEAD)"
output="$(approved "$REPO" --reason "Yes, remove it" -- git push origin --delete feat/old)"
status=$?
expect "a branch's removal runs through the pre-push hook" \
  test "$status" -eq 0 -a -z "$(git --git-dir="$TMP/origin.git" branch --list feat/old)"
output="$(approved "$REPO" --reason "Yes" -- git push origin --delete main)"
status=$?
expect "main's removal is refused, and main stays" \
  test "$status" -eq 1 -a -n "$(git --git-dir="$TMP/origin.git" rev-parse --verify --quiet refs/heads/main)"

# A branch goes as refs/heads/<name>, so a tag of its name stays, and so does a tag only the remote holds
sha="$(git -C "$MAIN" rev-parse HEAD)"
git --git-dir="$TMP/origin.git" update-ref refs/heads/v9 "$sha"
git --git-dir="$TMP/origin.git" update-ref refs/tags/v9 "$sha"
git --git-dir="$TMP/origin.git" update-ref refs/tags/v8 "$sha"
output="$(approved "$REPO" --reason "Yes, remove the branch v9" -- git push origin --delete v9)"
status=$?
expect "a branch named like a tag goes, and the tag of its name stays" \
  test "$status" -eq 0 -a -z "$(git --git-dir="$TMP/origin.git" branch --list v9)" \
  -a -n "$(git --git-dir="$TMP/origin.git" tag --list v9)" \
  -a "$(state '.approved[-1].command | join(" ")')" = "git push origin --delete refs/heads/v9"
output="$(approved "$REPO" --reason "Yes" -- git push origin --delete v8)"
status=$?
expect "a tag only the remote holds stays, since its name is no branch there, which git reads as nothing to delete" \
  test -n "$(git --git-dir="$TMP/origin.git" tag --list v8)" \
  -a "$(state '.approved[-1].command | join(" ")')" = "git push origin --delete refs/heads/v8"

# A project's release tag, of a commit on origin/main, through the pre-push hook, which lets a tag through. It goes as
# refs/tags/<tag>, alone, whatever push.followTags says, and a tag of a commit main doesn't have is refused before
# anything is pushed
git -C "$REPO" tag v1.2.0 origin/main
git -C "$REPO" -c user.name=Test -c user.email=test@example.com tag -a v1.1.0 -m "1.1.0" origin/main
git -C "$REPO" config push.followTags true
output="$(approved "$REPO" --reason "Yes, tag 1.2.0" -- git push origin v1.2.0)"
status=$?
git -C "$REPO" config --unset push.followTags
expect "a project's release tag of a main commit is pushed alone on the developer's yes, and the task records it" \
  test "$status" -eq 0 \
  -a "$(git --git-dir="$TMP/origin.git" rev-parse --verify --quiet refs/tags/v1.2.0)" = "$(git -C "$MAIN" rev-parse origin/main)" \
  -a -z "$(git --git-dir="$TMP/origin.git" tag --list v1.1.0)" \
  -a "$(state '.approved[-1] | "\(.command | join(" ")) \(.status) \(.reason)"')" = "git push --no-follow-tags origin refs/tags/v1.2.0 0 Yes, tag 1.2.0"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Unreleased"
git -C "$REPO" tag v1.3.0
output="$(approved "$REPO" --reason "Yes, tag 1.3.0" -- git push origin v1.3.0)"
status=$?
expect "a tag of a commit main doesn't have is refused, and nothing is pushed" \
  test "$status" -eq 1 -a -z "$(git --git-dir="$TMP/origin.git" tag --list v1.3.0)" \
  -a -n "$(grep -F "isn't on origin/main" <<< "$output")"

# A size past the limit: the size check run with the developer's words, which records their approval up to its count
mkdir -p "$REPO/Kit/Sources/Kit"
for i in $(seq 1 600); do echo "let value$i = $i"; done > "$REPO/Kit/Sources/Kit/Big.swift"
git -C "$REPO" add -A && git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Big"
reason="One PR, by the developer's choice"
output="$(approved "$REPO" --reason "$reason" -- PR_SIZE_OVERRIDE="$reason" ./Scripts/dev pr-size)"
status=$?
expect "a size past the limit without a count is refused, recording nothing, naming --up-to" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals // [] | length')" = "0" \
  -a -n "$(grep -F "give it with --up-to <count>" <<< "$output")"
output="$(cd "$REPO" && env PR_SIZE_OVERRIDE="$reason" ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "and so is the size check run with the override and no count" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals // [] | length')" = "0" \
  -a -n "$(grep -F 'PR_SIZE_OVERRIDE approves a count, with room for the local review'"'"'s fixes: ./Scripts/dev approved --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>' <<< "$output")"

# Up to the count the developer gives, with room for the local review's fixes: the later checks pass up to it, and
# only a count past it asks again. A count below the size measured approves nothing
reason="Up to 650, for the review's fixes"
output="$(approved "$REPO" --reason "$reason" -- PR_SIZE_OVERRIDE="$reason" ./Scripts/dev pr-size --up-to 650)"
status=$?
expect "a size past the limit approved up to a count is recorded up to that count" \
  test "$status" -eq 0 -a "$(state '.sizeApprovals[-1] | "\(.count) \(.reason)"')" = "650 $reason" \
  -a -n "$(grep -F "pass up to 650 lines" <<< "$output")"
for i in $(seq 601 650); do echo "let value$i = $i"; done >> "$REPO/Kit/Sources/Kit/Big.swift"
git -C "$REPO" add -A && git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Fixes"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "the review's fixes pass the size check up to that count, without asking again" \
  test "$status" -eq 0 -a -n "$(grep -F "650 / 300 added lines" <<< "$output")" \
  -a -n "$(grep -F "within the 650 lines the developer approved" <<< "$output")"
echo "let value651 = 651" >> "$REPO/Kit/Sources/Kit/Big.swift"
git -C "$REPO" add -A && git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "More"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "a count past it fails, and says to ask for a count again" \
  test "$status" -eq 1 -a -n "$(grep -F "past the 650 lines the developer approved" <<< "$output")" \
  -a -n "$(grep -F -- 'PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>' <<< "$output")"
output="$(approved "$REPO" --reason "Up to 640" -- PR_SIZE_OVERRIDE="Up to 640" ./Scripts/dev pr-size --up-to 640)"
status=$?
expect "a count below the size measured fails the check and records nothing" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals | length')" = "1" -a "$(state '.sizeApprovals[-1].count')" = "650" \
  -a -n "$(grep -F "651 / 300 added lines" <<< "$output")" -a -n "$(grep -F "past the 640 lines the developer approved" <<< "$output")"
output="$(cd "$REPO" && ./Scripts/pr-size.sh --up-to 700 2>&1)"
status=$?
expect "--up-to without the developer's approval is refused" \
  test "$status" -eq 1 -a -n "$(grep -F -- "--up-to is the count of the developer's approval" <<< "$output")"
# Within the limit too, a count below the size measured fails the check and records nothing
head -n 400 "$REPO/Kit/Sources/Kit/Big.swift" > "$TMP/big.swift" && mv "$TMP/big.swift" "$REPO/Kit/Sources/Kit/Big.swift"
git -C "$REPO" add -A && git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Smaller"
output="$(approved "$REPO" --reason "Up to 350" -- PR_SIZE_OVERRIDE="Up to 350" ./Scripts/dev pr-size --up-to 350)"
status=$?
expect "within the limit too, a count below the size measured fails the check and records nothing" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals | length')" = "1" \
  -a -n "$(grep -F "PR size: 400 / 300 added lines of logic and infrastructure, past the 350 lines the developer approved" <<< "$output")"

# A yes to a count past the limit, given while the size is still within it, holds once the review's fixes get there;
# a count within the limit records nothing, and says so
output="$(approved "$REPO" --reason "Up to 480" -- PR_SIZE_OVERRIDE="Up to 480" ./Scripts/dev pr-size --up-to 480)"
status=$?
expect "a count within the limit records nothing, and says so" \
  test "$status" -eq 0 -a "$(state '.sizeApprovals | length')" = "1" \
  -a -n "$(grep -F "Nothing is recorded: 480 lines are within the 500-line limit" <<< "$output")"
reason="Up to 700, for the review's fixes"
output="$(approved "$REPO" --reason "$reason" -- PR_SIZE_OVERRIDE="$reason" ./Scripts/dev pr-size --up-to 700)"
status=$?
expect "a count past the limit, given while the size is within it, is recorded up to that count" \
  test "$status" -eq 0 -a "$(state '.sizeApprovals[-1] | "\(.count) \(.reason)"')" = "700 $reason" \
  -a -n "$(grep -F "pass up to 700 lines" <<< "$output")" -a -n "$(grep -F "PR size: 400 / 300" <<< "$output")"

output="$(approved "$REPO" --reason "$reason" -- PR_SIZE_OVERRIDE="$reason" ./Scripts/pr-size.sh --up-to 750)"
status=$?
expect "approved.sh takes the size check by the bootstrap alone: the shim's call is refused, naming it, and records nothing" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals[-1].count')" = "700" -a -z "$(grep -F "PR size:" <<< "$output")" \
  -a -n "$(grep -F "./Scripts/pr-size.sh isn't a checkout's Scripts/dev pr-size" <<< "$output")" \
  -a -n "$(grep -F 'PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count> [<commit>]' <<< "$output")"

# The agents' hook around it
output="$(hook "" "./Scripts/approved.sh --reason \"Yes\" -- PR_SIZE_OVERRIDE=\"Yes\" ./Scripts/pr-size.sh")"
status=$?
expect "the hook passes the session's approved.sh call" test "$status" -eq 0
output="$(hook "" "PR_SIZE_OVERRIDE=\"Yes\" ./Scripts/pr-size.sh")"
status=$?
expect "the hook still denies the size approval an agent runs itself, naming approved.sh" \
  test "$status" -eq 2 -a -n "$(grep -F "./Scripts/dev approved --reason" <<< "$output")"
output="$(hook "agent-1" "./Scripts/approved.sh --reason \"Yes\" -- gh release delete v1")"
status=$?
expect "the hook denies approved.sh in a subagent's call" \
  test "$status" -eq 2 -a -n "$(grep -F "hand the step back to it" <<< "$output")"
output="$(hook "agent-1" "timeout 600 ./Scripts/approved.sh --reason \"Yes\" -- PR_SIZE_OVERRIDE=\"Yes\" ./Scripts/pr-size.sh --up-to 650")"
status=$?
expect "the hook denies approved.sh behind a wrapper in a subagent's call too" \
  test "$status" -eq 2 -a -n "$(grep -F "hand the step back to it" <<< "$output")"
output="$(hook "" "nice ./Scripts/approved.sh --reason \"Yes\" -- git push origin --delete feat/old")"
status=$?
expect "and passes the session's own call behind one, whose step approved.sh reads" test "$status" -eq 0
output="$(hook "agent-1" "git status")"
status=$?
expect "a subagent's other calls pass as before" test "$status" -eq 0
# The developer's words, as the session's transcript holds them for the turn
output="$(hook "" "./Scripts/approved.sh --reason \"yes,  go up to 650\" -- PR_SIZE_OVERRIDE=\"Go up to 650\" ./Scripts/pr-size.sh --up-to 650")"
status=$?
expect "the hook passes the developer's words in the reason and in the size's value, whatever their case and spacing" \
  test "$status" -eq 0 -a -z "$output"
output="$(hook "" "./Scripts/approved.sh --reason \"The developer approved it\" -- gh release delete v1")"
status=$?
expect "the hook denies approved.sh with words the developer didn't say in the turn, naming them, on the task's run log" \
  test "$status" -eq 2 \
  -a -n "$(grep -F "dev approved records the developer's words, and \"The developer approved it\" is in none of their messages or answers of this turn" <<< "$output")" \
  -a "$(jq -sr '[.[] | select(.kind == "denial")][-1] | (.command | startswith("./Scripts/approved.sh --reason")) and (.reason | contains("quote their words exactly"))' "$REPO/.dev/tasks/feat-approved-test/run.jsonl")" = true
output="$(hook "" "./Scripts/approved.sh --reason \"Yes\" -- PR_SIZE_OVERRIDE=\"approved\" ./Scripts/pr-size.sh --up-to 650")"
status=$?
expect "and a size step whose PR_SIZE_OVERRIDE isn't their words" \
  test "$status" -eq 2 -a -n "$(grep -F "and \"approved\" is in none" <<< "$output")"
output="$(hook "agent-1" "./Scripts/task.sh decide F1 accept --reason \"Yes\"")"
status=$?
expect "the hook denies a subagent's record of the developer's decision too, naming its command" test "$status" -eq 2 \
  -a -n "$(grep -F "dev task decide records the developer's words, which only the session that asked them heard: hand the step back to it" <<< "$output")"
output="$(hook "agent-1" "./Scripts/task.sh --release 5.0.0 --release 5.0.0 decide round --reason \"Yes\"")"
status=$?
expect "and one after repeated leading --release options, which task.sh reads past" test "$status" -eq 2 \
  -a -n "$(grep -F "dev task decide records the developer's words, which only the session that asked them heard" <<< "$output")"
# xargs gives the call it runs words the hook can't read, so none of the three runs behind it
fed="printf '%s\\n' 'task decide round --reason invented' | xargs ./Scripts/dev"
output="$(hook "" "$fed")"
status=$?
expect "the hook denies dev given its checked command by xargs, as a call it can't read" test "$status" -eq 2 \
  -a -n "$(grep -F "The hook can't read this dev call, which may record the developer's words" <<< "$output")"
output="$(hook "agent-1" "$fed")"
status=$?
expect "and in a subagent's call, as a step to hand back" test "$status" -eq 2 \
  -a -n "$(grep -F "hand the step back to it" <<< "$output")"
output="$(hook "" "printf '%s\\n' ignored | xargs ./Scripts/task.sh --help")"
status=$?
expect "a help call behind xargs is denied too, as the developer decided, saying to write the call out" \
  test "$status" -eq 2 -a -n "$(grep -F "xargs runs it, which gives it words. Write the call out as plain words, in a call of its own" <<< "$output")"
output="$(hook "" "./Scripts/task.sh decide --help; ./Scripts/approved.sh --help")"
status=$?
expect "while one written out passes, for task.sh and for approved.sh" test "$status" -eq 0 -a -z "$output"
output="$(hook "" "./Scripts/task.sh --release 5.0.0 --release 5.0.0 decide round --reason \"One more round\"")"
status=$?
expect "the session's own, after them, is checked against the developer's words" test "$status" -eq 2 \
  -a -n "$(grep -F "dev task decide records the developer's words, and \"One more round\" is in none" <<< "$output")"

# Failures, against the real ones
chmod a-w "$REPO/.dev/tasks"
before="$(calls)"
output="$(approved "$REPO" --reason "Yes" -- gh release delete v1 --yes)"
status=$?
chmod u+w "$REPO/.dev/tasks"
expect "a record that can't be written stops the step before it runs" \
  test "$status" -ne 0 -a "$(calls)" = "$before"

output="$(approved "$REPO" --reason "Yes" -- gh release delete locks --yes)"
status=$?
chmod u+w "$REPO/.dev/tasks"
expect "a status that can't be written warns, keeps the approval without it, and exits with the step's status" \
  test "$status" -eq 0 -a -n "$(grep -F "couldn't be recorded" <<< "$output")" \
  -a "$(state '.approved[-1] | "\(.command[3]) \(.status)"')" = "locks null"

rm -f "$TMP/child.pid"
in_background interrupted "$REPO" --reason "Yes" -- gh release delete sleeps --yes
pid=$!
sleeper="$(child)"
kill -INT "$pid"
wait "$pid"
status=$?
stopped() {
  test "$status" -eq 130 -a "$(state '.approved[-1] | "\(.command[3]) \(.status)"')" = "sleeps null" -a -n "$sleeper" \
    && ! kill -0 "$sleeper" 2> /dev/null
}
output="$(cat "$TMP/interrupted.log")"
expect "approved.sh interrupted keeps the step's approval without a status, and stops its child" stopped

rm -f "$TMP/child.pid"
in_background child "$REPO" --reason "Yes" -- gh release delete sleeps --yes
pid=$!
sleeper="$(child)"
kill -INT "$sleeper"
wait "$pid"
status=$?
output="$(cat "$TMP/child.log")"
expect "a child interrupted alone ends the step with 130, which the task records" \
  test "$status" -eq 130 -a "$(state '.approved[-1] | "\(.command[3]) \(.status)"')" = "sleeps 130"

in_background slow "$REPO" --reason "Yes, the slow one" -- gh release delete slow --yes
first=$!
sleep 0.3
in_background quick "$REPO" --reason "Yes, the quick one" -- gh release delete quick --yes
second=$!
wait "$first"
wait "$second"
output="$(state '.approved')"
expect "two runs that overlap each keep their own status, the first started finishing last" \
  test "$(state '[.approved[] | select(.command[3] == "slow" or .command[3] == "quick") | "\(.command[3]) \(.status)"] | sort | join(",")')" = "quick 12,slow 11"

# Outside a task: the main checkout's log, a run's line and its exit's, under one id
output="$(approved "$MAIN" --reason "Yes, squash only" -- gh repo edit --enable-squash-merge)"
status=$?
logged() {
  test "$status" -eq 0 \
    -a "$(jq -rs 'map(select(.event == "run")) | .[-1] | "\(.reason) \(.command | join(" ")) \(.folder)"' "$LOG")" = "Yes, squash only gh repo edit --enable-squash-merge $MAIN" \
    -a "$(jq -rs '(map(select(.event == "run")) | .[-1].id) as $id | map(select(.id == $id) | .event) | join(",")' "$LOG")" = "run,exit"
}
expect "outside a task, the main checkout's log gets the step's run and its exit, under one id" logged

in_background logged-slow "$MAIN" --reason "Yes, the slow one" -- gh release delete slow --yes
first=$!
sleep 0.3
in_background logged-quick "$MAIN" --reason "Yes, the quick one" -- gh release delete quick --yes
second=$!
wait "$first"
wait "$second"
output="$(cat "$LOG")"
expect "two logged runs that overlap each pair their exit with their own run" \
  test "$(jq -rs '[.[] | select(.event == "exit")] as $exits | [.[] | select(.event == "run" and (.command[3] == "slow" or .command[3] == "quick")) | . as $run | "\(.command[3]) \($exits[] | select(.id == $run.id) | .status)"] | sort | join(",")' "$LOG")" = "quick 12,slow 11"

# A deploy, the project's step, runs only as approved.sh's, of the release whose S11 validated the main checkout's
# commit: a call of its own is refused, naming approved.sh's, and on the developer's yes it runs with its record's id,
# which the log keeps, and the release's task records it
printf '#!/bin/bash\necho "deployed from $(pwd) on $DEV_FLOW_APPROVED"\n' > "$MAIN/Scripts/deploy.sh"
chmod +x "$MAIN/Scripts/deploy.sh"
jq '.steps.deploy = "./Scripts/deploy.sh"' "$MAIN/.dev/config.json" > "$TMP/deploy.json" \
  && mv "$TMP/deploy.json" "$MAIN/.dev/config.json"
(cd "$MAIN" && env -u CODEX_THREAD_ID CLAUDECODE=1 ./Scripts/dev task start --release 1.0.0 --model claude-opus-5-5 \
  --effort high --no-hook --reason "A suite runs no hook" > /dev/null 2>&1 \
  && ./Scripts/dev task stage S11 completed --release 1.0.0 > /dev/null 2>&1)
output="$(cd "$MAIN" && ./Scripts/dev deploy --release 1.0.0 2>&1)"
status=$?
expect "a deploy approved.sh doesn't run is refused, naming its call, and deploys nothing" \
  test "$status" -eq 1 -a -z "$(grep -F "deployed from" <<< "$output")" \
  -a -n "$(grep -F 'run ./Scripts/dev approved --reason "<their words>" -- ./Scripts/dev deploy --release <version>' <<< "$output")"
output="$(approved "$MAIN" --reason "Yes, ship it" -- ./Scripts/dev deploy)"
status=$?
expect "approved.sh refuses a deploy that names no release, before it runs" test "$status" -eq 1 \
  -a -z "$(grep -F "deployed from" <<< "$output")" \
  -a -n "$(grep -F "and a deploy (./Scripts/dev deploy --release <version>)" <<< "$output")"
output="$(approved "$MAIN" --reason "Yes, ship it" -- ./Scripts/dev deploy --release 1.0.0)"
status=$?
id="$(jq -rs 'map(select(.event == "run")) | .[-1].id' "$LOG")"
expect "on the developer's yes, approved.sh runs the deploy step with its record's id, logs it, and the release records it" \
  test "$status" -eq 0 -a -n "$(grep -F "deployed from $MAIN on $id" <<< "$output")" \
  -a "$(jq -rs 'map(select(.event == "run")) | .[-1] | "\(.reason) \(.command | join(" "))"' "$LOG")" = "Yes, ship it ./Scripts/dev deploy --release 1.0.0" \
  -a "$(jq -r '[.events[] | select(.event == "deploy")] | length' "$MAIN/.dev/tasks/release-1.0.0.json")" = "1"
check="$(hook "" "DEV_FLOW_APPROVED=$id ./Scripts/dev deploy --release 1.0.0")"
expect "the agents' hook denies the marker to a call of the agent's own" \
  grep -qF "DEV_FLOW_APPROVED is dev approved's own" <<< "$check"

# The private layer, whose team keeps its own Scripts/pr-size.sh, tracked, where the shim goes: the size check
# names its approval by the bootstrap, as in every layout, and approved.sh runs it so, refusing the shim's call, here
# the team's script
jq '.install.private = true' "$MAIN/.dev/config.json" > "$TMP/private.json" && mv "$TMP/private.json" "$MAIN/.dev/config.json"
printf '#!/bin/bash\necho "The team counts"\n' > "$REPO/Scripts/pr-size.sh"
for i in $(seq 401 700); do echo "let value$i = $i"; done >> "$REPO/Kit/Sources/Kit/Big.swift"
git -C "$REPO" add -A && git -C "$REPO" add -f Scripts/pr-size.sh \
  && git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "The team's size script"
output="$(cd "$REPO" && ./Scripts/dev pr-size 2>&1)"
status=$?
expect "past the count approved, the check names its approval by the bootstrap, as in every layout" \
  test "$status" -eq 1 -a -n "$(grep -F -- 'PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>' <<< "$output")"
output="$(approved "$REPO" --reason "Up to 750" -- PR_SIZE_OVERRIDE="Up to 750" ./Scripts/pr-size.sh --up-to 750)"
status=$?
expect "approved.sh refuses the shim's call, the team's own pr-size.sh here, which records nothing, naming the check by the bootstrap" \
  test "$status" -eq 1 -a "$(state '.sizeApprovals | length')" = "2" -a -z "$(grep -F "The team counts" <<< "$output")" \
  -a -n "$(grep -F 'PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count> [<commit>]' <<< "$output")"
output="$(approved "$REPO" --reason "Up to 750" -- PR_SIZE_OVERRIDE="Up to 750" ./Scripts/dev pr-size --up-to 750)"
status=$?
expect "and runs the check by the bootstrap on the developer's yes, which records it" \
  test "$status" -eq 0 -a "$(state '.sizeApprovals[-1] | "\(.count) \(.reason)"')" = "750 Up to 750" \
  -a "$(state '.approved[-1] | "\(.command[1:3] | join(" ")) \(.status)"')" = "./Scripts/dev pr-size 0"
output="$(approved "$REPO" --reason "Up to 750" -- PR_SIZE_OVERRIDE="Up to 750" ./Scripts/dev pr-size --up-to 750 --verbose)"
status=$?
expect "with --up-to <count> and then a commit alone" \
  test "$status" -eq 1 -a -n "$(grep -F "dev pr-size takes --up-to <count> and then a commit" <<< "$output")"

if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All approved.sh tests passed"
