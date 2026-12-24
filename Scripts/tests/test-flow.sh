#!/bin/bash
# Regression tests for flow.sh: the steps it takes on its own, the reviews it hands to the other family, where
# it stops for the session or the developer, and how it resumes
#
# Usage: ./Scripts/tests/test-flow.sh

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

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout, and a bare
# repository as its origin. The main checkout's .dev/.env is the one every worktree reads
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)" || exit 1
mkdir -p "$MAIN/.dev"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/hike-screen "$TMP/worktree" origin/main || exit 1
REPO="$(cd "$TMP/worktree" && pwd -P)" || exit 1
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
printf '# Ticket\n\nThe hike screen shows the splits.\n' > "$TMP/ticket.md"

# body: the PR template filled in for the candidate, a chore's, with pr-size's count
body() {
  local size
  size="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1 | grep -oE '[0-9]+ / [0-9]+' | head -n 1)"
  printf '## Ticket\n\nNone\n\n## Why\n\nThe hike screen\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines\n\n## How to verify\n\nThe suites.\n' \
    "$size" > "$TMP/template.md"
}

# Fake codex and claude reviewers, which append how they were called to calls.log, so no model runs. The files
# in $TMP/fake hold what they do: the answer, the exit code, and how long to wait first.
cat > "$TMP/bin/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo '{"answer": "OK"}' > "\$2"; shift; done
  exit 0
fi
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
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "--model" ] || model="\$2"; shift; done
  echo "{\"type\": \"result\", \"is_error\": false, \"structured_output\": {\"answer\": \"OK\"}, \"modelUsage\": {\"\$model\": {}}}"
  exit 0
fi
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
# The one word a start asks the reviewer for, which is no review
[ "\$DEV_FLOW_REVIEW_PROMPT" != "Answer with the one word OK." ] || { echo '{"answer": "OK"}' > "\$DEV_FLOW_REVIEW_RESULT"; exit 0; }
echo "== review-gpt" >> "$TMP/calls.log"
cat "$TMP/fake/answer" > "\$DEV_FLOW_REVIEW_RESULT"
exit "\$(cat "$TMP/fake/exit")"
EOF
# A fake gh for publish.sh, so nothing reaches GitHub
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
case "\$*" in
  *--help)
    echo "      --attach file   Attach an image or video file"
    # As long as gh's own help, so a reader that stops at --attach leaves gh writing to a closed pipe
    for i in \$(seq 2000); do echo "      --option-\$i   Another option"; done
    ;;
  "pr view"*"--json state"*) echo OPEN ;;
  "pr view"*) cat "$TMP/fake/body.md" ;;
  "pr create"* | "pr edit"*)
    echo "\$*" >> "$TMP/gh.log"
    echo "https://github.com/example/summit-ios/pull/151"
    ;;
  # A PR marked ready by publish.sh, or with --undo a draft by a return, which ready.log keeps
  "pr ready"*)
    [ ! -e "$TMP/fake/no-draft" ] || { echo "GraphQL: this plan has no draft pull requests" >&2; exit 1; }
    echo "\$*" >> "$TMP/ready.log"
    ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/"*

fake() {
  printf '%s\n' "$2" > "$TMP/fake/$1"
}

# finding <severity> [id] [route]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" --arg route "${3:-implementation}" \
    '{id: $id, severity: $severity, location: "HikeScreen.swift:1", evidence: "The splits re-sort on every render",
      expected: "They sort once", remedy: "Sort them on load", route: $route}'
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
  git -C "$REPO" checkout --quiet -B chore/hike-screen origin/main
  git -C "$REPO" clean --quiet -fd -e Scripts
  # The branch changes a test, so S4's tests gate passes, except where a case takes it out
  mkdir -p "$REPO/SummitTests" && echo "// The hike screen's tests" > "$REPO/SummitTests/HikeScreenTests.swift"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Test the hike screen"
  code_answer "[]"
  fake exit 0
  : > "$TMP/fake/wait"
}

# flow_from <claude|other> <args...>: runs the stand-in's flow.sh from Claude Code (which sets CLAUDECODE) or
# from Codex (which sets CODEX_THREAD_ID), the other family's CLI. A start runs as wt new leaves a worktree, with the
# branch at origin/main's head, and the branch's work is back on it afterwards. CLAUDE_EFFORT is the one a case sets
# in claude_effort, never this session's own
claude_effort=""
flow_from() {
  local shell="$1" branch="" work status
  shift
  if [ "${1:-}" = "start" ]; then
    branch="$(git -C "$REPO" branch --show-current)"
    work="$(git -C "$REPO" rev-parse HEAD)"
    git -C "$REPO" checkout --quiet -B "$branch" origin/main
  fi
  if [ "$shell" = "claude" ]; then
    (cd "$REPO" && env -u CODEX_THREAD_ID -u CLAUDE_EFFORT ${claude_effort:+CLAUDE_EFFORT="$claude_effort"} CLAUDECODE=1 \
      PATH="$TMP/bin:$PATH" ./Scripts/flow.sh "$@" 2>&1)
  else
    (cd "$REPO" && env -u CLAUDECODE -u CLAUDE_EFFORT ${claude_effort:+CLAUDE_EFFORT="$claude_effort"} \
      CODEX_THREAD_ID=thread-test PATH="$TMP/bin:$PATH" ./Scripts/flow.sh "$@" 2>&1)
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
  jq -r "$1" "$REPO/.dev/tasks/chore-hike-screen.json"
}

