#!/bin/bash
# Regression tests for review.sh: who reviews a task, with what settings and context, and how a run ends
#
# Usage: ./Scripts/tests/test-review.sh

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
# Never the family's CLI that runs this suite: a case that runs as Codex's shell sets its own thread
unset CODEX_THREAD_ID
# The config folders a review takes from the shell, which the session running this suite may set for its own CLIs:
# a case that needs one sets its own
unset CLAUDE_CONFIG_DIR CODEX_HOME

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout. Like a project,
# it ignores .dev/tasks/ and .dev/.env, which the main checkout keeps for every worktree.
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)" || exit 1
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/flow.sh" "$SCRIPTS/review.sh" "$SCRIPTS/task.sh" "$SCRIPTS/evidence.sh" \
  "$MAIN/Scripts/"
# Checks that pass at once, instead of the project's build and tests
mkdir -p "$MAIN/.dev"
jq '.steps.check |= map(.command = "true")' "$SCRIPTS/tests/config.json" > "$MAIN/.dev/config.json"
printf '.dev/tasks/\n.dev/.env\n' > "$MAIN/.gitignore"
echo "struct HikeScreen {}" > "$MAIN/HikeScreen.swift"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Start"
BASE="$(git -C "$MAIN" rev-parse HEAD)"
# Its origin, a bare repository whose main is that first commit, which the candidate fetches and merges with
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/hike-screen "$TMP/worktree" origin/main || exit 1
REPO="$(cd "$TMP/worktree" && pwd -P)" || exit 1
echo "struct HikeSplits {}" > "$REPO/HikeSplits.swift"
mkdir -p "$REPO/SummitTests" && echo "// The splits' tests" > "$REPO/SummitTests/HikeSplitsTests.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Add the splits"
CANDIDATE="$(git -C "$REPO" rev-parse HEAD)"
printf '# Spec\n' > "$TMP/spec.md"
printf '# Ticket\n' > "$TMP/ticket.md"

# Fake codex and claude that record how they were called, so no model runs. The files in $TMP/fake hold
# what they do: the answer, the exit code, a file to edit, how long to wait, and for claude whether it
# reports an error, which model it ran on, and which tools it was refused. Each one writes what of the session's
# environment reached it, SEEN, to listing.env for Codex's MCP listing and to review.env for the review's run.
SEEN='CLAUDECODE=${CLAUDECODE:-unset} CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR:-unset} CODEX_HOME=${CODEX_HOME:-unset} HTTPS_PROXY=${HTTPS_PROXY:-unset}'
mkdir -p "$TMP/bin" "$TMP/fake"
cat > "$TMP/bin/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo '{"answer": "OK"}' > "\$2"; shift; done
  exit 0
fi
# The MCP listing, with the plugins off: one server a config file defines, and one already disabled; a warning
# on stderr beside the JSON, as a PATH alias draws, must not stop it
if [[ " \$* " == *" mcp list "* ]]; then
  echo "$SEEN" > "$TMP/listing.env"
  # A listing the test fails or garbles, and one that names the server of the config CODEX_HOME holds when it reaches
  # the listing, disabled once the override is given
  if [ "\$(cat "$TMP/fake/listing")" = "fail" ]; then echo "listing failed" >&2; exit 1; fi
  # A listing that hangs in a child it didn't exec, which holds the listing's output open
  if [ "\$(cat "$TMP/fake/listing")" = "hang" ]; then sleep 30; exit 0; fi
  if [ "\$(cat "$TMP/fake/listing")" = "warn" ]; then echo "warning: a PATH alias shadows codex" >&2
  elif [ -s "$TMP/fake/listing" ]; then cat "$TMP/fake/listing"; exit 0; fi
  if [ -n "\${CODEX_HOME:-}" ]; then
    if grep -q -- "mcp_servers.owner.enabled=false" <<< "\$*"; then echo '[{"name": "owner", "enabled": false}]'
    else echo '[{"name": "owner", "enabled": true}]'; fi
    exit 0
  fi
  if grep -q -- "mcp_servers.xcode.enabled=false" <<< "\$*"; then echo '[{"name": "xcode", "enabled": false}, {"name": "off", "enabled": false}]'
  else echo '[{"name": "xcode", "enabled": true}, {"name": "off", "enabled": false}]'; fi
  exit 0
fi
echo "$SEEN" > "$TMP/review.env"
{ echo "codex | dir=\$(pwd -P) | CLAUDECODE=\${CLAUDECODE:-unset}"; printf '%s\n' "\$@"; } > "$TMP/calls.log"
while [ "\$#" -gt 0 ]; do
  [ "\$1" = "-o" ] && answer_file="\$2"
  shift
done
echo '{"type":"thread.started","thread_id":"thread-7"}'
[ -s "$TMP/fake/events" ] && cat "$TMP/fake/events"
echo "codex progress" >&2
[ -s "$TMP/fake/during" ] && bash "$TMP/fake/during"
[ -s "$TMP/fake/edit" ] && echo "// edited" >> "$REPO/\$(cat "$TMP/fake/edit")"
[ -s "$TMP/fake/delay" ] && sleep "\$(cat "$TMP/fake/delay")"
[ -s "$TMP/fake/wait" ] && exec sleep "\$(cat "$TMP/fake/wait")"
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
echo "$SEEN" > "$TMP/review.env"
{ echo "claude | dir=\$(pwd -P) | CLAUDECODE=\${CLAUDECODE:-unset}"; printf '%s\n' "\$@"; } > "$TMP/calls.log"
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --model) model="\$2" ;;
    --session-id | --resume) session="\$2" ;;
  esac
  shift
done
echo "claude progress" >&2
[ -s "$TMP/fake/during" ] && bash "$TMP/fake/during"
[ -s "$TMP/fake/edit" ] && echo "// edited" >> "$REPO/\$(cat "$TMP/fake/edit")"
[ -s "$TMP/fake/delay" ] && sleep "\$(cat "$TMP/fake/delay")"
[ -s "$TMP/fake/wait" ] && exec sleep "\$(cat "$TMP/fake/wait")"
served="\$(cat "$TMP/fake/served")"
/usr/bin/jq -n --rawfile answer "$TMP/fake/answer" --arg session "\$session" --arg model "\${served:-\$model}" \
  --argjson error "\$(cat "$TMP/fake/error")" --argjson denied "\$(cat "$TMP/fake/denied")" \
  --argjson reached "\$(cat "$TMP/fake/reached")" \
  '{type: "result", is_error: \$error, result: \$answer, structured_output: (\$answer | fromjson? // null),
    session_id: \$session, modelUsage: (if \$reached then {(\$model): {}} else {} end),
    permission_denials: [\$denied[] | {tool_name: .}]}'
exit "\$(cat "$TMP/fake/exit")"
EOF
# A project's review script, a third family's: it logs what it got, answers in the result file, and names the
# session $TMP/fake/session holds, if any
cat > "$TMP/bin/review-other" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
[ "\$DEV_FLOW_REVIEW_PROMPT" != "Answer with the one word OK." ] || { echo '{"answer": "OK"}' > "\$DEV_FLOW_REVIEW_RESULT"; exit 0; }
{ echo "review-other | dir=\$(pwd -P) | CLAUDECODE=\${CLAUDECODE:-unset} | args=\$*"
  echo "model=\$DEV_FLOW_REVIEW_MODEL effort=\$DEV_FLOW_REVIEW_EFFORT session=\$DEV_FLOW_REVIEW_SESSION"
  echo "schema=\$(basename "\$DEV_FLOW_REVIEW_SCHEMA") result=\$(basename "\$DEV_FLOW_REVIEW_RESULT")"
  printf '%s\n' "\$DEV_FLOW_REVIEW_PROMPT" | head -1; } > "$TMP/calls.log"
[ -s "$TMP/fake/edit" ] && echo "// edited" >> "$REPO/\$(cat "$TMP/fake/edit")"
cat "$TMP/fake/answer" > "\$DEV_FLOW_REVIEW_RESULT"
[ -s "$TMP/fake/session" ] && echo "session: \$(cat "$TMP/fake/session")"
exit "\$(cat "$TMP/fake/exit")"
EOF
chmod +x "$TMP/bin/"*

fake() {
  printf '%s\n' "$2" > "$TMP/fake/$1"
}

# finding <severity> [evidence] [id]: one finding of a review result, as an architecture review gives it, new unless it
# has an id
finding() {
  echo "{\"id\": \"${3:-}\", \"severity\": \"$1\", \"location\": \"HikeScreen.swift:1\",
    \"evidence\": \"${2:-The struct is empty}\", \"expected\": \"The screen shows the hike\", \"remedy\": \"Add its body\"}"
}

# code_finding <severity> [evidence] [id]: one finding of a code review result, new unless it has an id
code_finding() {
  finding "$1" "${2:-}" | jq -c --arg id "${3:-}" '. + {id: $id, route: "implementation"}'
}

# code_result <code findings> [UI/UX findings] [questions] [earlier]: the code review result the reviewers answer with
code_result() {
  fake answer "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The code\", \"findings\": $1},
    \"ui\": {\"summary\": \"The UI\", \"findings\": ${2:-[]}}, \"earlier\": ${4:-[]}, \"questions\": ${3:-[]}}"
}

# reset <model> <effort>: no saved task but one started by a session with these settings, from its family's
# shell, and on the branch as wt new left it, at origin/main's head, with the
# branch's work back on it afterwards, a clean worktree, and reviewers that answer a code review with one Low finding
reset() {
  rm -rf "$REPO/.dev/tasks" "$MAIN/.dev/.env" "$TMP/calls.log" "$TMP/listing.env" "$TMP/review.env"
  git -C "$REPO" checkout --quiet -- .
  git -C "$REPO" clean --quiet -fd
  code_result "[$(code_finding Low)]"
  fake exit 0
  : > "$TMP/fake/events"
  : > "$TMP/fake/during"
  : > "$TMP/fake/edit"
  : > "$TMP/fake/wait"
  : > "$TMP/fake/delay"
  : > "$TMP/fake/listing"
  : > "$TMP/fake/session"
  fake error false
  fake reached true
  : > "$TMP/fake/served"
  fake denied "[]"
  if [ -n "${1:-}" ]; then
    local work
    work="$(git -C "$REPO" rev-parse HEAD)"
    git -C "$REPO" checkout --quiet -B chore/hike-screen origin/main
    local start=("$REPO/Scripts/flow.sh" start --model "$1" --effort "$2" --no-ticket --context "$TMP/ticket.md")
    if [[ "$1" == claude-* ]]; then
      env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 PATH="$TMP/bin:$PATH" "${start[@]}" > /dev/null
    else
      env -u CLAUDECODE -u CLAUDE_EFFORT CODEX_THREAD_ID=thread-test PATH="$TMP/bin:$PATH" "${start[@]}" > /dev/null
    fi
    git -C "$REPO" checkout --quiet -B chore/hike-screen "$work"
  fi
}

# review_from <claude|other> <args...>: runs the stand-in's review.sh from Claude Code (which sets
# CLAUDECODE) or from a shell no family's CLI runs
review_from() {
  local shell="$1"
  shift
  if [ "$shell" = "claude" ]; then
    env -u CODEX_THREAD_ID CLAUDECODE=1 PATH="$TMP/bin:$PATH" "$REPO/Scripts/review.sh" "$@" 2>&1
  else
    env -u CLAUDECODE -u CODEX_THREAD_ID PATH="$TMP/bin:$PATH" "$REPO/Scripts/review.sh" "$@" 2>&1
  fi
}

# reviewed_as <family> <model> [reason]: the started task's reviewer made this one, as a config naming it and the
# command .dev/.env gives its family would have saved it: a third family's reviewing through review-other, the
# stand-in for a project's script, or claude's reviewing its own family's work with the config's reason
reviewed_as() {
  jq --arg family "$1" --arg model "$2" --arg reason "${3:-}" --arg command "$TMP/bin/review-other --profile \"work account\"" '
    .config.families.other = {modelPrefix: "other-", efforts: ["high"], reviewer: {model: "claude-opus-5-5", effort: "high"}}
    | .config.families.claude.reviewer = ({model: $model, effort: "high"} + (if $reason == "" then {} else {reason: $reason} end))
    | .reviewer = ({family: $family, model: $model, effort: "high"} + (if $reason == "" then {} else {reason: $reason} end))
    | .reviewCommand = (if $family == "other" then $command else "claude" end)' \
    "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
}

state() {
  jq -r "$1" "$REPO/.dev/tasks/chore-hike-screen.json"
}

