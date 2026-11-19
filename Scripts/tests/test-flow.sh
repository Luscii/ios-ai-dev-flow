#!/bin/bash
# Regression tests for flow.sh: the steps it takes on its own, the reviews it hands to the other family, where
# it stops for the session or the developer, and how it resumes
#
# Usage: ./Scripts/tests/test-flow.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# The session a start's agents' hook and its shell share (hook_sees), never the one that runs this suite
unset CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout, and a bare
# repository as its origin. The main checkout's .dev/.env is the one every worktree reads
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)"
mkdir -p "$MAIN/.dev"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/race-screen "$TMP/worktree" origin/main
REPO="$(cd "$TMP/worktree" && pwd -P)"
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/flow.sh" "$SCRIPTS/task.sh" "$SCRIPTS/review.sh" "$SCRIPTS/evidence.sh" \
  "$SCRIPTS/publish.sh" "$SCRIPTS/pr-size.sh" "$REPO/Scripts/"
printf '.dev/\nScripts/\n.github/\n' >> "$MAIN/.git/info/exclude"
mkdir -p "$REPO/.github"
cp "$SCRIPTS/../Templates/pull_request_template.md" "$REPO/.github/"
# Checks that log each run and pass, unless a test makes one fail. One that waits sleeps through this run's own
# sleep, $TMP/checks/sleep, which pgrep tells apart from another run's. One that forks starts another sleep when
# it gets a TERM, as a build starts its next compiler while it's being stopped
mkdir -p "$TMP/checks" "$TMP/bin" "$TMP/fake"
ln -s /bin/sleep "$TMP/checks/sleep"
for name in check build test; do
  cat > "$TMP/checks/$name" <<EOF
[ ! -e "$TMP/fake/fork-$name" ] || trap '"$TMP/checks/sleep" 3 & exit 143' TERM
echo $name >> "$TMP/checks.log"
[ ! -e "$TMP/fake/wait-$name" ] || "$TMP/checks/sleep" 37
[ ! -e "$TMP/fake/fail-$name" ]
EOF
done
mkdir -p "$REPO/.dev"
jq --arg dir "$TMP/checks" '.steps.check |= map(.command = "bash \($dir)/\(.name)")' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
printf '# Ticket\n\nThe race screen shows the splits.\n' > "$TMP/ticket.md"

# body: the PR template filled in for the candidate, a chore's, with pr-size's count
body() {
  local size
  size="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1 | grep -oE '[0-9]+ / [0-9]+' | head -n 1)"
  printf '## Ticket\n\nNone\n\n## Why\n\nThe race screen\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines of logic and infrastructure\n\n## How to verify\n\nThe suites.\n' \
    "$size" > "$TMP/template.md"
}

# Fake codex and claude reviewers, which append how they were called to calls.log, so no model runs. The files
# in $TMP/fake hold what they do: the answer, the exit code, and how long to wait first.
cat > "$TMP/bin/codex" <<EOF
#!/bin/bash
# The MCP listing, with the plugins off: one server a config file defines, and one already disabled. It's the call
# whose subcommand, after the overrides, is mcp, not a review's whose prompt names it
subcommand=""
for word in "\$@"; do
  case "\$word" in mcp | exec) subcommand="\$word" && break ;; esac
done
if [ "\$subcommand" = "mcp" ]; then
  # A listing the test fails, so the reviewer can't be prepared
  if [ "\$(cat "$TMP/fake/listing" 2> /dev/null)" = "fail" ]; then echo "listing failed" >&2; exit 1; fi
  if grep -q -- "mcp_servers.xcode.enabled=false" <<< "\$*"; then echo '[{"name": "xcode", "enabled": false}, {"name": "off", "enabled": false}]'
  else echo '[{"name": "xcode", "enabled": true}, {"name": "off", "enabled": false}]'; fi
  exit 0
fi
{ echo "== codex"; printf '%s\n' "\$@"; } >> "$TMP/calls.log"
while [ "\$#" -gt 0 ]; do
  [ "\$1" = "-o" ] && answer_file="\$2"
  shift
done
echo '{"type":"thread.started","thread_id":"thread-7"}'
[ -s "$TMP/fake/wait" ] && exec sleep "\$(cat "$TMP/fake/wait")"
# What a case does while the review runs, such as an edit of the ticket's note
[ ! -s "$TMP/fake/during" ] || bash "$TMP/fake/during"
cat "$TMP/fake/answer" > "\$answer_file"
exit "\$(cat "$TMP/fake/exit")"
EOF
cat > "$TMP/bin/claude" <<EOF
#!/bin/bash
{ echo "== claude"; printf '%s\n' "\$@"; } >> "$TMP/calls.log"
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --model) model="\$2" ;;
    --session-id | --resume) session="\$2" ;;
  esac
  shift
done
[ -s "$TMP/fake/wait" ] && exec sleep "\$(cat "$TMP/fake/wait")"
/usr/bin/jq -n --rawfile answer "$TMP/fake/answer" --arg session "\$session" --arg model "\$model" \
  '{type: "result", is_error: false, result: \$answer, structured_output: (\$answer | fromjson? // null),
    session_id: \$session, modelUsage: {(\$model): {}}, permission_denials: []}'
exit "\$(cat "$TMP/fake/exit")"
EOF
# A project's review script, as .dev/.env names one for a family: it answers in the result file the flow gives it
cat > "$TMP/bin/review-gpt" <<EOF
#!/bin/bash
echo "== review-gpt" >> "$TMP/calls.log"
cat "$TMP/fake/answer" > "\$DEV_FLOW_REVIEW_RESULT"
exit "\$(cat "$TMP/fake/exit")"
EOF
# A fake gh for publish.sh, so nothing reaches GitHub: it answers the PR's head and an empty file list, which
# publish.sh's mark-viewed step asks for
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
case "\$*" in
  *--help)
    echo "      --attach file   Attach an image or video file"
    # As long as gh's own help, so a reader that stops at --attach leaves gh writing to a closed pipe
    for i in \$(seq 2000); do echo "      --option-\$i   Another option"; done
    ;;
  "pr view"*headRefOid*) git -C "$REPO" rev-parse HEAD ;;
  "pr view"*) cat "$TMP/fake/body.md" ;;
  "api graphql"*) ;;
  "pr create"* | "pr edit"*)
    echo "\$*" >> "$TMP/gh.log"
    echo "https://github.com/example/summit-ios/pull/151"
    ;;
  # A PR marked ready by publish.sh, or with --undo a draft by a return, which ready.log keeps
  "pr ready"*) echo "\$*" >> "$TMP/ready.log" ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/"*

fake() {
  printf '%s\n' "$2" > "$TMP/fake/$1"
}

# finding <severity> [id] [in scope] [route]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" --argjson scope "${3:-true}" --arg route "${4:-implementation}" \
    '{id: $id, severity: $severity, location: "RaceScreen.swift:1", evidence: "The splits re-sort on every render",
      expected: "They sort once", remedy: "Sort them on load", route: $route, inScope: $scope}'
}

# code_answer <code findings> [questions] [earlier]: the code review's answer the reviewers give
code_answer() {
  fake answer "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The code\", \"findings\": $1},
    \"ui\": {\"summary\": \"The UI\", \"findings\": []}, \"earlier\": ${3:-[]}, \"questions\": ${2:-[]}}"
}

# design_answer <findings> [earlier]: the architecture review's answer the reviewers give, with what became of the
# earlier findings
design_answer() {
  fake answer "{\"summary\": \"The design\", \"findings\": $1, \"earlier\": ${2:-[]}, \"questions\": []}"
}