# commit <line>: commits a change on the ticket's branch
commit() {
  commit_file HikeScreen.swift "$1"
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
says "Session: claude-opus-5-5 at high. Reviewer: gpt-6.1-sol at high, through codex." && says "[>] S1  Requirements and risk assessment" \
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
  && grep -qF "context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
expect "The reviewer runs as GPT-6.1 Sol at high and reads the saved context" test $? -eq 0
says "Open the PR: publish.sh" && ! says "S7 Independent local review · reviewer" && ! says "Handing" \
  && says "Next: PR Open or update the PR · session" && ! says "delegates" && says "[x] S7  Independent local review · reviewer · review 1" \
  && says "[--screenshot <capture id>]... Then run flow.sh again." \
  && grep -qxF "🔄 S7 Independent local review: codex reviews candidate 1 as gpt-6.1-sol at high (review 1, run 1; log .dev/tasks/chore-hike-screen/reviews/1/run-1.log)" <<< "$output"
expect "The review's start is one line, and the first PR is the session's to open" test $? -eq 0
expect "No stage the session owns changed its model or effort" \
  test "$(state '[.stages[] | select(.owner == "session" and .by) | "\(.by.model) \(.by.effort)"] | unique | join(",")')" = "claude-opus-5-5 high"

# A first publish that stopped after starting the PR stage, as on a push the origin refuses, leaves the PR to open
printf '#!/bin/bash\necho "pushes are closed" >&2\nexit 1\n' > "$TMP/origin.git/hooks/pre-receive"
chmod +x "$TMP/origin.git/hooks/pre-receive"
body
output="$(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Hike screen" --body "$TMP/template.md" 2>&1)"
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
(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Hike screen" --body "$TMP/template.md" > /dev/null 2>&1)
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
says "task.sh back S4 --by developer --reason <what they said>" \
  && says "Either marks the PR a draft until publish.sh marks it ready with the next candidate, and is refused when GitHub doesn't take the draft"
expect "S9 says how to record a change the developer asks for, in what they said, and that a return makes the PR a draft" test $? -eq 0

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
# It keeps that pass through the flow's own return to S4 after a late commit
body
output="$(cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh --title "Hike screen" --body "$TMP/template.md" 2>&1)"
status=$?
expect "The update marks the PR ready again" test "$status" -eq 0 -a "$(tail -n 1 "$TMP/ready.log")" = "pr ready 151"
task back S4 --by developer --reason "Shorten the title" > /dev/null
READY="$(cat "$TMP/ready.log")"
commit "// shortened"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
commit "// a late note"
output="$(flow_from claude)"
status=$?
expect "The flow's own return after a late commit keeps the developer's direction" \
  test "$status" -eq 0 -a "$(state '.stages[5].status')" = "active" -a "$(state '.directed.reason')" = "Shorten the title" \
  -a "$(state '[.events[] | select(.event == "back")][-1].by')" = "flow"
expect "The flow's own return asks GitHub for nothing: the task was back, and its PR a draft, already" \
  test "$(cat "$TMP/ready.log")" = "$READY" -a "$(tail -n 1 "$TMP/ready.log")" = "pr ready 151 --undo"
task candidate --no-ui --reason "Only the title changed" > /dev/null
output="$(flow_from claude)"
status=$?
expect "Its candidate passes S7 without the reviewer" test "$status" -eq 0 -a "$(state '.stages[6].status')" = "completed" \
  -a "$(state '.candidates[-1].directed.reason')" = "Shorten the title" -a "$(wc -l < "$TMP/calls.log" | tr -d ' ')" = "$CALLS"

# A GPT session, GPT-6.1 Sol at high, on a schema change: Opus 5.5 reviews the design, whose findings block nothing,
# the session revises the design by them, and S4 waits for the developer's approval of the revision
reset
mkdir -p "$MAIN/.dev/switch/.branches" && cp "$REPO/.dev/config.json" "$MAIN/.dev/config.json"
branch="$(git -C "$REPO" branch --show-current)"
echo off > "$MAIN/.dev/switch/.branches/$(printf %s "$branch" | shasum -a 256 | cut -d' ' -f1)"
output="$(flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A start on a branch DevFlow is off for is refused, naming what the developer types" test "$status" -eq 1 \
  -a -n "$(grep -F "ask the developer to type dev-flow on" <<< "$output")"
rm -rf "$MAIN/.dev/switch" "$MAIN/.dev/config.json"
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk schema --reason "A new hike goal model" > /dev/null
output="$(flow_from other)"
status=$?
expect "A design task stops at S2 for the session to write the design" test "$status" -eq 0 -a "$(state '.stages[1].status')" = "active"
says "task.sh design <file>"
expect "S2 says how to hand the design to its review" test $? -eq 0
printf '# Design\nA HikeGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding High | jq -c 'del(.route) | .id = ""')]"
output="$(flow_from other)"
status=$?
expect "Opus 5.5 at high reviews the recorded design, whose High finding blocks nothing: S3 completes on it" \
  test "$status" -eq 0 -a "$(state '.stages[2].status')" = "completed" -a "$(state '.stages[3].status')" = "pending" \
  -a "$(state '.waiting')" = "null"
grep -qxF "claude-opus-5-5" "$TMP/calls.log" && grep -qxF "high" "$TMP/calls.log" && grep -qxF -- "--session-id" "$TMP/calls.log"
expect "The design review runs on claude as Opus 5.5 at high" test $? -eq 0
says "Revise the design by its review's findings, which block nothing, F1, and record the revision: task.sh design <file>. The developer then approves the version recorded"
expect "S4 is the session's to revise the design by the finding, before the developer approves it" test $? -eq 0
printf '# Design\nA HikeGoal model, sorted on load.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
: > "$TMP/calls.log"
output="$(flow_from other)"
status=$?
expect "No review reads the revision, and S4 waits on the developer's approval of it" \
  test "$status" -eq 2 -a ! -s "$TMP/calls.log" -a "$(state '.stages[3].status')" = "pending"
says "for design v2. Ask the developer, then: task.sh approve schema"
expect "S4 names the approval the developer gives, of the revision" test $? -eq 0
task approve schema --reason "The developer approved the HikeGoal model in the chat" > /dev/null
output="$(flow_from other)"
status=$?
expect "With the developer's approval, S4 is the session's, at its own settings" test "$status" -eq 0 \
  -a "$(state '.stages[3].by.model')" = "gpt-6.1-sol" -a "$(state '.stages[3].by.effort')" = "high"
commit "// the hike goal"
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

# A design review's High finding blocks nothing: S3 completes on it, S4 starts with it open, its step names the
# revision, and no review reads the design again
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk contracts --reason "A new hike goal service" > /dev/null
printf '# Design\nA HikeGoal service.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding High | jq -c 'del(.route) | .id = ""')]"
output="$(flow_from other)"
status=$?
expect "A design review's High finding blocks nothing: S3 completes, and S4 starts with it open" test "$status" -eq 0 \
  -a "$(state '.stages[2].status')" = "completed" -a "$(state '.stages[3].status')" = "active" \
  -a "$(state '.designFindings[0].status')" = "open" -a "$(state '.reviews[0].runs | length')" = "1"
says "Revise the design by its review's findings, which block nothing, F1, and record the revision: task.sh design <file>. Then implement the ticket"
expect "S4's step names the revision first" test $? -eq 0
printf '# Design\nA HikeGoal service, one per hike.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
: > "$TMP/calls.log"
output="$(flow_from other)"
status=$?
expect "Its revision is recorded at S4, and no review reads it" test "$status" -eq 0 -a ! -s "$TMP/calls.log" \
  -a "$(state '.designs | length')" = "2" -a -n "$(grep -F "Implement the ticket" <<< "$output")"

# A fix that changes the design goes back to the session at S2, and waits for the revised design rather than
# handing the one S3 reviewed to review again
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk contracts --reason "A new hike goal service" > /dev/null
printf '# Design\nA HikeGoal service.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
flow_from other > /dev/null
commit "// the hike goal"
task stage S4 completed > /dev/null
flow_from other > /dev/null
task candidate --no-ui --reason "Only the service changed" > /dev/null
code_answer "[$(finding High "" design)]"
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
printf '# Design\nA HikeGoal service, with its contract revised.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[]"
output="$(flow_from other)"
status=$?
expect "The revised design is reviewed, and S4 is the session's again" test "$status" -eq 0 \
  -a "$(state '.stages[2].review.design')" = "2" -a "$(state '.stages[3].status')" = "active"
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

# A visual candidate: flow.sh has its code reviewed on the diff before any capture, stops for the session to take its
# captures once no finding of the code needs action, and has the same review judge them, as no round of fixes
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate > /dev/null
code_answer "[$(finding Medium)]"
output="$(flow_from claude)"
status=$?
expect "A visual candidate's code is reviewed before its captures, its UI/UX pending" test "$status" -eq 0 \
  -a "$(state '.stages[6].review.ui.outcome')" = "pending" -a "$(state '.reviews[0].runs[0].captures')" = "false" \
  -a "$(state '.candidates[0].ui.captures')" = "null"
grep -qF "UI/UX waits for the captures, which the session takes once this review's code findings are answered" "$TMP/calls.log" \
  && says "Fix F1: task.sh back S4"
expect "Its prompt leaves the UI to a later run, and a finding of the code is answered before the captures" test $? -eq 0
task decide F1 accept --reason "The developer accepts F1 for now" > /dev/null
output="$(flow_from claude)"
status=$?
expect "Once no finding of the code needs action, flow.sh stops for the session to take the captures" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "active" -a "$(state '.reviews[0].runs | length')" = "1"
says "Candidate 1's code review is answered: take its captures now" && says "then record them: task.sh captures"
expect "Its step names how to keep and record them" test $? -eq 0
output="$(task captures)"
status=$?
expect "A changed screen with no capture is refused" test "$status" -eq 1 -a -n "$(grep -F "No UI capture shows" <<< "$output")"
printf 'shot' > "$TMP/shot.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "The hike screen" > /dev/null
task captures > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "remains", "note": "As the developer decided"}]'
: > "$TMP/calls.log"
output="$(flow_from claude)"
status=$?
expect "The same review judges the captures, as no round of fixes, and S7 completes" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "completed" -a "$(state '.stages[6].review.ui.outcome')" = "accepted" \
  -a "$(state '.stages[6].review.code.run')" = "1" -a "$(state '.reviews | length')" = "1" \
  -a "$(state '.reviews[0].runs | map(.captures) | join(",")')" = "false,true" \
  -a -n "$(grep -F "Findings, after 0 of 2 rounds of fixes:" <<< "$output")"