task() {
  "$REPO/Scripts/task.sh" "$@" 2>&1
}

# at_s7 [image]: the routine task's commit checked and recorded as its candidate, and S7 active. With an
# image, the candidate changes what a screen shows, and the image is its capture, recorded on it before any review,
# so its first run judges the code and the captures at once
at_s7() {
  task classify routine --reason "A fix on an established pattern" > /dev/null
  for stage in S4 S5; do
    task stage "$stage" active > /dev/null
    [ "$stage" = "S5" ] && task check > /dev/null
    task stage "$stage" completed > /dev/null
  done
  task stage S6 active > /dev/null
  if [ -n "${1:-}" ]; then
    "$REPO/Scripts/evidence.sh" add simulator "$1" --caption "The hike screen" > /dev/null
    task candidate > /dev/null
    task stage S7 active > /dev/null
    task captures > /dev/null
  else
    task candidate --no-ui --reason "Only the store changed" > /dev/null
    task stage S7 active > /dev/null
  fi
}

# at_s3: the task classified as a schema change, its design recorded, and S3 active
at_s3() {
  task classify design --risk schema --reason "A new hike goal model" > /dev/null
  printf '# Design\nA HikeGoal model.\n' > "$TMP/design.md"
  task design "$TMP/design.md" > /dev/null
  task stage S2 completed > /dev/null
  task stage S3 active > /dev/null
}

# verdict <findings> [questions] [earlier]: the architecture result the reviewers answer with
verdict() {
  fake answer "{\"summary\": \"The design\", \"findings\": $1, \"earlier\": ${3:-[]}, \"questions\": ${2:-[]}}"
}

calls() {
  cat "$TMP/calls.log" 2> /dev/null
}

# called <line>: the fake reviewer got this exact argument, or this first line
called() {
  grep -qxF -- "$1" "$TMP/calls.log" 2> /dev/null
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
$(calls)"
  fi
}

# An Opus 5.5 High session: GPT-6.1 Sol reviews at high, through codex, read-only, in this worktree and a
# fresh environment, with nothing of the session's settings
reset claude-opus-5-5 high
at_s7
output="$(review_from claude code --context "$TMP/spec.md" --context "$TMP/ticket.md")"
status=$?
expect "A Claude session's review goes to GPT-6.1 Sol High through codex" test "$status" -eq 0 \
  -a -n "$(tail -n 1 <<< "$output" | grep -F "Its answer: .dev/tasks/chore-hike-screen/reviews/1/run-1.md" | grep -vF "run-1.log")" \
  -a "$(head -1 "$TMP/calls.log")" = "codex | dir=$REPO | CLAUDECODE=unset" \
  -a "$(sed -n 2p "$TMP/calls.log")" = "exec"
[ "$(grep -A1 -xF -- "-m" "$TMP/calls.log" | tail -1)" = "gpt-6.1-sol" ] && called 'model_reasoning_effort="high"' && called 'sandbox_mode="read-only"' && called "--json" \
  && called '--disable' && called 'plugins' && called 'features.hooks=false' && called 'mcp_servers.xcode.enabled=false' && ! called 'mcp_servers.off.enabled=false' \
  && ! grep -qE "claude-opus|xhigh|danger" "$TMP/calls.log"
expect "Codex gets GPT-6.1 Sol at high, read-only, without Xcode or the agents' hook, with none of the session's settings" test $? -eq 0
# A project with neither Docs/vision.md nor the ux-design skill: AGENTS.md's Vision, once, and with no UI, no
# guidelines or earlier findings, only the branches that apply
grep -qF "acceptance criteria in the context and the project's vision in the Vision or Principles section of AGENTS.md." "$TMP/calls.log" \
  && [ "$(grep -oF "the project's vision" "$TMP/calls.log" | wc -l | tr -d ' ')" = "1" ] \
  && grep -qF "UI/UX doesn't apply: leave ui's findings empty, check the session's reasons the handoff gives against the changes, and report as a code finding one that doesn't hold." "$TMP/calls.log" \
  && grep -qF -- "- its id: empty, since the handoff lists no earlier finding;" "$TMP/calls.log" \
  && grep -qxF "Leave earlier empty." "$TMP/calls.log" \
  && grep -qF "(a module boundary, stored data, or a shared contract)" "$TMP/calls.log" \
  && ! grep -qE "Docs/vision.md|Kit boundaries|design guidelines|UI/UX applies|when that one remains" "$TMP/calls.log"
expect "The code review names AGENTS.md's vision once, and only the branches that apply" test $? -eq 0
expect "It rates severity by who meets the finding" grep -qF "Rate each finding's severity by who meets it: Critical for data loss, security, or a broken build or flow; High for a defect an ordinary use of the change hits, or the ticket's main outcome unmet; Medium for one off the main path, or with a way around it; Low for a wrong message, a doc, or polish." "$TMP/calls.log"
expect "Its start is one line, naming the stage, the reviewer, the candidate and the log" \
  test "$(grep -c "^🔄" <<< "$output")" = "1" \
  -a -n "$(grep -xF "🔄 S7 Independent local review: codex reviews candidate 1 as gpt-6.1-sol at high (review 1, run 1; log .dev/tasks/chore-hike-screen/reviews/1/run-1.log)" <<< "$output")"
# The process doc is about 37,000 tokens, of which a reviewer used only the S2 checklist. AGENTS.md's rules for how a
# session works a ticket are no review's either: a design review asked the developer about the PR's size
expect "A review's first run is told to judge the change by AGENTS.md's conventions, not the process doc, and to leave the session's rules alone" \
  test -n "$(grep -F "Judge the change by the project's conventions in AGENTS.md. Its rules for how a session works a ticket, such as the PR's size or a split, are the session's and the scripts': report no finding and ask no question about them." "$TMP/calls.log")" \
  -a -z "$(grep -F "development-process" "$TMP/calls.log")"
# The task's other records, such as its run log or an earlier review's output, took a third of one review's time
expect "and to read, under .dev/tasks, only the files the handoff names" \
  grep -qF "Under .dev/tasks, read only the files the handoff names." "$TMP/calls.log"
expect "It's told to ask the developer which remedy, when a finding's remedies differ in what the product does" \
  grep -qF "such as a product ambiguity, a scope decision, or the choice between a finding's remedies when they differ in what the product does." "$TMP/calls.log"
expect "The answer comes back with how the run ended" grep -q "The struct is empty" <<< "$output"
grep -qxF "Review 1 run 1: answered. Candidate 1: code accepted, UI/UX not applicable. Its answer: .dev/tasks/chore-hike-screen/reviews/1/run-1.md" <<< "$output" \
  && ! grep -qE "review.sh resume|Read its findings|back to S4" <<< "$output" \
  && called "--output-schema" && called "$REPO/.dev/tasks/chore-hike-screen/reviews/1/code-review.schema.json"
expect "Codex answers in the code result's schema, with an outcome for the code and the UI/UX" test $? -eq 0 \
  -a "$(state '.stages[6].review | "\(.id) \(.candidate) \(.commit) \(.code.outcome) \(.code.low) \(.ui.outcome) \(.questions)"')" \
  = "1 1 $CANDIDATE accepted 1 not-applicable 0"
expect "The run is recorded with the reviewer's session, for a recheck" test \
  "$(state '.reviews[0] | "\(.type) \(.cli) \(.reviewer.model) \(.reviewer.effort) \(.session)"')" \
  = "code codex gpt-6.1-sol high thread-7" \
  -a "$(state '.reviews[0].runs[0] | "\(.status) \(.candidate)"')" = "answered $CANDIDATE"

# The session keeps its own settings, and works its next stage with them
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
expect "The session keeps Opus 5.5 High after the review" test \
  "$(state '.session | "\(.family) \(.model) \(.effort)"')" = "claude claude-opus-5-5 high" \
  -a "$(state '[.stages[3,4,5,7].by | "\(.model) \(.effort)"] | unique | join(",")')" = "claude-opus-5-5 high" \
  -a "$(state '.stages[6].by | "\(.model) \(.effort)"')" = "gpt-6.1-sol high"

# The handoff carries what the reviewer judges by: the review type, the candidate, its checks, the classification in
# place of the checklist, and copies of the context, and neither the root nor the reviewer's own settings
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
! grep -qF "$REPO" "$HANDOFF" && ! grep -qE "S1  Requirements|gpt-6.1-sol|You review as|project's steps|idle" "$HANDOFF" \
  && grep -q "^# The code review of chore-hike-screen" "$HANDOFF" \
  && grep -qxF -- "- Classified routine: A fix on an established pattern" "$HANDOFF" \
  && grep -qxF -- "- .dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/spec.md")" "$HANDOFF" \
  && grep -qxF -- "- .dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")" "$HANDOFF" \
  && cmp -s "$TMP/ticket.md" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")" \
  && grep -qF "Read .dev/tasks/chore-hike-screen/reviews/1/handoff.md first" "$TMP/calls.log" \
  && grep -q "change no file" "$TMP/calls.log" && grep -q "acceptance criteria in the context" "$TMP/calls.log" \
  && grep -qxF -- "- The candidate to review, candidate 1: commit $CANDIDATE on chore/hike-screen, which the worktree holds. Any other candidate is history." "$HANDOFF" \
  && grep -qxF -- "- Its changes since origin/main at ${BASE:0:7}: .dev/tasks/chore-hike-screen/candidates/1/changes.diff" "$HANDOFF" \
  && grep -qxF -- "- Its checks passed on it: build (.dev/tasks/chore-hike-screen/checks/2-build.log), check (.dev/tasks/chore-hike-screen/checks/1-check.log), test (.dev/tasks/chore-hike-screen/checks/3-test.log)" "$HANDOFF" \
  && grep -qxF -- "- UI/UX doesn't apply, as the session said: Only the store changed" "$HANDOFF" \
  && ! grep -q "nothing a screen shows changed" "$HANDOFF" \
  && grep -q "^+struct HikeSplits {}" "$REPO/.dev/tasks/chore-hike-screen/candidates/1/changes.diff"
expect "The handoff carries the candidate, checks, classification, context, and the candidate's diff, and nothing else" test $? -eq 0

# Resuming continues the reviewer's own session, rereading the handoff, with a new copy of the ticket
task back S7 --reason "Recheck with the updated ticket" > /dev/null
printf '# Ticket, updated\n' > "$TMP/ticket.md"
code_result "[$(code_finding Low "" F1)]" '[]' '[]' '[{"id": "F1", "status": "remains", "note": "The struct is still empty"}]'
output="$(review_from claude resume 1 --context "$TMP/ticket.md")"
status=$?
called "resume" && called "thread-7" && called "features.hooks=false" && grep -qF "Read .dev/tasks/chore-hike-screen/reviews/1/handoff.md again" "$TMP/calls.log" \
  && cmp -s "$TMP/ticket.md" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")"
expect "Resuming continues the reviewer's session with the updated context" test $? -eq 0 -a "$status" -eq 0 \
  -a "$(state '.reviews[0].runs | length')" = "2" -a "$(state '.reviews | length')" = "1" \
  -a "$(state '.findings | map("\(.id) \(.status) \(.attempts)") | join(", ")')" = "F1 open 0"
# The resumed session holds the first run's rules, so the recheck says only what to do now
grep -qF "Your first prompt's rules still hold. Continue your code review where it stopped, or if you finished it, review the new candidate" "$TMP/calls.log" \
  && ! grep -qE "Judge the change|Under .dev/tasks|Rate each finding|UI/UX doesn't apply|only read|the design to review" "$TMP/calls.log"
expect "A recheck's prompt carries none of the first run's rules, and names the candidate" test $? -eq 0
expect "Its answer prints a line per finding, under its id, with the reviewer's note on one that remains" \
  test -n "$(grep -xF -- "- F1 Low, implementation, at HikeScreen.swift:1: The struct is empty. Expected: The screen shows the hike. Remedy: Add its body. Remains: The struct is still empty" <<< "$output")"

# A context file gone from its path, as a scratchpad's after a cleanup, is read from the copy the task kept of it,
# and the review says so. One with no copy, as a task started before 4.0.0 keeps none, is refused
mv "$TMP/ticket.md" "$TMP/ticket-away.md"
output="$(review_from claude resume 1)"
status=$?
expect "A review whose context file is gone reads the copy the task kept, and says so" test "$status" -eq 0 \
  -a -n "$(grep -F "The task's context $TMP/ticket.md is gone, so the review reads the copy the task kept of it, as last recorded" <<< "$output")" \
  && cmp -s "$REPO/.dev/tasks/chore-hike-screen/context/$(copy_of "$TMP/ticket.md")" \
    "$REPO/.dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/ticket.md")"