# reset: no saved task, a clean worktree, and reviewers that accept a code review at once
reset() {
  rm -rf "$REPO/.dev/tasks" "$MAIN/.dev/.env" "$TMP/calls.log" "$TMP/checks.log" "$TMP/gh.log" "$TMP/ready.log" \
    "$TMP/fake/fail-"* \
    "$TMP/fake/wait-"* "$TMP/fake/fork-"* "$TMP/fake/during"
  git -C "$REPO" checkout --quiet -B chore/race-screen origin/main
  git -C "$REPO" clean --quiet -fd -e Scripts
  # The branch changes a test, so S4's tests gate passes, except where a case takes it out
  mkdir -p "$REPO/SummitTests" && echo "// The race screen's tests" > "$REPO/SummitTests/RaceScreenTests.swift"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Test the race screen"
  code_answer "[]"
  fake exit 0
  : > "$TMP/fake/wait"
}

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder, with
# the suite's session, HOOK_SESSION, which stamps a start's own call in its worktree for the start to find
hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# flow_from <claude|other> <args...>: runs the stand-in's flow.sh from Claude Code (which sets CLAUDECODE) or
# from Codex (which sets CODEX_THREAD_ID), the other family's CLI, each giving HOOK_SESSION as its session's id. A
# start runs as wt new leaves a worktree, with the branch at origin/main's head, after the agents' hook saw it
# unless a case sets hookless, and the branch's work is back on it afterwards. CLAUDE_EFFORT is the one a case sets
# in claude_effort, never this session's own
claude_effort=""
flow_from() {
  local shell="$1" branch="" work status
  shift
  if [ "${1:-}" = "start" ]; then
    branch="$(git -C "$REPO" branch --show-current)"
    work="$(git -C "$REPO" rev-parse HEAD)"
    git -C "$REPO" checkout --quiet -B "$branch" origin/main
    [ -n "${hookless:-}" ] || hook_sees "$REPO" ./Scripts/flow.sh "$@"
  fi
  if [ "$shell" = "claude" ]; then
    (cd "$REPO" && env -u CODEX_THREAD_ID -u CLAUDE_EFFORT ${claude_effort:+CLAUDE_EFFORT="$claude_effort"} CLAUDECODE=1 \
      CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" PATH="$TMP/bin:$PATH" ./Scripts/flow.sh "$@" 2>&1)
  else
    (cd "$REPO" && env -u CLAUDECODE -u CLAUDE_EFFORT ${claude_effort:+CLAUDE_EFFORT="$claude_effort"} \
      CODEX_THREAD_ID=thread-test CODEX_SESSION_ID="$HOOK_SESSION" PATH="$TMP/bin:$PATH" ./Scripts/flow.sh "$@" 2>&1)
  fi
  status=$?
  if [ -n "$branch" ]; then
    git -C "$REPO" checkout --quiet -B "$branch" "$work"
  fi
  return "$status"
}

# task <args...>: the stand-in's task.sh, with the stand-in gh, which a return asks to mark the PR a draft
task() {
  env PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" "$@" 2>&1
}

state() {
  jq -r "$1" "$REPO/.dev/tasks/chore-race-screen.json"
}

# commit <line>: commits a change on the ticket's branch
commit() {
  commit_file RaceScreen.swift "$1"
}

# commit_file <file> <line>: commits a change to that file on the ticket's branch
commit_file() {
  echo "$2" >> "$REPO/$1"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change $1"
}

# says <text>: the last output has this text
says() {
  grep -qF -- "$1" <<< "$output"
}

runs() {
  grep -c "^$1$" "$TMP/checks.log" 2> /dev/null || true
}

# copy_of <file>: the name of a context file's copy in a review's folder, the first 8 hex digits of its path's hash
# before its own name
copy_of() {
  echo "$(printf '%s' "$1" | shasum -a 256 | cut -c1-8)-$(basename "$1")"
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
$output
calls:
$(cat "$TMP/calls.log" 2> /dev/null)"
  fi
}

# to_s6 <shell>: a routine task, implemented and committed, through flow.sh to the candidate
to_s6() {
  task classify routine --reason "A fix on an established pattern" > /dev/null
  flow_from "$1" > /dev/null
  commit "// the splits"
  task stage S4 completed > /dev/null
  flow_from "$1" > /dev/null
}

# A Claude session, Opus 5.5 at high, from the start to the developer's review
reset
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "Start shows the checklist and stops at S1, the session's" test "$status" -eq 0
says "Session: claude-opus-5-5 at high. Reviewer: gpt-6.1-sol at high." && says "[>] S1  Requirements and risk assessment" \
  && ! says "[>] S1  Requirements and risk assessment ·" && says "Next: S1 Requirements and risk assessment · session" \
  && ! says "· session:" && ! says "delegates" && says "task.sh classify"
expect "Start says the session's settings once, in the header, who works the active stage, and what's next" test $? -eq 0
! says "MCP" && ! says "attach screenshots"
expect "Start warns of nothing Xcode's MCP server needs, since the project's agents don't use it" test $? -eq 0
expect "Start keeps the context for every review" test "$(state '.context[0]')" = "$TMP/ticket.md"
# A context file in the worktree that git neither tracks nor ignores would go into the PR: refused, naming it, while
# one git tracks, such as a spec the repository commits, is taken
echo "The chore's why" > "$REPO/chore-note.md"
output="$(flow_from claude --context "$REPO/chore-note.md")"
status=$?
expect "A context file in the worktree that git neither tracks nor ignores is refused, since it would go into the PR" \
  test "$status" -eq 1 -a -n "$(grep -F "chore-note.md is in the worktree, which git neither tracks nor ignores" <<< "$output")"
expect "and isn't kept" test "$(state '.context | length')" = 1
rm "$REPO/chore-note.md"

task classify routine --reason "A fix on an established pattern" > /dev/null
output="$(flow_from claude)"
status=$?
expect "A routine task goes straight to S4, the session's turn" test "$status" -eq 0 -a "$(state '.stages[3].status')" = "active"
says "Next: S4 Implementation and tests · session, claude-opus-5-5 at high, as is all work it delegates, UI validation included" \
  && says "🔄 S4 Implementation and tests" && ! says "🔄 S4 Implementation and tests ·"
expect "S4's next step says that work the session delegates, UI validation included, keeps its model and effort" test $? -eq 0

commit "// the splits"
task stage S4 completed > /dev/null
output="$(flow_from claude)"
status=$?
expect "After S4 the checks run once each, S5 completes, and S6 is the session's turn" test "$status" -eq 0 \
  -a "$(runs check)$(runs build)$(runs test)" = "111" -a "$(state '.stages[4].status')" = "completed" \
  -a "$(state '.stages[5].status')" = "active"
says "task.sh candidate" && says "Next: S6 Review candidate snapshot · session, claude-opus-5-5 at high, as is all work it delegates"
expect "S6 says how to record the candidate, with its captures or why there are none, and what it delegates runs on" test $? -eq 0
output="$(flow_from claude)"
status=$?
expect "Running again repeats no check that passed on the commit" test "$status" -eq 0 -a "$(runs test)" = "1"
expect "A run that advances nothing prints what's next, not the checklist" test -z "$(grep -F "[x] S5" <<< "$output")" \
  -a -n "$(grep -F "Next: S6" <<< "$output")"

task candidate --no-ui --reason "Only the store changed" > /dev/null
output="$(flow_from claude)"
status=$?
expect "The candidate goes to GPT-6.1 Sol at high, and once accepted S7 and S8 complete" test "$status" -eq 0 \
  -a "$(head -2 "$TMP/calls.log" | tail -1)" = "exec" -a "$(state '.stages[6].status')" = "completed" \
  -a "$(state '.stages[7].status')" = "completed"
grep -qxF "gpt-6.1-sol" "$TMP/calls.log" && grep -qxF 'model_reasoning_effort="high"' "$TMP/calls.log" \
  && grep -qF "context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md"
expect "The reviewer runs as GPT-6.1 Sol at high and reads the saved context" test $? -eq 0
says "Open the PR: publish.sh" && ! says "S7 Independent local review · reviewer" && ! says "Handing" \
  && says "Next: PR Open or update the PR · session" && ! says "delegates" && says "[x] S7  Independent local review · reviewer · review 1" \
  && says "[--screenshot <capture id>]... Then run flow.sh again." \
  && grep -qxF "🔄 S7 Independent local review: codex reviews candidate 1 as gpt-6.1-sol at high (review 1, run 1; log .dev/tasks/chore-race-screen/reviews/1/run-1.log)" <<< "$output"
expect "The review's start is one line, and the first PR is the session's to open" test $? -eq 0
expect "No stage the session owns changed its model or effort" \
  test "$(state '[.stages[] | select(.owner == "session" and .by) | "\(.by.model) \(.by.effort)"] | unique | join(",")')" = "claude-opus-5-5 high"

# A first publish that stopped after starting the PR stage, as on a push the origin refuses, leaves the PR to open
printf '#!/bin/bash\necho "pushes are closed" >&2\nexit 1\n' > "$TMP/origin.git/hooks/pre-receive"
chmod +x "$TMP/origin.git/hooks/pre-receive"
body
output="$(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Race screen" --body "$TMP/template.md" 2>&1)"
status=$?
expect "A publish whose push the origin refuses stops with the PR stage active and no PR" test "$status" -ne 0 \
  -a "$(state '.pr')" = "null" -a "$(state '.stages[] | select(.id == "PR") | .status')" = "active"
rm "$TMP/origin.git/hooks/pre-receive"
output="$(flow_from claude)"
status=$?
expect "A first publish whose push git refused says so, and leaves the PR to open, not PR #0 to update" \
  test "$status" -eq 0 -a "$(state '.pr')" = "null" \
  -a -n "$(grep -F "git refused publish.sh's push of candidate 1, so nothing was published" <<< "$output")" \
  -a -n "$(grep -F "Otherwise, once git can push, open the PR: publish.sh --title <title>" <<< "$output")" \
  -a -z "$(grep -F "PR #0" <<< "$output")"
(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Race screen" --body "$TMP/template.md" > /dev/null 2>&1)
output="$(flow_from claude)"
status=$?
expect "Once the PR is open, S9 is active and flow.sh waits on the developer" test "$status" -eq 2 \
  -a "$(state '.stages[] | select(.id == "S9") | .status')" = "active" -a "$(state '.stages[] | select(.id == "S10") | .status')" = "pending"
says "The developer reviews PR #151" && says "only they merge" && says "[>] S9  The developer's review · developer"
expect "S9 shows the checklist, and says the developer reviews the PR, and only the developer merges" test $? -eq 0
expect "Their review records no wait on them, since S9 counts as their time already" test "$(state '.waiting')" = "null"
output="$(flow_from claude)"
status=$?
expect "Running again publishes nothing more and still waits on the developer" test "$status" -eq 2 -a "$(wc -l < "$TMP/gh.log" | tr -d ' ')" = "1"
says "task.sh back S4 --by developer --reason <the developer's words>" \
  && says "Either marks the PR a draft until publish.sh marks it ready with the next candidate, and is refused when GitHub doesn't take the draft"
expect "S9 says how to record a change the developer asks for, in their words, and that a return makes the PR a draft" test $? -eq 0

# A change the developer asks for at S9, exactly as asked, passes S7 without the reviewer
task back S4 --by developer --reason "Rename the Splits section" > /dev/null
expect "The return marks the PR a draft" test "$(cat "$TMP/ready.log")" = "pr ready 151 --undo"
commit "// renamed"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the title changed" > /dev/null
CALLS="$(wc -l < "$TMP/calls.log" | tr -d ' ')"
output="$(flow_from claude)"
status=$?
expect "The change the developer asked for passes S7 without the reviewer, and the PR is the session's to update" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "completed" -a "$(state '.stages[7].status')" = "completed" \
  -a "$(wc -l < "$TMP/calls.log" | tr -d ' ')" = "$CALLS" \
  -a -n "$(grep -F "Update PR #151 with the candidate, which marks it ready for review again: publish.sh" <<< "$output")"
# It keeps that pass through the flow's own return to S4 after a late commit, which ends no wait the session opened
body
output="$(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Race screen" --body "$TMP/template.md" 2>&1)"
status=$?
expect "The update marks the PR ready again" test "$status" -eq 0 -a "$(tail -n 1 "$TMP/ready.log")" = "pr ready 151"
task back S4 --by developer --reason "Shorten the title" > /dev/null
READY="$(cat "$TMP/ready.log")"
commit "// shortened"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task wait start --reason "Which title the screen takes" > /dev/null
commit "// a late note"
output="$(flow_from claude)"
status=$?
expect "The flow's own return after a late commit keeps the developer's direction, and the session's wait" \
  test "$status" -eq 0 -a "$(state '.stages[5].status')" = "active" -a "$(state '.directed.reason')" = "Shorten the title" \
  -a "$(state '.waiting.reason')" = "Which title the screen takes" \
  -a "$(state '[.events[] | select(.event == "back")][-1].by')" = "flow"
expect "The flow's own return asks GitHub for nothing: the task was back, and its PR a draft, already" \
  test "$(cat "$TMP/ready.log")" = "$READY" -a "$(tail -n 1 "$TMP/ready.log")" = "pr ready 151 --undo"
task wait end > /dev/null
task candidate --no-ui --reason "Only the title changed" > /dev/null
output="$(flow_from claude)"
status=$?
expect "Its candidate passes S7 without the reviewer" test "$status" -eq 0 -a "$(state '.stages[6].status')" = "completed" \
  -a "$(state '.candidates[-1].directed.reason')" = "Shorten the title" -a "$(wc -l < "$TMP/calls.log" | tr -d ' ')" = "$CALLS"