grep -qF "the session took the captures of the candidate your last run reviewed" "$TMP/calls.log"
expect "Its prompt is the run on the captures" test $? -eq 0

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
output="$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"
status=0
expect "A fix that changes only files the findings name gets a targeted recheck, without asking" \
  test "$(grep -c "^== codex" "$TMP/calls.log")" = "2" -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted" \
  -a -n "$(grep -F "targeted, since What changed since the last candidate reviewed touches only files the findings name: HikeScreen.swift" <<< "$output")"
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
output="$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"
status=0
expect "A fix that changes files the findings do not name gets a full recheck" \
  test "$(state '.reviews[0].runs[-1].coverage.scope')" = "full" \
  -a -n "$(grep -F "full, since What changed since the last candidate reviewed touches files no finding names: Store.swift" <<< "$output")"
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
KEPT="Next recheck's coverage: targeted, since Only the sort changed (the session's, given to flow.sh at S5)"
expect "The run that keeps it says so, and the checklist shows it" \
  test -n "$(grep -F "The task keeps this coverage until a recheck takes it" <<< "$output")" \
  -a -n "$(task status | grep -F "$KEPT")"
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
HANDOFF="$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"
expect "The retry takes it, once, and its handoff says the session gave it" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs[-1].coverage.scope')" = "targeted" -a "$(state '.givenCoverage')" = "null" \
  -a -n "$(grep -F "Coverage: targeted, since Only the sort changed (the session's, given to flow.sh at S5)" <<< "$HANDOFF")" \
  -a -z "$(task status | grep -F "Next recheck's coverage")"