expect "and hands the reviewer that copy" test $? -eq 0
mv "$TMP/ticket-away.md" "$TMP/ticket.md"
jq --arg gone "$TMP/never.md" '.context += [$gone]' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(review_from claude resume 1)"
status=$?
expect "One with no copy is refused, naming the command that points the task at a moved note" test "$status" -eq 1 \
  -a -n "$(grep -F "The task's context $TMP/never.md is gone, so the reviewer wouldn't read it: restore it. A ticket's note moved or renamed in the vault is pointed at with task.sh ticket --path <note>" <<< "$output")"
jq --arg gone "$TMP/never.md" '.context -= [$gone]' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"

# The review covers the candidate only: an uncommitted change, a new file, or a new commit isn't reviewed as it
rm -f "$TMP/calls.log"
for change in "edit" "add" "commit"; do
  case "$change" in
    edit) echo "// unsaved" >> "$REPO/HikeScreen.swift" ;;
    add) echo "struct HikeGoal {}" > "$REPO/HikeGoal.swift" ;;
    commit) git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Later" ;;
  esac
  output="$(review_from claude code --context "$TMP/ticket.md")"
  status=$?
  expect "A worktree that isn't the candidate isn't reviewed: $change" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
    -a -n "$(grep -F "isn't candidate 1 (${CANDIDATE:0:7}) anymore" <<< "$output")"
  [ "$change" = "commit" ] || expect "With HEAD still at the candidate, the refusal names the change's removal, or its commit before the return: $change" \
    test -n "$(grep -F "The worktree holds changes no commit has, so it isn't candidate 1" <<< "$output")" \
    -a -n "$(grep -F "Remove what isn't the candidate's, such as a note of the session's, and run this again; or commit what is, then check it from S5: task.sh back S5 --reason <why>" <<< "$output")"
  git -C "$REPO" checkout --quiet -- .
  git -C "$REPO" clean --quiet -fd
done
git -C "$REPO" reset --quiet --hard "$CANDIDATE"

# A run that takes a while records when it finished, not when it started
reset claude-opus-5-5 high
at_s7
fake delay 1.2
review_from claude code --context "$TMP/ticket.md" > /dev/null
expect "A run records when it finished" test "$(state '.reviews[0].runs[0] | .finished > .started')" = "true"

# The saved session chooses, not the shell: from a plain shell, a Claude-owned task still goes to codex
reset claude-opus-5-5 high
at_s7
output="$(review_from other code --context "$TMP/ticket.md")"
status=$?
expect "A Claude-owned task goes to codex from any shell" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/calls.log")" = "codex | dir=$REPO | CLAUDECODE=unset"

# A GPT session: Opus 5.5 reviews at high, through claude, with only the reading tools
reset gpt-6.1-sol high
at_s3
verdict '[]'
output="$(review_from other architecture --context "$TMP/spec.md")"
status=$?
SESSION_ID="$(state '.reviews[0].session')"
called "--model" && called "claude-opus-5-5" && called "--effort" && called "high" && called "dontAsk" \
  && called "--strict-mcp-config" && called "Read,Grep,Glob" && called "--session-id" && called "$SESSION_ID" \
  && called "--json-schema" && called "$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/architecture-review.schema.json")" \
  && ! grep -qE "^(Edit|Write|Bash.*|bypassPermissions|xhigh|gpt-6.1-sol)$" "$TMP/calls.log"
expect "A GPT session's review goes to Opus 5.5 High through claude, with reading tools and no shell" test $? -eq 0 \
  -a "$status" -eq 0 -a "$(head -1 "$TMP/calls.log")" = "claude | dir=$REPO | CLAUDECODE=unset" \
  -a "$(state '.reviews[0].type')" = "architecture"
expect "The architecture review asks about the design" grep -q "technical design" "$TMP/calls.log"
grep -qF "the approach, module boundaries, data and its storage, shared contracts, and risks" "$TMP/calls.log" \
  && grep -qF "the code it touches, and the project's vision in the Vision or Principles section of AGENTS.md." "$TMP/calls.log" \
  && ! grep -qE "Docs/vision.md|Kit boundaries" "$TMP/calls.log"
expect "It weighs any project's module boundaries, against AGENTS.md's vision where there's no Docs/vision.md" test $? -eq 0
expect "It's told to ask the developer which remedy too" \
  grep -qF "an approval such as a schema's model design, or the choice between a finding's remedies when they differ in what the product does." "$TMP/calls.log"
expect "The architecture prompt carries the S2 checklist itself" grep -qF "Check that it answers the S2 checklist: the isolation contract of each actor or @MainActor type (what it hides from synchronous callers, and what crosses its boundary); the lifetime of every piece of state" "$TMP/calls.log"
expect "Its first run gets the same rules on AGENTS.md and on the task's own files as a code review's" \
  test -n "$(grep -F "Judge the change by the project's conventions in AGENTS.md. Its rules for how a session works a ticket" "$TMP/calls.log")" \
  -a -n "$(grep -F "Under .dev/tasks, read only the files the handoff names." "$TMP/calls.log")"
output="$(review_from other resume 1)"
expect "Resuming a claude review resumes its session" test "$(grep -A1 -xF -- --resume "$TMP/calls.log" | tail -1)" = "$SESSION_ID"
# A design's findings keep their ids, so a recheck says of each earlier one whether it's fixed, as a code recheck does
expect "An architecture recheck says of each earlier finding whether it's fixed, and lists each that remains" grep -qF "say in earlier which of the earlier findings the handoff lists are fixed and which remain, list each that remains under its id, and report any new ones" "$TMP/calls.log"

# A claude run that fails before reaching the model, as on an expired login, leaves no session to resume
reset gpt-6.1-sol high
at_s3
verdict '[]'
fake reached false
fake error true
fake exit 1
output="$(review_from other architecture --context "$TMP/spec.md")"
status=$?
expect "A claude run that never reached the model keeps no session" test "$status" -eq 1 \
  -a "$(state '.reviews[0].session')" = "null" -a "$(grep -c "review.sh resume" <<< "$output")" = "0"
output="$(review_from other resume 1)"
status=$?
expect "So it can't be resumed, and the next run starts a new review" test "$status" -eq 1 \
  -a "$(grep -c "never started a reviewer session" <<< "$output")" = "1"

# An architecture review needs S3 active, on a recorded design, and the ticket as context
reset claude-opus-5-5 high
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
expect "An architecture review waits for S3 and a recorded design" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "runs while S3 is active" <<< "$output")"
at_s3
# With no context saved, as a task task.sh start began before 4.0.0 has none
jq 'del(.context)' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(review_from claude architecture)"
status=$?
expect "An architecture review needs the ticket and decisions" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(state '.reviews // [] | length')" = "0"

# A High finding blocks nothing: S3 completes on its review, and S4 starts with it open, for the session to revise the
# design by
verdict '[{"id": "", "severity": "High", "location": "Storage", "evidence": "HikeGoal has no migration stage",
  "expected": "A lightweight migration from 1.3.0", "remedy": "Add Schema_1_4_0 and its stage"}]'
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
called "--output-schema" && called "$REPO/.dev/tasks/chore-hike-screen/reviews/1/architecture-review.schema.json" \
  && grep -qxF -- "- The design to review, version 1: .dev/tasks/chore-hike-screen/reviews/1/design-v1.md. Any other version is history." \
    "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md" \
  && cmp -s "$TMP/design.md" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/design-v1.md" && grep -q "only with the JSON" "$TMP/calls.log"
expect "Codex reviews the recorded design, and answers in the result's schema" test $? -eq 0
expect "A blocking finding sends nothing back: the task stays at S3, its finding open for the session's revision" \
  test "$status" -eq 0 \
  -a "$(state '[.stages[1:4][] | .status] | join(" ")')" = "completed active pending" \
  -a "$(state '.stages[2].review | "\(.outcome) \(.design)"')" = "changes-required 1" \
  -a -n "$(grep -F "It reviewed design v1, with findings the session revises the design by, F1, which block nothing." <<< "$output")" \
  -a -n "$(grep -xF -- "- F1 High, at Storage: HikeGoal has no migration stage. Expected: A lightweight migration from 1.3.0. Remedy: Add Schema_1_4_0 and its stage." <<< "$output")" \
  -a -z "$(grep -F '"remedy"' <<< "$output")"
expect "The architecture prompt says its findings block nothing, and the code review checks what's left" \
  grep -qF "None blocks the design: the session revises it by your Critical, High and Medium findings before it builds it, the code review checks what's left, and Low can wait." "$TMP/calls.log"
output="$(task stage S3 completed)"
status=$?
expect "S3 completes on the review, with its finding open" test "$status" -eq 0 \
  -a "$(state '.designFindings[0] | "\(.id) \(.status)"')" = "F1 open"

# An accepted review doesn't replace the developer's approval of a schema's model design, of its current version: the
# session revises the design by the review's findings first, recording the revision, which no review reads
output="$(task stage S4 active)"
status=$?
expect "A schema design still needs the developer's approval" test "$status" -eq 1 \
  -a -n "$(grep -F "doesn't replace the developer's approval: The developer approves the model design, for design v1" <<< "$output")"
printf '# Design\nA HikeGoal model, with Schema_1_4_0 and its migration stage.\n' > "$TMP/design.md"
output="$(task design "$TMP/design.md")"
status=$?
expect "Its revision by the review's findings is recorded after S3, before S4" test "$status" -eq 0 \
  -a "$(state '.designs | length')" = "2" -a -n "$(grep -F "Design v2 recorded" <<< "$output")" \
  -a -n "$(task status | grep -F "Design: v2, from $TMP/design.md, revised since review 1 read v1")"
task approve schema --reason "The developer approved the HikeGoal model in chat" > /dev/null
output="$(task stage S4 active)"
status=$?
expect "Once the developer approves its current version, S4 starts" test "$status" -eq 0 \
  -a "$(state '.approvals[0] | "\(.risk) \(.design)"')" = "schema 2"
# A revision recorded at S4 is the design's current version, which their approval must cover before S4 completes
printf '# Design\nA HikeGoal model, with Schema_1_4_0, its migration stage and an index.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
output="$(task stage S4 completed)"
status=$?
expect "A revision at S4 needs the developer's approval before S4 completes" test "$status" -eq 1 \
  -a -n "$(grep -F "doesn't replace the developer's approval: The developer approves the model design, for design v3" <<< "$output")"
task approve schema --reason "The developer approved the index too" > /dev/null
output="$(task stage S4 completed)"
status=$?
expect "and completes once they approve it" test "$status" -eq 0 -a "$(state '.stages[3].status')" = "completed"

# A design finding the developer decided keeps what they read: a later review's handoff, after a return to S2, gives
# their decision, the text they read, and where more goes
reset claude-opus-5-5 high
at_s3
verdict "[$(finding High "The note isn't checked against the backlog")]"
review_from claude architecture --context "$TMP/ticket.md" > /dev/null
task decide F1 accept --reason "The developer: the backlog's own ticket" > /dev/null
task back S2 --reason "The goal changes" > /dev/null
printf '# Design\nA HikeGoal model, its note kept.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
verdict "[$(finding High "The note isn't checked against the backlog" F1)]" '[]' \
  '[{"id": "F1", "status": "remains", "note": "The line is still unchecked"}]'
review_from claude resume 1 > /dev/null
handoff="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
expect "The recheck's handoff gives the developer's decision on a design finding" \
  test -n "$(grep -xF -- "- The developer decided design finding F1: accept, The developer: the backlog's own ticket" "$handoff")" \
  -a -n "$(grep -F -- "- Earlier finding F1, High (design), at HikeScreen.swift:1" "$handoff")"
expect "It tells the reviewer that a finding the developer decided keeps what they read, gives that text, and says where more goes" \
  test -n "$(grep -F -- "The developer decided: accept, The developer: the backlog's own ticket. It keeps the expected behavior and the remedy they read. Expected: The screen shows the hike. Remedy: Add its body. Report what more you'd ask of it as a new finding." "$handoff")"

# The code review's handoff lists the developer's approvals and their decisions on the design's findings, with their
# reasons, and no idle step's run
reset claude-opus-5-5 high
at_s3
verdict "[$(finding Medium "The cache outlives the hike"), $(finding Low "The cache has no name")]"
review_from claude architecture --context "$TMP/ticket.md" > /dev/null
task decide F1 accept --reason "The developer accepts the cache's risk" > /dev/null
task stage S3 completed > /dev/null
printf '# Design\nA HikeGoal model, its cache named.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task approve schema --reason "The developer approved the HikeGoal model in chat" > /dev/null
for stage in S4 S5; do
  task stage "$stage" active > /dev/null
  [ "$stage" = "S5" ] && task check > /dev/null
  task stage "$stage" completed > /dev/null