# The session's own return to S7 takes the pass from the candidate it keeps, which the reviewer then reads
task back S7 --reason "Have the reviewer read the title" > /dev/null
output="$(flow_from claude)"
status=$?
expect "After the session's own return to S7, flow.sh hands the developer's candidate to the reviewer" \
  test "$status" -eq 0 -a "$(state '.candidates[-1].directed')" = "null" \
  -a "$(wc -l < "$TMP/calls.log" | tr -d ' ')" -gt "$CALLS" \
  -a "$(state '.stages[6].review.commit')" = "$(state '.candidates[-1].commit')"

# A GPT session, GPT-6.1 Sol at high, on a schema change: Opus 5.5 reviews the design, a blocking finding keeps S3
# active for the session to revise the design from S2, and S4 waits for the developer's approval of the model design
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk schema --reason "A new race goal model" > /dev/null
output="$(flow_from other)"
status=$?
expect "A design task stops at S2 for the session to write the design" test "$status" -eq 0 -a "$(state '.stages[1].status')" = "active"
says "task.sh design <file>"
expect "S2 says how to hand the design to its review" test $? -eq 0
printf '# Design\nA RaceGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding High | jq -c 'del(.route, .inScope) | .id = ""')]"
output="$(flow_from other)"
status=$?
expect "Opus 5.5 at high reviews the recorded design, and a High finding keeps S3 active, for the session to return to S2" \
  test "$status" -eq 0 -a "$(state '.stages[1].status')" = "completed" -a "$(state '.stages[2].status')" = "active" \
  -a -n "$(grep -F "Review 1 has findings that need a revision, F1. Revise the design: task.sh back S2 --reason <why>." <<< "$output")"
grep -qxF "claude-opus-5-5" "$TMP/calls.log" && grep -qxF "high" "$TMP/calls.log" && grep -qxF -- "--session-id" "$TMP/calls.log"
expect "The design review runs on claude as Opus 5.5 at high" test $? -eq 0
task back S2 --reason "F1 needs the sort on load" > /dev/null
printf '# Design\nA RaceGoal model, sorted on load.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]" '[{"id": "F1", "status": "fixed", "note": "It sorts on load"}]'
output="$(flow_from other)"
status=$?
expect "The revised design is rechecked in the same reviewer session, and S4 waits on the developer's approval" \
  test "$status" -eq 2 -a "$(state '.stages[2].status')" = "completed" -a "$(state '.stages[3].status')" = "pending"
grep -qxF -- "--resume" "$TMP/calls.log" && says "task.sh approve schema"
expect "The recheck resumes the reviewer, and S4 names the approval the developer gives" test $? -eq 0
task approve schema --reason "The developer approved the RaceGoal model in the chat" > /dev/null
output="$(flow_from other)"
status=$?
expect "With the developer's approval, S4 is the session's, at its own settings" test "$status" -eq 0 \
  -a "$(state '.stages[3].by.model')" = "gpt-6.1-sol" -a "$(state '.stages[3].by.effort')" = "high"
commit "// the race goal"
task stage S4 completed > /dev/null
flow_from other > /dev/null
task candidate --no-ui --reason "Only the model changed" > /dev/null
code_answer "[]"
: > "$TMP/calls.log"
output="$(flow_from other)"
status=$?
expect "Opus 5.5 at high reviews the GPT session's candidate, and the first PR is the session's to open" test "$status" -eq 0 \
  -a "$(state '.stages[7].status')" = "completed" -a "$(head -1 "$TMP/calls.log")" = "== claude" \
  -a -n "$(grep -F "Open the PR" <<< "$output")"
expect "No stage the GPT session owns changed its model or effort" \
  test "$(state '[.stages[] | select(.owner == "session" and .by) | "\(.by.model) \(.by.effort)"] | unique | join(",")')" = "gpt-6.1-sol high"

# A High finding the developer rejects lets the design go on as it is: S3 completes on its review, with no new one
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk contracts --reason "A new race goal service" > /dev/null
printf '# Design\nA RaceGoal service.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding High | jq -c 'del(.route, .inScope) | .id = ""')]"
flow_from other > /dev/null
task decide F1 reject --reason "The developer: the service already keeps one per race" > /dev/null
: > "$TMP/calls.log"
output="$(flow_from other)"
status=$?
expect "A rejected High finding lets S3 complete on the same design, with no new review" test "$status" -eq 0 \
  -a "$(state '.stages[2].status')" = "completed" -a "$(state '.stages[3].status')" = "active" -a ! -s "$TMP/calls.log" \
  -a "$(state '.designs | length')" = "1" -a "$(state '.reviews[0].runs | length')" = "1"

# A fix that changes the design goes back to the session at S2, and waits for the revised design rather than
# handing the one S3 accepted to review again
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk contracts --reason "A new race goal service" > /dev/null
printf '# Design\nA RaceGoal service.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
flow_from other > /dev/null
commit "// the race goal"
task stage S4 completed > /dev/null
flow_from other > /dev/null
task candidate --no-ui --reason "Only the service changed" > /dev/null
code_answer "[$(finding High "" true design)]"
output="$(flow_from other)"
status=$?
expect "A finding that changes the design sends the session back to S2" test "$status" -eq 0 \
  -a -n "$(grep -F "task.sh back S2" <<< "$output")"
task back S2 --reason "F1 changes the service contract" > /dev/null
output="$(flow_from other)"
status=$?
expect "S2 waits for the revised design, rather than completing on the accepted one" test "$status" -eq 0 \
  -a "$(state '.stages[1].status')" = "active" -a "$(state '.stages[2].status')" = "pending" \
  -a -n "$(grep -F "task.sh design <file>" <<< "$output")"
printf '# Design\nA RaceGoal service, with its contract revised.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
output="$(flow_from other)"
status=$?
expect "The revised design is reviewed, and S4 is the session's again" test "$status" -eq 0 \
  -a "$(state '.stages[2].review.design')" = "2" -a "$(state '.stages[3].status')" = "active"
# Its review is told why the task came back: the return's reason, and the code finding the design's fix starts from
HANDOFF="$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md"
grep -qxF -- "- The task returned to S2: F1 changes the service contract" "$HANDOFF" \
  && grep -qxF -- "- Code finding F1, High, at RaceScreen.swift:1, changes the design, so its fix starts from this one: check that the design makes it. The splits re-sort on every render" "$HANDOFF"
expect "The revised design's review names the return's reason and the code finding that changes the design" test $? -eq 0
commit "// the revised contract"
task stage S4 completed > /dev/null
touch "$TMP/fake/fail-test"
flow_from other > /dev/null
rm "$TMP/fake/fail-test"
commit "// the test's fix"
HISTORY="$(state '.stages[3].history | length')"
output="$(flow_from other)"
status=$?
expect "A commit at S5 within the design finding's fix goes back through S4, which the fix's route already allows" \
  test "$status" -eq 0 -a "$(state '.stages[3].status')" = "completed" \
  -a "$(state '.stages[3].history | length')" = "$((HISTORY + 1))" -a "$(state '.stages[5].status')" = "active" \
  -a -n "$(grep -F "since its rules haven't seen" <<< "$output")"

# A fix: a High finding goes back to the session, its recheck says what it covers, and resumes the review
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[$(finding High)]"
output="$(flow_from claude)"
status=$?
expect "A High finding stops S7 for the session to fix it" test "$status" -eq 0 -a "$(state '.stages[6].status')" = "active"
says "Fix F1: task.sh back S4"
expect "It says which findings to fix, and how" test $? -eq 0
task back S4 --reason "Fix F1" > /dev/null
commit "// sorted on load"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake wait 30
(cd "$REPO" && exec env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/flow.sh > /dev/null 2>&1) &
RUNNER=$!
# Each interrupted runner gets 30 seconds to reach the step it's interrupted in, since a loaded Mac starts it slowly
for _ in $(seq 300); do
  [ "$(grep -c "^== codex" "$TMP/calls.log")" = "2" ] && break
  sleep 0.1
done
kill -TERM "$RUNNER"
wait "$RUNNER"
output="$(cat "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md")"
status=0
expect "A fix that changes only files the findings name gets a targeted recheck, without asking" \
  test "$(grep -c "^== codex" "$TMP/calls.log")" = "2" -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted" \
  -a -n "$(grep -F "targeted, since The fix changes only files the findings name: RaceScreen.swift" <<< "$output")"
: > "$TMP/fake/wait"
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
output="$(flow_from claude)"
status=$?
expect "An interrupted recheck resumes with the coverage it saved, without asking again" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted"
expect "The recheck resumes the reviewer's thread, and the fixed candidate passes S8" test "$status" -eq 0 \
  -a "$(state '.stages[7].status')" = "completed" -a "$(state '.findings[0].status')" = "fixed"
grep -qxF "resume" "$TMP/calls.log" && grep -qxF "thread-7" "$TMP/calls.log"
expect "Codex resumes thread-7" test $? -eq 0
task back S4 --reason "A change elsewhere" > /dev/null
commit_file Store.swift "// a new store"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake wait 30
(cd "$REPO" && exec env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/flow.sh > /dev/null 2>&1) &
RUNNER=$!
for _ in $(seq 300); do
  [ "$(grep -c "^== codex" "$TMP/calls.log")" = "4" ] && break
  sleep 0.1
done
kill -TERM "$RUNNER"
wait "$RUNNER"
output="$(cat "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md")"
status=0
expect "A fix that changes files the findings do not name gets a full recheck" \
  test "$(state '.reviews[0].runs[-1].coverage.scope')" = "full" \
  -a -n "$(grep -F "full, since The fix changes files the findings do not name: Store.swift" <<< "$output")"
: > "$TMP/fake/wait"
code_answer "[]"
output="$(flow_from claude)"
status=$?
expect "The full recheck passes the new candidate" test "$status" -eq 0 -a "$(state '.stages[7].status')" = "completed"

# A coverage given to the run after S4, which stops at S6 for the candidate, is kept on the task, and the recheck's
# first run takes it once, its handoff saying the session gave it
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[$(finding High)]"
flow_from claude > /dev/null
task back S4 --reason "Fix F1" > /dev/null
commit_file Store.swift "// the sort's store"
task stage S4 completed > /dev/null
output="$(flow_from claude --coverage targeted --reason "Only the sort changed")"
status=$?
expect "A coverage given to a run that stops at S6 is kept on the task" test "$status" -eq 0 \
  -a "$(state '.givenCoverage.scope')" = "targeted" -a -n "$(grep -F "Next: S6" <<< "$output")"
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
# A run whose reviewer can't be prepared, as on a failed MCP listing, keeps the coverage it took, for the retry
fake listing fail
output="$(flow_from claude)"
status=$?
expect "A recheck whose reviewer can't be prepared fails, keeping the coverage the session gave for its retry" \
  test "$status" -eq 1 -a "$(state '.reviews[0].runs[-1] | "\(.status) \(.coverage.scope)"')" = "failed targeted"