# A coverage given before the first code review, which takes none, is kept for the recheck after the fix. A reason
# alone says why of nothing, so a run given one is refused, and starts no review
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
flow_from claude --coverage targeted --reason "The fix will touch only the sort" > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
output="$(flow_from claude --reason "Only the store changed")"
status=$?
expect "flow.sh --reason without --coverage is refused, and starts no review" test "$status" -eq 1 \
  -a "$(state '.reviews // [] | length')" = "0" -a "$(state '.stages[6].status')" = "pending" \
  -a -n "$(grep -F -- "--reason says why of --coverage: flow.sh --coverage <targeted|full> --reason <why>" <<< "$output")"
code_answer "[$(finding High)]"
flow_from claude > /dev/null
expect "A coverage given before the first code review is kept, since the first review takes none" \
  test "$(state '.reviews[0].runs[0].coverage')" = "null" -a "$(state '.givenCoverage.scope')" = "targeted"
output="$(task back S4 --reason "Fix F1")"
expect "A return says the task still holds a coverage given earlier, and how to give another" \
  test -n "$(grep -F "Back at S4, fixing F1: its results and every later stage's are invalidated" <<< "$output")" \
  -a -n "$(grep -F "The task still holds a coverage for the next recheck: targeted, since The fix will touch only the sort (the session's, given to flow.sh at S6). Give another when it isn't this fix's: flow.sh --coverage <targeted|full> --reason <why>" <<< "$output")"
commit_file Store.swift "// the sort's store"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
output="$(flow_from claude)"
status=$?
HANDOFF="$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"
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
commit_file SummitTests/HikeScreenTests.swift "// sorted once"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" "[]" '[{"id": "F1", "status": "fixed", "note": "Sorted on load"}]'
output="$(flow_from claude)"
status=$?
SINCE="$REPO/.dev/tasks/chore-hike-screen/reviews/1/since-candidate-1.diff"
expect "A recheck after a merge with origin/main covers only the candidates' own paths, less a test the fix adds" \
  test "$status" -eq 0 -a "$(state '.reviews[0].runs[-1].coverage | "\(.scope) \(.reason)"')" \
  = "targeted What changed since the last candidate reviewed touches only files the findings name: HikeScreen.swift" \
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
# A change of its own in the main checkout refuses no return: working only in the worktree is the block's rule
commit "// another note"
echo "// meant for the worktree" > "$MAIN/Stray.swift"
output="$(flow_from claude)"
expect "A change in the main checkout refuses no return, which keeps S4's reason for no test" test "$?" -eq 0 \
  -a "$(state '.stages[3] | "\(.status) \(.tests.none)"')" = "completed A comment, with no behavior to test"
rm "$MAIN/Stray.swift"
commit_file Store.swift "// a new store"
output="$(flow_from claude)"
status=$?
expect "A new commit with other Swift outside tests leaves S4 to the session, with the reason why" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "The changes touch Swift outside tests (HikeScreen.swift, Store.swift) and no test" <<< "$output")"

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
  && grep -qF "context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-hike-screen/reviews/2/handoff.md"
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
  -a -n "$(grep -F ".dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"

# What only the developer decides stops the flow: a question

reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
to_s6 claude
task candidate --no-ui --reason "Only the store changed" > /dev/null
code_answer "[]" '["Should the splits show in miles?"]'
output="$(flow_from claude)"
status=$?
expect "A reviewer's question blocks S7 and waits on the developer" test "$status" -eq 2 -a "$(state '.stages[6].status')" = "blocked"
says "Should the splits show in miles?" && says "task.sh answer 1 --reason <what they said>"
expect "The question reaches the session to ask the developer, with the command that records their answer" test $? -eq 0
expect "A blocked stage records no wait, since its time counts as waiting on them already" test "$(state '.waiting')" = "null"
task answer 1 --reason "Yes, in miles" > /dev/null
expect "Recording their answer sets the blocked stage active" test "$(state '.stages[6].status')" = "active" \
  -a "$(state '.waiting')" = "null"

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
task switch --model claude-opus-5-5 --effort max --reason "The developer asked for max" > /dev/null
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
  -a -n "$(grep -F "Stopped at S5 Local automated checks: its checks didn't pass, so nothing after it ran" <<< "$output")"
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
mkdir -p "$REPO/TandemKit/Sources/TandemKit"
commit_file TandemKit/Sources/TandemKit/SyncEngine.swift "final class SyncEngine {}"
output="$(flow_from claude)"
status=$?
expect "A commit at S5 that a risk detects goes back to S4, which refuses the risk the classification left out" \
  test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" -a "$(state '.stages[4].status')" = "pending" \
  -a -n "$(grep -F "a change to sync behavior (TandemKit/Sources/TandemKit/SyncEngine.swift), which the classification left out" <<< "$output")"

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
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "One runs at a time" <<< "$output")"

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
expect "and says what ends the wait, their switch or a run with the task's own settings when nothing changed" \
  test -n "$(grep -F "The wait on them is recorded: task.sh switch ends it, and so does a flow.sh run with the task's own settings, or with neither option, when nothing changed" <<< "$output")"
output="$(flow_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "The saved settings run as usual" test "$status" -eq 0
expect "and that run, the answer that nothing changed, ends the wait the settings' stop opened" \
  test "$(state '.waiting')" = "null" -a "$(state '[.events[] | select(.event == "wait")][-1].status')" = "end"
echo "99999" > "$REPO/.dev/tasks/flow.lock"
output="$(flow_from claude)"
status=$?
expect "The lock of a runner that's gone is taken over" test "$status" -eq 0
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket)"
status=$?
expect "A chore's start needs the context the reviewers read" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--context" <<< "$output")"

# The ticket the task works is named at start, ready for an agent and estimated, or a chore says it has none. Its
# estimate is over the size target, as one the developer approved as one PR is
reset
printf -- '---\ndate: 2026-11-03\nstatus: ready-for-agent\nestimate: 380\n---\n\n# Hike splits\n' > "$TMP/hike-splits-01.md"
printf -- '---\nstatus: done\nestimate: 250\n---\n\n# Hike form\n' > "$TMP/hike-form-01.md"
printf -- '---\nstatus: ready-for-agent\n---\n\n# Hike export\n\nNo estimate in its frontmatter.\n' > "$TMP/hike-export-01.md"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --context "$TMP/ticket.md")"
status=$?
expect "A start that names no ticket is refused, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "Name the task's ticket: flow.sh start … --ticket <note's path>, or --no-ticket" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket)"
status=$?
expect "A chore's start without its note is refused, naming flow.sh start's --context" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "flow.sh start … --no-ticket --context <file>" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/hike-splits-01.md" --no-ticket)"
status=$?
expect "A start with a ticket and --no-ticket is refused" test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/hike-form-01.md")"
status=$?
expect "A ticket that isn't ready for an agent is refused, naming its status" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "status is done, not ready-for-agent" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/missing-01.md")"
status=$?
expect "A ticket that isn't a note is refused, saying it needs a note's path" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F -- "--ticket needs a note's path: no note is at $TMP/missing-01.md" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket hike-splits-01)"
status=$?
expect "A ticket given by its note's name is refused, naming the path it was read as" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -E -- "--ticket needs a note's path: no note is at /.+/hike-splits-01$" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/hike-splits-01.md" \
  --context hike-splits-spec)"
status=$?
expect "A context given by its note's name is refused, naming the path it was read as" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -E -- "--context needs a file's path: no file is at /.+/hike-splits-spec$" <<< "$output")"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/hike-splits-01.md")"
status=$?
expect "A ticket ready for an agent, with its estimate, is recorded, and every review gets it" test "$status" -eq 0 \
  -a "$(state '.ticket')" = "$TMP/hike-splits-01.md" -a "$(state '.context | join(" ")')" = "$TMP/hike-splits-01.md"
output="$(flow_from claude --ticket "$TMP/hike-form-01.md")"
status=$?
expect "A later run can't change the ticket" test "$status" -eq 1 -a "$(state '.ticket')" = "$TMP/hike-splits-01.md" \
  -a -n "$(grep -F "go with flow.sh start only" <<< "$output")"
reset
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
expect "A chore with no ticket records none" test "$(state '.ticket')" = ""
expect "and has no note to check" test "$(state '.ticketSha')" = "null"
reset
output="$(flow_from claude start --model claude-opus-5-5 --effort high --ticket "$TMP/hike-export-01.md")"
status=$?
expect "A ticket whose frontmatter gives no estimate starts, as the size is the PR's to check" test "$status" -eq 0 \
  -a "$(state '.ticket')" = "$TMP/hike-export-01.md"