done
task stage S6 active > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
review_from claude code --context "$TMP/ticket.md" > /dev/null
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/2/handoff.md"
expect "The code review's handoff lists the developer's approval and their decision on a design finding" \
  test -n "$(grep -xF -- "- The developer approved design v2 for a SwiftData schema or migration change: The developer approved the HikeGoal model in chat" "$HANDOFF")" \
  -a -n "$(grep -xF -- "- The developer decided design finding F1: accept, The developer accepts the cache's risk" "$HANDOFF")" \
  -a -z "$(grep -F "idle step" "$HANDOFF")"
expect "and the design's current version, the version its review read, and the design findings no one decided, for the code review to check" \
  test -n "$(grep -xF -- "- The design, version 2: .dev/tasks/chore-hike-screen/designs/v2.md. Its review, review 1, read version 1, and the session revised it since, by that review's findings" "$HANDOFF")" \
  -a -n "$(grep -xF -- "- The design review's findings, which block nothing and which the session revises the design by. Report as a code finding one the candidate still has:" "$HANDOFF")" \
  -a -n "$(grep -xF -- "  - F2, Low, at HikeScreen.swift:1: The cache has no name Remedy: Add its body" "$HANDOFF")" \
  -a -z "$(grep -F "  - F1, Medium" "$HANDOFF")"
# The design review's Low nobody fixed is the run's review's to offer, and so is the finding they accepted
output="$(task run-review)"
expect "run-review lists a design review's Low left unfixed, and the finding the developer accepted" \
  test -n "$(grep -xF -- "- F2 Low design · HikeScreen.swift:1 · left unfixed: Add its body" <<< "$output")" \
  -a -n "$(grep -xF -- "- F1 Medium design · HikeScreen.swift:1 · accepted by the developer: The developer accepts the cache's risk" <<< "$output")"
# A code finding the developer accepted reaches every later handoff, an architecture review's too: the design is
# revised for another reason, and its review is told of it
jq '{status: "open", part: "code", location: "HikeScreen.swift:1", evidence: "The struct is empty",
    expected: "The screen shows the hike", remedy: "Add its body", decision: null, notes: [], attempts: 0} as $found
  | .findings = [$found + {id: "F4", severity: "High", route: "implementation"}]' \
  "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/state.json" && mv "$TMP/state.json" "$REPO/.dev/tasks/chore-hike-screen.json"
task decide F4 accept --reason "The developer: the goals' ticket" > /dev/null
task back S2 --reason "The goal keeps its date" > /dev/null
printf '# Design\nA HikeGoal model, with its date.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
verdict '[]' '[]' '[{"id": "F1", "status": "remains", "note": "Accepted"}, {"id": "F2", "status": "fixed", "note": "Named"}]'
review_from claude architecture --context "$TMP/ticket.md" > /dev/null
HANDOFF="$(ls -t "$REPO"/.dev/tasks/chore-hike-screen/reviews/*/handoff.md | head -n 1)"
expect "A later architecture review's handoff gives a code finding's decision beside the design's" \
  test -n "$(grep -F -- "- Earlier finding F1, Medium (design)" "$HANDOFF")" \
  -a -n "$(grep -xF -- "- The developer decided finding F4: accept, The developer: the goals' ticket" "$HANDOFF")" \
  -a -n "$(grep -xF -- "- The developer decided design finding F1: accept, The developer accepts the cache's risk" "$HANDOFF")"

# A run's context is its own: a file only an earlier run was given isn't listed for the next, as a ticket's note
# task.sh ticket --path replaced isn't
reset claude-opus-5-5 high
at_s7
fake exit 1
review_from claude code --context "$TMP/spec.md" > /dev/null
fake exit 0
review_from claude resume 1 > /dev/null
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
expect "A run's context lists its own files only, not one an earlier run was given" \
  test "$(state '.reviews[0].runs | length')" = "2" -a -z "$(grep -F "$(copy_of "$TMP/spec.md")" "$HANDOFF")" \
  -a -n "$(grep -F "$(copy_of "$TMP/ticket.md")" "$HANDOFF")" \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen/reviews/1/context/$(copy_of "$TMP/spec.md")"

# A design edited after its review isn't covered by it, or by the developer's approval
reset claude-opus-5-5 high
at_s3
verdict '[]'
review_from claude architecture --context "$TMP/ticket.md" > /dev/null
task stage S3 completed > /dev/null
task approve schema --reason "The developer approved it" > /dev/null
echo "And a second model." >> "$TMP/design.md"
output="$(task stage S4 active)"
status=$?
expect "A design edited after its review can't start S4" test "$status" -eq 1 -a -n "$(grep -F "changed after design v1" <<< "$output")"

# Questions only the developer can answer block S3, and an answer in no schema fails
reset claude-opus-5-5 high
at_s3
verdict '[]' '["Does a hike goal replace the time goal?"]'
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
expect "Questions for the developer block S3" test "$status" -eq 2 -a "$(state '.reviews[0].runs[0].status')" = "needs-input" \
  -a "$(state '.stages[2] | "\(.status): \(.reason)"')" = "blocked: Review 1 asks the developer: Does a hike goal replace the time goal?"
task answer 1 --reason "Yes, it replaces it" > /dev/null
expect "The developer's answer sets S3 active again" test "$(state '.stages[2].status')" = "active" \
  -a "$(state '.answers[0] | "\(.stage): \(.answer)"')" = "S3: Yes, it replaces it"
output="$(task stage S3 completed)"
status=$?
expect "and S3 completes on that review, with no recheck" test "$status" -eq 0 -a "$(state '.reviews[0].runs | length')" = "1"
reset claude-opus-5-5 high
at_s3
fake answer "Looks good to me."
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
expect "An answer that isn't an architecture result fails" test "$status" -eq 1 -a "$(state '.stages[2].status')" = "active" \
  -a "$(state '.stages[2].review // "none"')" = "none" -a -n "$(grep -F "isn't the architecture review's result" <<< "$output")"

# A saved copy edited after it was recorded is never reviewed as that design
reset claude-opus-5-5 high
at_s3
echo "And no migration." >> "$REPO/.dev/tasks/chore-hike-screen/designs/v1.md"
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
expect "An edited copy of the design isn't reviewed" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "saved copy of design v1 isn't what was recorded" <<< "$output")"

# A blocking finding with questions sends nothing back: the questions block S3 for the developer, and their answer lets
# it complete on the review, with no recheck
reset claude-opus-5-5 high
at_s3
verdict '[{"id": "", "severity": "Critical", "location": "Storage", "evidence": "Goals are deleted on migration",
  "expected": "Goals survive", "remedy": "Keep the goals table"}]' '["Should old goals convert to hike goals?"]'
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
expect "A blocking finding with questions blocks S3 for the developer, and sends nothing back" test "$status" -eq 2 \
  -a "$(state '.stages[2] | "\(.status): \(.reason)"')" = "blocked: Review 1 asks the developer: Should old goals convert to hike goals?" \
  -a "$(state '"\(.stages[1].status) \(.stages[2].review.outcome)"')" = "completed needs-input"
output="$(review_from claude architecture --context "$TMP/ticket.md")"
expect "Nor does review.sh architecture run there: it names the answer, as at a blocked S7" test "$?" -eq 1 \
  -a -n "$(grep -F "S3 is blocked on review 1's questions. Record the developer's answer, which sets it active again: task.sh answer 1 --reason <what they said>" <<< "$output")"
task answer 1 --reason "No, old goals stay time goals" > /dev/null
output="$(task stage S3 completed)"
status=$?
expect "Their answer lets S3 complete on the review, its finding open" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs | length')" = "1" -a "$(state '.designFindings[0] | "\(.severity) \(.status)"')" = "Critical open"
# A later review of the design, after a return to S2, lists the developer's answer with the question it answers
task back S2 --reason "The goals table stays" > /dev/null
printf '# Design\nA HikeGoal model, with Schema_1_4_0 and its migration stage.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
verdict '[]' '[]' '[{"id": "F1", "status": "fixed", "note": "The goals table stays"}]'
review_from claude resume 1 > /dev/null
expect "The revised design's review lists the developer's answer, with the question it answers" grep -qxF -- \
  "- Review 1 asked the developer: Should old goals convert to hike goals? The developer answered: No, old goals stay time goals" \
  "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"

# A design review started afresh after a return to S2 is handed the open design findings, and its answer that leaves
# one out is refused, as a code review's is
reset claude-opus-5-5 high
at_s3
verdict "[$(finding High "One cache for every hike")]"
review_from claude architecture --context "$TMP/ticket.md" > /dev/null
task back S2 --reason "A cache per hike" > /dev/null
printf '# Design\nA cache per hike.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
verdict '[]'
output="$(review_from claude architecture --context "$TMP/ticket.md")"
status=$?
grep -qxF -- "- Earlier finding F1, High (design), at HikeScreen.swift:1: One cache for every hike" \
  "$REPO/.dev/tasks/chore-hike-screen/reviews/2/handoff.md" \
  && grep -qF "In earlier, say of each earlier finding the handoff lists whether it's fixed or remains" "$TMP/calls.log"
expect "A new design review is handed the open design findings, and told to say what became of each" test $? -eq 0
expect "Its answer that leaves one out is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "Its answer accounts for earlier findings [], not [F1]: each is fixed or remains" <<< "$output")"

# A Claude shell can't review a GPT-owned task: Claude would be reviewing as its own family
reset gpt-6.1-sol high
output="$(review_from claude code)"
status=$?
expect "A Claude session can't review a task a GPT session owns" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(grep -c "CLAUDECODE is set, so the claude family's CLI runs this session, but a gpt-6.1-sol session owns this task" <<< "$output")" = "1"

# Claude runs on another model than asked: a failure, never a silent substitute
reset gpt-6.1-sol high
at_s7
fake served claude-sonnet-5-5
output="$(review_from other code --context "$TMP/ticket.md")"
status=$?
expect "A review that ran on another model fails" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a "$(grep -c "didn't run on claude-opus-5-5: claude-sonnet-5-5" <<< "$output")" = "1"
# A model whose id only starts with the reviewer's is another model, while the reviewer's id with a date suffix, as
# earlier Claude models report one given without it, is the reviewer's
reset claude-opus-5-5 high
reviewed_as claude claude-opus-5 "Only Claude is set up here"
at_s7
fake served claude-opus-5-5
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A review that ran on a model whose id only starts with the reviewer's fails" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a "$(grep -c "didn't run on claude-opus-5: claude-opus-5-5" <<< "$output")" = "1"
reset claude-opus-5-5 high
reviewed_as claude claude-sonnet-4-5 "Only Claude is set up here"
at_s7
fake served claude-sonnet-4-5-20250929
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A review that ran on the reviewer's id with a date suffix is the reviewer's" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs[0].status')" = "answered"

# Claude reports an error, or was refused tools: both reach the session
reset gpt-6.1-sol high
at_s7
fake error true
output="$(review_from other code --context "$TMP/ticket.md")"
status=$?
expect "A claude error fails the review" test "$status" -eq 1 -a "$(grep -c "claude reported an error" <<< "$output")" = "1"
reset gpt-6.1-sol high
at_s7
fake denied '["Write", "Bash"]'
output="$(review_from other code --context "$TMP/ticket.md")"
status=$?
expect "Refused tools reach the session" test "$status" -eq 0 -a "$(grep -c "It was refused: Bash, Write." <<< "$output")" = "1"

# A reviewer that edits a tracked file, or adds one, fails: only the owning session changes the worktree
reset claude-opus-5-5 high
at_s7
fake edit HikeScreen.swift
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A reviewer that edits a file fails the review" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].status')" = "failed" -a "$(grep -c "The worktree changed while it ran, by the reviewer, which only reads, or by the session's own edit" <<< "$output")" = "1"
reset claude-opus-5-5 high
at_s7
fake edit Notes.swift
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A reviewer that adds a file fails the review" test "$status" -eq 1 -a "$(grep -c "The worktree changed while it ran, by the reviewer, which only reads, or by the session's own edit" <<< "$output")" = "1"

