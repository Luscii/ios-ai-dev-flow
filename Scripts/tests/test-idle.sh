#!/bin/bash
# Regression tests for the idle step: what a project runs as a task stops using what it holds, at its candidate
# and at flow.sh's stops for the developer, never at a wait recorded in the chat, only in a linked worktree, and
# never in anyone's way
#
# Usage: ./Scripts/tests/test-idle.sh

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
# Stand-ins for the reviewers' CLIs, which a start checks this computer can run. Codex answers a review with a
# design review's question for the developer, in the result file the review gives it
mkdir -p "$TMP/agents"
cat > "$TMP/agents/codex" <<EOF
#!/bin/bash
[[ " \$* " == *" mcp list "* ]] && echo "[]" && exit 0
while [ "\$#" -gt 0 ]; do
  [ "\$1" = "-o" ] && answer_file="\$2"
  shift
done
echo '{"summary": "The design", "findings": [], "earlier": [], "questions": ["Which splits show?"]}' > "\$answer_file"
EOF
printf '#!/bin/bash\n' > "$TMP/agents/claude"
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1

# A stand-in main checkout with its own copy of the scripts, a bare repository as its origin, and a linked
# worktree for the ticket, since the step runs nowhere else
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
mkdir -p "$MAIN/Scripts" "$MAIN/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/task.sh" "$SCRIPTS/flow.sh" "$SCRIPTS/review.sh" "$SCRIPTS/evidence.sh" \
  "$SCRIPTS/pr-size.sh" "$MAIN/Scripts/"
printf '.dev/\nScripts/\n' >> "$MAIN/.git/info/exclude"
# The step's command runs a file a case can rewrite, which by default leaves a line in idle.log
echo "echo ran >> \"$TMP/idle.log\"" > "$TMP/idle"
jq --arg idle "bash $TMP/idle" 'del(.sync) | .steps.check |= map(.command = "true") | .steps.idle = $idle
  | .steps["after-merge"] = {skip: "Nothing to clean in a stand-in"}' "$SCRIPTS/tests/config.json" > "$TMP/config.json"
cp "$TMP/config.json" "$MAIN/.dev/config.json"
LINKED="$TMP/race"
git -C "$MAIN" worktree add --quiet -b chore/race "$LINKED" origin/main
cp -R "$MAIN/Scripts" "$LINKED/"
mkdir -p "$LINKED/.dev"
TASK="$LINKED/.dev/tasks/chore-race.json"
printf '# Chore\n\nThe race screen idles.\n' > "$TMP/chore.md"
printf '# Design\n\nA store for the splits.\n' > "$TMP/design.md"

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

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder
hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# task <args...>: the worktree's task.sh
task() {
  (cd "$LINKED" && env CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/task.sh "$@" 2>&1)
}