: > "$TMP/fake/listing"
output="$(flow_from claude)"
status=$?
HANDOFF="$(cat "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md")"
expect "The retry takes it, once, and its handoff says the session gave it" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted" -a "$(state '.givenCoverage')" = "null" \
  -a -n "$(grep -F "Coverage: targeted, since Only the sort changed (the session's, given to flow.sh at S5)" <<< "$HANDOFF")"

# A coverage given before the first code review, which takes none, is kept for the recheck after the fix. A reason
# alone says why of nothing, so a run given one is refused, and starts no review
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
flow_from claude --coverage targeted --reason "The fix will touch only the sort" > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
output="$(flow_from claude --reason "Only the store changed")"
status=$?
expect "flow.sh --reason with neither --coverage nor --no-hook is refused, and starts no review" test "$status" -eq 1 \
  -a "$(state '.reviews // [] | length')" = "0" -a "$(state '.stages[6].status')" = "pending" \
  -a -n "$(grep -F -- "--reason says why of --coverage or --no-hook" <<< "$output")"
code_answer "[$(finding High)]"
flow_from claude > /dev/null
expect "A coverage given before the first code review is kept, since the first review takes none" \
  test "$(state '.reviews[0].runs[0].coverage')" = "null" -a "$(state '.givenCoverage.scope')" = "targeted"
task back S4 --reason "Fix F1" > /dev/null
commit_file Store.swift "// the sort's store"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
output="$(flow_from claude)"
status=$?
HANDOFF="$(cat "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md")"
expect "The recheck after the fix takes it, though the fix's files would make it full, and its handoff says the session gave it" \
  test "$status" -eq 0 -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted" -a "$(state '.givenCoverage')" = "null" \
  -a -n "$(grep -F "Coverage: targeted, since The fix will touch only the sort (the session's, given to flow.sh at S6)" <<< "$HANDOFF")"

# After a merge with origin/main, a recheck reads only the paths the two candidates' own diffs touch, so another PR's
# changes aren't the fix, and a test the fix adds, which the size leaves out, doesn't make it full
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[$(finding High)]"
flow_from claude > /dev/null
task back S4 --reason "Fix F1" > /dev/null
ORIGIN="$(git -C "$MAIN" rev-parse HEAD)"
echo "struct Other {}" > "$MAIN/Other.swift"
git -C "$MAIN" add Other.swift
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Another PR"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-edit origin/main
commit "// sorted on load"
commit_file SummitTests/RaceScreenTests.swift "// sorted once"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
output="$(flow_from claude)"
status=$?
SINCE="$REPO/.dev/tasks/chore-race-screen/reviews/1/since-candidate-1.diff"
expect "A recheck after a merge with origin/main covers only the candidates' own paths, less a test the fix adds" \
  test "$status" -eq 0 -a "$(state '.reviews[0].runs[-1].coverage | "\(.scope) \(.reason)"')" \
  = "targeted The fix changes only files the findings name: RaceScreen.swift" \
  -a -n "$(grep -F "+// sorted on load" "$SINCE")" -a -z "$(grep -F "Other" "$SINCE")"
# origin/main as the other cases have it
git -C "$MAIN" reset --quiet --hard "$ORIGIN"
git -C "$MAIN" push --quiet --force origin HEAD:main
git -C "$REPO" fetch --quiet origin main

# A commit after the checks passed, as a note added at S6, returns the task to S4 by itself, completes it on
# the new commit, and runs the checks again
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
CHECKED="$(git -C "$REPO" rev-parse HEAD)"
commit "// a note for the skill"
MOVED="$(git -C "$REPO" rev-parse HEAD)"
output="$(flow_from claude)"
status=$?
expect "HEAD past the checked commit returns to S4, completes it, and checks the new commit" test "$status" -eq 0 \
  -a "$(runs check)$(runs build)$(runs test)" = "222" -a "$(state '.stages[3].status')" = "completed" \
  -a "$(state '.stages[3].history | length')" = "1" -a "$(state '.stages[5].status')" = "active" \
  -a "$(state '.checks[-1].commit')" = "$MOVED"
says "S4 Implementation and tests again, since HEAD moved to ${MOVED:0:7} after the checks passed on ${CHECKED:0:7}" \
  && says "task.sh candidate"
expect "It says why it went back, and S6 is the session's turn again" test $? -eq 0

# The session's reason for no test holds when the flow returns to S4 by itself, as long as the new commit touches
# no other Swift outside tests; otherwise S4 is the session's to complete again
reset
git -C "$REPO" reset --quiet --hard origin/main
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
flow_from claude > /dev/null
commit "// the splits"
task stage S4 completed --no-tests --reason "A comment, with no behavior to test" > /dev/null
flow_from claude > /dev/null
commit "// a note for the skill"
output="$(flow_from claude)"
status=$?
expect "The flow's own return to S4 keeps the reason for no test" test "$status" -eq 0 \
  -a "$(state '.stages[3] | "\(.status) \(.tests.none) \(.history[0].tests.none)"')" \
  = "completed A comment, with no behavior to test A comment, with no behavior to test"
commit_file Store.swift "// a new store"
output="$(flow_from claude)"
status=$?
expect "A new commit with other Swift outside tests leaves S4 to the session, with the reason why" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "The changes touch Swift outside tests (RaceScreen.swift, Store.swift) and no test" <<< "$output")"

# A review whose last two runs failed the same way starts afresh, with the task's saved context, instead of
# resuming the reviewer that repeats its answer
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake answer '{"summary": "Not the shape the schema asks for"}'
flow_from claude > /dev/null 2>&1
output="$(flow_from claude)"
status=$?
expect "The second run resumes the reviewer, and fails the same way" test "$status" -eq 1 \
  -a "$(state '.reviews | length')" = "1" -a "$(state '.reviews[0].runs | map(.status) | join(" ")')" = "failed failed" \
  -a "$(grep -cx "resume" "$TMP/calls.log")" = "1"
code_answer "[]"
output="$(flow_from claude)"
status=$?
expect "The third run is a new review, which passes the candidate" test "$status" -eq 0 \
  -a "$(state '.reviews | length')" = "2" -a "$(grep -cx "resume" "$TMP/calls.log")" = "1" \
  -a "$(state '.stages[7].status')" = "completed"
says "codex reviews candidate 1 as gpt-6.1-sol at high, in a new review, since review 1's last two runs failed the same way: Its answer isn't the code review's result" \
  && grep -qF "context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-race-screen/reviews/2/handoff.md"
expect "It says why the review starts afresh, and the new review reads the saved context" test $? -eq 0

# A review run by hand, with no --context, gets the context the task saved too
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
output="$(cd "$REPO" && env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/review.sh code 2>&1)"
status=$?
expect "A review run by hand reads the context the task saved, with no --context" test "$status" -eq 0 \
  -a -n "$(grep -F ".dev/tasks/chore-race-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-race-screen/reviews/1/handoff.md")"

# What only the developer decides stops the flow: a question, and a fix beyond the ticket

reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" '["Should the splits show in miles?"]'
output="$(flow_from claude)"
status=$?
expect "A reviewer's question blocks S7 and waits on the developer" test "$status" -eq 2 -a "$(state '.stages[6].status')" = "blocked"
says "Should the splits show in miles?" && says "task.sh answer 1 --reason <the developer's words>"
expect "The question reaches the session to ask the developer, with the command that records their answer" test $? -eq 0
expect "A blocked stage records no wait, since its time counts as waiting on them already" test "$(state '.waiting')" = "null"
task wait start --reason "Should the splits show in miles?" > /dev/null
task answer 1 --reason "Yes, in miles" > /dev/null
expect "Recording their answer, which sets the blocked stage active, ends a wait started by hand" test "$(state '.waiting')" = "null" \
  -a "$(state '.stages[6].status')" = "active" \
  -a "$(state '[.events[] | select(.event == "wait") | .status] | join(",")')" = "start,end"

reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[$(finding High "" false)]"
output="$(flow_from claude)"
status=$?
expect "A fix beyond the ticket waits on the developer" test "$status" -eq 2 \
  -a -n "$(grep -F "goes beyond the ticket" <<< "$output")"
expect "flow.sh records the wait, with the stop's reason" test -n "$(state '.waiting.reason' | grep -F "Fixing F1 goes beyond the ticket")" \
  -a -n "$(grep -F "The wait on them is recorded, and the command that records their answer ends it" <<< "$output")"
task decide F1 extend --reason "The developer extends the ticket to it" > /dev/null
expect "Their decision ends it" test "$(state '.waiting')" = "null"

# An interrupted review: a second runner is refused meanwhile, and the next run resumes the review
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake wait 30
(cd "$REPO" && exec env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/flow.sh > "$TMP/interrupted.out" 2>&1) &
RUNNER=$!
for _ in $(seq 300); do
  grep -q "^== codex" "$TMP/calls.log" 2> /dev/null && break
  sleep 0.1
done
output="$(flow_from claude)"
status=$?
expect "A second runner is refused while one advances the task" test "$status" -eq 1 \
  -a -n "$(grep -F "One runs at a time" <<< "$output")"
kill -TERM "$RUNNER"
wait "$RUNNER"
status=$?
output="$(cat "$TMP/interrupted.out")"
expect "Interrupting the runner interrupts the review, and says so" test "$status" -eq 130 \
  -a "$(state '.reviews[0].runs[0].status')" = "interrupted" -a "$(state '.stages[6].status')" = "active"
: > "$TMP/fake/wait"
output="$(flow_from claude)"
status=$?
expect "The next run resumes the interrupted review, and S8 passes" test "$status" -eq 0 \
  -a "$(state '.reviews | length')" = "1" -a "$(state '.stages[7].status')" = "completed"
grep -qxF "thread-7" "$TMP/calls.log"
expect "It continues the same reviewer thread" test $? -eq 0

# A switch reads the review command again, and one that changed starts a new review, since the last one's session
# is another command's
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake exit 1
flow_from claude > /dev/null
echo "DEV_FLOW_REVIEW_GPT=$TMP/bin/review-gpt" > "$MAIN/.dev/.env"
env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" switch --model claude-opus-5-5 --effort max --reason "The developer asked for max" > /dev/null
fake exit 0
output="$(flow_from claude)"
status=$?
expect "After a switch to another review command, the next review is a new one, through it" test "$status" -eq 0 \
  -a "$(state '.reviews | length')" = "2" -a "$(state '.reviews[0].cli')" = "codex" \
  -a "$(state '.reviews[1].cli')" = "$TMP/bin/review-gpt" -a "$(grep -c "^== review-gpt" "$TMP/calls.log")" = "1"