# Codex starts only once its MCP servers are listed and each is disabled: a listing that fails, or answers
# something else, stops the review before any reviewer runs, and the listing runs in the reviewer's own
# environment, not the owning session's
reset claude-opus-5-5 high
at_s7
fake listing fail
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A failed MCP listing stops the review before Codex starts, and its run fails, for the next to retry" \
  test "$status" -eq 1 -a -n "$(grep -F "Codex couldn't list its MCP servers" <<< "$output")" -a ! -e "$TMP/calls.log" \
  -a "$(state '.reviews[0].runs | map(.status) | join(",")')" = "failed"
fake listing "not json"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A malformed MCP listing stops it too" test "$status" -eq 1 \
  -a -n "$(grep -F "isn't the JSON array expected" <<< "$output")" -a ! -e "$TMP/calls.log"
: > "$TMP/fake/listing"
output="$(HTTPS_PROXY=http://proxy.test review_from claude code --context "$TMP/ticket.md")"
status=$?
clean="CLAUDECODE=unset CLAUDE_CONFIG_DIR=unset CODEX_HOME=unset HTTPS_PROXY=unset"
expect "The listing and the review run in the reviewer's environment, not the owning session's" test "$status" -eq 0 \
  -a "$(cat "$TMP/listing.env")" = "$clean" -a "$(cat "$TMP/review.env")" = "$clean" \
  -a "$(grep -c "mcp_servers.owner.enabled=false" "$TMP/calls.log")" = "0" && called 'mcp_servers.xcode.enabled=false'
# The config folders claude and codex sign in under reach the reviewer and its listing from the session's shell, with
# no DEV_FLOW_REVIEWER_ENV, so Codex disables the server of the config CODEX_HOME holds
reset claude-opus-5-5 high
at_s7
output="$(CODEX_HOME="$TMP/owner" CLAUDE_CONFIG_DIR="$TMP/claude" HTTPS_PROXY=http://proxy.test \
  review_from claude code --context "$TMP/ticket.md")"
status=$?
folders="CLAUDECODE=unset CLAUDE_CONFIG_DIR=$TMP/claude CODEX_HOME=$TMP/owner HTTPS_PROXY=unset"
expect "CODEX_HOME and CLAUDE_CONFIG_DIR reach Codex and its listing, which disables that config's server" \
  test "$status" -eq 0 -a "$(cat "$TMP/listing.env")" = "$folders" -a "$(cat "$TMP/review.env")" = "$folders" \
  && called 'mcp_servers.owner.enabled=false'
reset gpt-6.1-sol high
at_s7
output="$(CLAUDE_CONFIG_DIR="$TMP/claude" review_from other code --context "$TMP/ticket.md")"
status=$?
expect "and CLAUDE_CONFIG_DIR reaches claude -p as a gpt session's reviewer" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/calls.log")" = "claude | dir=$REPO | CLAUDECODE=unset" \
  -a "$(cat "$TMP/review.env")" = "CLAUDECODE=unset CLAUDE_CONFIG_DIR=$TMP/claude CODEX_HOME=unset HTTPS_PROXY=unset"
# A variable DEV_FLOW_REVIEWER_ENV names in the main checkout's .dev/.env reaches the reviewer and its listing, as a
# proxy a computer's CLIs go through
reset claude-opus-5-5 high
at_s7
echo "DEV_FLOW_REVIEWER_ENV=HTTPS_PROXY" > "$MAIN/.dev/.env"
output="$(HTTPS_PROXY=http://proxy.test review_from claude code --context "$TMP/ticket.md")"
status=$?
named="CLAUDECODE=unset CLAUDE_CONFIG_DIR=unset CODEX_HOME=unset HTTPS_PROXY=http://proxy.test"
expect "A variable DEV_FLOW_REVIEWER_ENV names reaches the reviewer and its listing" test "$status" -eq 0 \
  -a "$(cat "$TMP/listing.env")" = "$named" -a "$(cat "$TMP/review.env")" = "$named" \
  && called 'mcp_servers.xcode.enabled=false'
reset claude-opus-5-5 high
at_s7
fake listing warn
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A listing that warns on stderr beside its JSON still starts Codex" test "$status" -eq 0 \
  -a -e "$TMP/calls.log" && called 'mcp_servers.xcode.enabled=false'

# The reviewer fails: the session sees the end of its log, and the run stays failed
reset claude-opus-5-5 high
at_s7
fake exit 3
: > "$TMP/fake/answer"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A failed run fails the review, with its log" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0] | "\(.status) \(.reason)"')" = "failed codex exited with 3." \
  -a "$(grep -c "codex progress" <<< "$output")" = "1"

# A failed run says why, in the reviewer's last error on one line, and its record and the run's review keep it. With
# no answer, it names the files that hold something
reset claude-opus-5-5 high
at_s7
fake exit 1
: > "$TMP/fake/answer"
printf '%s\n' 'not an event' '{"type":"error","message":"Reconnecting"}' \
  '{"type":"error","message":"You hit your limit.\nTry again at 11:00 AM."}' '{"type":"turn.failed"}' > "$TMP/fake/events"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A failed run gives the reviewer's last error, and names the log and its output" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].reason')" = "codex exited with 1: You hit your limit. Try again at 11:00 AM." \
  -a -n "$(grep -F "failed. codex exited with 1: You hit your limit. Try again at 11:00 AM." <<< "$output")" \
  -a -n "$(task run-review | grep -F "failed. codex exited with 1: You hit your limit. Try again at 11:00 AM.")" \
  -a -n "$(tail -n 1 <<< "$output" | grep -F "run-1.log" | grep -F "run-1.out")" \
  -a -z "$(grep -F "run-1.md" <<< "$output")"

# An empty answer is a failure, even when the process exits normally
reset claude-opus-5-5 high
at_s7
: > "$TMP/fake/answer"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A review without an answer fails" test "$status" -eq 1 -a "$(grep -c "It gave no answer" <<< "$output")" = "1"

# A long answer comes back bounded, with where the rest is
reset claude-opus-5-5 high
at_s7
seq 1 500 | sed 's/^/Low: finding /' > "$TMP/fake/answer"
output="$(review_from claude code --context "$TMP/ticket.md")"
expect "A long answer comes back bounded" test "$(grep -c "^Low: finding" <<< "$output")" = "200" \
  -a "$(grep -c "… 300 more lines in .dev/tasks/chore-hike-screen/reviews/1/run-1.md" <<< "$output")" = "1"

# The reviewer has questions only the developer can answer: exit 2, so the session can ask, and S7 is blocked
reset claude-opus-5-5 high
at_s7
code_result '[]' '[]' '["Should the splits show the station names?"]'
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A reviewer with questions stops with exit 2, and blocks S7" test "$status" -eq 2 \
  -a "$(state '.reviews[0].runs[0].status')" = "needs-input" \
  -a "$(state '.stages[6] | "\(.status): \(.reason)"')" = "blocked: Review 1 asks the developer: Should the splits show the station names?" \
  -a "$(grep -c "station names" <<< "$output")" = "1"
output="$(task stage S7 active)"
status=$?
expect "The question keeps S7 blocked until the developer's answer is recorded" test "$status" -eq 1 \
  -a "$(state '.stages[6].status')" = "blocked" -a -n "$(grep -F "answer 1 --reason <what they said>" <<< "$output")"
output="$(task stage S7 skipped --reason "The developer skips the review")"
status=$?
expect "Nor does a skip of S7 lift its questions: refused, naming the answer that does" test "$status" -eq 1 \
  -a "$(state '.stages[6].status')" = "blocked" \
  -a -n "$(grep -F "Record the developer's answer, which sets S7 active again: task.sh answer 1 --reason <what they said>" <<< "$output")"
output="$(review_from claude resume 1)"
expect "Nor does review.sh run there: it names the answer, not the candidate S6 recorded" test "$?" -eq 1 \
  -a -n "$(grep -F "S7 is blocked on review 1's questions. Record the developer's answer, which sets it active again: task.sh answer 1 --reason <what they said>" <<< "$output")"
output="$(task answer 1 --reason "Yes, under each split")"
status=$?
expect "The developer's answer is recorded as theirs, and sets S7 active again" test "$status" -eq 0 \
  -a "$(state '.stages[6].status')" = "active" \
  -a "$output" = "The developer's answer to review 1 is recorded, and S7 is active again. Then run flow.sh again." \
  -a "$(state '.answers[0] | "\(.review) \(.stage) \(.by): \(.answer)"')" = "1 S7 developer: Yes, under each split"
code_result '[]'
review_from claude resume 1 > /dev/null
expect "The recheck's handoff lists the developer's answer, with the question it answers" grep -qxF -- \
  "- Review 1 asked the developer: Should the splits show the station names? The developer answered: Yes, under each split" \
  "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"

# A blank question asks nothing: the answer is malformed, so S7 is neither blocked nor completed on it, and the
# flow doesn't run the review again and again
reset claude-opus-5-5 high
at_s7
code_result '[]' '[]' '[" "]'
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "An answer with a blank question is refused as malformed, and leaves S7 active" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].status')" = "failed" -a "$(state '.stages[6].status')" = "active"

# A reviewer past the time limit is stopped, and its run fails as timed out, which the next run retries
reset claude-opus-5-5 high
at_s7
fake wait 30
output="$(DEV_FLOW_REVIEW_TIMEOUT=2 review_from claude code --context "$TMP/ticket.md")"
status=$?
: > "$TMP/fake/wait"
expect "A reviewer past the time limit is stopped, and its run fails as timed out" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a -n "$(state '.reviews[0].runs[0].reason' | grep -F "It timed out after 2 seconds, and was stopped")"
# A claude run that times out keeps its session, as an interrupted one does, and its next run resumes it, told why
# the last one failed
reset gpt-6.1-sol high
at_s7
fake wait 30
DEV_FLOW_REVIEW_TIMEOUT=2 review_from other code --context "$TMP/ticket.md" > /dev/null
: > "$TMP/fake/wait"
SESSION_ID="$(state '.reviews[0].session')"
expect "A claude run that times out keeps its session" test "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a "$SESSION_ID" != "null" -a -n "$SESSION_ID"
output="$(review_from other resume 1)"
status=$?
expect "Its next run resumes it, told why the last one failed" test "$status" -eq 0 \
  -a "$(grep -A1 -xF -- --resume "$TMP/calls.log" | tail -1)" = "$SESSION_ID" \
  -a -n "$(grep -F "Your last run failed: It timed out after 2 seconds, and was stopped." "$TMP/calls.log")"

# Codex's MCP listing past the time limit, in a child that holds its output open, is stopped with the child, and
# the run it was preparing fails as timed out
reset claude-opus-5-5 high
at_s7
fake listing hang
started_at=$SECONDS
output="$(DEV_FLOW_REVIEW_TIMEOUT=2 review_from claude code --context "$TMP/ticket.md")"
status=$?
took=$((SECONDS - started_at))
: > "$TMP/fake/listing"
expect "An MCP listing past the time limit is stopped with its child, and its run fails as timed out" \
  test "$status" -eq 1 -a "$took" -lt 15 -a "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a -n "$(state '.reviews[0].runs[0].reason' | grep -F "listing timed out after 2 seconds")"

# A relative --context is read from the folder review.sh runs in, as flow.sh's, evidence.sh's and publish.sh's are
reset claude-opus-5-5 high
at_s7
mkdir -p "$TMP/notes/deeper"
printf '# Notes\n' > "$TMP/notes/notes.md"
output="$(cd "$TMP/notes/deeper" && review_from claude code --context ../notes.md)"
status=$?
expect "A relative --context is read from the folder the script runs in" test "$status" -eq 0 \
  -a -z "$(grep -F -- "--context needs a file" <<< "$output")"
output="$(cd "$TMP/notes/deeper" && review_from claude code --context notes)"
status=$?
expect "A context given by its note's name is refused, naming the path it was read as" test "$status" -eq 1 \
  -a -n "$(grep -E -- "--context needs a file's path: no file is at /.+/notes/deeper/notes$" <<< "$output")"

# Interrupted: the reviewer stops, the run is marked interrupted, and its session can still be resumed
reset claude-opus-5-5 high
at_s7
fake wait 30
env -u CLAUDECODE PATH="$TMP/bin:$PATH" "$REPO/Scripts/review.sh" code --context "$TMP/ticket.md" > "$TMP/interrupted.out" 2>&1 &
launcher=$!
# 30 seconds to reach the reviewer, since a loaded Mac starts the launcher slowly
for _ in $(seq 1 300); do
  grep -q thread-7 "$REPO/.dev/tasks/chore-hike-screen/reviews/1/run-1.out" 2> /dev/null && break
  sleep 0.1