# begin [jq filter]: a task started afresh in the worktree, at origin/main's head, on the config the filter edits,
# which the task keeps, with no line in idle.log
begin() {
  rm -rf "$LINKED/.dev/tasks" "$TMP/idle.log"
  git -C "$LINKED" reset --quiet --hard origin/main
  jq "${1:-.}" "$TMP/config.json" > "$LINKED/.dev/config.json"
  hook_sees "$LINKED" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/chore.md"
  (cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/flow.sh start \
    --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/chore.md" > /dev/null 2>&1)
}

# state <jq filter>: reads the worktree's saved task
state() {
  jq -r "$1" "$TASK"
}

# ran: how many times the step's command ran
ran() {
  [ -e "$TMP/idle.log" ] || { echo 0; return; }
  wc -l < "$TMP/idle.log" | tr -d ' '
}

# idles <status>: how many idle steps the task recorded with that status
idles() {
  state "[.steps[] | select(.name == \"idle\" and .status == \"$1\")] | length"
}

# stop [<variable>=<value>...]: flow.sh's stop for the developer at S3, which the design review's question blocks, as
# review.sh records it, so the stop records no wait, with those variables
stop() {
  task classify design --reason "A new store for the splits" > /dev/null
  task design "$TMP/design.md" > /dev/null
  output="$(cd "$LINKED" && env "$@" ./Scripts/flow.sh 2>&1)"
  status=$?
}

# A wait recorded in the chat, where a check the session or a subagent runs may still be using the simulators
begin
output="$(task wait start --reason "Which splits to show")"
status=$?
expect "A wait in the chat records the wait and runs no step" test "$status" -eq 0 \
  -a "$(ran)" = "0" -a "$(state '.steps | length')" = "0" -a "$(state '.waiting.reason')" = "Which splits to show"
output="$(task wait end)"
status=$?
expect "Nor does the wait's end" test "$status" -eq 0 -a "$(ran)" = "0"

# flow.sh's stop for the developer, at a stage a review's questions block, which records no wait
stop
expect "flow.sh's stop for the developer runs the step, at a stage a review's questions block too" \
  test "$status" -eq 2 -a "$(ran)" = "1" -a "$(state '.waiting')" = "null" \
  -a "$(state '.stages[2] | "\(.status): \(.reason)"')" = "blocked: Review 1 asks the developer: Which splits show?" \
  -a "$(state '.steps[-1] | "\(.name) \(.stage) \(.status)"')" = "idle S3 passed"
output="$(cd "$LINKED" && ./Scripts/flow.sh 2>&1)"
status=$?
expect "Run again at the same stop, it runs the step again" test "$status" -eq 2 -a "$(ran)" = "2"
# The step records its run on the state as it is once it ran, so what another command records meanwhile stays
echo "\"$LINKED/Scripts/task.sh\" wait start --reason \"Asked while idle ran\" > /dev/null" > "$TMP/idle"
output="$(cd "$LINKED" && ./Scripts/flow.sh 2>&1)"
status=$?
expect "What another command records while the step runs stays, beside the step's run" test "$status" -eq 2 \
  -a "$(state '.waiting.reason')" = "Asked while idle ran" -a "$(idles passed)" = "3"
task wait end > /dev/null
echo "echo ran >> \"$TMP/idle.log\"" > "$TMP/idle"

# flow.sh's stop on another effort than the task saved is a stop for the developer like the others: its wait, and
# the step
begin
task classify routine --reason "A fix on an established pattern" > /dev/null
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT ./Scripts/flow.sh --effort max 2>&1)"
status=$?
expect "flow.sh's stop on another effort than the task saved runs the step too, beside its wait" test "$status" -eq 2 \
  -a "$(ran)" = "1" -a "$(idles passed)" = "1" -a -n "$(grep -F "This session works at max, but the task saved high" <<< "$output")" \
  -a "$(state '.waiting.reason | startswith("This session works at max, but the task saved high")')" = "true"

# The candidate
begin
task classify routine --reason "A fix on an established pattern" > /dev/null
echo "The splits" > "$LINKED/Notes.md"
git -C "$LINKED" add -A
git -C "$LINKED" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Notes"
task stage S4 active > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
output="$(task candidate --no-ui --reason "Only the notes changed")"
status=$?
expect "A candidate runs the step once it's recorded" test "$status" -eq 0 -a "$(ran)" = "1" \
  -a "$(idles passed)" = "1" -a "$(state '.candidates | length')" = "1"

# A project without the step, and one that skips it
begin 'del(.steps.idle)'
stop
expect "A config without the step runs and records nothing" test "$status" -eq 2 -a "$(ran)" = "0" \
  -a "$(state '.steps | length')" = "0" -a -z "$(grep -i idle <<< "$output")"
begin '.steps.idle = {skip: "This project holds nothing"}'
stop
expect "A skipped step runs and records nothing" test "$status" -eq 2 -a "$(ran)" = "0" \
  -a "$(state '.steps | length')" = "0"