# A failed check or review leaves an honest status, and the next run picks up from it
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
flow_from claude > /dev/null
commit "// the splits"
task stage S4 completed > /dev/null
touch "$TMP/fake/wait-check"
(cd "$REPO" && exec env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/flow.sh > "$TMP/interrupted.out" 2>&1) &
RUNNER=$!
for _ in $(seq 300); do
  pgrep -f "$TMP/checks/sleep 37" > /dev/null && break
  sleep 0.1
done
kill -TERM "$RUNNER"
wait "$RUNNER"
status=$?
expect "Interrupting the runner during a check stops the check too, before the lock is released" test "$status" -eq 130 \
  -a "$(runs check)" = "1" -a -z "$(pgrep -f "$TMP/checks/sleep")"
rm "$TMP/fake/wait-check" "$TMP/checks.log"
touch "$TMP/fake/fail-test"
output="$(flow_from claude)"
status=$?
expect "A failed check stops at S5, with its log" test "$status" -eq 1 -a "$(state '.stages[4].status')" = "active" \
  -a -n "$(grep -F "test on" <<< "$output")" \
  -a -n "$(grep -F "Stopped at S5 Local automated checks" <<< "$output")"
rm "$TMP/fake/fail-test"
output="$(flow_from claude)"
status=$?
expect "The next run reruns only the check that failed" test "$status" -eq 0 \
  -a "$(runs check)$(runs build)$(runs test)" = "112" -a "$(state '.stages[4].status')" = "completed"
task candidate --no-ui --reason "Only the store changed" > /dev/null
fake exit 1
output="$(flow_from claude)"
status=$?
expect "A failed review stops at S7 without passing it" test "$status" -eq 1 -a "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "Fix or wait out what it says, then run flow.sh again." <<< "$output")" \
  -a "$(state '.reviews[0].runs[0].status')" = "failed"
fake exit 0
output="$(flow_from claude)"
status=$?
expect "The next run retries the review" test "$status" -eq 0 -a "$(state '.stages[7].status')" = "completed"

# A check that forks while the interruption is under way, as a build starts its next compiler: the runner stops
# what it forked too, before the lock is released
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
flow_from claude > /dev/null
commit "// the splits"
task stage S4 completed > /dev/null
touch "$TMP/fake/wait-check" "$TMP/fake/fork-check"
(cd "$REPO" && exec env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" ./Scripts/flow.sh > "$TMP/interrupted.out" 2>&1) &
RUNNER=$!
for _ in $(seq 300); do
  pgrep -f "$TMP/checks/sleep 37" > /dev/null && break
  sleep 0.1
done
kill -TERM "$RUNNER"
wait "$RUNNER"
status=$?
expect "Interrupting the runner stops what a check forks meanwhile too, before the lock is released" \
  test "$status" -eq 130 -a "$(runs check)" = "1" -a -z "$(pgrep -f "$TMP/checks/sleep")"

# A fix committed at S5, after a check failed, goes back through S4's rules: a risk the classification left out
# stops the flow there
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
flow_from claude > /dev/null
commit "// the splits"
task stage S4 completed > /dev/null
touch "$TMP/fake/fail-test"
flow_from claude > /dev/null
rm "$TMP/fake/fail-test"
mkdir -p "$REPO/SyncKit/Sources/SyncKit"
commit_file SyncKit/Sources/SyncKit/SyncEngine.swift "final class SyncEngine {}"
output="$(flow_from claude)"
status=$?
expect "A commit at S5 that a risk detects goes back to S4, which refuses the risk the classification left out" \
  test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" -a "$(state '.stages[4].status')" = "pending" \
  -a -n "$(grep -F "a change to sync behavior, which the classification left out" <<< "$output")"

# A task 2.2.0 took past S4 recorded no tree: its next S5 or S6 goes back through S4 once, which records it, and the
# checks that passed on the commit still count
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
jq 'del(.stages[3].tree)' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(flow_from claude)"
status=$?
expect "A task 2.2.0 took past S4 goes back through S4 once, recording its tree, and keeps its checks" \
  test "$status" -eq 0 -a "$(state '.stages[3].history | length')" = "1" \
  -a "$(state '.stages[3].tree')" = "$(git -C "$REPO" rev-parse 'HEAD^{tree}')" \
  -a "$(state '.stages[5].status')" = "active" -a "$(runs test)" = "1"

# Where the project's agents use Xcode's MCP server, the start checks what the stages need from this Mac: with a
# .mcp.json naming it, an xcrun that finds the bridge and permits the checkout, and a gh that attaches, only Codex's
# config, which doesn't name it, is warned of
mkdir -p "$TMP/xcode"
cat > "$TMP/xcode/xcrun" <<EOF
#!/bin/bash
case "\$*" in
  "--find mcpbridge") echo /usr/bin/mcpbridge ;;
  "mcp-server status --format json")
    echo '{"openWorkspaces": [], "permission": {"enabled": true, "permittedFolders": [{"id": "A", "subtreeRoot": "$MAIN"}]}, "running": true}' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/xcode/xcrun"
reset
printf '{"mcpServers": {"xcode": {"type": "stdio", "command": "xcrun", "args": ["mcpbridge"]}}}\n' > "$REPO/.mcp.json"
output="$(export PATH="$TMP/xcode:$PATH"; flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
[ "$status" -eq 0 ] && says ".codex/config.toml doesn't give its agent Xcode's MCP server" && ! says ".mcp.json doesn't give" \
  && ! says "Xcode has no MCP bridge" && ! says "attach screenshots"
expect "Where the agents use Xcode's MCP server, the start warns of what this Mac and the configs lack for it" test $? -eq 0
rm "$REPO/.mcp.json"

# A start waits for the runner holding the worktree's lock, so it can't overwrite the task that runner advances
reset
mkdir -p "$REPO/.dev/tasks"
perl -MFcntl=:flock -e 'open(my $fh, ">>", $ARGV[0]) or die; flock($fh, LOCK_EX) or die; sleep 30' \
  "$REPO/.dev/tasks/flow.lock" &
HOLDER=$!
sleep 0.5
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
kill "$HOLDER"
wait "$HOLDER" 2> /dev/null
expect "A start is refused while another runner holds the lock, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "One runs at a time" <<< "$output")"

# Only the developer changes the session's settings, never a stage, so the stop waits on them as flow.sh's other
# stops for the developer do
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
output="$(flow_from claude --model claude-sonnet-5-5 --effort medium)"
status=$?
expect "A session with other settings than the task saved waits on the developer, and nothing switches" test "$status" -eq 2 \
  -a "$(state '.session.model')" = "claude-opus-5-5" -a "$(state '[.events[] | select(.event == "switch")] | length')" = "0"
expect "The stop records the wait on the developer, with its message as the reason" \
  test "$(state '.waiting.reason')" = "This session works as claude-sonnet-5-5, but the task saved claude-opus-5-5. Only the developer changes the model. Ask them, then: task.sh switch --model <id> [--effort <level>] --reason <what the developer asked>"
# The wait holds every run that doesn't give the saved value of the setting it stopped on, so nothing goes on on
# settings the developer didn't confirm
for given in "" "--effort high"; do
  output="$(flow_from claude $given)"
  status=$?
  expect "A run${given:+ that gives only $given} stops on the model's wait again, with exit 2 and nothing more recorded" \
    test "$status" -eq 2 -a "$(state '[.events[] | select(.event == "wait")] | length')" = "1" \
    -a "$(state '.stages[] | select(.status == "active") | .id')" = "S1" \
    -a -n "$(grep -F "This session works as claude-sonnet-5-5, but the task saved claude-opus-5-5" <<< "$output")"
done
output="$(flow_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "The saved settings run as usual, and end the wait their stop opened, as after a mistyped --model" \
  test "$status" -eq 0 -a "$(state '.waiting')" = "null" \
  -a "$(state '[.events[] | select(.event == "wait")] | map(.status) | join(" ")')" = "start end"
task wait start --reason "Which color do the splits take?" > /dev/null
output="$(flow_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A wait on another question stays open through a run with the saved settings" test "$status" -eq 0 \
  -a "$(state '.waiting.reason')" = "Which color do the splits take?"
task wait end > /dev/null
echo "99999" > "$REPO/.dev/tasks/flow.lock"
output="$(flow_from claude)"
status=$?
expect "The lock of a runner that's gone is taken over" test "$status" -eq 0
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket)"
status=$?
expect "A chore's start needs the context the reviewers read" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--context" <<< "$output")"

# The ticket the task works is named at start, ready for an agent and estimated, or a chore says it has none
reset
printf -- '---\ndate: 2026-11-03\nstatus: ready-for-agent\nestimate: 300\n---\n\n# Race splits\n' > "$TMP/race-splits-01.md"
printf -- '---\nstatus: ready-for-agent\nestimate: 380\n---\n\n# Race results\n' > "$TMP/race-results-01.md"
printf -- '---\nstatus: done\nestimate: 250\n---\n\n# Race form\n' > "$TMP/race-form-01.md"
printf -- '---\nstatus: ready-for-agent\n---\n\n# Race export\n\nestimate: 250\n' > "$TMP/race-export-01.md"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --context "$TMP/ticket.md")"
status=$?
expect "A start that names no ticket is refused, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "Name the task's ticket: flow.sh start … --ticket <note's path>, or --no-ticket" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket)"
status=$?
expect "A chore's start without its note is refused, naming flow.sh start's --context" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "flow.sh start … --no-ticket --context <file>" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-splits-01.md" --no-ticket)"
status=$?
expect "A start with a ticket and --no-ticket is refused" test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/chore-race-screen.json"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-form-01.md")"
status=$?
expect "A ticket that isn't ready for an agent is refused, naming its status" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "status is done, not ready-for-agent" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-export-01.md")"
status=$?
expect "A ticket whose frontmatter gives no estimate is refused, naming the line to write" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "The ticket has no estimate, so it isn't sized yet" <<< "$output")" \
  -a -n "$(grep -F "write estimate: <counted lines> in its frontmatter: $TMP/race-export-01.md" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-results-01.md")"
status=$?
expect "A ticket estimated over the size target is refused, naming the split" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "The ticket's estimate, 380 counted lines, is over the size target of 300, so it's more than one PR: propose its split to the developer as the writing-tickets skill's Size says" <<< "$output")"
# A ticket another worktree's task works is refused, naming that worktree
git -C "$REPO" worktree add --quiet -b fix/race-splits "$TMP/other" origin/main
mkdir -p "$TMP/other/.dev/tasks"
jq -n --arg ticket "$TMP/race-splits-01.md" '{task: "fix-race-splits", ticket: $ticket}' \
  > "$TMP/other/.dev/tasks/fix-race-splits.json"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-splits-01.md")"