done
kill -TERM "$launcher"
wait "$launcher"
status=$?
output="$(cat "$TMP/interrupted.out")"
expect "An interrupted review is recorded as interrupted, with its session" test "$status" -eq 130 \
  -a "$(state '.reviews[0] | "\(.runs[0].status) \(.session)"')" = "interrupted thread-7" \
  -a -n "$(grep -F "Review 1 run 1: interrupted. It stopped before answering." <<< "$output")" \
  -a -z "$(grep -F "review.sh resume" <<< "$output")"
: > "$TMP/fake/wait"
output="$(review_from claude resume 1)"
status=$?
called "thread-7"
expect "An interrupted review resumes" test $? -eq 0 -a "$status" -eq 0 -a "$(state '.reviews[0].runs[1].status')" = "answered"

# A hangup, as when the terminal running the review closes, is handled as an interrupt: the run is recorded as
# interrupted rather than left running
reset claude-opus-5-5 high
at_s7
fake wait 30
env -u CLAUDECODE PATH="$TMP/bin:$PATH" "$REPO/Scripts/review.sh" code --context "$TMP/ticket.md" > "$TMP/hung-up.out" 2>&1 &
launcher=$!
for _ in $(seq 1 300); do
  grep -q thread-7 "$REPO/.dev/tasks/chore-hike-screen/reviews/1/run-1.out" 2> /dev/null && break
  sleep 0.1
done
kill -HUP "$launcher"
wait "$launcher"
status=$?
expect "A review hung up on is recorded as interrupted, and exits 130" test "$status" -eq 130 \
  -a "$(state '.reviews[0].runs[0].status')" = "interrupted"
: > "$TMP/fake/wait"

# A recheck repeats the UI/UX rule when an earlier run of its review was sent the other one, as a first run on a
# no-UI candidate whose answer was refused, so the resumed session doesn't go on leaving ui's findings empty
reset claude-opus-5-5 high
at_s7
fake answer "Not the result"
review_from claude code --context "$TMP/ticket.md" > /dev/null
task back S4 --reason "The screen shows the splits too" > /dev/null
echo "// the splits row" >> "$REPO/HikeScreen.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Show the splits"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
printf 'after' > "$TMP/after.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/after.png" --caption "The hike screen" > /dev/null
task candidate > /dev/null
task stage S7 active > /dev/null
task captures > /dev/null
code_result '[]'
output="$(review_from claude resume 1)"
status=$?
grep -qF "Your first prompt's rules still hold" "$TMP/calls.log" \
  && grep -qF "UI/UX applies: report under ui your findings on the captures the handoff lists, judged against" "$TMP/calls.log"
expect "A recheck repeats the UI/UX rule when an earlier run of its review, one whose answer was refused, had the other" \
  test $? -eq 0 -a "$status" -eq 0 -a "$(state '.reviews[0].runs | map(.status) | join(" ")')" = "failed answered"
git -C "$REPO" reset --quiet --hard "$CANDIDATE"
# and when the visual candidate is recorded again on the refused run's own commit, which both candidates share
reset claude-opus-5-5 high
at_s7
fake answer "Not the result"
review_from claude code --context "$TMP/ticket.md" > /dev/null
task back S6 --reason "The screen shows the splits" > /dev/null
"$REPO/Scripts/evidence.sh" add simulator "$TMP/after.png" --caption "The hike screen" > /dev/null
task candidate > /dev/null
task stage S7 active > /dev/null
task captures > /dev/null
code_result '[]'
output="$(review_from claude resume 1)"
status=$?
grep -qF "UI/UX applies: report under ui your findings on the captures the handoff lists, judged against" "$TMP/calls.log"
expect "or on the same commit as the refused run, as a candidate recorded again" test $? -eq 0 -a "$status" -eq 0 \
  -a "$(state '.candidates | map("\(.commit == "'"$CANDIDATE"'") \(.ui.applies)") | join(", ")')" = "true false, true true"

# A code review waits for S7 and the candidate S6 recorded, and needs the ticket's acceptance criteria
reset claude-opus-5-5 high
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A code review waits for S7 and a recorded candidate" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "runs while S7 is active, on the candidate S6 recorded" <<< "$output")"
at_s7
jq 'del(.context)' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(review_from claude code)"
status=$?
expect "A code review needs the ticket" test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F "acceptance criteria" <<< "$output")"

# A candidate that changes a screen, in a project with its Docs/vision.md and the ux-design skill: the reviewer
# judges its captures, never an exploratory one, against the HIG, and the code and the UI/UX get separate outcomes
reset gpt-6.1-sol high
printf 'before' > "$TMP/before.png"
echo "// work in progress" >> "$REPO/HikeScreen.swift"
"$REPO/Scripts/evidence.sh" add preview "$TMP/before.png" --caption "Before the fix" > /dev/null
git -C "$REPO" checkout --quiet -- .
printf 'after' > "$TMP/after.png"
# Git ignores both files, so the worktree stays the candidate
printf 'Docs/vision.md\n.agents/\n' >> "$MAIN/.git/info/exclude"
mkdir -p "$REPO/Docs" "$REPO/.agents/skills/ux-design"
echo "# Vision" > "$REPO/Docs/vision.md"
echo "# UX design" > "$REPO/.agents/skills/ux-design/SKILL.md"
at_s7 "$TMP/after.png"
code_result "[$(code_finding High "The splits overlap")]" "[$(code_finding Medium "The title is truncated")]"
output="$(review_from other code --context "$TMP/ticket.md")"
status=$?
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
grep -qxF -- "- UI/UX applies. The captures of the candidate, each of exactly its source unless it says it was taken earlier:" "$HANDOFF" \
  && grep -qxF -- "  - simulator: .dev/tasks/chore-hike-screen/candidates/1/evidence/2-after.png, The hike screen" "$HANDOFF" \
  && ! grep -q "before.png" "$HANDOFF" && called "--json-schema" && called "$(cat "$REPO/.dev/tasks/chore-hike-screen/reviews/1/code-review.schema.json")" \
  && grep -qF "against Apple's Human Interface Guidelines and the audit checklist in .agents/skills/ux-design/SKILL.md." "$TMP/calls.log" \
  && grep -qF "acceptance criteria in the context and the project's vision in Docs/vision.md." "$TMP/calls.log"
expect "The reviewer judges the candidate's captures only, against the HIG, and the code against Docs/vision.md" test $? -eq 0
rm -rf "$REPO/Docs" "$REPO/.agents"
expect "The code and the UI/UX get separate outcomes" test "$status" -eq 0 \
  -a "$(state '.stages[6].review | "\(.code.outcome) \(.ui.outcome) \(.ui.medium)"')" = "changes-required accepted 1" \
  -a -n "$(grep -F "Candidate 1: code changes required, UI/UX accepted" <<< "$output")" \
  -a "$(grep -E "^(Code|UI/UX): |^- F[0-9]" <<< "$output")" = "Code: The code
- F1 High, implementation, at HikeScreen.swift:1: The splits overlap. Expected: The screen shows the hike. Remedy: Add its body.
UI/UX: The UI
- F2 Medium, implementation, at HikeScreen.swift:1: The title is truncated. Expected: The screen shows the hike. Remedy: Add its body."
output="$(task stage S7 completed)"
status=$?
expect "A High finding keeps S7 open, even though the reviewer exited normally" test "$status" -eq 1 \
  -a -n "$(grep -F "F1 block the candidate" <<< "$output")"
output="$(task stage S8 completed)"
status=$?
expect "Nor does it pass S8" test "$status" -eq 1 -a -n "$(grep -F "S8 passes the candidate S7 reviewed" <<< "$output")"

# The fix is a new candidate, checked again, whose code the reviewer rechecks in its own session before its captures,
# and whose captures it judges after them
task back S4 --reason "Review 1 found the splits overlap" > /dev/null
echo "// the fix" >> "$REPO/HikeSplits.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Fix the splits"
FIXED="$(git -C "$REPO" rev-parse HEAD)"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
task candidate > /dev/null
task stage S7 active > /dev/null
output="$(task captures)"
status=$?
expect "The fix's captures wait for its code's recheck, while a finding of the code needs action" test "$status" -eq 1 \
  -a -n "$(grep -F "F1 still needs action, so the captures wait for their fix, which would take them again" <<< "$output")"
output="$(review_from other resume 1)"
status=$?
expect "A recheck of a fix says what it covers" test "$status" -eq 1 -a "$(state '.reviews[0].runs | length')" = "1" \
  -a -n "$(grep -F "Say what the review covers, and why: review.sh … --coverage <targeted|full> --reason <why>" <<< "$output")"
code_result '[]' '[]' '[]' '[{"id": "F1", "status": "fixed", "note": "The splits stack"}]'
output="$(review_from other resume 1 --coverage targeted --reason "Only the splits changed")"
status=$?
grep -qxF -- "- Coverage: targeted, since Only the splits changed" "$HANDOFF" \
  && grep -qxF -- "- The changes since candidate 1, the last one reviewed: .dev/tasks/chore-hike-screen/reviews/1/since-candidate-1.diff" "$HANDOFF" \
  && grep -q "^+// the fix" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/since-candidate-1.diff" \
  && grep -qF -- "- Earlier finding F1, High (code), at HikeScreen.swift:1: The splits overlap" "$HANDOFF" \
  && ! grep -qF -- "- Earlier finding F2" "$HANDOFF" \
  && grep -qxF -- "- UI/UX waits for the captures, which the session takes once this review's code findings are answered, and a later run of this review judges." "$HANDOFF" \
  && grep -q "This review is targeted" "$TMP/calls.log"
expect "A targeted recheck of the fix's code gets the changes since the last candidate reviewed, and the code's earlier findings alone" test $? -eq 0
expect "Its UI/UX is pending, and the UI/UX finding waits for the run on the captures" test "$status" -eq 0 \
  -a "$(state '.stages[6].review | "\(.candidate) \(.run) \(.code.outcome) \(.ui.outcome) \(.coverage.scope)"')" = "2 2 accepted pending targeted" \
  -a "$(state '[.findings[] | "\(.id) \(.status) \(.notes | length)"] | join(", ")')" = "F1 fixed 1, F2 open 0" \
  -a "$(state '.fixing | join(" ")')" = "F2"
output="$(task captures)"
status=$?
expect "Captures of the old candidate don't cover the fix" test "$status" -eq 1 -a -n "$(grep -F "No UI capture shows ${FIXED:0:7}" <<< "$output")"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/after.png" --caption "The hike screen, fixed" > /dev/null
task captures > /dev/null
code_result '[]' '[]' '[]' '[{"id": "F2", "status": "remains", "note": "The title still truncates"}]'
output="$(review_from other resume 1)"
status=$?
expect "A run on the captures that leaves out an earlier finding that remains fails" test "$status" -eq 1 \
  -a "$(state '.reviews[0].runs[2].status')" = "failed" -a -n "$(grep -F "each earlier one that remains once" <<< "$output")"
code_result '[]' "[$(code_finding Medium "The title still truncates" F2)]" '[]' '[{"id": "F2", "status": "remains", "note": "The title still truncates"}]'
output="$(review_from other resume 1)"
status=$?
grep -qF -- "- Earlier finding F2, Medium (ui), at HikeScreen.swift:1: The title is truncated" "$HANDOFF" \
  && grep -qF -- "candidates/2/evidence/3-after.png" "$HANDOFF"
expect "The run on the fix's captures lists them, and the UI/UX finding" test $? -eq 0
expect "It judges the UI/UX, keeps the code recheck's outcome, and counts the UI/UX finding's unsuccessful fix" \
  test "$status" -eq 0 \
  -a "$(state '.stages[6].review | "\(.candidate) \(.run) \(.code.outcome) \(.code.run) \(.ui.outcome) \(.ui.run)"')" = "2 4 accepted 2 accepted 4" \
  -a "$(state '[.findings[] | "\(.id) \(.status) \(.attempts)"] | join(", ")')" = "F1 fixed 0, F2 open 1" \
  -a "$(state '.reviews[0].runs | map("\(.candidate == "'"$FIXED"'") \(.captures)") | join(", ")')" = "false true, true false, true true, true true"

# A visual candidate's first run reviews its code alone, before its captures: its UI/UX waits for them, and the run on
# the captures that follows, in the reviewer's session, judges them and keeps the code run's outcome
reset claude-opus-5-5 high
task classify routine --reason "A fix on an established pattern" > /dev/null
for stage in S4 S5; do
  task stage "$stage" active > /dev/null
  [ "$stage" = "S5" ] && task check > /dev/null
  task stage "$stage" completed > /dev/null
