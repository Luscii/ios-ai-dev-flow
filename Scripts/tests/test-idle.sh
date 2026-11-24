#!/bin/bash
# Regression tests for the idle step: what a project runs as a task stops using what it holds, at its candidate
# and at flow.sh's stops for the developer, only in a linked worktree, and never in anyone's way
#
# Usage: ./Scripts/tests/test-idle.sh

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
# Stand-ins for the reviewers' CLIs, which a start checks this computer can run. Codex answers a review with a
# design review's question for the developer, in the result file the review gives it
mkdir -p "$TMP/agents"
cat > "$TMP/agents/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo '{"answer": "OK"}' > "\$2"; shift; done
  exit 0
fi
[[ " \$* " == *" mcp list "* ]] && echo "[]" && exit 0
while [ "\$#" -gt 0 ]; do
  [ "\$1" = "-o" ] && answer_file="\$2"
  shift
done
echo '{"summary": "The design", "findings": [], "earlier": [], "questions": ["Which splits show?"]}' > "\$answer_file"
EOF
cat > "$TMP/agents/claude" <<'CLAUDE'
#!/bin/bash
# The one word a start asks the reviewer for, in Claude's envelope, on the model asked for
[[ " $* " == *" Answer with the one word OK. "* ]] || exit 0
while [ "$#" -gt 0 ]; do [ "$1" != "--model" ] || model="$2"; shift; done
echo "{\"type\": \"result\", \"is_error\": false, \"structured_output\": {\"answer\": \"OK\"}, \"modelUsage\": {\"$model\": {}}}"
CLAUDE
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID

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
LINKED="$TMP/hike"
git -C "$MAIN" worktree add --quiet -b chore/hike "$LINKED" origin/main
cp -R "$MAIN/Scripts" "$LINKED/"
mkdir -p "$LINKED/.dev"
TASK="$LINKED/.dev/tasks/chore-hike.json"
printf '# Chore\n\nThe hike screen idles.\n' > "$TMP/chore.md"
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

# task <args...>: the worktree's task.sh
task() {
  (cd "$LINKED" && env CLAUDECODE=1 ./Scripts/task.sh "$@" 2>&1)
}

# begin [jq filter]: a task started afresh in the worktree, at origin/main's head, on the config the filter edits,
# which the task keeps, with no line in idle.log
begin() {
  rm -rf "$LINKED/.dev/tasks" "$TMP/idle.log"
  git -C "$LINKED" reset --quiet --hard origin/main
  jq "${1:-.}" "$TMP/config.json" > "$LINKED/.dev/config.json"
  (cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 ./Scripts/flow.sh start \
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

# flow.sh's stop for the developer, at a stage a review's questions block, which records no wait
begin
stop
expect "flow.sh's stop for the developer runs the step, at a stage a review's questions block too" \
  test "$status" -eq 2 -a "$(ran)" = "1" -a "$(state '.waiting')" = "null" \
  -a "$(state '.stages[2] | "\(.status): \(.reason)"')" = "blocked: Review 1 asks the developer: Which splits show?" \
  -a "$(state '.steps[-1] | "\(.name) \(.stage) \(.status)"')" = "idle S3 passed"
output="$(cd "$LINKED" && ./Scripts/flow.sh 2>&1)"
status=$?
expect "Run again at the same stop, it runs the step again" test "$status" -eq 2 -a "$(ran)" = "2"
# The step records its run on the state as it is once it ran, so what another command records meanwhile stays
echo "\"$LINKED/Scripts/task.sh\" answer 1 --reason \"Answered while idle ran\" > /dev/null" > "$TMP/idle"
output="$(cd "$LINKED" && ./Scripts/flow.sh 2>&1)"
status=$?
expect "What another command records while the step runs stays, beside the step's run" test "$status" -eq 2 \
  -a "$(state '.answers[-1].answer')" = "Answered while idle ran" -a "$(idles passed)" = "3"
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

if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All idle step tests passed"