# The ticket's note, less its Comments, is the task's scope: the start takes it, and a classification or a return
# takes a change of it, with its diff, for the reviews. No run stops on a change
reset
NOTE="$TMP/hike-pace-01.md"
# pace_note <criterion> [<estimate>] [<comment>]: the ticket's note
pace_note() {
  printf -- '---\nstatus: ready-for-agent\nestimate: %s\n---\n\n# Hike pace\n\n## Acceptance criteria\n\n- [ ] %s\n\n## Comments\n%s' \
    "${2:-200}" "$1" "${3:-}" > "$NOTE"
}
pace_note "The splits show the pace"
flow_from claude start --model claude-opus-5-5 --effort high --ticket "$NOTE" > /dev/null
TASK_DIR="$REPO/.dev/tasks/chore-hike-screen"
COPY="$TASK_DIR/ticket-scope/$(state '.ticketSha' | cut -c1-16).md"
expect "The start records the note's scope, less its Comments, and keeps a copy" test "$(state '.ticketSha')" != "null" \
  -a -n "$(grep -F "The splits show the pace" "$COPY")" -a -z "$(grep -F "Comments" "$COPY")"
pace_note "The splits show the pace and the gap" 200 $'\n### 2026-11-12 — Progress\n\nThe session wrote here.\n'
output="$(flow_from claude)"
status=$?
expect "A change of its text stops no run: S1 waits on the session's classification" test "$status" -eq 0 \
  -a -z "$(grep -F "note changed" <<< "$output")" -a "$(state '.stages[0].status')" = "active"
task classify routine --reason "A fix on an established pattern" > /dev/null
output="$(flow_from claude)"
status=$?
expect "The classification takes the change, with its diff, and the run goes on" test "$status" -eq 0 \
  -a "$(state '.events[] | select(.event == "ticket") | "\(.by) \(.diff)"')" = "classify $TASK_DIR/ticket-changes/1.diff" \
  -a "$(state '.stages[3].status')" = "active"
KEPT="$TASK_DIR/ticket-scope/$(state '.ticketSha' | cut -c1-16).note.md"
expect "and the note as taken is kept whole under its revision, its Comments included, for a review to read once it's gone" \
  test -n "$(grep -F "The splits show the pace and the gap" "$KEPT")" -a -n "$(grep -F "The session wrote here." "$KEPT")"
output="$(task ticket)"
status=$?
expect "task.sh ticket takes only a moved note's path" test "$status" -eq 1 \
  -a -n "$(grep -F "Point the task at its ticket's note, moved or renamed in the vault: task.sh ticket --path <note>" <<< "$output")"
commit "// the splits"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
flow_from claude > /dev/null
expect "The first review reads the change the classification took, with its diff" test "$(state '.stages[7].status')" = "completed" \
  -a -n "$(grep -F "The ticket's note changed at S1, taken by classify: A fix on an established pattern. Its diff: .dev/tasks/chore-hike-screen/ticket-changes/1.diff" "$(state '.reviews[-1].runs[-1].handoff')")"
# The note gone from its path, a review reads the revision the task recorded, whole, and says so
mv "$NOTE" "$NOTE.away"
task back S7 --reason "Have the candidate read again" > /dev/null
output="$(flow_from claude)"
READ="$(dirname "$(state '.reviews[-1].runs[-1].handoff')")/context/$(copy_of "$NOTE")"
expect "A review whose ticket note is gone reads the revision the task recorded, its Comments included" \
  test -n "$(grep -F "The splits show the pace and the gap" "$READ")" -a -n "$(grep -F "The session wrote here." "$READ")" \
  -a -n "$(grep -F "The task's context $NOTE is gone, so the review reads the copy the task kept" <<< "$output")"
# A note moved in the vault: task.sh ticket --path points the task at it
mv "$NOTE.away" "$TMP/hike-pace-done.md"
output="$(task ticket --path "$TMP/nowhere.md")"
status=$?
expect "task.sh ticket --path refuses a path with no note" test "$status" -eq 1 \
  -a -n "$(grep -F "No note is at $TMP/nowhere.md" <<< "$output")" -a "$(state '.ticket')" = "$NOTE"
sha="$(state '.ticketSha')"
output="$(task ticket --path "$TMP/hike-pace-done.md")"
status=$?
expect "task.sh ticket --path points the task and its reviews at the moved note, recording the move" \
  test "$status" -eq 0 -a "$(state '.ticket')" = "$TMP/hike-pace-done.md" \
  -a "$(state '.context | join(" ")')" = "$TMP/hike-pace-done.md" -a "$(state '.ticketSha')" = "$sha" \
  -a "$(state '.events[-1] | "\(.event) \(.from) \(.to)"')" = "ticket-move $NOTE $TMP/hike-pace-done.md"
task back S4 --reason "Another fix" > /dev/null
commit "// the pace"
task stage S4 completed > /dev/null
flow_from claude > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
output="$(flow_from claude)"
status=$?
expect "The next review reads the note at its new path, and its handoff shows the move" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "completed" \
  -a -n "$(grep -F "The ticket's note moved from $NOTE to $TMP/hike-pace-done.md, as the session recorded" "$(state '.reviews[-1].runs[-1].handoff')")"