done
task stage S6 active > /dev/null
task candidate > /dev/null
task stage S7 active > /dev/null
code_result '[]' "[$(code_finding Low "The title is truncated")]"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
grep -qxF -- "- UI/UX waits for the captures, which the session takes once this review's code findings are answered, and a later run of this review judges." "$HANDOFF" \
  && grep -qF "UI/UX waits for the captures, which the session takes once this review's code findings are answered, so a code fix never takes them again: leave ui's findings empty, and a later run of this review judges them." "$TMP/calls.log" \
  && ! grep -qF "UI/UX applies" "$TMP/calls.log" && ! grep -qF -- "- UI/UX applies" "$HANDOFF"
expect "A visual candidate's run before its captures is told its UI/UX waits for them" test $? -eq 0
expect "and its answer with a UI/UX finding fails" test "$status" -eq 1 -a "$(state '.reviews[0].runs[0].status')" = "failed" \
  -a -n "$(grep -F "isn't the code review's result" <<< "$output")"
code_result "[$(code_finding Low)]"
output="$(review_from claude resume 1)"
status=$?
expect "Its code's review leaves the UI/UX pending" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs[1].captures')" = "false" \
  -a "$(state '.stages[6].review | "\(.code.outcome) \(.code.low) \(.code.run) \(.ui | tostring)"')" = 'accepted 1 2 {"outcome":"pending"}' \
  -a -n "$(grep -F "Candidate 1: code accepted, UI/UX pending." <<< "$output")"
printf 'hike' > "$TMP/hike.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/hike.png" --caption "The hike screen" > /dev/null
task captures > /dev/null
code_result "[$(code_finding Low "" F1)]" '[]' '[]' '[{"id": "F1", "status": "remains", "note": "A Low that waits"}]'
output="$(review_from claude resume 1)"
status=$?
grep -qF "the session took the captures of the candidate your last run reviewed, which it lists now. Your first prompt's rules still hold. UI/UX applies: report under ui your findings on the captures the handoff lists, judged against" "$TMP/calls.log" \
  && grep -qxF -- "- UI/UX applies. The captures of the candidate, each of exactly its source unless it says it was taken earlier:" "$HANDOFF"
expect "The run on the captures gets its own prompt, and the captures in its handoff" test $? -eq 0
expect "It judges the UI/UX, records that it judged captures, and keeps the code run's outcome, in no round of fixes" \
  test "$status" -eq 0 -a "$(state '.reviews[0].runs[2].captures')" = "true" \
  -a "$(state '.stages[6].review | "\(.run) \(.code.outcome) \(.code.run) \(.ui.outcome) \(.ui.run)"')" = "3 accepted 2 accepted 3" \
  -a -n "$(grep -F "Candidate 1: code accepted, UI/UX accepted." <<< "$output")" \
  -a -n "$(task status | grep -F "Findings, after 0 of 2 rounds of fixes:")"
output="$(task stage S7 completed)"
status=$?
expect "S7 completes once the captures are judged" test "$status" -eq 0

# A third review that still has findings to act on stops for the developer, with exit 2
reset claude-opus-5-5 high
at_s7
code_result "[$(code_finding High)]"
review_from claude code --context "$TMP/ticket.md" > /dev/null
code_result "[$(code_finding High "" F1)]" '[]' '[]' '[{"id": "F1", "status": "remains", "note": "Still empty"}]'
for round in 1 2; do
  task back S4 --reason "Fix F1" > /dev/null
  echo "// fix $round" >> "$REPO/HikeSplits.swift"
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Fix $round"
  for stage in S4 S5; do
    [ "$stage" = "S5" ] && task stage S5 active > /dev/null && task check > /dev/null
    task stage "$stage" completed > /dev/null
  done
  task stage S6 active > /dev/null
  task candidate --no-ui --reason "Only the store changed" > /dev/null
  task stage S7 active > /dev/null
  output="$(review_from claude resume 1 --coverage full --reason "The fix touches the whole screen")"
  status=$?
done
expect "A third review that still has findings stops for the developer" test "$status" -eq 2 \
  -a "$(state '.reviews[0].runs[2].status')" = "needs-input" \
  -a -n "$(grep -F "Candidate 3: code changes required, UI/UX not applicable. F1 still needs action after 2 rounds of fixes, the most without the developer, so the developer decides" <<< "$output")" \
  -a -n "$(grep -F "Review the whole candidate again" "$TMP/calls.log")"
expect "Its stop names the round, which a fix takes, and the developer's decision on each finding" test -n "$(grep -F "so the developer decides: another round, which a fix takes, task.sh decide round --reason <what they said>, or their decision on each finding, task.sh decide <id> <accept|reject> --reason <what they said>." <<< "$output")"
expect "At the round cap S7 stays active, since the cap stops for the developer without blocking it" \
  test "$(state '.stages[6].status')" = "active"
output="$(task back S4 --reason "Fix F1 again")"
status=$?
expect "back's refusal at the cap names the same decisions" test "$status" -eq 1 \
  -a -n "$(grep -F "Ask the developer: another round, which a fix takes, task.sh decide round" <<< "$output")"
# review.sh by hand at the cap starts no reviewer: the next step is the developer's
calls="$(wc -l < "$TMP/calls.log")"
for run in "code --context $TMP/ticket.md" "resume 1 --coverage full --reason Again"; do
  # shellcheck disable=SC2086
  output="$(review_from claude $run)"
  status=$?
  expect "review.sh ${run%% *} is refused at S7's round cap, before the reviewer starts" test "$status" -eq 1 \
    -a "$(wc -l < "$TMP/calls.log")" = "$calls" -a "$(state '[.reviews[].runs[]] | length')" = "3" \
    -a -n "$(grep -F "F1 still needs action after 2 rounds of fixes, the most without the developer. Ask the developer: another round, which a fix takes" <<< "$output")"
done
output="$(task decide round --reason "One more round")"
status=$?
s7="$(state '.stages[6].status')"
back="$(task back S4 --reason "Fix F1 in the round granted")"
expect "The round the developer grants leaves S7 active, and the fix takes it" test "$status" -eq 0 -a "$s7" = "active" \
  -a "$(state '.grants | length')" = "1" -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "Back at S4" <<< "$back")"

# review.sh run as its own command takes the worktree's flow lock, so no second runner reviews the candidate
reset claude-opus-5-5 high
at_s7
perl -MFcntl=:flock -e 'open(my $fh, ">>", $ARGV[0]) or die; flock($fh, LOCK_EX) or die; sleep 30' \
  "$REPO/.dev/tasks/flow.lock" &
HOLDER=$!
sleep 0.5
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
kill "$HOLDER"
wait "$HOLDER" 2> /dev/null
expect "review.sh is refused while another runner holds the worktree's lock" test "$status" -eq 1 \
  -a ! -e "$TMP/calls.log" -a "$(state '.reviews // [] | length')" = "0" -a -n "$(grep -F "One runs at a time" <<< "$output")"

# The design's review counts no rounds: a third review of the design, after the session's own returns to S2, runs as
# the first did, and S3 completes on it with its findings open
reset claude-opus-5-5 high
at_s3
high='[{"id": "", "severity": "High", "location": "Storage", "evidence": "HikeGoal has no migration stage",
  "expected": "A lightweight migration from 1.3.0", "remedy": "Add Schema_1_4_0 and its stage"}]'
verdict "$high"
for version in 1 2 3; do
  if [ "$version" -eq 1 ]; then
    output="$(review_from claude architecture --context "$TMP/ticket.md")"
  else
    task back S2 --reason "Revise the design for F$((version - 1))" > /dev/null
    printf '# Design\nRevision %s.\n' "$version" > "$TMP/design.md"
    task design "$TMP/design.md" > /dev/null
    task stage S2 completed > /dev/null
    task stage S3 active > /dev/null
    # Each revision fixes the last one's High finding, and has one of its own
    verdict "$high" '[]' "[{\"id\": \"F$((version - 1))\", \"status\": \"fixed\", \"note\": \"Revised\"}]"
    output="$(review_from claude resume 1)"
  fi
  status=$?
done
expect "A third review of the design runs, with no cap to stop it" test "$status" -eq 0 \
  -a "$(state '.reviews[0].runs | map(.status) | join(" ")')" = "answered answered answered" \
  -a -n "$(grep -F "It reviewed design v3, with findings the session revises the design by, F3, which block nothing." <<< "$output")"
output="$(task stage S3 completed)"
status=$?
expect "and S3 completes on it, its finding open" test "$status" -eq 0 -a "$(state '.designFindings[2] | "\(.id) \(.status)"')" = "F3 open"
output="$(task decide round --reason "One more revision")"
status=$?
expect "A design's revisions take no round of the developer's" test "$status" -eq 1 -a "$(state '.grants // [] | length')" = "0" \
  -a -n "$(grep -F "No finding waits on a round of fixes past those allowed" <<< "$output")"

# A recheck may leave out an earlier finding the developer decided, which stays as they decided it
reset claude-opus-5-5 high
at_s7
code_result "[$(code_finding High), $(code_finding Medium "The title is truncated")]"
review_from claude code --context "$TMP/ticket.md" > /dev/null
task decide F2 accept --reason "The developer accepts the truncation" > /dev/null
task back S4 --reason "Fix F1" > /dev/null
echo "// the fix" >> "$REPO/HikeSplits.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Fix F1"
for stage in S4 S5; do
  [ "$stage" = "S5" ] && task stage S5 active > /dev/null && task check > /dev/null
  task stage "$stage" completed > /dev/null
done
task stage S6 active > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
code_result '[]' '[]' '[]' '[{"id": "F1", "status": "fixed", "note": "The body is there"},
  {"id": "F2", "status": "remains", "note": "Accepted by the developer"}]'
output="$(review_from claude resume 1 --coverage targeted --reason "Only the splits changed")"
status=$?
expect "A recheck may leave out a finding the developer decided, which stays as decided" test "$status" -eq 0 \
  -a "$(state '[.findings[] | "\(.id) \(.status) \(.decision.kind // "none")"] | join(", ")')" = "F1 fixed none, F2 open accept" \
  -a -n "$(grep -xF -- "- The developer decided finding F2: accept, The developer accepts the truncation" "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md")"

# Answers that aren't a code result fail, even when the reviewer exits normally
for answer in "architecture" "no remedy" "UI findings without UI" "no route" "no earlier"; do
  reset claude-opus-5-5 high
  at_s7
  case "$answer" in
    architecture) verdict '[]' ;;
    "no remedy") code_result "[$(code_finding Low | sed 's/"Add its body"/""/')]" ;;
    "UI findings without UI") code_result '[]' "[$(code_finding Low)]" ;;
    "no route") code_result "[$(code_finding Low | jq -c 'del(.route)')]" ;;
    "no earlier") code_result '[]' && jq 'del(.earlier)' "$TMP/fake/answer" > "$TMP/answer.json" && mv "$TMP/answer.json" "$TMP/fake/answer" ;;
  esac
  output="$(review_from claude code --context "$TMP/ticket.md")"
  status=$?
  expect "An answer that isn't a code result fails: $answer" test "$status" -eq 1 \
    -a "$(state '.reviews[0].runs[0].status')" = "failed" -a "$(state '.stages[6].review // "none"')" = "none" \
    -a -n "$(grep -F "isn't the code review's result" <<< "$output")" -a "$(state '.reviews[0].runs[0].refused')" = "true"
done
# The resumed reviewer is told why its last answer was refused, so it doesn't answer the same way again
review_from claude resume 1 > /dev/null
expect "A resumed reviewer whose last run failed is told why" test "$(state '.reviews[0].runs[1].refused')" = "true" \
  -a -n "$(grep -F "Your last run failed: Its answer isn't the code review's result: findings with a severity" "$TMP/calls.log")"

# A candidate recorded during the review leaves its answer covering no current candidate
reset claude-opus-5-5 high
at_s7
fake during "jq '.candidates += [.candidates[-1] + {id: 2}]' '$REPO/.dev/tasks/chore-hike-screen.json' > '$TMP/during.json' \
  && mv '$TMP/during.json' '$REPO/.dev/tasks/chore-hike-screen.json'"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A review during which another candidate was recorded fails" test "$status" -eq 1 \
  -a "$(state '.stages[6].review // "none"')" = "none" -a -n "$(grep -F "Another candidate was recorded" <<< "$output")"