status=$?
git -C "$REPO" worktree remove --force "$TMP/other"
git -C "$REPO" branch --quiet -D fix/race-splits
expect "A ticket another worktree's task works is refused, naming the worktree" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "The task in $(cd "$TMP" && pwd -P)/other works this ticket already" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/missing-01.md")"
status=$?
expect "A ticket that isn't a note is refused, saying it needs a note's path" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F -- "--ticket needs a note's path: no note is at $TMP/missing-01.md" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket race-splits-01)"
status=$?
expect "A ticket given by its note's name is refused, naming the path it was read as" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -E -- "--ticket needs a note's path: no note is at /.+/race-splits-01$" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-splits-01.md" \
  --context race-splits-spec)"
status=$?
expect "A context given by its note's name is refused, naming the path it was read as" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -E -- "--context needs a file's path: no file is at /.+/race-splits-spec$" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/race-splits-01.md")"
status=$?
expect "A ticket ready for an agent, with its estimate, is recorded, and every review gets it" test "$status" -eq 0 \
  -a "$(state '.ticket')" = "$TMP/race-splits-01.md" -a "$(state '.context | join(" ")')" = "$TMP/race-splits-01.md"
output="$(flow_from claude --ticket "$TMP/race-form-01.md")"
status=$?
expect "A later run can't change the ticket" test "$status" -eq 1 -a "$(state '.ticket')" = "$TMP/race-splits-01.md" \
  -a -n "$(grep -F "go with flow.sh start only" <<< "$output")"
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
expect "A chore with no ticket records none" test "$(state '.ticket')" = ""
expect "and has no note to check" test "$(state '.ticketSha')" = "null"

# The ticket's note, less its Comments, is the task's scope: a change stops every flow.sh run until a command takes it
reset
NOTE="$TMP/race-pace-01.md"
# pace_note <criterion> [<estimate>] [<comment>]: the ticket's note
pace_note() {
  printf -- '---\nstatus: ready-for-agent\nestimate: %s\n---\n\n# Race pace\n\n## Acceptance criteria\n\n- [ ] %s\n\n## Comments\n%s' \
    "${2:-200}" "$1" "${3:-}" > "$NOTE"
}
pace_note "The splits show the pace"
flow_from claude start --model claude-opus-5-5 --effort high --ticket "$NOTE" > /dev/null
TASK_DIR="$REPO/.dev/tasks/chore-race-screen"
COPY="$TASK_DIR/ticket-scope/$(state '.ticketSha' | cut -c1-16).md"
expect "The start records the note's scope, less its Comments, and keeps a copy" test "$(state '.ticketSha')" != "null" \
  -a -n "$(grep -F "The splits show the pace" "$COPY")" -a -z "$(grep -F "Comments" "$COPY")"
pace_note "The splits show the pace" 200 $'\n### 2026-11-12 — Progress\n\nThe session wrote here.\n'
output="$(flow_from claude)"
status=$?
expect "A change under its Comments passes" test "$status" -eq 0 -a -z "$(grep -F "note changed" <<< "$output")"
pace_note "The splits show the pace and the gap"
output="$(flow_from claude)"
status=$?
expect "A change of its text stops the run at S1, the session's turn, with the diff and the classification that takes it" \
  test "$status" -eq 0 -a -n "$(grep -F "Then run flow.sh again." <<< "$output")" \
  -a -n "$(grep -F "The ticket's note changed since the task recorded it: $NOTE" <<< "$output")" \
  -a -n "$(grep -Fx -- "+- [ ] The splits show the pace and the gap" <<< "$output")" \
  -a -n "$(grep -F "Classify the task from it as it is now, which records it: task.sh classify" <<< "$output")" \
  -a "$(state '.stages[0].status')" = "active"
flow_from claude > /dev/null
expect "The stop is recorded once for that version of the note, with its diff" \
  test "$(state '[.events[] | select(.event == "ticket-stop")] | length')" = "1" -a -f "$TASK_DIR/ticket-changes/1.diff"
task classify routine --reason "A fix on an established pattern" > /dev/null
output="$(flow_from claude)"
status=$?
expect "The classification takes the change, with its diff, and the run goes on" test "$status" -eq 0 \
  -a "$(state '.events[] | select(.event == "ticket") | "\(.by) \(.revision) \(.diff)"')" = "classify 1 $TASK_DIR/ticket-changes/2.diff" \
  -a "$(state '.stages[3].status')" = "active"
output="$(task ticket --reason "A typo")"
status=$?
expect "task.sh ticket refuses a note the task already took" test "$status" -eq 1 \
  -a -n "$(grep -F "The ticket's note is as the task recorded it" <<< "$output")"
pace_note "The splits show the pace and the gap" 220
output="$(flow_from claude)"
status=$?
expect "A change of its frontmatter stops too, offering a routine task the return to S1 or task.sh ticket" \
  test "$status" -eq 0 -a -n "$(grep -Fx -- "+estimate: 220" <<< "$output")" \
  -a -n "$(grep -F "task.sh back S1 --reason <what changed>. One that keeps the scope" <<< "$output")" \
  -a -z "$(grep -F "back S2" <<< "$output")" -a -n "$(grep -F "task.sh ticket --reason" <<< "$output")"
pace_note "The splits show the pace and the gap"
output="$(flow_from claude)"
status=$?
expect "A note changed back passes, and its stop stays on the record" test "$status" -eq 0 \
  -a "$(state '[.events[] | select(.event == "ticket-stop")] | length')" = "2"
mv "$NOTE" "$NOTE.moved"
output="$(flow_from claude)"
status=$?
expect "A note gone from its path is warned of, naming the command that points the task at it, and the run goes on" \
  test "$status" -eq 0 -a -n "$(grep -F "The ticket's note isn't at $NOTE any more, so this run can't tell whether it changed" <<< "$output")" \
  -a -n "$(grep -F "pointed at with task.sh ticket --path <note> --reason <why>" <<< "$output")"
output="$(task ticket --reason "A typo")"
status=$?
expect "and task.sh ticket says no note is there" test "$status" -eq 1 -a -n "$(grep -F "No note is at $NOTE" <<< "$output")"
mv "$NOTE.moved" "$NOTE"
# A command refused after it read the note leaves the copy the task took, so the next change's diff still shows it
pace_note "The splits show the pace and the gap, in seconds"
output="$(task classify routine --reason "Again")"
status=$?
expect "A classification refused at S4 takes nothing" test "$status" -eq 1 \
  -a "$(state '[.events[] | select(.event == "ticket")] | length')" = "1"
output="$(task ticket --reason "Says the unit the criterion meant")"
expect "and the change taken next has its edit in its diff" \
  test -n "$(grep -Fx -- "+- [ ] The splits show the pace and the gap, in seconds" "$(state '.events[-1].diff')")" \
  -a "$output" = "The ticket's change is taken. Then run flow.sh again." \
  -a "$(state '.events[-1].by')" = "task.sh ticket" -a "$(state '.stages[3].status')" = "active"
commit "// the splits"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
flow_from claude > /dev/null
REVIEWS="$(grep -c "^exec" "$TMP/calls.log")"
expect "The first review reads the change the classification took, with its diff" test "$(state '.stages[7].status')" = "completed" \
  -a -n "$(grep -F "The ticket's note changed at S1, taken by classify: A fix on an established pattern. Its diff: .dev/tasks/chore-race-screen/ticket-changes/2.diff" "$(state '.reviews[-1].runs[-1].handoff')")"
pace_note "The splits show the pace and the gap, in seconds, between runners"
output="$(task ticket --reason "Names who the gap is between, as the criterion meant")"
status=$?
expect "task.sh ticket after S7's review takes the change and returns to S7, clearing S8" test "$status" -eq 0 \
  -a "$output" = "The ticket's change is taken, and S7 is active again, so the reviewer reads it. Then run flow.sh again." \
  -a "$(state '.stages[6].status')" = "active" -a "$(state '.stages[7].status')" = "pending" \
  -a "$(state '.ticketPending.revision')" = "3"
output="$(flow_from claude)"
status=$?
expect "The next run rechecks the same candidate, targeted on the change, and the review clears it" test "$status" -eq 0 \
  -a "$(grep -c "^exec" "$TMP/calls.log")" -eq $((REVIEWS + 1)) -a "$(state '.stages[7].status')" = "completed" \
  -a "$(state '.ticketPending')" = "null" \
  -a "$(state '.reviews[-1].runs[-1].coverage.scope')" = "targeted" \
  -a -n "$(grep -F "taken by task.sh ticket as keeping the task's scope: Names who the gap is between" "$(state '.reviews[-1].runs[-1].handoff')")"
output="$(task run-review)"
expect "The run's review lists the stops and the changes taken, with their diffs" \
  test -n "$(grep -F "flow.sh stopped at S1: the ticket's note changed ($TASK_DIR/ticket-changes/1.diff)" <<< "$output")" \
  -a -n "$(grep -F "The ticket's note changed, taken at PR by task.sh ticket: Names who the gap is between" <<< "$output")"