output="$(task run-review)"
expect "and the run's review lists the move and the change taken" \
  test -n "$(grep -F "The ticket's note moved from $NOTE to $TMP/hike-pace-done.md" <<< "$output")" \
  -a -n "$(grep -F "The ticket's note changed, taken at S1 by classify: A fix on an established pattern" <<< "$output")"
NOTE="$TMP/hike-pace-done.md"

# The --context files a run is given are kept, with a copy of each, though the run stops on the settings
printf '# Decision\n\nThe gap is in seconds.\n' > "$TMP/decision.md"
output="$(flow_from claude --context "$TMP/decision.md")"
expect "A run keeps its --context, with the task's copy" test $? -eq 0 \
  -a "$(state '[.context[] | select(. == "'"$TMP/decision.md"'")] | length')" = "1" \
  -a -f "$REPO/.dev/tasks/chore-hike-screen/context/$(copy_of "$TMP/decision.md")"
cp "$TMP/decision.md" "$TMP/decision-2.md"
output="$(flow_from claude --model claude-opus-4-1 --context "$TMP/decision-2.md")"
expect "and so does one that stops on the session's settings" test $? -eq 2 \
  -a "$(state '[.context[] | select(. == "'"$TMP/decision-2.md"'")] | length')" = "1"

# At S7's round cap, S7 stays active, and flow.sh stops for the developer's decision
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
cap="F1 still needs action after 2 rounds of fixes, the most without the developer. Ask the developer, and record what they decide: another round, which a fix takes"
expect "At S7's round cap, S7 stays active, and flow.sh stops for the developer's decision" test "$status" -eq 2 \
  -a "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "Next: S7 Independent local review · developer" <<< "$output")" -a -n "$(grep -F "$cap" <<< "$output")"
# Setting S7 active has no block to lift, so the next stop is still the developer's
task stage S7 active > /dev/null
output="$(flow_from claude)"
status=$?
expect "and task.sh stage S7 active lifts nothing: the next run stops for them again" test "$status" -eq 2 \
  -a -n "$(grep -F "$cap" <<< "$output")"

# A ticket's task starts only in its own worktree: merged.sh records its merge there, which the main checkout has none of
reset
mkdir -p "$MAIN/Scripts" && cp "$REPO/Scripts/"* "$MAIN/Scripts/" && cp "$REPO/.dev/config.json" "$MAIN/.dev/"
git -C "$MAIN" checkout --quiet -b chore/in-main
output="$(cd "$MAIN" && env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 \
  PATH="$TMP/bin:$PATH" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A ticket's start in the main checkout is refused, naming wt.sh new" test "$status" -eq 1 \
  -a ! -e "$MAIN/.dev/tasks/chore-in-main.json" \
  -a -n "$(grep -F "This is the main checkout, where a ticket's merge can't be recorded" <<< "$output")" \
  -a -n "$(grep -F "Make it with ./Scripts/wt.sh new <type>/<slug>" <<< "$output")"
git -C "$MAIN" checkout --quiet main
git -C "$MAIN" branch --quiet -D chore/in-main
rm -rf "$MAIN/Scripts" "$MAIN/.dev/config.json" "$MAIN/.dev/tasks"

# A ticket's merge runs the after-merge step on the config its task keeps, once its worktree can take no fix: a config
# that neither gives nor skips it, in a checkout with no Scripts/after-merge.sh, is refused at the start
reset
cp "$REPO/.dev/config.json" "$TMP/config-with-step.json"
jq 'del(.steps["after-merge"])' "$TMP/config-with-step.json" > "$REPO/.dev/config.json"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A ticket's start names a missing after-merge step, and starts no task" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F 'This project has no after-merge step. Give steps.after-merge in .dev/config.json, its command or {"skip": "<why>"}, or an executable Scripts/after-merge.sh' <<< "$output")"
printf '#!/bin/bash\n' > "$REPO/Scripts/after-merge.sh" && chmod +x "$REPO/Scripts/after-merge.sh"
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "and with the convention script, the task starts" test "$status" -eq 0 -a -e "$REPO/.dev/tasks/chore-hike-screen.json"
rm "$REPO/Scripts/after-merge.sh"
cp "$TMP/config-with-step.json" "$REPO/.dev/config.json"

# A session with no way to read its effort starts without one, and a later run records the one it read. Another
# effort stops for the developer, recording its wait
reset
output="$(flow_from claude start --model claude-opus-5-5 --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A task starts without an effort" test "$status" -eq 0 -a "$(state '.session.effort')" = "null" \
  -a -n "$(grep -F "Session: claude-opus-5-5, effort unknown." <<< "$output")"
output="$(flow_from claude --effort high)"
status=$?
expect "A later run records the effort the session read" test "$status" -eq 0 -a "$(state '.session.effort')" = "high" \
  -a "$(state '.events[-1] | "\(.event) \(.reason)"')" = "switch The session read its effort"
output="$(flow_from claude --effort xhigh)"
status=$?
expect "Another effort than the saved one waits on the developer" test "$status" -eq 2 \
  -a -n "$(grep -F "Only the developer changes the effort" <<< "$output")"
expect "It records the wait, with its message as the reason, as flow.sh's other stops for the developer do" \
  test "$status" -eq 2 -a "$(state '.waiting.reason')" = "This session works at xhigh, but the task saved high. Only the developer changes the effort. Ask them, then: task.sh switch --model <id> --effort <level> --reason <what the developer asked>"