# The material S6 wrote is reviewed only as recorded: an edited or missing diff or capture is refused, and one
# changed during the review fails it
reset claude-opus-5-5 high
at_s7 "$TMP/after.png"
DIFF_FILE="$REPO/.dev/tasks/chore-hike-screen/candidates/1/changes.diff"
cp "$DIFF_FILE" "$TMP/diff.saved"
echo "+// not in the candidate" >> "$DIFF_FILE"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "An edited diff isn't reviewed as the candidate's" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "diff or captures aren't what was recorded" <<< "$output")"
cp "$TMP/diff.saved" "$DIFF_FILE"
mv "$REPO/.dev/tasks/chore-hike-screen/candidates/1/evidence/1-after.png" "$TMP/capture.saved"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A missing capture isn't reviewed" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "diff or captures aren't what was recorded" <<< "$output")"
mv "$TMP/capture.saved" "$REPO/.dev/tasks/chore-hike-screen/candidates/1/evidence/1-after.png"
fake during "echo '+// sneaked' >> '$DIFF_FILE'"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A diff changed during the review fails it" test "$status" -eq 1 -a "$(state '.stages[6].review // "none"')" = "none" \
  -a -n "$(grep -F "diff or captures changed during the review" <<< "$output")"

# The review's baseline is the candidate itself, not the worktree as it was once the handoff was written
reset claude-opus-5-5 high
at_s7
jq '.candidates[-1].tree = "0000000000000000000000000000000000000000"' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/state.json"
mv "$TMP/state.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A worktree whose source isn't the candidate's isn't reviewed" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "changed from candidate 1 while the review was prepared" <<< "$output")"

# Several results in one answer fail: only one is recorded, and the others' findings would be lost
reset claude-opus-5-5 high
at_s7
code_result '[]'
cp "$TMP/fake/answer" "$TMP/accepted.json"
code_result "[$(code_finding High)]"
cat "$TMP/accepted.json" "$TMP/fake/answer" > "$TMP/both.json"
cp "$TMP/both.json" "$TMP/fake/answer"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "Several results in one answer fail" test "$status" -eq 1 -a "$(state '.stages[6].review // "none"')" = "none" \
  -a -n "$(grep -F "isn't the code review's result" <<< "$output")"

# Refusals, before any reviewer starts
reset
output="$(review_from claude code)"
status=$?
expect "No saved task: refused, instead of guessing the session" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(grep -c "No task is saved for chore-hike-screen" <<< "$output")" = "1" \
  -a -n "$(grep -F "Start it with: flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket>" <<< "$output")"
reset claude-opus-5-5 high
jq '.reviewer = .session' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/state.json"
mv "$TMP/state.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(review_from claude code)"
status=$?
expect "A hand-edited reviewer from the session's family is refused" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(grep -c "saved reviewer doesn't follow" <<< "$output")" = "1"
reset claude-opus-5-5 high
mkdir -p "$TMP/nobin"
output="$(env CLAUDECODE=1 PATH="$TMP/nobin:/usr/bin:/bin" "$REPO/Scripts/review.sh" code 2>&1)"
status=$?
expect "A missing reviewer tool is refused" test "$status" -eq 1 \
  -a "$(grep -c "codex isn't installed or can't run here, so no gpt-6.1-sol review can run" <<< "$output")" = "1"
# Each refused, by the message after its |, when it names one
for refused in "design" "code --context $TMP/missing.md" "resume 4|This task has no review 4" "resume"; do
  args="${refused%%|*}"
  message="$([[ "$refused" == *"|"* ]] && echo "${refused#*|}")"
  # shellcheck disable=SC2086
  output="$(review_from claude $args)"
  status=$?
  expect "Refused: review.sh $args" test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F -- "$message" <<< "$output")"
done

# After the developer moves the task to GPT, an earlier review by GPT can't be resumed: start a new one
reset claude-opus-5-5 high
at_s7
review_from claude code --context "$TMP/ticket.md" > /dev/null
rm -f "$TMP/calls.log"
"$REPO/Scripts/task.sh" switch --model gpt-6.1-sol --effort high --reason "The developer moved it to Codex" > /dev/null
output="$(review_from other resume 1)"
status=$?
expect "A review by the old reviewer isn't resumed after a switch" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(grep -c "reviewer changed since review 1" <<< "$output")" = "1"

# The handoff shows each escape the session took, for the reviewer to check that it holds: no test with the
# change and what keeps every screen the same though ui.detect matched, and the changed files with previews that no
# preview capture names
reset claude-opus-5-5 high
at_s7
jq '(.stages[] | select(.id == "S4")).tests = {none: "Only a comment changed", sources: ["HikeSplits.swift"]}
  | .candidates[-1].ui += {detected: ["+  Text(\"Splits\")"], override: "The flow page names the new step"}
  | .sizeApprovals = [{limit: 500, count: 540, reason: "One feature", at: "2026-11-14T10:00:00Z"}]' \
  "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
code_result "[]"
review_from claude code --context "$TMP/ticket.md" > /dev/null
HANDOFF="$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
grep -qxF -- "- S4 completed with no test added or changed, though the changes touch Swift outside tests (HikeSplits.swift). The session says why none is needed: Only a comment changed. Check that it holds, and report a finding for a test the change needs." "$HANDOFF" \
  && grep -qxF -- "- The changes match the project's ui.detect, which names what a screen shows: +  Text(\"Splits\"). The session said why they need no captures: The flow page names the new step" "$HANDOFF" \
  && ! grep -qE "keeps every screen the same|a screen did change|· no tests" "$HANDOFF"
expect "The handoff shows the no-tests reason and the UI override as the session wrote it, for the reviewer to check" \
  test $? -eq 0
grep -qxF -- "- Size: a size up to 540 counted lines, approved by the developer: One feature" "$HANDOFF"
expect "and the developer's size approval" test $? -eq 0
reset claude-opus-5-5 high
printf "shot" > "$TMP/splits.png"
at_s7 "$TMP/splits.png"
jq '.candidates[-1].ui.previews = {files: ["HikeSplits.swift", "HikeRow.swift"], uncovered: ["HikeRow.swift"]}' \
  "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
code_result "[]"
review_from claude code --context "$TMP/ticket.md" > /dev/null
grep -qxF -- "- Changed files with previews, each named as the source of a preview capture above: HikeSplits.swift" "$HANDOFF" \
  && grep -qxF -- "- Changed files with previews that no preview capture names: HikeRow.swift. Check that the captures above still show what they change, and report a finding for one the review needs." "$HANDOFF"
expect "The handoff says which changed files with previews the preview captures cover, and which none does" test $? -eq 0
# A capture of the candidate's source the session dropped: the handoff names its kept image and caption, and why
reset claude-opus-5-5 high
printf "old" > "$TMP/old.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/old.png" --caption "The hike screen, before the fix" > /dev/null
"$REPO/Scripts/evidence.sh" drop 1 --reason "Taken before the fix" > /dev/null
at_s7 "$TMP/splits.png"
code_result "[]"
review_from claude code --context "$TMP/ticket.md" > /dev/null
grep -qxF -- "  - simulator: .dev/tasks/chore-hike-screen/candidates/1/evidence/2-splits.png, The hike screen" "$HANDOFF" \
  && grep -qxF -- "- Captures of this source the session dropped from the candidate's: capture 1 (.dev/tasks/chore-hike-screen/evidence/1-old.png, The hike screen, before the fix), since Taken before the fix. Check that the captures above show what they did, and report a finding for one the review needs." "$HANDOFF"
expect "The handoff names each capture of the source the session dropped, with its image and why" test $? -eq 0

# Two context files of one name keep a copy each, by a hash of each one's path, and the handoff lists both
reset claude-opus-5-5 high
at_s7
mkdir -p "$TMP/a" "$TMP/b"
printf '# Notes a\n' > "$TMP/a/notes.md"
printf '# Notes b\n' > "$TMP/b/notes.md"
review_from claude code --context "$TMP/a/notes.md" --context "$TMP/b/notes.md" > /dev/null
CONTEXT=".dev/tasks/chore-hike-screen/reviews/1/context"
grep -qxF -- "- $CONTEXT/$(copy_of "$TMP/a/notes.md")" "$HANDOFF" && grep -qxF -- "- $CONTEXT/$(copy_of "$TMP/b/notes.md")" "$HANDOFF" \
  && cmp -s "$TMP/a/notes.md" "$REPO/$CONTEXT/$(copy_of "$TMP/a/notes.md")" \
  && cmp -s "$TMP/b/notes.md" "$REPO/$CONTEXT/$(copy_of "$TMP/b/notes.md")"
expect "Two context files of one name keep a copy each, and the handoff lists both" test $? -eq 0

# A third family reviews through a project's script, the command .dev/.env gave its family and the task saved: the
# review's inputs in its environment, from the worktree's root, with the command's own quoting, and no owner's variable
reset claude-opus-5-5 high
reviewed_as other other-2
at_s7
code_result "[]"
fake session other-7
fake exit 1
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A third family's script reviews with the review's inputs, and a failed run keeps the session it named" \
  test "$status" -eq 1 -a -n "$(grep -F "exited with 1" <<< "$output")" \
  -a "$(sed -n 1p "$TMP/calls.log")" = "review-other | dir=$REPO | CLAUDECODE=unset | args=--profile work account" \
  -a "$(sed -n 2p "$TMP/calls.log")" = "model=other-2 effort=high session=" \
  -a "$(sed -n 3p "$TMP/calls.log")" = "schema=code-review.schema.json result=run-1.md" \
  -a -n "$(sed -n 4p "$TMP/calls.log" | grep -F "You're the independent code reviewer")" \
  -a "$(state '.reviews[0].session')" = "other-7" -a "$(state '.reviews[0].cli')" = "$TMP/bin/review-other --profile \"work account\""
# The task keeps the command it saved, whatever .dev/.env says later, and the script's session continues
echo "DEV_FLOW_REVIEW_OTHER=/usr/bin/false" > "$MAIN/.dev/.env"
fake exit 0
output="$(review_from claude resume 1 --context "$TMP/ticket.md")"
status=$?
expect "A resumed script review continues its session, through the command the task saved" test "$status" -eq 0 \
  -a "$(sed -n 2p "$TMP/calls.log")" = "model=other-2 effort=high session=other-7" \
  -a "$(state '(.stages[] | select(.id == "S7")).review.code.outcome')" = "accepted"
# A script that names no session leaves none to continue, so a recheck is a new review
reset claude-opus-5-5 high
reviewed_as other other-2
at_s7
fake exit 1
review_from claude code --context "$TMP/ticket.md" > /dev/null
output="$(review_from claude resume 1)"
status=$?
expect "A script review that named no session can't be resumed" test "$status" -eq 1 -a "$(state '.reviews[0].session')" = "null" \
  -a -n "$(grep -F "never started a reviewer session to resume" <<< "$output")"
# The run's checks hold for a script as for the adapters
reset claude-opus-5-5 high
reviewed_as other other-2
at_s7
fake answer '{"summary": "Not the shape"}'
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A script's answer out of the schema's shape fails the run" test "$status" -eq 1 \
  -a -n "$(grep -F "isn't the code review's result" <<< "$output")"
code_result "[]"
fake edit HikeScreen.swift
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
expect "A script that edits the worktree fails the run" test "$status" -eq 1 \
  -a -n "$(grep -F "The worktree changed while it ran" <<< "$output")"
# A reviewer of the session's own family, with the config's reason: the handoff says so
reset claude-opus-5-5 high
reviewed_as claude claude-opus-5-5 "Only Claude is set up here"
at_s7
code_result "[]"
output="$(review_from claude code --context "$TMP/ticket.md")"
status=$?
grep -qxF -- "- You're of the session's own family, which the config allows since: Only Claude is set up here" \
  "$REPO/.dev/tasks/chore-hike-screen/reviews/1/handoff.md"
handoff=$?
expect "A same-family review runs, and its handoff gives the config's reason" test "$status" -eq 0 -a "$handoff" -eq 0 \
  -a "$(sed -n 1p "$TMP/calls.log" | cut -d' ' -f1)" = "claude" -a -n "$(grep -xF "claude-opus-5-5" "$TMP/calls.log")"
# Each review's kind answers -h and --help with the usage, as every command does
output="$(review_from other code -h)"
status=$?
expect "review.sh code -h shows the usage" test "$status" -eq 0 -a -n "$(grep -F "Usage: review.sh" <<< "$output")"
output="$(review_from other architecture --help)"
status=$?
expect "review.sh architecture --help shows the usage" test "$status" -eq 0 \
  -a -n "$(grep -F "Usage: review.sh" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All review tests passed"
else
  echo "$failures review test(s) failed"
  exit 1
fi