# A change of the note taken while the developer reviews the PR returns the task to S7 too, so it marks the PR a
# draft, as task.sh back does
body
sed -i '' "3s/.*/$(basename "$NOTE" .md)/" "$TMP/template.md"
(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Race pace" --body "$TMP/template.md" > /dev/null 2>&1)
flow_from claude > /dev/null
pace_note "The splits show the pace and the gap, in seconds, between the first two runners"
rm -f "$TMP/ready.log"
output="$(task ticket --reason "Names which runners, as the criterion meant")"
status=$?
expect "A note's change taken at the developer's review returns to S7 and marks the PR a draft" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "active" -a "$(state '.stages[] | select(.id == "PR") | .status')" = "pending" \
  -a "$(cat "$TMP/ready.log")" = "pr ready 151 --undo"

# The note is compared before every step: one edited while S7's review runs stops the run once its answer is recorded,
# before S7 completes, and once the change is taken, the same candidate gets the targeted recheck
reset
pace_note "The splits show the pace and the gap"
cp "$NOTE" "$TMP/edited.md"
pace_note "The splits show the pace"
flow_from claude start --model claude-opus-5-5 --effort high --ticket "$NOTE" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit "// the splits"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
echo "cp '$TMP/edited.md' '$NOTE'" > "$TMP/fake/during"
output="$(flow_from claude)"
status=$?
expect "A note edited during S7's review stops the run at the session's turn, keeping the review's answer" \
  test "$status" -eq 0 -a "$(state '.stages[6].status')" = "active" \
  -a "$(state '.stages[6].review.commit')" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a -n "$(grep -F "The ticket's note changed since the task recorded it: $NOTE" <<< "$output")" \
  -a -n "$(grep -F "Then run flow.sh again." <<< "$output")"
rm "$TMP/fake/during"
task ticket --reason "Names the gap the criterion meant" > /dev/null
output="$(flow_from claude)"
status=$?
expect "Once the change is taken, the same candidate gets the targeted recheck, which completes S7" test "$status" -eq 0 \
  -a "$(state '.reviews[-1].runs[-1].coverage.scope')" = "targeted" -a "$(state '.stages[6].status')" = "completed" \
  -a "$(state '.candidates | length')" = "1" -a "$(state '.ticketPending')" = "null"
# A note moved in the vault is warned of once per run, with the command that points the task at it
mv "$NOTE" "$TMP/race-pace-done.md"
task back S4 --reason "Another fix" > /dev/null
commit "// the pace"
task stage S4 completed > /dev/null
output="$(flow_from claude)"
expect "A note gone from its path is warned of once per run" \
  test "$(grep -c "The ticket's note isn't at $NOTE any more" <<< "$output")" = "1" -a "$(state '.stages[5].status')" = "active"
output="$(task ticket --path "$TMP/nowhere.md" --reason "Filed under done")"
status=$?
expect "task.sh ticket --path refuses a path with no note" test "$status" -eq 1 \
  -a -n "$(grep -F "No note is at $TMP/nowhere.md" <<< "$output")" -a "$(state '.ticket')" = "$NOTE"
sha="$(state '.ticketSha')"
output="$(task ticket --path "$TMP/race-pace-done.md" --reason "The developer filed it under done")"
status=$?
expect "task.sh ticket --path points the task and its reviews at the moved note, recording the move" \
  test "$status" -eq 0 -a "$(state '.ticket')" = "$TMP/race-pace-done.md" \
  -a "$(state '.context | join(" ")')" = "$TMP/race-pace-done.md" -a "$(state '.ticketSha')" = "$sha" \
  -a "$(state '.events[-1] | "\(.event) \(.from) \(.to)"')" = "ticket-move $NOTE $TMP/race-pace-done.md"
task candidate --no-ui --reason "Only the store changed" > /dev/null
output="$(flow_from claude)"
status=$?
expect "The next run compares the note at its new path, and the review's handoff shows the move" test "$status" -eq 0 \
  -a -z "$(grep -F "isn't at" <<< "$output")" -a "$(state '.stages[6].status')" = "completed" \
  -a -n "$(grep -F "The ticket's note moved from $NOTE to $TMP/race-pace-done.md, as the session recorded: The developer filed it under done" "$(state '.reviews[-1].runs[-1].handoff')")"
output="$(task run-review)"
expect "and the run's review lists it" \
  test -n "$(grep -F "The ticket's note moved from $NOTE to $TMP/race-pace-done.md: The developer filed it under done" <<< "$output")"
NOTE="$TMP/race-pace-done.md"
# A note back at an earlier version stops with the change from the version the task took, and records it
pace_note "The splits show the pace, the gap and the lap"
flow_from claude > /dev/null
task ticket --reason "Adds the lap the criterion meant" > /dev/null
pace_note "The splits show the pace and the gap"
output="$(flow_from claude)"
expect "A note back at an earlier version stops with the change from the version the task took, recorded again" \
  test -n "$(grep -Fx -- "-- [ ] The splits show the pace, the gap and the lap" <<< "$output")" \
  -a -n "$(grep -Fx -- "+- [ ] The splits show the pace and the gap" <<< "$output")" \
  -a "$(state '[.events[] | select(.event == "ticket-stop")] | length')" = "3"

# The --context files a run is given are kept, with a copy of each, though the run stops on the note or the settings
printf '# Decision\n\nThe gap is in seconds.\n' > "$TMP/decision.md"
output="$(flow_from claude --context "$TMP/decision.md")"
expect "A run that stops on the note keeps its --context, with the task's copy" test $? -eq 0 \
  -a -n "$(grep -F "The ticket's note changed" <<< "$output")" -a "$(state '[.context[] | select(. == "'"$TMP/decision.md"'")] | length')" = "1" \
  -a -f "$REPO/.dev/tasks/chore-race-screen/context/$(copy_of "$TMP/decision.md")"
cp "$TMP/decision.md" "$TMP/decision-2.md"
output="$(flow_from claude --model claude-opus-4-1 --context "$TMP/decision-2.md")"
expect "and so does one that stops on the session's settings" test $? -eq 2 \
  -a "$(state '[.context[] | select(. == "'"$TMP/decision-2.md"'")] | length')" = "1"

# At an active S2, the stop names the return to S1: a return to S2 needs a later stage's result, which S3 has once
# the design is handed to it
reset
NOTE="$TMP/race-pace-01.md"
pace_note "The splits show the pace"
flow_from claude start --model claude-opus-5-5 --effort high --ticket "$NOTE" > /dev/null
task classify design --reason "A new store" > /dev/null
pace_note "The splits show the pace and the gap"
output="$(flow_from claude)"
expect "At an active S2, the note's stop names back S1, not back S2" test $? -eq 0 \
  -a -n "$(grep -F "task.sh back S1 --reason <what changed>. One that keeps the scope" <<< "$output")" \
  -a -z "$(grep -F "back S2" <<< "$output")"
task back S1 --reason "The gap is in scope" > /dev/null
task classify design --reason "A new store" > /dev/null
printf '# Design\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
flow_from claude > /dev/null
pace_note "The splits show the pace, the gap and the lap"
output="$(flow_from claude)"
expect "Once S3 has a result, it offers back S2 too" test $? -eq 0 -a "$(state '.stages[2].status')" = "completed" \
  -a -n "$(grep -F "or to design it, task.sh back S2 --reason <what changed>" <<< "$output")"

# While S7's round cap holds, which refuses back S1, the note's stop names the developer's decision the return waits for
reset
pace_note "The splits show the pace"
flow_from claude start --model claude-opus-5-5 --effort high --ticket "$NOTE" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[$(finding High)]"
flow_from claude > /dev/null
code_answer "[$(finding High F1)]" "[]" '[{"id": "F1", "status": "remains", "note": "Still re-sorts"}]'
for round in 1 2; do
  task back S4 --reason "Fix F1" > /dev/null
  commit "// fix $round"
  task stage S4 completed > /dev/null
  flow_from claude > /dev/null
  task candidate --no-ui --reason "Only the store changed" > /dev/null
  output="$(flow_from claude)"
  status=$?
done
cap="F1 still need action after 2 rounds of fixes, the most without the developer. Ask the developer, and record what they decide: another round, which a fix takes"
expect "At S7's round cap, S7 stays active, and flow.sh stops for the developer's decision" test "$status" -eq 2 \
  -a "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "Next: S7 Independent local review · developer" <<< "$output")" -a -n "$(grep -F "$cap" <<< "$output")"
# Setting S7 active has no block to lift, so the next stop is still the developer's
task stage S7 active > /dev/null
output="$(flow_from claude)"
status=$?
expect "and task.sh stage S7 active lifts nothing: the next run stops for them again" test "$status" -eq 2 \
  -a -n "$(grep -F "$cap" <<< "$output")"
pace_note "The splits show the pace and the gap"
output="$(flow_from claude)"
status=$?
expect "At S7's round cap, the note's stop names the developer's decision rather than back S1 alone" \
  test "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "S7's round cap holds, so a change of the task's scope waits for the developer's decision: another round, which a fix takes" <<< "$output")" \
  -a -n "$(grep -F "Then it goes back to classify the task again, task.sh back S1 --reason <what changed>" <<< "$output")"

# A ticket's task starts only in its own worktree: merged.sh records its merge there, which the main checkout has none of
reset
mkdir -p "$MAIN/Scripts" && cp "$REPO/Scripts/"* "$MAIN/Scripts/" && cp "$REPO/.dev/config.json" "$MAIN/.dev/"
git -C "$MAIN" checkout --quiet -b chore/in-main
hook_sees "$MAIN" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md"
output="$(cd "$MAIN" && env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" \
  PATH="$TMP/bin:$PATH" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A ticket's start in the main checkout is refused, naming wt.sh new" test "$status" -eq 1 \
  -a ! -e "$MAIN/.dev/tasks/chore-in-main.json" \
  -a -n "$(grep -F "This is the main checkout, where a ticket's merge can't be recorded" <<< "$output")" \
  -a -n "$(grep -F "Make it with ./Scripts/wt.sh new <type>/<slug>" <<< "$output")"
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D chore/in-main
rm -rf "$MAIN/Scripts" "$MAIN/.dev/config.json" "$MAIN/.dev/tasks"

# A session with no way to read its effort starts without one, and a later run records the one it read. Another
# effort stops for the developer, keeping a wait already open, or recording its own
reset
output="$(flow_from claude start --model claude-opus-5-5 --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A task starts without an effort" test "$status" -eq 0 -a "$(state '.session.effort')" = "null" \
  -a -n "$(grep -F "Session: claude-opus-5-5, effort unknown." <<< "$output")"
task wait start --reason "Which name the Splits section takes" > /dev/null
output="$(flow_from claude --effort high)"
status=$?
expect "A later run records the effort the session read" test "$status" -eq 0 -a "$(state '.session.effort')" = "high" \
  -a "$(state '.events[-1] | "\(.event) \(.reason)"')" = "switch The session read its effort"
expect "Recording it keeps the wait on the developer, since it isn't their answer" \
  test "$(state '.waiting.reason')" = "Which name the Splits section takes"
output="$(flow_from claude --effort xhigh)"
status=$?
expect "Another effort than the saved one waits on the developer" test "$status" -eq 2 \
  -a -n "$(grep -F "Only the developer changes the effort" <<< "$output")"
expect "The settings' stop keeps the wait already open, recording none of its own" \
  test "$(state '[.events[] | select(.event == "wait")] | length')" = "1" \
  -a "$(state '.waiting.reason')" = "Which name the Splits section takes"
task wait end > /dev/null
output="$(flow_from claude --effort xhigh)"
status=$?
expect "With none open, it records the wait, with its message as the reason, as flow.sh's other stops for the developer do" \
  test "$status" -eq 2 -a "$(state '.waiting.reason')" = "This session works at xhigh, but the task saved high. Only the developer changes the effort. Ask them, then: task.sh switch --model <id> --effort <level> --reason <what the developer asked>"
output="$(flow_from claude --model claude-opus-5-5)"
status=$?
expect "and a run that gives only the saved model stops on the effort's wait again" test "$status" -eq 2 \
  -a -n "$(grep -F "This session works at xhigh, but the task saved high" <<< "$output")"
env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" switch --model claude-opus-5-5 --effort xhigh --reason "The developer asked for xhigh" > /dev/null
expect "task.sh switch, which records their answer, ends the wait" test "$(state '.waiting')" = "null" \
  -a "$(state '.session.effort')" = "xhigh"

# Claude Code gives its effort in CLAUDE_EFFORT, which a start without --effort reads. A given --effort wins, an
# effort the family doesn't list is refused before anything is saved, and a shell Claude Code doesn't run isn't read
reset
claude_effort=xhigh
output="$(flow_from claude start --model claude-opus-5-5 --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A start from Claude Code reads its effort from CLAUDE_EFFORT" test "$status" -eq 0 \
  -a "$(state '.session.effort')" = "xhigh" -a -n "$(grep -F "Session: claude-opus-5-5 at xhigh." <<< "$output")"
claude_effort=max
output="$(flow_from claude)"
status=$?
expect "A later turn at another effort, as ultrathink raises one, warns, naming task.sh switch, and goes on" \
  test "$status" -eq 0 -a "$(state '.session.effort')" = "xhigh" \
  -a -n "$(grep -F "This turn runs at max, but the task saved xhigh. When the developer changed the session's effort, record it: task.sh switch" <<< "$output")"
claude_effort=xhigh
reset
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A given --effort wins over CLAUDE_EFFORT" test "$status" -eq 0 -a "$(state '.session.effort')" = "high"
reset
claude_effort=extreme
output="$(flow_from claude start --model claude-opus-5-5 --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A CLAUDE_EFFORT the family doesn't list is refused, with nothing saved" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "claude models have no extreme effort" <<< "$output")"
reset
claude_effort=xhigh
output="$(flow_from other start --model gpt-6.1-sol --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A shell Claude Code doesn't run doesn't read CLAUDE_EFFORT" test "$status" -eq 0 -a "$(state '.session.effort')" = "null"
claude_effort=""