printf '#!/bin/bash\necho convention >> "%s"\n' "$TMP/idle.log" > "$LINKED/Scripts/idle.sh"
chmod +x "$LINKED/Scripts/idle.sh"
begin 'del(.steps.idle)'
stop
expect "Without an entry, Scripts/idle.sh runs by convention" test "$status" -eq 2 \
  -a "$(cat "$TMP/idle.log")" = "convention" -a "$(state '.steps[-1].source')" = "convention"
rm "$LINKED/Scripts/idle.sh"

# A step that fails, or hangs, is in nobody's way
echo "echo no such simulator; exit 3" > "$TMP/idle"
begin
stop
expect "A step that fails warns with its log's end, and flow.sh still stops for the developer" test "$status" -eq 2 \
  -a "$(idles failed)" = "1" \
  -a "$(state '.steps[-1].exit')" = "3" -a -n "$(grep -F "no such simulator" <<< "$output")" \
  -a -n "$(grep -F "idle exited with 3, and nothing waits on it" <<< "$output")"
output="$(task run-review 2>&1)"
status=$?
expect "The run's review lists the failed step" test -n "$(grep -i "idle" <<< "$output")"
ln -s /bin/sleep "$TMP/idle-sleep"
echo "\"$TMP/idle-sleep\" 60" > "$TMP/idle"
begin
started=$SECONDS
stop DEV_FLOW_IDLE_TIMEOUT=1
expect "A step that runs past its limit is stopped and recorded failed, and flow.sh still stops" test "$status" -eq 2 \
  -a "$((SECONDS - started))" -lt 30 -a "$(idles failed)" = "1" \
  -a -n "$(grep -F "idle ran past its limit of 1 seconds" <<< "$output")" -a -z "$(pgrep -f "$TMP/idle-sleep")"
# One that handles the TERM its limit sends and exits with 0 failed all the same. Without caffeinate, which exits
# as the signal has it, the command leads the step's group itself
mkdir -p "$TMP/plain"
printf '#!/bin/bash\nshift\nexec "$@"\n' > "$TMP/plain/caffeinate"
chmod +x "$TMP/plain/caffeinate"
echo "trap 'exit 0' TERM; \"$TMP/idle-sleep\" 60 & wait" > "$TMP/idle"
begin
stop PATH="$TMP/plain:$PATH" DEV_FLOW_IDLE_TIMEOUT=1
expect "A step stopped at its limit that exits with 0 is recorded failed too, with the warning" test "$status" -eq 2 \
  -a "$(idles failed)" = "1" -a "$(idles passed)" = "0" -a "$(state '.steps[-1].exit')" = "0" \
  -a -n "$(grep -F "idle ran past its limit of 1 seconds" <<< "$output")"
echo "echo ran >> \"$TMP/idle.log\"" > "$TMP/idle"

# The main checkout is the developer's own: a release task waits there, and the step never runs
rm -f "$TMP/idle.log"
hook_sees "$MAIN" ./Scripts/task.sh start --release 1.2.0 --model claude-opus-5-5 --effort high
(cd "$MAIN" && env CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/task.sh start --release 1.2.0 \
  --model claude-opus-5-5 --effort high > /dev/null 2>&1)
output="$(cd "$MAIN" && env CLAUDECODE=1 ./Scripts/task.sh wait start --release 1.2.0 --reason "Which build to ship" 2>&1)"
status=$?
RELEASE="$(ls "$MAIN"/.dev/tasks/*.json 2> /dev/null | head -n 1)"
expect "A release task's wait in the main checkout records the wait and runs no step" test "$status" -eq 0 \
  -a -n "$RELEASE" -a "$(ran)" = "0" -a "$(jq -r '.waiting.reason' "$RELEASE")" = "Which build to ship" \
  -a "$(jq -r '.steps | length' "$RELEASE")" = "0"

if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All idle step tests passed"