flow_from claude > /dev/null
expect "A run with neither option ends the wait the settings' stop opened" test "$(state '.waiting')" = "null" \
  -a "$(state '[.events[] | select(.event == "wait")][-1].status')" = "end"
flow_from claude --effort xhigh > /dev/null
task switch --model claude-opus-5-5 --effort xhigh --reason "The developer asked for xhigh" > /dev/null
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
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "claude models have no extreme effort" <<< "$output")"
reset
claude_effort=xhigh
output="$(flow_from other start --model gpt-6.1-sol --no-ticket --context "$TMP/ticket.md")"
status=$?
expect "A shell Claude Code doesn't run doesn't read CLAUDE_EFFORT" test "$status" -eq 0 -a "$(state '.session.effort')" = "null"
claude_effort=""

# The design review's Medium findings are the session's to revise the design by, with no wait on the developer: S3
# completes on them, and S4's step names the revision before the developer's approval of it
reset
flow_from other start --model gpt-6.1-sol --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify design --risk schema --reason "A new hike goal model" > /dev/null
printf '# Design\nA HikeGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
design_answer "[$(finding Medium | jq -c 'del(.route) | .id = ""')]"
output="$(flow_from other)"
status=$?
expect "The design review's Medium finding is the session's turn, and records no wait on the developer" test "$status" -eq 0 \
  -a "$(state '.waiting')" = "null" -a "$(state '[.events[] | select(.event == "wait")] | length')" = "0" \
  -a "$(state '.stages[2].status')" = "completed"
says "Review 1 run 1: answered. It reviewed design v1, with findings the session revises the design by, F1, which block nothing. Its answer:" \
  && says "Next: S4 Implementation and tests · session" \
  && says "Revise the design by its review's findings, which block nothing, F1, and record the revision: task.sh design <file>. The developer then approves the version recorded: The developer approves the model design. Then run flow.sh again."
expect "The review's line gives its outcome, and only the next step what to do: revising the design first, the developer second" test $? -eq 0
grep -qF "None blocks the design: the session revises it by your Critical, High and Medium findings before it builds it" "$TMP/calls.log"
expect "The reviewer's prompt says its findings block nothing, and the session revises the design by them" test $? -eq 0
printf '# Design\nA HikeGoal model, sorted on load.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null

# A stop for the developer's answer at a stage that isn't theirs records the wait on them, with the stop's reason, and the
# command that records their answer ends it: S4's approval
output="$(flow_from other)"
status=$?
expect "S4's approval records a wait, with the stop's reason" test "$status" -eq 2 \
  -a -n "$(state '.waiting.reason' | grep -F "The developer approves the model design, for design v2")"
output="$(flow_from other)"
status=$?
expect "Another run at the same stop keeps the one wait" test "$status" -eq 2 \
  -a "$(state '[.events[] | select(.event == "wait" and .status == "start")] | length')" = "1"
task approve schema --reason "The developer approved the HikeGoal model in the chat" > /dev/null
expect "Their approval ends it" test "$(state '.waiting')" = "null"
output="$(task timings)"
expect "The timings count the wait flow.sh recorded at its stop as waiting on the developer" \
  test -n "$(grep -F "  Waiting on the developer's answer in the chat · " <<< "$output")"

# A task two days old without a PR is warned of on every run, until its PR is open
reset
output="$(flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md")"
expect "A task just started isn't" test -z "$(grep -F "has no PR" <<< "$output")"
jq '.created = "2026-01-01T09:00:00Z"' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(flow_from claude)"
status=$?
expect "A task started more than two days ago without a PR is warned of, and the run goes on" test "$status" -eq 0 \
  -a -n "$(grep -F "and has no PR. A PR opens within 2 days of the branch: land what's done behind a flag" <<< "$output")"
jq '.pr = {number: 151, url: "https://github.com/example/summit-ios/pull/151"}' "$REPO/.dev/tasks/chore-hike-screen.json" \
  > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(flow_from claude)"
expect "Once it has a PR, it isn't" test -z "$(grep -F "has no PR" <<< "$output")"

# The reasons the flow's own return carries are read against the base its fetch brings, as S4's completion reads the
# changes. An upstream test the branch already merged, which a stale origin/main still showed as the branch's own,
# covers nothing once the fetch moves the base: the reason for no test isn't carried to a source it never named.
# Last, since it moves origin/main
reset
git -C "$REPO" reset --quiet --hard origin/main
flow_from claude start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
flow_from claude > /dev/null
commit "// the splits"
task stage S4 completed --no-tests --reason "A comment, with no behavior to test" > /dev/null
flow_from claude > /dev/null
STALE="$(git -C "$REPO" rev-parse origin/main)"
mkdir -p "$MAIN/SummitTests" && echo "// upstream's test" > "$MAIN/SummitTests/UpstreamTests.swift"
git -C "$MAIN" add SummitTests
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Upstream's test"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$REPO" update-ref refs/remotes/origin/main "$STALE"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-edit "$(git -C "$MAIN" rev-parse HEAD)"
commit_file Store.swift "// a new store"
output="$(flow_from claude)"
status=$?
expect "A reason for no test isn't carried to a source the fetched base shows untested" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "The changes touch Swift outside tests (HikeScreen.swift, Store.swift) and no test" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All flow tests passed"
else
  echo "$failures flow test(s) failed"
  exit 1
fi