# S3's Medium findings are the session's to fix first, as S8's are, with no wait on the developer, and with their
# acceptance of the risk as the other way
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk schema --reason "A new race goal model" > /dev/null
printf '# Design\nA RaceGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding Medium | jq -c 'del(.route, .inScope) | .id = ""')]"
output="$(flow_from other)"
status=$?
expect "Medium findings at S3 are the session's turn, and record no wait on the developer" test "$status" -eq 0 \
  -a "$(state '.waiting')" = "null" -a "$(state '[.events[] | select(.event == "wait")] | length')" = "0"
says "Review 1 run 1: answered. It accepted design v1, with Medium findings. Its answer:" \
  && says "Next: S3 Independent architecture review · session" \
  && [ "$(grep -c "task.sh back S2" <<< "$output")" = "1" ] \
  && says "Review 1 has findings that need a revision, F1. Revise the design: task.sh back S2 --reason <why>. The developer can decide them instead, rejecting one as wrong or accepting a Medium one's risk: task.sh decide <id> <accept|reject> --reason <the developer's words>. Then run flow.sh again."
expect "The review's line gives its outcome, and only the next step what to do: revising the design first, the developer second" test $? -eq 0
task back S2 --reason "F1 needs the sort on load" > /dev/null
printf '# Design\nA RaceGoal model, sorted on load.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding Medium | jq -c 'del(.route, .inScope) | .id = "F1"')]" \
  '[{"id": "F1", "status": "remains", "note": "It sorts on load, not on save"}]'
output="$(flow_from other)"
status=$?
expect "A revised design is reviewed again, still with no wait" test "$status" -eq 0 \
  -a "$(state '[.events[] | select(.event == "wait")] | length')" = "0"
says "Review 1 run 2: answered. It accepted design v2, with Medium findings."
expect "The recheck says so too" test $? -eq 0
grep -qF "Critical and High send the design back, Medium needs a fix or the developer's decision" "$TMP/calls.log"
expect "The reviewer's prompt says a Medium finding needs a fix or the developer's decision" test $? -eq 0
task wait start --reason "Does the developer accept F1's risk?" > /dev/null
task decide F1 accept --reason "The developer accepts F1's risk" > /dev/null
expect "The developer's decision on the design's finding ends the wait the session recorded before asking" \
  test "$(state '.waiting')" = "null" \
  -a "$(state '[.events[] | select(.event == "wait") | .status] | join(",")')" = "start,end"

# A stop for the developer's answer at a stage that isn't theirs records the wait on them, with the stop's reason, and the
# command that records their answer ends it: S4's approval
output="$(flow_from other)"
status=$?
expect "S4's approval records a wait, with the stop's reason" test "$status" -eq 2 \
  -a -n "$(state '.waiting.reason' | grep -F "The developer approves the model design, for design v2")"
output="$(flow_from other)"
status=$?
expect "Another run at the same stop keeps the one wait" test "$status" -eq 2 \
  -a "$(state '[.events[] | select(.event == "wait" and .status == "start")] | length')" = "2"
task approve schema --reason "The developer approved the RaceGoal model in the chat" > /dev/null
expect "Their approval ends it" test "$(state '.waiting')" = "null"

# A task two days old without a PR is warned of on every run, until its PR is open
reset
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
expect "A task just started isn't" test -z "$(grep -F "has no PR" <<< "$output")"
jq '.created = "2026-01-01T09:00:00Z"' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(flow_from claude)"
status=$?
expect "A task started more than two days ago without a PR is warned of, and the run goes on" test "$status" -eq 0 \
  -a -n "$(grep -F "and has no PR. A PR opens within 2 days of the branch: land what's done behind a flag" <<< "$output")"
jq '.pr = {number: 151, url: "https://github.com/example/summit-ios/pull/151"}' "$REPO/.dev/tasks/chore-race-screen.json" \
  > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(flow_from claude)"
expect "Once it has a PR, it isn't" test -z "$(grep -F "has no PR" <<< "$output")"

# The session's reason for paths beside a schema change's own PR holds when the flow returns to S4 by itself, as
# long as the paths outside it are the same; otherwise S4 is the session's to complete again
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk schema --reason "A race goal's model" > /dev/null
printf '# Design\nA RaceGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
flow_from claude > /dev/null
task approve schema --reason "The developer approved the RaceGoal model" > /dev/null
flow_from claude > /dev/null
mkdir -p "$REPO/ModelKit/Sources/ModelKit"
commit_file ModelKit/Sources/ModelKit/RaceGoal.swift "    @Attribute(.unique) var raceID: UUID"
commit "// the race screen reads the race goal"
task stage S4 completed --shared-pr "The race screen reads the new field" > /dev/null
flow_from claude > /dev/null
commit "// a note for the skill"
output="$(flow_from claude)"
status=$?
expect "Flow's own return to S4 keeps the reason while the paths outside the schema's PR are the same" \
  test "$status" -eq 0 -a "$(state '.stages[3].sharedPR.reason')" = "The race screen reads the new field" \
  -a "$(state '.stages[3].history | length')" = "1" -a "$(state '.stages[5].status')" = "active"
commit_file RaceSplits.swift "// the splits"
output="$(flow_from claude)"
status=$?
expect "A new path outside it leaves S4 to the session, naming the escape" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" -a -n "$(grep -F -- "stage S4 completed --shared-pr <why>" <<< "$output")"

# The start needs the agents' hook of its own session to have stamped its own call. Without a stamp it's the
# developer's, and saves nothing; a stamp of another call doesn't count, and the start takes it either way.
# --no-hook --reason starts it, recorded for the checklist and the reviewer, and a start the hook saw takes no
# --no-hook. A stamp counts only for a start of the session whose hook wrote it
START=(start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")
reset
output="$(hookless=1 flow_from claude "${START[@]}")"
status=$?
expect "A start no agents' hook saw is the developer's, names its absolute path, and saves nothing" test "$status" -eq 2 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "No agents' hook saw this start" <<< "$output")" \
  -a -n "$(grep -E "by its script's absolute path, /.+/Scripts/flow\.sh start …" <<< "$output")" \
  -a -n "$(grep -F -- "--no-hook --reason <what the developer said>" <<< "$output")"
hook_sees "$REPO" ./Scripts/flow.sh start --model claude-opus-5-5 --effort low --no-ticket --context "$TMP/ticket.md"
output="$(hookless=1 flow_from claude "${START[@]}")"
status=$?
expect "A stamp of another call doesn't count, and the start takes it" test "$status" -eq 2 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a ! -e "$REPO/.dev/tasks/hook-stamp.json"
output="$(hookless=1 flow_from claude "${START[@]}" --no-hook --reason "The developer: this CLI has no hooks")"
status=$?
expect "--no-hook --reason starts it, recorded, and the checklist says why" test "$status" -eq 0 \
  -a "$(state '.hook.none')" = "The developer: this CLI has no hooks" \
  -a -n "$(grep -F "Started without the agents' hook seeing it: The developer: this CLI has no hooks" <<< "$output")"
# --coverage says why with a reason of its own, so a start whose --reason is --no-hook's takes none
reset
output="$(hookless=1 flow_from claude "${START[@]}" --no-hook --reason "The developer: this CLI has no hooks" --coverage targeted)"
status=$?
expect "A start with --no-hook takes no --coverage, which would share its reason, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "Say what the recheck covers, and why, on any run before it: flow.sh --coverage <targeted|full> --reason <why>" <<< "$output")"
reset
output="$(flow_from claude "${START[@]}" --no-hook --reason "No hooks here")"
status=$?
expect "A start the hook saw takes no --no-hook" test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "The agents' hook saw this start, so it starts without --no-hook: leave it out" <<< "$output")"
# The hook sees a command that never runs the start, in hook-session-1, and the identical start runs in another
reset
python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
  "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": "false && " + shlex.join(sys.argv[2:])}}))' \
  "$REPO" ./Scripts/flow.sh "${START[@]}" | "$DEV_FLOW_TOOL" pre-tool-use
output="$(HOOK_SESSION=hook-session-2 hookless=1 flow_from claude "${START[@]}")"
status=$?
expect "A stamp a hooked command left without running the start doesn't start another session's" test "$status" -eq 2 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a ! -e "$REPO/.dev/tasks/hook-stamp.json" \
  -a -n "$(grep -F "No agents' hook saw this start" <<< "$output")"
# The hook sees the start, which doesn't run, as when the developer denies its permission prompt, and they run it
# again from a shell that gives no session
hook_sees "$REPO" ./Scripts/flow.sh "${START[@]}"
output="$(HOOK_SESSION="" hookless=1 flow_from claude "${START[@]}")"
status=$?
expect "Nor does a start the developer cancelled, run again from a shell with no session" test "$status" -eq 2 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json"
output="$(flow_from claude "${START[@]}")"
status=$?
expect "The same session's start starts" test "$status" -eq 0 -a -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a "$(state '.hook')" = "null"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All flow tests passed"
else
  echo "$failures flow test(s) failed"
  exit 1
fi
