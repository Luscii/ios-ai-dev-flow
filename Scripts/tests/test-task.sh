#!/bin/bash
# Regression tests for task.sh: the settings a task saves, its checklist, and what it refuses
#
# Usage: ./Scripts/tests/test-task.sh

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
# Stand-ins for the reviewers' CLIs, which a ticket's start checks this computer can run, and no agent's own shell.
# codex is the reviewer review.sh runs, answering as codex does: its thread on stdout, and $TMP/fake/answer in its -o
# file
mkdir -p "$TMP/agents" "$TMP/fake"
cat > "$TMP/agents/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review: answered, or refused with what $TMP/fake/word holds
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  printf '%s\n' "\$*" > "$TMP/fake/asked"
  # What a case does while the reviewer is asked, such as an edit of the main checkout's .dev/.env
  [ ! -s "$TMP/fake/meanwhile" ] || bash "$TMP/fake/meanwhile"
  [ ! -s "$TMP/fake/word" ] || { cat "$TMP/fake/word"; exit 1; }
  [ ! -e "$TMP/fake/silent" ] || exit 0
  said='{"answer": "OK"}'
  [ ! -s "$TMP/fake/says" ] || said="\$(cat "$TMP/fake/says")"
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo "\$said" > "\$2"; shift; done
  exit 0
fi
if [[ " \$* " == *" mcp list "* ]]; then echo '[]'; exit 0; fi
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && answer_file="\$2"; shift; done
echo '{"type":"thread.started","thread_id":"thread-7"}'
cat "$TMP/fake/answer" > "\$answer_file"
EOF
cat > "$TMP/agents/claude" <<'CLAUDE'
#!/bin/bash
# The one word a start asks the reviewer for, in Claude's envelope, on the model asked for
[[ " $* " == *" Answer with the one word OK. "* ]] || exit 0
# or what a case has it say, as an error of its own
says="$(dirname "$0")/../fake/claude-says"
[ ! -s "$says" ] || { cat "$says"; exit 0; }
while [ "$#" -gt 0 ]; do [ "$1" != "--model" ] || model="$2"; shift; done
echo "{\"type\": \"result\", \"is_error\": false, \"structured_output\": {\"answer\": \"OK\"}, \"modelUsage\": {\"$model\": {}}}"
CLAUDE
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout. The main
# checkout's .dev/.env is the one every worktree reads
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)" || exit 1
mkdir -p "$MAIN/.dev"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
# Its origin, a bare repository whose main is that first commit, which the candidate fetches and merges with
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/hike-screen "$TMP/worktree" origin/main || exit 1
REPO="$(cd "$TMP/worktree" && pwd -P)" || exit 1
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/flow.sh" "$SCRIPTS/task.sh" "$SCRIPTS/evidence.sh" "$SCRIPTS/review.sh" \
  "$SCRIPTS/publish.sh" "$SCRIPTS/pr-size.sh" "$REPO/Scripts/"
# The main checkout, where a release's task runs, has its own task.sh, and reset writes its configuration
mkdir -p "$MAIN/Scripts" && cp "$SCRIPTS/dev" "$SCRIPTS/task.sh" "$MAIN/Scripts/"
# Written, not copied: a project's pinned checkout of the framework is read-only, and cp would keep its mode,
# so reset couldn't write the stand-in's config again
mkdir -p "$REPO/.dev" && cat "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
# Git sees neither the scripts, the saved tasks, nor the PR template, so the stand-in holds exactly its commits
printf '.dev/\nScripts/\n.github/\n' >> "$MAIN/.git/info/exclude"
mkdir -p "$REPO/.github" && cp "$SCRIPTS/../Templates/pull_request_template.md" "$REPO/.github/"
CONFIG="$REPO/.dev/config.json"
# The ticket the reviews read
printf '# Ticket\n\nThe hike screen shows the splits.\n' > "$TMP/ticket.md"
# A stand-in gh for publish.sh, so nothing reaches GitHub: the branch has no open PR, and the one it creates
cat > "$TMP/agents/gh" <<EOF
#!/bin/bash
case "\$*" in
  "pr list"*) echo null ;;
  "pr create"*) echo "https://github.com/example/summit-ios/pull/151" ;;
  "pr view"*"--json state"*) echo OPEN ;;
  # A return asks for the PR to be a draft, which pr-ready.log keeps
  "pr ready"*) echo "\$*" >> "$TMP/pr-ready.log" ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/agents/gh"
# Checks that finish at once, instead of the project's build and tests: each runs a file in $TMP/checks that
# a test can rewrite, which by default passes
mkdir -p "$TMP/checks"
for name in check build test; do
  echo "true" > "$TMP/checks/$name"
done
jq --arg dir "$TMP/checks" '.steps.check |= map(.command = "bash \($dir)/\(.name)")
  | .steps["after-merge"] = {skip: "Nothing to clean in a stand-in"} | .steps["validate-release"] = {skip: "A stand-in has no release"}' \
  "$CONFIG" > "$TMP/workflow.json"

# reset: no saved tasks, the repository's configuration, in the worktree and the main checkout, and the stand-in on
# its ticket's branch, with no changes
reset() {
  rm -rf "$REPO/.dev/tasks" "$MAIN/.dev/tasks"
  cp "$TMP/workflow.json" "$CONFIG"
  cp "$TMP/workflow.json" "$MAIN/.dev/config.json"
  git -C "$REPO" checkout --quiet chore/hike-screen
  git -C "$REPO" clean --quiet -fd -e Scripts
}

# commit <file> <line>: commits a change on the ticket's branch
commit() {
  echo "$2" >> "$REPO/$1"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change $1"
}

# The ticket's branch changes a test, so S4's tests gate passes the cases below; the gates' own cases are at the end
mkdir -p "$REPO/SummitTests" && commit SummitTests/HikeScreenTests.swift "// The hike screen's tests"

# finding <severity> [id] [route]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" --arg route "${3:-implementation}" \
    '{id: $id, severity: $severity, location: "HikeScreen.swift:1", evidence: "The splits re-sort on every render",
      expected: "They sort once", remedy: "Sort them on load", route: $route}'
}

# answer [code findings] [questions] [earlier]: a code review of the last candidate through review.sh, whose
# stand-in reviewer answers this: the task's first review, or a recheck that resumes it. The checklist follows
# review.sh's own output, and it exits as review.sh does
answer() {
  echo "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The code\", \"findings\": ${1:-[]}},
    \"ui\": {\"summary\": \"The UI\", \"findings\": []}, \"earlier\": ${3:-[]}, \"questions\": ${2:-[]}}" > "$TMP/fake/answer"
  local review=(code) code
  [ "$(state '.reviews // [] | length')" = "0" ] || review=(resume 1)
  env -u CODEX_THREAD_ID CLAUDECODE=1 "$REPO/Scripts/review.sh" "${review[@]}" --context "$TMP/ticket.md" \
    --coverage full --reason "The suite rechecks the whole candidate" 2>&1
  code=$?
  task status
  return "$code"
}

# publish: publish.sh opens the PR on the stand-in gh, with the PR template filled in with pr-size's count
publish() {
  local size
  size="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1 | grep -oE '[0-9]+ / [0-9]+' | head -n 1)"
  printf '## Ticket\n\nNone\n\n## Why\n\nThe hike screen\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines\n\n## How to verify\n\nThe suites.\n' \
    "$size" > "$TMP/template.md"
  (cd "$REPO" && ./Scripts/publish.sh --title "Hike screen" --body "$TMP/template.md" 2>&1)
}

# earlier <id> <fixed|remains>: what a recheck says became of an earlier finding
earlier() {
  echo "{\"id\": \"$1\", \"status\": \"$2\", \"note\": \"The splits $2\"}"
}

# next_candidate: a fix committed from S4, checked, and recorded as the next candidate, with S7 active
next_candidate() {
  commit HikeScreen.swift "// fix $RANDOM"
  task stage S4 completed > /dev/null
  task stage S5 active > /dev/null
  task check > /dev/null
  task stage S5 completed > /dev/null
  task stage S6 active > /dev/null
  task candidate --no-ui --reason "Only the store changed" > /dev/null
  task stage S7 active > /dev/null
}

# at_s6: a routine task implemented, its commit checked, and S6 active
at_s6() {
  task start --model claude-opus-5-5 --effort high > /dev/null
  task classify routine --reason "A fix on an established pattern" > /dev/null
  commit HikeScreen.swift "struct HikeScreen {}"
  task stage S4 active > /dev/null
  task stage S4 completed > /dev/null
  task stage S5 active > /dev/null
  task check > /dev/null
  task stage S5 completed > /dev/null
  task stage S6 active > /dev/null
}

# accept_design [medium]: what review.sh records when an architecture review accepts the last design, by its
# findings, that many of them Medium and open, for a revision or the developer's decision
accept_design() {
  jq --argjson medium "${1:-0}" '(.stages[] | select(.id == "S3")).review = {id: 1, run: 1,
    design: (.designs | last | .version), sha: (.designs | last | .sha), outcome: "accepted", findings: true}
    | .designFindings = [range($medium) | {id: "F\(. + 1)", severity: "Medium", status: "open", part: "design",
      location: "design.md:1", evidence: "The engines share one cache", remedy: "Give each engine its own"}]' \
    "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
}

# visual_at_s7: the commit recorded as a visual candidate, whose captures follow its code review, with S7 active
visual_at_s7() {
  task candidate > /dev/null
  task stage S7 active > /dev/null
}

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder
hook_sees() {
  python3 -I -c 'import json, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": "session-1", "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# task <args...>: the stand-in's task.sh. Its start is a ticket's, a chore's with its note, through flow.sh start,
# or a release's, through task.sh start --release. Every call of a release's runs the main checkout's task.sh, where
# its task runs, at origin/main's head. The start runs as wt new leaves a worktree, with the branch at
# origin/main's head and its work back on it afterwards, and from a session of the model's family: Claude Code's,
# which sets CLAUDECODE, for a Claude model, Codex's, which sets CODEX_THREAD_ID, for a GPT one, and for an other-
# model the CLI .dev/.env names, which sets OTHER_CLI. The start's own refusals are at the end, through start_from.
task() {
  local root="$REPO"
  [[ " $* " != *" --release "* ]] || root="$MAIN"
  if [ "${1:-}" != "start" ]; then
    "$root/Scripts/task.sh" "$@" 2>&1
    return
  fi
  local branch work status start=("$REPO/Scripts/flow.sh" "$@" --no-ticket --context "$TMP/ticket.md")
  [ "$root" = "$REPO" ] || start=("$MAIN/Scripts/task.sh" "$@")
  branch="$(git -C "$REPO" branch --show-current)"
  work="$(git -C "$REPO" rev-parse HEAD)"
  git -C "$REPO" checkout --quiet -B "$branch" origin/main
  if [[ " $* " == *" --model claude-"* ]]; then
    env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 "${start[@]}" 2>&1
  elif [[ " $* " == *" --model other-"* ]]; then
    env -u CLAUDECODE -u CODEX_THREAD_ID -u CLAUDE_EFFORT OTHER_CLI=1 "${start[@]}" 2>&1
  else
    env -u CLAUDECODE -u CLAUDE_EFFORT CODEX_THREAD_ID=thread-test "${start[@]}" 2>&1
  fi
  status=$?
  git -C "$REPO" checkout --quiet -B "$branch" "$work"
  return "$status"
}

# state <jq filter>: reads the branch's saved task
state() {
  jq -r "$1" "$REPO/.dev/tasks/chore-hike-screen.json"
}

# configure <jq filter> [file]: edits the stand-in's configuration, or the one given, as the main checkout's
configure() {
  jq "$1" "${2:-$CONFIG}" > "$TMP/next.json" && mv "$TMP/next.json" "${2:-$CONFIG}"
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

# A Claude session at Opus 5.5 High: saved exactly, and GPT-6.1 Sol High reviews
reset
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A Claude session saves its settings, and GPT-6.1 Sol High reviews" test "$status" -eq 0 \
  -a "$(state '.session | "\(.family) \(.model) \(.effort)"')" = "claude claude-opus-5-5 high" \
  -a "$(state '.reviewer | "\(.family) \(.model) \(.effort)"')" = "gpt gpt-6.1-sol high" \
  -a "$(state '.branch')" = "chore/hike-screen"

# Every stage the session works runs at its model and effort, never Sonnet or a lower effort, and the
# reviewer's stages run at the reviewer's, through a design and its review
printf '# Design\n' > "$TMP/design.md"
task classify design --risk contracts --reason "It changes the store protocol" > /dev/null
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
accept_design
task stage S3 completed > /dev/null
commit HikeScreen.swift "struct HikeScreen {}"
task stage S4 active > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer > /dev/null
for stage in S7 S8; do
  [ "$stage" = "S7" ] || task stage "$stage" active > /dev/null
  task stage "$stage" completed > /dev/null
done
task stage PR active > /dev/null
session_stages="$(state '[.stages[] | select(.owner == "session") | "\(.by.model) \(.by.effort)"] | unique | join(",")')"
reviewer_stages="$(state '[.stages[] | select(.owner == "reviewer") | "\(.by.model) \(.by.effort)"] | unique | join(",")')"
expect "Non-review stages inherit the session's model and effort" test "$session_stages" = "claude-opus-5-5 high"
expect "Review stages use the saved reviewer" test "$reviewer_stages" = "gpt-6.1-sol high"
substituted="$(state '[.stages[].by // empty | .model, .effort | select(test("sonnet|minimal|low|medium|xhigh|max"))] | length')"
expect "Nothing substitutes Sonnet or changes the effort" test "$substituted" = "0"

# A GPT session at xhigh: saved exactly, and Opus 5.5 High reviews
reset
output="$(task start --model gpt-6.1-sol --effort xhigh)"
status=$?
expect "A GPT session saves its settings, and Opus 5.5 High reviews" test "$status" -eq 0 \
  -a "$(state '.session | "\(.family) \(.model) \(.effort)"')" = "gpt gpt-6.1-sol xhigh" \
  -a "$(state '.reviewer | "\(.family) \(.model) \(.effort)"')" = "claude claude-opus-5-5 high"

# refused <name> <expected message> <args...>: start fails with the message and saves nothing
refused() {
  local name="$1" message="$2"
  shift 2
  output="$(task start "$@")"
  status=$?
  expect "$name" test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "$message" <<< "$output")"
}

# wedged <name> <message> <start options>...: as refused, for a config the start refuses, which refuses every start,
# its fix's included, so the way out it names is the developer's, with exit 2
wedged() {
  local name="$1" message="$2"
  shift 2
  output="$(task start "$@")"
  status=$?
  expect "$name" test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" -a -n "$(grep -F "$message" <<< "$output")" \
    -a -n "$(grep -F "It's HEAD's .dev/config.json, which every start reads, so no task can start to fix it: ask the developer to fix it on a branch they push themselves" <<< "$output")"
}

reset
refused "A missing model is refused, not guessed" "Never guess them from a settings file" --effort high
output="$(task start --model claude-opus-5-5)"
status=$?
expect "A session with no way to read its effort starts without one" test "$status" -eq 0 \
  -a "$(state '.session.effort')" = "null" -a "$(state '.reviewer.effort')" = "high" \
  -a -n "$(grep -F "Session: claude-opus-5-5, effort unknown. Reviewer: gpt-6.1-sol at high, through codex." <<< "$output")"
# A switch is the developer's change: the session's own read of the effort goes through flow.sh --effort
output="$(task switch --model claude-opus-5-5 --effort high)"
status=$?
expect "A switch without what the developer asked is refused, naming flow.sh --effort for the session's own read" \
  test "$status" -eq 1 -a "$(state '.session.effort')" = "null" \
  -a -n "$(grep -F "Give the new settings and what the developer asked: task.sh switch --model <id> [--effort <level>] --reason <what the developer asked>. The session's own read of an effort the task started without is flow.sh --effort <level>" <<< "$output")"
output="$(task switch --model claude-opus-5-5 --effort high --reason "The developer asked for high")"
status=$?
expect "A switch the developer asks for records the effort the task started without" test "$status" -eq 0 \
  -a "$(state '.session.effort')" = "high" \
  -a "$output" = "The session runs as claude-opus-5-5 at high from S1 on, and the reviewer is gpt-6.1-sol at high. Then run flow.sh again."
reset
refused "A model in no family is refused" "model gemini-3 is in no family" --model gemini-3 --effort high
refused "An effort the family lacks is refused" "gpt models have no max effort" --model gpt-6.1-sol --effort max
configure '.families.claude.reviewer = {model: "claude-opus-5-5", effort: "high"}'
refused "A reviewer of the session's own family without the config's reason is refused" \
  "claude-opus-5-5, is of its own family: give its reason in .dev/config.json, or a reviewer of another family" \
  --model claude-opus-5-5 --effort high
configure '.families.claude.reviewer.reason = "Only Claude is set up here"'
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A reviewer of the session's own family starts with the config's reason, which the task saves and shows" \
  test "$status" -eq 0 -a "$(state '.reviewer.reason')" = "Only Claude is set up here" \
  -a "$(state '.reviewCommand')" = "claude" \
  -a -n "$(grep -F "Reviewer: claude-opus-5-5 at high, through claude, of the session's own family: Only Claude is set up here." <<< "$output")"
# A third family, whose CLI .dev/.env names on this computer: its shell's variable, and the script it reviews with
reset
configure '.families.other = {modelPrefix: "other-", efforts: ["high"], reviewer: {model: "claude-opus-5-5", effort: "high"}}
  | .families.claude.reviewer = {model: "other-2", effort: "high"}'
refused "A ticket whose reviewer this computer has no review command for is refused, naming its line" \
  "No command reviews as other-2 on this computer: set DEV_FLOW_REVIEW_OTHER=<command> in $MAIN/.dev/.env" \
  --model claude-opus-5-5 --effort high
echo "DEV_FLOW_REVIEW_OTHER=./Scripts/missing-review.sh" > "$MAIN/.dev/.env"
refused "A ticket whose reviewer's command can't run is refused" \
  "./Scripts/missing-review.sh isn't installed or can't run here, so no other-2 review can run at S3 or S7" \
  --model claude-opus-5-5 --effort high
cat > "$TMP/review-other.sh" <<'OTHER'
#!/bin/bash
# A project's review script, by its contract: a session it's given is one to resume, and a first call has none
[ -z "$DEV_FLOW_REVIEW_SESSION" ] || { echo "No session $DEV_FLOW_REVIEW_SESSION to resume" >&2; exit 1; }
echo '{"answer": "OK"}' > "$DEV_FLOW_REVIEW_RESULT"
OTHER
chmod +x "$TMP/review-other.sh"
cp "$TMP/review-other.sh" "$TMP/review-other-2.sh"
echo "DEV_FLOW_REVIEW_OTHER='$TMP/review-other.sh --profile \"work account\"'" > "$MAIN/.dev/.env"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A task saves the review command this computer gives its reviewer's family, with its own quoting" \
  test "$status" -eq 0 -a "$(state '.reviewCommand')" = "$TMP/review-other.sh --profile \"work account\""
echo "DEV_FLOW_REVIEW_OTHER=$TMP/review-other-2.sh" > "$MAIN/.dev/.env"
task status > /dev/null
before="$(state '.reviewCommand')"
output="$(task switch --model claude-opus-5-5 --effort max --reason "The developer asked for max")"
status=$?
expect "The task keeps its command after an edit, and a switch reads it again with the reviewer" \
  test "$status" -eq 0 -a "$before" = "$TMP/review-other.sh --profile \"work account\"" \
  -a "$(state '.reviewCommand')" = "$TMP/review-other-2.sh"
reset
configure '.families.other = {modelPrefix: "other-", efforts: ["high"], reviewer: {model: "claude-opus-5-5", effort: "high"}}'
echo "DEV_FLOW_SHELL_OTHER=OTHER_CLI" > "$MAIN/.dev/.env"
output="$(task start --model other-2 --effort high)"
status=$?
expect "A family .dev/.env names starts from its CLI's shell" test "$status" -eq 0 \
  -a "$(state '.session | "\(.family) \(.model)"')" = "other other-2" -a "$(state '.reviewCommand')" = "claude"
reset
configure 'del(.families.claude.reviewer)'
refused "A family with no reviewer is refused" "no reviewer for claude sessions" --model claude-opus-5-5 --effort high
reset
configure '.families.claude.reviewer.effort = "max"'
refused "A reviewer effort its family lacks is refused" "gpt models have no max effort" --model claude-opus-5-5 --effort high
reset
# A start asks the reviewer for one word, through its review command, with the model and effort it reviews on
rm -f "$TMP/fake/asked"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A start asks the reviewer for one word as a review would ask, and says it answered" test "$status" -eq 0 \
  -a -n "$(grep -F "The reviewer answers here, asked for one word with the model and effort it reviews on" <<< "$output")" \
  -a -n "$(grep -F -- '-m gpt-6.1-sol -c model_reasoning_effort="high" -c sandbox_mode="read-only" --output-schema' "$TMP/fake/asked")" \
  -a -n "$(grep -F -- '-c features.hooks=false' "$TMP/fake/asked")"
reset
# An account that can't run the reviewer's model, as Codex answered on 2026-11-18 for one a ChatGPT account lacked,
# which a task met at S7 after its checks: the start refuses, for the developer, and saves nothing
echo '{"type":"error","message":"The gpt-6.1-sol model is not supported when using Codex with a ChatGPT account"}' > "$TMP/fake/word"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A reviewer whose account can't run its model refuses the start, for the developer, with its own error" \
  test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "The reviewer, gpt-6.1-sol at high, can't answer here, asked for one word through codex: The gpt-6.1-sol model is not supported when using Codex with a ChatGPT account. No review could run at S3 or S7, and only the developer can give this computer's account that model, or name another reviewer in .dev/config.json" <<< "$output")"
rm "$TMP/fake/word" "$TMP/fake/asked"
reset
# An exit of zero is no answer: the start reads the one word in the schema it asked for, as a review reads its result
touch "$TMP/fake/silent"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A reviewer that exits with 0 and answers nothing refuses the start too" \
  test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "asked for one word through codex: it exited with 0 and gave no one word in the schema asked for" <<< "$output")"
rm "$TMP/fake/silent" "$TMP/fake/asked"
reset
echo '{"answer": "  "}' > "$TMP/fake/says"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "and so does one whose answer is only spaces" test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "it exited with 0 and gave no one word in the schema asked for" <<< "$output")"
rm "$TMP/fake/says" "$TMP/fake/asked"
reset
# Claude says an error in its envelope and exits with 0: the start gives its own words for it
echo '{"type": "result", "is_error": true, "result": "Credit balance is too low"}' > "$TMP/fake/claude-says"
output="$(task start --model gpt-6.1-sol --effort high)"
status=$?
expect "A reviewer that reports an error in its answer refuses the start with its own words" test "$status" -eq 2 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "asked for one word through claude: claude reported an error: Credit balance is too low. No review could run" <<< "$output")"
rm "$TMP/fake/claude-says"
reset
# The command the start asks is the one the task saves, though .dev/.env names another by the time it answers
touch "$MAIN/.dev/.env" && cp "$MAIN/.dev/.env" "$TMP/env.asked"
echo "echo 'DEV_FLOW_REVIEW_GPT=$TMP/review-other.sh' >> '$MAIN/.dev/.env'" > "$TMP/fake/meanwhile"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A task saves the reviewer command its start asked, whatever .dev/.env names by the time it answers" \
  test "$status" -eq 0 -a "$(state '.reviewCommand')" = "codex" -a -n "$(grep -F "DEV_FLOW_REVIEW_GPT" "$MAIN/.dev/.env")"
rm "$TMP/fake/meanwhile" "$TMP/fake/asked" && mv "$TMP/env.asked" "$MAIN/.dev/.env"
reset
# and so when a script's own line is gone from .dev/.env by the time it answers: checked, asked and saved from one read
configure '.families.other = {modelPrefix: "other-", efforts: ["high"], reviewer: {model: "claude-opus-5-5", effort: "high"}}
  | .families.claude.reviewer = {model: "other-2", effort: "high"}'
cp "$MAIN/.dev/.env" "$TMP/env.asked"
printf '#!/bin/bash\n: > "%s"\necho "{\\"answer\\": \\"OK\\"}" > "$DEV_FLOW_REVIEW_RESULT"\n' "$MAIN/.dev/.env" > "$TMP/review-vanish.sh"
chmod +x "$TMP/review-vanish.sh"
echo "DEV_FLOW_REVIEW_OTHER=$TMP/review-vanish.sh" > "$MAIN/.dev/.env"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A task saves the reviewer's script its start asked, though its line is gone from .dev/.env by the time it answers" \
  test "$status" -eq 0 -a "$(state '.reviewCommand')" = "$TMP/review-vanish.sh" -a ! -s "$MAIN/.dev/.env"
mv "$TMP/env.asked" "$MAIN/.dev/.env"
reset
output="$(task bogus)"
status=$?
expect "An unknown command is refused before the task's lock makes its folder" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown command: bogus. See: task.sh --help" <<< "$output")" -a ! -e "$REPO/.dev/tasks"
configure '.checklists.ticket[3].owner = "claude-sonnet-5-5"'
wedged "A stage owned by a model instead of a role is refused" "owned by the session, the reviewer, or the developer" \
  --model claude-opus-5-5 --effort high
reset
configure '.steps.check = []'
wedged "A config without the checks S5 runs is refused" "needs steps.check" --model claude-opus-5-5 --effort high
expect "and a start another gate refuses asks the reviewer nothing" test ! -e "$TMP/fake/asked"
reset
# nor does one the engine refuses, as for an effort the session's family lacks, whose refusal is the one shown
refused "An effort the session's family lacks is refused before the reviewer is asked" "claude models have no extreme effort" \
  --model claude-opus-5-5 --effort extreme
expect "which its stand-in shows" test ! -e "$TMP/fake/asked"
touch "$TMP/fake/silent"
refused "and with a reviewer that wouldn't answer, the effort's refusal is still the one shown" \
  "claude models have no extreme effort" --model claude-opus-5-5 --effort extreme
rm "$TMP/fake/silent"
reset
configure '.steps["after-merge"] = {skip: ""}'
wedged "A step that's neither a command nor a skip with its reason is refused" \
  "steps.after-merge in .dev/config.json is a skip with no reason" --model claude-opus-5-5 --effort high
reset
configure '.checklists.ticket = .checklists.ticket[1:] + .checklists.ticket[:1]'
wedged "A checklist whose stages aren't the ones the gates name, in their order, is refused" \
  "has the stages S2, S3, S4, S5, S6, S7, S8, PR, S9, S10, S1, and the gates work S1, S2, S3" \
  --model claude-opus-5-5 --effort high
reset
configure '.tests = "("'
wedged "A tests pattern that doesn't compile is refused at the start" \
  "tests in .dev/config.json isn't a pattern the tests gate can match: (" --model claude-opus-5-5 --effort high
reset
configure '.size = {tests: "(", uncounted: [{patern: "^AlphaKit/"}]}'
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "The size keys 7.0.0 removed, malformed as they may be, refuse no start, since nothing reads them" \
  test "$status" -eq 0 -a "x$(state '.config.size.tests')" = "x("
reset
echo "{" > "$CONFIG"
refused "A broken configuration is refused" "" --model claude-opus-5-5 --effort high

# Editing the configuration after the start changes new tasks only, and resuming keeps the saved settings
reset
task start --model claude-opus-5-5 --effort high > /dev/null
configure '.families.claude.reviewer = {model: "gpt-7", effort: "low"}'
output="$(task status)"
status=$?
expect "A started task keeps its saved reviewer after the configuration changes" test "$status" -eq 0 \
  -a -n "$(grep -F "Reviewer: gpt-6.1-sol at high, through codex." <<< "$output")" -a "$(state '.reviewer.model')" = "gpt-6.1-sol"
configure '.checklists.ticket[9].title = "The developer reviews the PR"'
output="$(task status)"
status=$?
expect "Only the stages' titles come from the configuration as it is now, by id" test "$status" -eq 0 \
  -a -n "$(grep -F "[ ] S9  The developer reviews the PR · developer" <<< "$output")" \
  -a "$(state '.config.checklists.ticket[9].title')" = "The developer's review" \
  -a -n "$(grep -F "Reviewer: gpt-6.1-sol at high, through codex." <<< "$output")"
git -C "$REPO" checkout --quiet -b chore/other
output="$(task start --model claude-opus-5-5 --effort high)"
expect "A new task gets the edited configuration" test -n "$(grep -F "Reviewer: gpt-7 at low, through codex." <<< "$output")"
git -C "$REPO" checkout --quiet chore/hike-screen

# Starting again keeps the saved task as it was
before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
output="$(task start --model gpt-6.1-sol --effort low)"
status=$?
expect "Starting a task twice is refused and changes nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" -a -n "$(grep -F "already started" <<< "$output")"
expect "Each branch's task has its own state" test -f "$REPO/.dev/tasks/chore-other.json" \
  -a "$(task path)" = "$REPO/.dev/tasks/chore-hike-screen.json"

# The checklist shows every stage's status, who works it when that isn't the session on the header's settings, and
# why a stage is skipped, a routine skip's reason on the classification's line. A change prints one line. Only a
# review's questions block a stage, as S7's cases show, so a block set by hand is refused
reset
task start --model claude-opus-5-5 --effort high > /dev/null
output="$(task classify routine --reason "A fix on an established pattern")"
expect "A classification prints one line of what it recorded" \
  test "$output" = "S1 completed: routine, so S2 and S3 are skipped. Then run flow.sh again."
output="$(task stage S4 active)"
status=$?
expect "A stage change prints one line of what it recorded" test "$status" -eq 0 \
  -a "$output" = "S4 is active. Then run flow.sh again."
before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
output="$(task stage S4 blocked --reason "Waiting for the developer's answer")"
status=$?
expect "A stage blocked by hand is refused, naming what blocks one, and changes nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a -n "$(grep -F "A stage is blocked only on a review's questions, which review.sh records. Ask the developer anything else in the chat" <<< "$output")"
expected="chore-hike-screen (ticket, started $(state .created))
Session: claude-opus-5-5 at high. Reviewer: gpt-6.1-sol at high, through codex.
Classification: routine: A fix on an established pattern
  [x] S1  Requirements and risk assessment
  [-] S2  Technical design · skipped: routine
  [-] S3  Independent architecture review · skipped: routine
  [>] S4  Implementation and tests
  [ ] S5  Local automated checks
  [ ] S6  Review candidate snapshot
  [ ] S7  Independent local review · reviewer
  [ ] S8  Final local gate
  [ ] PR  Open or update the PR
  [ ] S9  The developer's review · developer
  [ ] S10 Merge · developer"
expect "Status renders the checklist" test "$(task status)" = "$expected"

output="$(task stage S5 skipped)"
status=$?
expect "Skipping a stage needs a reason" test "$status" -eq 1 \
  -a -n "$(grep -F "Give the developer's decision: task.sh stage S5 skipped --reason <what they said>" <<< "$output")"
output="$(task stage S9 done)"
status=$?
expect "An unknown status is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "Give a stage and its status: task.sh stage <id> <active|completed|skipped>" <<< "$output")"
output="$(task stage S99 active)"
status=$?
expect "An unknown stage is refused" test "$status" -eq 1 -a -n "$(grep -F "no stage S99" <<< "$output")"
output="$(task stage S5 active)"
status=$?
expect "Only one stage is active at a time, and the refusal names flow.sh" test "$status" -eq 1 \
  -a -n "$(grep -F "S4 is still active. Complete it first: flow.sh names its step" <<< "$output")"

# Returning to an earlier stage invalidates the later results, and keeps them as history
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
output="$(task stage S4 active)"
status=$?
expect "Reopening a stage with later results needs back" test "$status" -eq 1 -a -n "$(grep -F "back S4" <<< "$output")"
output="$(task back S4)"
status=$?
expect "Going back needs a reason" test "$status" -eq 1
output="$(task back S4 --reason "S5's checks failed")"
status=$?
expect "Going back reopens the stage and resets the later ones" test "$status" -eq 0 \
  -a "$(state '[.stages[] | "\(.id)=\(.status)"] | .[3:7] | join(" ")')" = "S4=active S5=pending S6=pending S7=pending" \
  -a "$output" = "Back at S4: its results and every later stage's are invalidated. Then run flow.sh again." \
  -a -n "$(task status | grep -F "[>] S4  Implementation and tests · earlier results invalidated: 1")"
expect "Old results stay as history, marked invalidated, and never current" \
  test "$(state '.stages[3].history[0] | "\(.status) \(.tree != null) \(.invalidated)"')" = "completed true S5's checks failed" \
  -a "$(state '.stages[3].tree // "none"')" = "none" \
  -a "$(state '.stages[4].history[0].status + " " + (.stages[5].history[0].status)')" = "completed active" \
  -a "$(state '[.stages[0:3][] | .history | length] | add')" = "0"
output="$(task status)"
expect "The checklist counts a result the return invalidated, and not a stage it found active" \
  test -n "$(grep -E '\] S5 .*earlier results invalidated: 1' <<< "$output")" \
  -a -z "$(grep -E '\] S6 .*earlier results invalidated' <<< "$output")"
# Changing an earlier stage's result in any way, not only reopening it, needs back
for change in "S1 completed" "S2 skipped --reason Again"; do
  before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
  # shellcheck disable=SC2086
  output="$(task stage $change)"
  status=$?
  expect "Changing an earlier stage with later results needs back: stage $change" test "$status" -eq 1 \
    -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" -a -n "$(grep -F "back ${change%% *}" <<< "$output")"
done

output="$(task back S4 --reason "Again")"
status=$?
expect "Going back with no later results is refused" test "$status" -eq 1

# A switch the developer asks for is recorded, and the reviewer follows the new family
output="$(task switch --model gpt-6.1-sol --effort high)"
status=$?
expect "A switch needs the reason the developer gave" test "$status" -eq 1 -a "$(state '.session.model')" = "claude-opus-5-5"
output="$(task switch --model gpt-6.1-sol --effort high --reason "The developer asked for GPT")"
status=$?
expect "A switch is recorded, and the reviewer comes from the other family" test "$status" -eq 0 \
  -a "$(state '.events[-1] | "\(.event) \(.from.model) \(.to.model) \(.reason)"')" = "switch claude-opus-5-5 gpt-6.1-sol The developer asked for GPT" \
  -a "$(state '.reviewer.model')" = "claude-opus-5-5" -a "$(state '.stages[3].by.model')" = "gpt-6.1-sol" \
  -a "$(state '.stages[0].by.model')" = "claude-opus-5-5"
output="$(task --help)"
status=$?
expect "The help names switch for a change of the session's model in the middle of a task, a usage limit's too" \
  test "$status" -eq 0 -a -n "$(grep -F "switch --model <id> [--effort <level>] --reason <why>" <<< "$output")" \
  -a -n "$(grep -F "Record at once a change of the session's model or effort: the developer's, or after a usage limit" <<< "$output")"

# change <file> <lines>: an uncommitted change on the ticket's branch
change() {
  mkdir -p "$REPO/$(dirname "$1")"
  printf '%s\n' "$2" > "$REPO/$1"
}

# Classifying completes S1. A routine task skips S2–S3 with its reason, and a design task goes to S2.
reset
task start --model claude-opus-5-5 --effort high > /dev/null
output="$(task stage S1 completed)"
status=$?
expect "S1 completes only by classifying the task" test "$status" -eq 1 -a -n "$(grep -F "classify <routine|design>" <<< "$output")"
output="$(task stage S2 skipped --reason "Small")"
status=$?
expect "Only a routine classification skips S2" test "$status" -eq 1 -a -n "$(grep -F "Only a routine classification" <<< "$output")"
output="$(task stage S4 completed)"
status=$?
expect "S4 waits for the classification" test "$status" -eq 1 -a -n "$(grep -F "Classify the task before S4" <<< "$output")"
output="$(task classify routine)"
status=$?
expect "A classification needs its reason" test "$status" -eq 1
output="$(task classify design --risk ui --reason "New screen")"
status=$?
expect "An unknown risk is refused" test "$status" -eq 1 -a -n "$(grep -F "No risk ui. Use: boundaries, contracts, kits, schema, sync" <<< "$output")"
output="$(task classify routine --risk sync --reason "Small")"
status=$?
expect "A routine task can't have a risk" test "$status" -eq 1 -a -n "$(grep -F "needs a design" <<< "$output")"

# Line count doesn't decide: a long screen built the usual way is routine, and one changed model attribute
# isn't
change DashboardKit/Sources/DashboardKit/Views/DashboardView.swift "$(for i in $(seq 1 600); do echo "    Text(\"Row $i\")"; done)"
output="$(task classify routine --reason "A long screen on the established List pattern")"
status=$?
expect "A long UI change on an established pattern can skip S2–S3" test "$status" -eq 0 \
  -a "$(state '[.stages[1:3][] | .status] | join(" ")')" = "skipped skipped" -a "$(state '.classification.detected | length')" = "0"
task back S1 --reason "The developer added a field" > /dev/null
change GuideKit/Sources/GuideKit/Models/Goals/HikeGoal.swift '    @Attribute(.unique) var hikeID: UUID'
output="$(task classify routine --reason "One line")"
status=$?
expect "A one-line schema change is detected and can't be routine" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a SwiftData schema or migration change (GuideKit/Sources/GuideKit/Models/Goals/HikeGoal.swift), so classify with: task.sh classify design --risk schema" <<< "$output")"
output="$(task classify routine --logic-unchanged schema --reason "A formatter's pass")"
status=$?
expect "A risk whose logic the changes keep is routine, and the checklist names it for the reviewer" test "$status" -eq 0 \
  -a "$(state '.classification.unchanged | join(",")')" = "schema" \
  -a -n "$(task status | grep -F "Logic unchanged in the paths of a SwiftData schema or migration change: the reviewer checks")"
task stage S4 active > /dev/null
change TandemKit/Sources/TandemKit/SyncEngine.swift "final class SyncEngine {}"
output="$(task stage S4 completed)"
status=$?
expect "Logic unchanged in one risk's paths doesn't cover another's" test "$status" -eq 1 \
  -a -n "$(grep -F "a change to sync behavior (TandemKit/Sources/TandemKit/SyncEngine.swift), which the classification left out" <<< "$output")"
rm -r "$REPO/TandemKit"
output="$(task stage S4 completed)"
status=$?
expect "S4 completes when the risk it shows had its logic kept" test "$status" -eq 0
task back S1 --reason "The model changes after all" > /dev/null
rm -r "$REPO/GuideKit"
change TandemKit/Sources/TandemKit/SyncEngine.swift "final class SyncEngine {}"
change GuideKit/Package.swift '        .product(name: "UnitsKit", package: "UnitsKit"),'
change Project.swift '        .package(product: "UnitsKit", type: .runtime),'
output="$(task classify design --risk sync --reason "Sync only")"
status=$?
expect "A Kit dependency the layer rules allow is no risk, since kit-deps.sh checks it" test "$status" -eq 0 \
  -a "$(state '.classification.detected | join(",")')" = "sync"
task back S1 --reason "The layer rules change too" > /dev/null
# The layer rules live under .dev/, which the stand-in excludes, so their change is committed
echo "TandemKit -> GuideKit" > "$REPO/.dev/kit-dependencies.txt"
git -C "$REPO" add -f .dev/kit-dependencies.txt
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change the layer rules"
output="$(task classify design --risk sync --reason "Sync only")"
status=$?
expect "Each detected risk must be classified" test "$status" -eq 1 -a -n "$(grep -F -- "--risk boundaries" <<< "$output")"
output="$(task classify design --risk sync --risk boundaries --reason "A new sync dependency")"
status=$?
expect "A design task goes to S2, by the session" test "$status" -eq 0 \
  -a "$(state '.stages[1] | "\(.status) \(.by.model) \(.by.effort)"')" = "active claude-opus-5-5 high" \
  -a "$output" = "S1 completed: design, for sync, boundaries. Then run flow.sh again." \
  -a -n "$(task status | grep -F "Classification: design, for sync, boundaries: A new sync dependency")"
git -C "$REPO" rm --quiet -f .dev/kit-dependencies.txt
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Restore the layer rules"
rm -r "$REPO/TandemKit" "$REPO/GuideKit" "$REPO/Project.swift"

# Each design is a new version, with a copy and its content hash. S2 needs one, and an edit after it was
# recorded is recorded again before S2 completes.
output="$(task stage S2 completed)"
status=$?
expect "S2 needs a recorded design" test "$status" -eq 1 -a -n "$(grep -F "No design is recorded" <<< "$output")"
printf '# Design\nOne engine.\n' > "$TMP/design.md"
cp "$TMP/design.md" "$REPO/design.md"
output="$(task design "$REPO/design.md")"
status=$?
expect "A design in the worktree, which git neither tracks nor ignores, is refused as flow.sh --context refuses one" \
  test "$status" -eq 1 -a "$(state '.designs // [] | length')" = "0" \
  -a -n "$(grep -F "The design's file $REPO/design.md is in the worktree, which git neither tracks nor ignores, so it would go into the PR: keep it outside the worktree" <<< "$output")"
rm "$REPO/design.md"
task design "$TMP/design.md" > /dev/null
printf '# Design\nTwo engines.\n' > "$TMP/design.md"
output="$(task design "$TMP/design.md")"
expect "Each design is recorded as a new version, with a copy of what was recorded" \
  test "$(state '[.designs[].version] | join(",")')" = "1,2" -a "$(cat "$REPO/.dev/tasks/chore-hike-screen/designs/v1.md" | tail -1)" = "One engine." \
  -a "$output" = "Design v2 recorded. Then run flow.sh again." -a -n "$(task status | grep -E "^Design: v2, from /.*/design.md$")"
echo "Three engines." >> "$TMP/design.md"
output="$(task stage S2 completed)"
status=$?
expect "A design edited after it was recorded can't complete S2, and at S2 the refusal names task.sh design alone" \
  test "$status" -eq 1 -a -n "$(grep -F "changed after design v2 was recorded. Record it again: task.sh design <file>" <<< "$output")"
task design "$TMP/design.md" > /dev/null
# A design file gone from its path once recorded, as one in the worktree is once removed, reads as its copy
mv "$TMP/design.md" "$TMP/design-gone.md"
output="$(task stage S2 completed)"
status=$?
expect "A design file gone from its path once recorded reads as its copy, which completes S2" test "$status" -eq 0
mv "$TMP/design-gone.md" "$TMP/design.md"
output="$(task design "$TMP/design.md")"
status=$?
expect "A design is recorded at S2, and not between S2 and its review, which reads the version S2 recorded" \
  test "$status" -eq 1 -a "$(state '.designs | length')" = "3" \
  -a -n "$(grep -F "A design is recorded while S2 is active, and revised after its review until S4 completes: task.sh stage S2 active returns to it" <<< "$output")"
task stage S3 active > /dev/null
output="$(task stage S3 completed)"
status=$?
expect "S3 needs a review of the design" test "$status" -eq 1 -a -n "$(grep -F "No architecture review read design v3" <<< "$output")"
accept_design 1
output="$(task stage S3 completed)"
status=$?
expect "The design review's Medium finding blocks nothing: S3 completes on its review" test "$status" -eq 0
output="$(task stage S4 active)"
status=$?
expect "S4 starts with the design review's finding open, which the session revises the design by" test "$status" -eq 0 \
  -a "$(state '[.designFindings[] | "\(.id) \(.status)"] | join(",")')" = "F1 open"
printf '# Design\nOne engine per store.\n' > "$TMP/design.md"
output="$(task design "$TMP/design.md")"
status=$?
expect "Its revision is recorded at S4, and the checklist shows it" test "$status" -eq 0 -a "$output" = "Design v4 recorded. Then run flow.sh again." \
  -a -n "$(task status | grep -E "^Design: v4, from /.*/design.md, revised since review 1 read v3$")"
change TandemKit/Sources/TandemKit/SyncEngine.swift "final class SyncEngine {}"
change GuideKit/Sources/GuideKit/Models/Goals/HikeGoal.swift '    @Model final class HikeGoal {}'
output="$(task stage S4 completed)"
status=$?
expect "A risk the changes show after S1 sends the task back to classify" test "$status" -eq 1 \
  -a -n "$(grep -F "a SwiftData schema or migration change (GuideKit/Sources/GuideKit/Models/Goals/HikeGoal.swift), which the classification left out" <<< "$output")"

# A ticket's stages go in order, and only the flow's skips pass: S2–S3 by a routine classification, S7 by the
# developer. A skipped S4 would reach the PR without its tests, own-PR and left-out-risk rules
reset
task start --model claude-opus-5-5 --effort high > /dev/null
output="$(task stage S1 skipped --reason "Nothing to classify")"
status=$?
expect "S1 isn't skipped" test "$status" -eq 1 -a "$(state '.stages[0].status')" = "active" \
  -a -n "$(grep -F "Complete S1 by classifying the task" <<< "$output")"
task classify routine --reason "A fix on an established pattern" > /dev/null
output="$(task stage S5 active)"
status=$?
expect "A stage doesn't start before the ones ahead of it are done" test "$status" -eq 1 \
  -a "$(state '.stages[4].status')" = "pending" \
  -a -n "$(grep -F "S4 is pending, before S5: a ticket's stages go in order" <<< "$output")"
task stage S4 active > /dev/null
output="$(task stage S4 skipped --reason "Nothing to implement")"
status=$?
expect "S4 isn't skipped, so its gate always runs" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "S4 isn't skipped" <<< "$output")"

# A stage blocked across a switch, as S7 on a review's questions, records the new settings once it's active again:
# a GPT session's reviewer is Claude
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer '[]' '["Should the splits show the stations?"]' > /dev/null
task switch --model gpt-6.1-sol --effort xhigh --reason "The developer asked for GPT" > /dev/null
output="$(task answer 1 --reason "No, the splits show no stations")"
status=$?
expect "A stage blocked across a switch records the new settings when the answer sets it active again" \
  test "$status" -eq 0 -a "$(state '.stages[6] | "\(.status) \(.by.model) \(.by.effort)"')" = "active claude-opus-5-5 high"

# A release has its own S11–S12 checklist, apart from the ticket's, in the main checkout
before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
output="$(task start --release 1.23.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release saves its own S11–S12 checklist, and its start prints it" test "$status" -eq 0 \
  -a "$(jq -r '[.stages[].id] | join(" ")' "$MAIN/.dev/tasks/release-1.23.0.json")" = "S11 S12" \
  -a -n "$(grep -F "[>] S11 Release validation" <<< "$output")" -a -n "$(grep -F "[ ] S12 Deploy and monitor · developer" <<< "$output")" \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
output="$(task status --release 1.23)"
status=$?
expect "A release is named by its version" test "$status" -eq 1 \
  -a -n "$(grep -F "Give the release as a version, like 1.23.0" <<< "$output")"
output="$(task --release 1.23.0 status)"
status=$?
expect "--release before the command reads as after it" test "$status" -eq 0 \
  -a -n "$(grep -F "S11 Release validation" <<< "$output")"
expect "A release's checklist ends with its next command, as a ticket's flow.sh names its step" \
  test "$(tail -n 1 <<< "$output")" = "Next: complete S11, which runs validate-release first: task.sh stage S11 completed --release 1.23.0"
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 \
  "$MAIN/Scripts/task.sh" --release 9.9.9 start --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "A release started with --release before start starts" test "$status" -eq 0 \
  -a -e "$MAIN/.dev/tasks/release-9.9.9.json"
task stage S11 completed --release 1.23.0 > /dev/null
task stage S12 active --release 1.23.0 > /dev/null
output="$(task back S11 --release 1.23.0 --reason "Release validation needs another pass")"
status=$?
expect "A release returns to S11, and says so in one line, naming no flow.sh, which doesn't run a release" \
  test "$status" -eq 0 -a "$(jq -r '[.stages[].status] | join(" ")' "$MAIN/.dev/tasks/release-1.23.0.json")" = "active pending" \
  -a "$output" = "Back at S11: its results and every later stage's are invalidated."

# S11 completes only after the project's validate-release step: none is refused, a failure leaves S11 active,
# a pass completes it, and the skip above was recorded with its reason
expect "A skipped validate-release is recorded when S11 completes" \
  test "$(jq -r '.steps[0] | "\(.name) \(.stage) \(.status) \(.reason)"' "$MAIN/.dev/tasks/release-1.23.0.json")" = "validate-release S11 skipped A stand-in has no release"
configure 'del(.steps["validate-release"])' "$MAIN/.dev/config.json"
task start --release 1.24.0 --model claude-opus-5-5 --effort high > /dev/null
output="$(task stage S11 completed --release 1.24.0)"
status=$?
expect "S11 is refused without a validate-release step" test "$status" -eq 1 \
  -a "$(jq -r '.stages[0].status' "$MAIN/.dev/tasks/release-1.24.0.json")" = "active" \
  -a -n "$(grep -F "This task's config has no validate-release step" <<< "$output")"
configure '.steps["validate-release"] = "false"' "$MAIN/.dev/config.json"
task start --release 1.25.0 --model claude-opus-5-5 --effort high > /dev/null
output="$(task stage S11 completed --release 1.25.0)"
status=$?
expect "A validate-release that fails leaves S11 active" test "$status" -eq 1 \
  -a "$(jq -r '.stages[0].status' "$MAIN/.dev/tasks/release-1.25.0.json")" = "active" \
  -a "$(jq -r '.steps[-1].status' "$MAIN/.dev/tasks/release-1.25.0.json")" = "failed"
configure '.steps["validate-release"] = "true"' "$MAIN/.dev/config.json"
task start --release 1.26.0 --model claude-opus-5-5 --effort high > /dev/null
output="$(task stage S11 completed --release 1.26.0)"
status=$?
expect "A validate-release that passes completes S11, and names S12's start" test "$status" -eq 0 \
  -a "$(tail -n 2 <<< "$output")" = "S11 completed.
Next: start S12: task.sh stage S12 active --release 1.26.0" \
  -a "$(jq -r '.stages[0].status' "$MAIN/.dev/tasks/release-1.26.0.json")" = "completed" \
  -a "$(jq -r '.steps[-1] | "\(.name) \(.stage) \(.status)"' "$MAIN/.dev/tasks/release-1.26.0.json")" = "validate-release S11 passed"
# A release's stages go in order, its validation isn't skipped, and validate-release runs once nothing else keeps S11
# from completing
output="$(task stage S11 skipped --release 1.25.0 --reason "No time")"
status=$?
expect "A release's S11 isn't skipped" test "$status" -eq 1 \
  -a -n "$(grep -F "S11 validates what the release ships, so it isn't skipped: complete it, task.sh stage S11 completed --release <version>" <<< "$output")"
output="$(task stage S12 completed --release 1.25.0)"
status=$?
expect "and its S12 waits for S11" test "$status" -eq 1 \
  -a -n "$(grep -F "S11 is active, before S12: a release's stages go in order, so complete S11 first: task.sh stage S11 completed --release <version>" <<< "$output")"
task stage S12 active --release 1.26.0 > /dev/null
steps="$(jq -r '.steps | length' "$MAIN/.dev/tasks/release-1.26.0.json")"
output="$(task stage S11 completed --release 1.26.0)"
status=$?
expect "validate-release runs only once S11 can complete" test "$status" -eq 1 \
  -a "$(jq -r '.steps | length' "$MAIN/.dev/tasks/release-1.26.0.json")" = "$steps" \
  -a -n "$(grep -F "Later stages have results" <<< "$output")"

# A ticket's task starts with flow.sh, which records its ticket, and task.sh start starts a release's alone
reset
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 "$REPO/Scripts/task.sh" start \
  --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "task.sh start without --release is refused, naming flow.sh start, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen.json" \
  -a -n "$(grep -F "A ticket's starts with its ticket: flow.sh start --model <id>" <<< "$output")"

# Every write of the task's state holds the task's lock from its load to its save, so two commands at once both keep
# their records
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
for writer in 1 2; do
  (for i in $(seq 12); do "$REPO/Scripts/task.sh" classify --amend --reason "Writer $writer, $i" > /dev/null 2>&1; done) &
done
wait
expect "Two commands writing the state at once both keep every record" \
  test "$(state '.classification.amendments | length')" = "24"

# The run's record, for the run's review: the session's notes, the agents' hook's denials in the worktree and the
# review's outcome go in the run's log beside the state, which no save of the state writes over, and the anomalies
# come from the state
RUNLOG="$REPO/.dev/tasks/chore-hike-screen/run.jsonl"
reset
task start --model claude-opus-5-5 --effort high > /dev/null
before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
output="$(task note "The start refused" "the variable's path")"
status=$?
expect "A note is logged as one line with the stage, and leaves the state as it was" test "$status" -eq 0 \
  -a "$(jq -sr '.[0] | "\(.kind) \(.stage) \(.text)"' "$RUNLOG")" = "note S1 The start refused the variable's path" \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" -a -n "$(grep -F "Noted at S1" <<< "$output")"
output="$(task note " ")"
status=$?
expect "An empty note is refused, naming task.sh note" test "$status" -eq 1 \
  -a -n "$(grep -F 'Say what broke, needed a workaround or showed a skill gap: task.sh note "<what happened>"' <<< "$output")"
hook_sees "$REPO" git push --no-verify > /dev/null 2>&1
from=$?
hook_sees "$TMP" git -C "$REPO" commit --no-verify -m Splits > /dev/null 2>&1
naming=$?
hook_sees "$TMP" git -C worktree push --no-verify > /dev/null 2>&1
bare=$?
hook_sees "$TMP" git push --no-verify > /dev/null 2>&1
elsewhere=$?
expect "The hook's denials in the worktree are logged on its task, from it or naming it, and one elsewhere on none" \
  test "$from $naming $bare $elsewhere" = "2 2 2 2" \
  -a "$(jq -sr '[.[] | select(.kind == "denial") | .command] | join("; ")' "$RUNLOG")" = "git push --no-verify; git -C $REPO commit --no-verify -m Splits; git -C worktree push --no-verify" \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
commit HikeScreen.swift "struct HikeScreen {}"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
echo "exit 1" > "$TMP/checks/test"
task check > /dev/null
echo "true" > "$TMP/checks/test"
checked="$(git -C "$REPO" rev-parse HEAD | cut -c 1-7)"
output="$(task run-review)"
status=$?
lines="$(grep '^- ' <<< "$output")"
expect "run-review lists the notes, the denials and a failed check, oldest first, with no review yet" \
  test "$status" -eq 0 -a "$(wc -l <<< "$lines" | tr -d ' ')" = "5" \
  -a -n "$(head -n 1 <<< "$lines" | grep -F "Note at S1: The start refused the variable's path")" \
  -a -n "$(tail -n 1 <<< "$lines" | grep -F "Check test on $checked: failed. It exited with 1")" \
  -a -n "$(grep -F "The run's review: not reviewed" <<< "$output")" -a -n "$(grep -F "Record it once reviewed" <<< "$output")"
output="$(task run-review --logged "$TMP/missing.md")"
status=$?
expect "--logged refuses a note it can't read, naming it" test "$status" -eq 1 \
  -a -n "$(grep -F "No ticket note can be read at $TMP/missing.md" <<< "$output")"
output="$(task run-review --nothing-to-log)"
status=$?
expect "--nothing-to-log needs what the review looked at" test "$status" -eq 1 \
  -a -n "$(grep -F "Say what the run's review looked at" <<< "$output")"
output="$(task status --logged "$TMP/ticket.md")"
status=$?
expect "--logged and --nothing-to-log belong to run-review" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--logged and --nothing-to-log record the run's review" <<< "$output")"
cp "$TMP/ticket.md" "$TMP/summit-06-sync.md"
output="$(task run-review --logged "$TMP/ticket.md" "$TMP/summit-06-sync.md")"
status=$?
expect "run-review refuses a note given without its own --logged, recording no review" test "$status" -eq 1 \
  -a -n "$(grep -F "Give each note its own --logged, which $TMP/summit-06-sync.md lacks" <<< "$output")" \
  -a "$(jq -s '[.[] | select(.kind == "review")] | length' "$RUNLOG")" = "0"
output="$(task run-review --logged "$TMP/summit-06-sync.md" --logged "$TMP/./summit-06-sync.md")"
status=$?
expect "run-review refuses a note given twice, however its path is spelled, recording no review" test "$status" -eq 1 \
  -a -n "$(grep -F "$TMP/./summit-06-sync.md is given twice: --logged names each note once" <<< "$output")" \
  -a "$(jq -s '[.[] | select(.kind == "review")] | length' "$RUNLOG")" = "0"
cp "$TMP/ticket.md" "$TMP/summit-07-sync.md"
(task run-review --logged "$TMP/summit-07-sync.md" > "$TMP/first.out"; echo "$?" > "$TMP/first.status") &
(task run-review --nothing-to-log --reason "The record" > "$TMP/second.out"; echo "$?" > "$TMP/second.status") &
wait
expect "Two outcomes at once: one is recorded, the other refused, and the log holds one" \
  test "$(cat "$TMP/first.status" "$TMP/second.status" | sort | tr '\n' ' ')" = "0 1 " \
  -a "$(jq -s '[.[] | select(.kind == "review")] | length' "$RUNLOG")" = "1" \
  -a -n "$(cat "$TMP/first.out" "$TMP/second.out" | grep -F "The run's review is recorded already")"

# -- ends the options, as in POSIX tools, so a note's text can start with a dash: without it the text is refused as
# an unknown option, and the refusal names --
reset
task start --model claude-opus-5-5 --effort high > /dev/null
output="$(task note "--coverage was dropped at S6")"
status=$?
expect "A note that starts with a dash is refused as an option, saying to put it after --, and notes nothing" \
  test "$status" -eq 1 -a ! -s "$RUNLOG" \
  -a -n "$(grep -F 'Unknown option: --coverage was dropped at S6. A text that starts with a dash goes after --: task.sh note -- "<text>"' <<< "$output")"
task note -- "--coverage was dropped at S6" > /dev/null
task note -- --help > /dev/null
task note -- -h --reason "isn't an option here" > /dev/null
expect "After --, a note takes its text whole: one that starts with a dash, --help, and an option's name" test \
  "$(jq -sr '[.[] | .text] | join(" | ")' "$RUNLOG")" = "--coverage was dropped at S6 | --help | -h --reason isn't an option here"
NOTES="$(wc -l < "$RUNLOG" | tr -d ' ')"
output="$(task note the -h option broke)"
status=$?
expect "A -h among a note's words isn't the usage's: it's refused as a text's dash word, naming --, and notes nothing" \
  test "$status" -eq 1 -a "$(wc -l < "$RUNLOG" | tr -d ' ')" = "$NOTES" -a -z "$(grep -F "Usage: task.sh" <<< "$output")" \
  -a -n "$(grep -F 'Unknown option: -h. A text that starts with a dash goes after --: task.sh note -- "<text>"' <<< "$output")"
output="$(task classify routine --reason --help)"
status=$?
expect "A reason that is --help is the reason, not the usage" test "$status" -eq 0 \
  -a "$(state '.classification.reason')" = "--help" -a -z "$(grep -F "Usage: task.sh" <<< "$output")"
output="$(task back S1 --reason "Reads as text" -- --by developer)"
status=$?
expect "After --, another command's option is text too, so a return isn't the developer's, which needs a PR" \
  test "$status" -eq 0 -a "$(state '.directed')" = "null" -a "$(state '.stages[0].status')" = "active"
output="$(task note --help -- "text")"
expect "Before --, --help prints the usage, which shows -- for a note and among the options" \
  test -n "$(grep -F 'note [--] "<what happened>"' <<< "$output")" \
  -a -n "$(grep -F -- "--                   End the options: what follows is text" <<< "$output")"

# A log with fragments a write cut short leaves, one in the middle of a character, still reads every whole entry
# around them, an earlier review among them
reset
task start --model claude-opus-5-5 --effort high > /dev/null
mkdir -p "$REPO/.dev/tasks/chore-hike-screen"
printf '{"kind": "note", "text": "Cut sh' > "$RUNLOG"
task note "After the fragment" > /dev/null
task run-review --nothing-to-log --reason "the record after a fragment" > /dev/null
printf '\n{"kind": "note", "text": "Cut at \xe2\x80' >> "$RUNLOG"
task note "After the cut character" > /dev/null
output="$(task run-review)"
second="$(task run-review --nothing-to-log --reason "Again")"
expect "Fragments in the log, one mid-character, leave the notes and the review around them readable" \
  test -n "$(grep -F "Note at S1: After the fragment" <<< "$output")" \
  -a -n "$(grep -F "Note at S1: After the cut character" <<< "$output")" \
  -a -n "$(grep -F "The run's review: nothing to log: the record after a fragment" <<< "$output")" \
  -a -n "$(grep -F "The run's review is recorded already" <<< "$second")"

# A release's S12, once completed, prints the run's record and outcome, which the release's own record keeps after it
task start --release 1.27.0 --model claude-opus-5-5 --effort high > /dev/null
task note --release 1.27.0 "The archive's upload stalled" > /dev/null
# A leading --release reads as an option of the command's, before the -- that ends them
task --release 1.27.0 note -- "-x was refused" > /dev/null
task stage S11 completed --release 1.27.0 > /dev/null
output="$(task stage S12 active --release 1.27.0)"
expect "S12's start names its completion, on the developer's word" test "$(tail -n 1 <<< "$output")" \
  = "Next: complete S12, on the developer's word that the release is out: task.sh stage S12 completed --release 1.27.0"
output="$(task stage S12 completed --release 1.27.0)"
status=$?
expect "A release's S12 completion prints its notes, not reviewed yet, and how to record the review" \
  test "$status" -eq 0 -a -n "$(grep -F "Note at S11: The archive's upload stalled" <<< "$output")" \
  -a -n "$(grep -F "Note at S11: -x was refused" <<< "$output")" \
  -a -n "$(grep -F "The run's review: not reviewed" <<< "$output")" \
  -a -n "$(grep -F "Record it once reviewed: task.sh run-review --release 1.27.0 --logged <ticket note>, once for each note, or task.sh run-review --release 1.27.0 --nothing-to-log --reason <what it looked at>" <<< "$output")"
unreviewed="$(task status --release 1.27.0)"
output="$(task run-review --release 1.27.0 --nothing-to-log --reason "the release's record")"
status=$?
expect "A release's review is recorded after its S12, on its own log" test "$status" -eq 0 \
  -a "$(jq -sr '.[-1].kind' "$MAIN/.dev/tasks/release-1.27.0/run.jsonl")" = "review"
expect "A completed release's checklist names the run's review until it's recorded, and nothing after" \
  test "$(tail -n 1 <<< "$unreviewed")" = "Next: review the run (run-review skill): task.sh run-review --release 1.27.0" \
  -a -z "$(task status --release 1.27.0 | grep -F "Next:")"
# A release the developer chose not to deploy ends as a deployed one does, with its run's review
task start --release 1.28.0 --model claude-opus-5-5 --effort high > /dev/null
task stage S11 completed --release 1.28.0 > /dev/null
task stage S12 active --release 1.28.0 > /dev/null
output="$(task stage S12 skipped --release 1.28.0)"
expect "A release's skip without what the developer said names its form with --release" test "$?" -eq 1 \
  -a -n "$(grep -F "task.sh stage S12 skipped --reason <what they said> --release <version>" <<< "$output")"
output="$(task stage S12 skipped --release 1.28.0 --reason "The developer: this one isn't deployed")"
expect "A skipped S12 names the run's review, as a completed one does" test "$(tail -n 1 <<< "$output")" \
  = "Next: review the run (run-review skill): task.sh run-review --release 1.28.0"
# A release's start reads the session's effort from its shell, as a ticket's does
env -u CODEX_THREAD_ID CLAUDE_EFFORT=xhigh CLAUDECODE=1 \
  "$MAIN/Scripts/task.sh" start --release 1.29.0 --model claude-opus-5-5 > /dev/null 2>&1
expect "A release's start without --effort reads Claude Code's CLAUDE_EFFORT" \
  test "$(jq -r '.session.effort' "$MAIN/.dev/tasks/release-1.29.0.json")" = "xhigh"
# A level the family lacks, read from the shell, is refused naming where it came from, and the way on
output="$(env -u CODEX_THREAD_ID CLAUDE_EFFORT=ultra CLAUDECODE=1 \
  "$MAIN/Scripts/task.sh" start --release 1.30.0 --model claude-opus-5-5 2>&1)"
expect "A start refused for a level it read from CLAUDE_EFFORT names the variable, and starts nothing" \
  test "$?" -eq 1 -a ! -e "$MAIN/.dev/tasks/release-1.30.0.json" \
  -a -n "$(grep -F "claude models have no ultra effort. Use one of: low, medium, high, xhigh, max. The start read ultra from CLAUDE_EFFORT, with no --effort given: pass --effort <level>" <<< "$output")"
# The main checkout starts no ticket's task: a command with none there is a release's without its version, or a
# ticket's run from the wrong folder
main_says="No task is saved for main, and this is the main checkout: a ticket's task is its worktree's, so run this there, by its path, and a release's is task.sh <command> --release <version>"
output="$("$MAIN/Scripts/task.sh" status 2>&1)"
expect "A command with no task in the main checkout names the worktree and a release's command, not a start it refuses" \
  test "$?" -eq 1 -a -z "$(grep -F "flow.sh start" <<< "$output")" -a -n "$(grep -F "$main_says" <<< "$output")"
# The commands that take no --release say the same there, naming the one that does. gh is a stand-in publish.sh
# and merged.sh find on the PATH and never reach
mkdir -p "$TMP/gh" && printf '#!/bin/bash\nexit 1\n' > "$TMP/gh/gh" && chmod +x "$TMP/gh/gh"
for command in flow publish "review code" merged; do
  output="$(cd "$MAIN" && env PATH="$TMP/gh:$PATH" ./Scripts/dev $command 2>&1)"
  expect "and so does $command, which takes no --release" test "$?" -eq 1 -a -n "$(grep -F "$main_says" <<< "$output")"
done
# A release's command in a linked worktree says where its task runs, and names no start the worktree refuses
output="$("$REPO/Scripts/task.sh" status --release 9.8.7 2>&1)"
expect "A release's command in a linked worktree says its task runs in the main checkout" test "$?" -eq 1 \
  -a -n "$(grep -F "No task is saved for release-9.8.7. A release's task runs in the main checkout: task.sh start --release <version> --model <id> [--effort <level>]" <<< "$output")"
output="$("$MAIN/Scripts/task.sh" --release 1.29.0 2>&1)"
expect "Options with no command ask for one" test "$?" -eq 1 \
  -a -n "$(grep -F "Give a command with its options: task.sh <command> [--release <version>] [options]" <<< "$output")"

# Checks run on a commit, record each result with it, and S5 completes only when every one passed on it
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
echo "struct HikeSplits {}" > "$REPO/HikeSplits.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Add the splits"
HEAD_COMMIT="$(git -C "$REPO" rev-parse HEAD)"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
echo "// not committed" >> "$REPO/HikeSplits.swift"
output="$(task check)"
status=$?
expect "Checks refuse uncommitted changes" test "$status" -eq 1 -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F "Commit the changes first" <<< "$output")"
git -C "$REPO" checkout --quiet -- .
echo 'echo "the build log"; exit 4' > "$TMP/checks/build"
output="$(task check)"
status=$?
expect "A failing check stops the checks, with its log and exit code" test "$status" -eq 1 \
  -a "$(state '[.checks[] | "\(.name)=\(.status)"] | join(" ")')" = "check=passed build=failed" \
  -a "$(state '.checks[1] | "\(.commit) \(.reason)"')" = "$HEAD_COMMIT It exited with 4" \
  -a -n "$(grep -F "the build log" <<< "$output")" -a "$(cat "$(state '.checks[1].log')")" = "the build log" \
  -a -n "$(grep -F "Its log: .dev/tasks/chore-hike-screen/checks/2-build.log" <<< "$output")" \
  -a -n "$(grep -x "✅ check passed" <<< "$output")" -a -z "$(grep -F "The log is in" <<< "$output")"
output="$(task stage S5 completed)"
status=$?
expect "S5 can't complete with a check that didn't pass on the commit" test "$status" -eq 1 \
  -a -n "$(grep -F "build, test didn't pass on ${HEAD_COMMIT:0:7}" <<< "$output")"
echo "true" > "$TMP/checks/build"
output="$(task check build test)"
status=$?
expect "The checks named run again, and S5 completes on their last results" test "$status" -eq 0 \
  -a "$(state '.checks | length')" = "4" -a "$(grep -c "passed$" <<< "$output")" = "2" \
  -a "$(tail -n 1 <<< "$output")" = "The checks' results are recorded. Then run flow.sh again." \
  -a "$(task stage S5 completed)" = "S5 completed. Then run flow.sh again." -a -n "$(task status | grep -F "[x] S5")"

# Another runner holds the worktree's lock, as a background flow.sh does at S5: a check beside it is refused, naming it,
# so two runs never write one log
python3 -I -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); f.truncate(0); f.write("flow.sh (process 4242)\n")
f.flush(); print("held", flush=True); time.sleep(20)' "$REPO/.dev/tasks/flow.lock" > "$TMP/held" &
holder=$!
until grep -q held "$TMP/held" 2> /dev/null; do sleep 0.1; done
output="$(task check)"
status=$?
kill "$holder" 2> /dev/null
wait "$holder" 2> /dev/null
expect "A check while another runner holds the worktree's lock is refused, naming it, and records nothing" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "4" \
  -a -n "$(grep -F "flow.sh (process 4242) is already advancing this worktree's task. One runs at a time." <<< "$output")"

# A check that changes the sources, as a formatter does, didn't check the commit to review
task back S5 --reason "Format the screen" > /dev/null
echo "echo '// formatted' >> HikeScreen.swift" > "$TMP/checks/check"
output="$(task check)"
status=$?
expect "A check that changes the sources doesn't pass, saying the worktree changed by the check or another edit" \
  test "$status" -eq 1 -a "$(state '.checks[-1] | "\(.name) \(.status)"')" = "check changed-sources" \
  -a -n "$(grep -F "The worktree changed while it ran, by the check or by another edit. Commit the changes" <<< "$output")"
output="$(task stage S5 completed)"
status=$?
expect "S5 can't complete on a worktree with changes" test "$status" -eq 1 -a -n "$(grep -F "Commit the changes, then check" <<< "$output")"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Format"
echo "true" > "$TMP/checks/check"
output="$(task stage S5 completed)"
status=$?
expect "The formatted commit goes back through S4's rules before its checks" test "$status" -eq 1 \
  -a -n "$(grep -F "S4 completed on another tree than $(git -C "$REPO" rev-parse --short=7 HEAD)'s" <<< "$output")"
echo "git -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m Sneaked" > "$TMP/checks/build"
output="$(task check)"
status=$?
expect "A check during which the commit changed doesn't pass" test "$status" -eq 1 \
  -a "$(state '.checks[-1] | "\(.name) \(.status) \(.reason)"')" = "build failed The commit changed while it ran"
echo "true" > "$TMP/checks/build"
output="$(task check bogus)"
status=$?
expect "An unknown check is refused" test "$status" -eq 1 -a -n "$(grep -F "No check bogus. Use: check, build, test" <<< "$output")"

# A size check whose own diff fails, scoped to its process, as S5 runs it: S5 records it failed, with the size
# command's own error in its log, records no size approval, and doesn't complete
reset
configure '.steps.check = [{name: "size", command: "env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.algorithm GIT_CONFIG_VALUE_0=bogus ./Scripts/pr-size.sh"}]'
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
commit notes.txt "The splits, noted"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
output="$(task check size)"
status=$?
expect "A size check whose diff fails is recorded failed at S5, with the diff's error in its log, and no approval" \
  test "$status" -eq 1 -a "$(state '.checks[-1] | "\(.name)=\(.status)"')" = "size=failed" \
  -a -n "$(grep -F "git diff failed, so the PR size can't be counted." "$(state '.checks[-1].log')")" \
  -a "$(state '.sizeApprovals // [] | length')" = "0" \
  -a "$(state '.stages[] | select(.id == "S5") | .status')" = "active"

# S4 records the tree its rules read, and S5 and the candidate refuse a commit S4 didn't complete on, which goes back
# through S4 first
reset
at_s6
expect "S4 records the tree it completed on" test "$(state '.stages[3].tree')" = "$(git -C "$REPO" rev-parse 'HEAD^{tree}')"
task back S5 --reason "A late fix" > /dev/null
commit HikeScreen.swift "// a late fix"
task check > /dev/null
output="$(task stage S5 completed)"
status=$?
expect "A commit S4 didn't complete on doesn't complete S5, though its checks passed" test "$status" -eq 1 \
  -a "$(state '.stages[4].status')" = "active" \
  -a -n "$(grep -F "S4 completed on another tree than $(git -C "$REPO" rev-parse --short=7 HEAD)'s, so its rules haven't seen this commit" <<< "$output")"
task back S4 --reason "The late fix" > /dev/null
task stage S4 completed > /dev/null
output="$(task stage S5 completed)"
status=$?
expect "Once S4 completes on it, S5 does" test "$status" -eq 0 \
  -a "$(state '.stages[3].tree')" = "$(git -C "$REPO" rev-parse 'HEAD^{tree}')" -a "$(state '.stages[4].status')" = "completed"
# S6 hasn't started, and S7 waits for the candidate it records
output="$(task stage S7 active)"
status=$?
expect "S7 waits for a candidate" test "$status" -eq 1 -a -n "$(grep -F "S7 reviews the candidate S6 recorded" <<< "$output")"
task stage S6 active > /dev/null
commit HikeScreen.swift "// a note at S6"
task check > /dev/null
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "A commit at S6 that S4 didn't complete on is refused its candidate" test "$status" -eq 1 \
  -a "$(state '.candidates // [] | length')" = "0" -a -n "$(grep -F "S4 completed on another tree than" <<< "$output")"

# The candidate: S6 records the commit, its base, its checks, and its diff, and completes only that way
reset
at_s6
CANDIDATE="$(git -C "$REPO" rev-parse HEAD)"
output="$(task stage S6 completed)"
status=$?
expect "S6 completes only by recording the candidate" test "$status" -eq 1 -a -n "$(grep -F "recording the candidate: task.sh candidate" <<< "$output")"
output="$(task candidate --no-ui)"
status=$?
expect "A candidate without UI says why nothing a screen shows changed" test "$status" -eq 1 \
  -a "$(state '.candidates // [] | length')" = "0"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "The candidate records the commit, its base, its checks, and its diff" test "$status" -eq 0 \
  -a "$(state '.candidates[0] | "\(.id) \(.commit) \(.base) \(.ui.applies) \([.checks[].name] | join(","))"')" \
  = "1 $CANDIDATE $(git -C "$REPO" merge-base origin/main HEAD) false build,check,test" \
  -a "$(state '.stages[5] | "\(.status) \(.candidate)"')" = "completed $CANDIDATE" \
  -a "$output" = "Candidate 1 recorded: ${CANDIDATE:0:7}, without UI. Then run flow.sh again." \
  -a -n "$(task status | grep -F "[x] S6  Review candidate snapshot · ${CANDIDATE:0:7}")" \
  -a -n "$(grep "^+struct HikeScreen {}" "$(state '.candidates[0].diff')")"
# A visual one is recorded without its captures, which follow its code review at S7, so a code fix never takes them
# again, and need one there
reset
at_s6
CANDIDATE="$(git -C "$REPO" rev-parse HEAD)"
output="$(task candidate)"
status=$?
expect "A visual candidate is recorded without its captures, which follow its code review" test "$status" -eq 0 \
  -a "$(state '.candidates[0].ui | tojson')" = '{"applies":true}' \
  -a "$output" = "Candidate 1 recorded: ${CANDIDATE:0:7}, whose captures follow its code review. Then run flow.sh again."
output="$(task captures)"
status=$?
expect "Its captures are recorded at S7" test "$status" -eq 1 \
  -a -n "$(grep -F "A candidate's captures are recorded while S7 is active, once its code review is answered: flow.sh says when" <<< "$output")"
task stage S7 active > /dev/null
output="$(task captures)"
status=$?
expect "and need one of the candidate" test "$status" -eq 1 -a "$(state '.candidates[0].ui.captures')" = "null" \
  -a -n "$(grep -F "No UI capture shows ${CANDIDATE:0:7}" <<< "$output")"

# In a project, the checks run on a commit that holds what install writes from its config and framework, here this
# repository's files: a config that changes it, as a check added without install, fails before any check runs,
# naming the file and install, and passes once install's changes are committed. Every case above has neither a
# framework linked nor a thin package, so nothing is compared. The case leaves the branch, its hooks and the link as
# it found them
reset
setup_head="$(git -C "$REPO" rev-parse HEAD)"
FRAMEWORK="$(cd "$SCRIPTS/.." && pwd -P)"
# install_setup: install on this repository's files, with the git hooks it sets off, and its changes committed
install_setup() {
  (cd "$REPO" && DEV_FLOW_PATH="$FRAMEWORK" ./Scripts/dev install > /dev/null 2>&1)
  git -C "$REPO" config --unset core.hooksPath
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Set up on the framework"
}
install_setup
# The link install wrote is the override's, which the checks run on while DEV_FLOW_PATH names it
export DEV_FLOW_PATH="$FRAMEWORK"
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit HikeScreen.swift "struct HikeScreen {}"
task stage S4 active > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
output="$(task check)"
status=$?
expect "A project's checks pass on a commit that holds what install writes" test "$status" -eq 0 \
  -a "$(state '.checks | length')" = "3"
jq --arg dir "$TMP/checks" '.steps.check += [{name: "lint", command: "bash \($dir)/check"}]' "$CONFIG" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$CONFIG"
output="$(task check)"
status=$?
expect "A config that changes what install writes, as a check added without install, fails before any check runs, naming the file and install" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "3" \
  -a -n "$(grep -F "AGENTS.md's dev-flow-work block differs from version" <<< "$output")" \
  -a -n "$(grep -F "Run ./Scripts/dev install, then commit what it changes" <<< "$output")"
install_setup
output="$(task check)"
status=$?
expect "Once install's changes are committed, the checks run and pass" test "$status" -eq 0 \
  -a "$(state '.checks | length')" = "6"
# Once DEV_FLOW_PATH is unset, the link it left holds files other than the pin's: S5 names install
unset DEV_FLOW_PATH
output="$(task check)"
status=$?
expect "A framework link an earlier DEV_FLOW_PATH left fails before any check runs, once it's unset, naming install" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "6" \
  -a -n "$(grep -F ".dev/framework links to $FRAMEWORK, which an earlier DEV_FLOW_PATH left, and it's unset: run ./Scripts/dev install" <<< "$output")"
# A thin package pins the framework install links, so a project's checkout without the link was never set up
mkdir -p "$REPO/Scripts/Tool" && echo "// swift-tools-version: 6.0" > "$REPO/Scripts/Tool/Package.swift"
rm "$REPO/.dev/framework"
output="$(task check)"
status=$?
expect "A thin package with no framework linked fails before any check runs, naming the link and install" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "6" \
  -a -n "$(grep -F "No framework is linked at .dev/framework, so the setup can't be compared with what install writes: run ./Scripts/dev install" <<< "$output")"
rm -r "$REPO/Scripts/Tool"
git -C "$REPO" reset --quiet --hard "$setup_head"

# A config a start would refuse: S4's completion refuses it, naming what the start refuses, and so does S5 before
# any check runs, so no ticket merges a config that refuses every later start, its fix's included
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit HikeScreen.swift "struct HikeScreen {}"
task stage S4 active > /dev/null
configure '.risks.schema.detect = "@Model|(Schema"'
output="$(task stage S4 completed)"
status=$?
expect "S4 doesn't complete on a config a start would refuse, naming what it refuses" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F ".dev/config.json would refuse every later start, the next one of this project's included:" <<< "$output")" \
  -a -n "$(grep -F -- "- risks.schema.detect in .dev/config.json is neither a pattern nor detectors the flow knows" <<< "$output")"
cp "$TMP/workflow.json" "$CONFIG"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
configure 'del(.checklists.release)'
output="$(task check)"
status=$?
expect "and S5 refuses one a release's start would refuse, before any check runs" test "$status" -eq 1 \
  -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F -- "- .dev/config.json has no release checklist" <<< "$output")"
cp "$TMP/workflow.json" "$CONFIG"
configure '.families = {}'
output="$(task check)"
status=$?
expect "and one with no families, which no session's start resolves" test "$status" -eq 1 \
  -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F -- "- .dev/config.json has no families, so no session's start resolves" <<< "$output")"
cp "$TMP/workflow.json" "$CONFIG"
configure '.families.claude.reviewer.effort = "max"'
output="$(task check)"
status=$?
expect "and one whose reviewer a session of its family's start wouldn't resolve, by the start's own rules" \
  test "$status" -eq 1 -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F -- "- gpt models have no max effort" <<< "$output")"
echo "{" > "$CONFIG"
output="$(task check)"
status=$?
expect "as it does a config that doesn't parse, naming it" test "$status" -eq 1 -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F ".dev/config.json can't be read" <<< "$output")"

# A visual candidate's captures are the ones the session kept with evidence.sh add, recorded at S7 by task.sh captures,
# which runs no step for them: a config's verify-ui, which an earlier version ran, is read by nothing
reset
configure '.steps["verify-ui"] = "false"'
at_s6
printf "shot" > "$TMP/shot.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
visual_at_s7
output="$(task captures)"
status=$?
expect "A visual candidate takes the captures the session kept, and runs no step, a config's verify-ui included" \
  test "$status" -eq 0 \
  -a "$(state '.candidates[0].ui | "\(.applies) \(.captures | length) \(.captures[0].kind) \(.captures[0].caption) \(.step // "none")"')" = "true 1 simulator Home none" \
  -a "$(state '.steps // [] | length')" = "0" -a "$output" = "Candidate 1's captures are recorded: 1 capture(s). Then run flow.sh again, which has its UI reviewed."
# The candidate's gates that read no capture, as every check passed on the commit, pass before it writes anything
reset
at_s6
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Later"
output="$(task candidate)"
status=$?
expect "A commit no check passed on is refused its candidate, which writes nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-hike-screen/candidates" \
  -a -n "$(grep -F "didn't pass on $(git -C "$REPO" rev-parse --short=7 HEAD). Run: task.sh check" <<< "$output")"
# A capture the session dropped is left out of the captures, and the candidate records it for the reviewer; alone,
# once dropped, it leaves no capture
reset
at_s6
printf "before" > "$TMP/before.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
"$REPO/Scripts/evidence.sh" add simulator "$TMP/before.png" --caption "Home, before the fix" > /dev/null 2>&1
visual_at_s7
"$REPO/Scripts/evidence.sh" drop 2 --reason "Taken before the fix" > /dev/null 2>&1
output="$(task captures)"
status=$?
expect "A dropped capture is left out of the candidate's, which records it" test "$status" -eq 0 \
  -a "$(state '[.candidates[0].ui.captures[].id] | map(tostring) | join(" ")')" = "1" \
  -a "$(state '[.candidates[0].ui.dropped[] | "\(.id) \(.dropped.reason)"] | join(", ")')" = "2 Taken before the fix"
reset
at_s6
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
visual_at_s7
"$REPO/Scripts/evidence.sh" drop 1 --reason "Taken before the fix" > /dev/null 2>&1
output="$(task captures)"
status=$?
expect "and with a dropped one alone, the candidate has no capture" test "$status" -eq 1 \
  -a -n "$(grep -F "No UI capture shows" <<< "$output")" -a "$(state '.candidates[0].ui.captures')" = "null"
# Back to the candidate the review cases below continue from
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null

# S7 completes on a review of that candidate, with no question or blocking finding, while the worktree holds it, and
# is skipped only on the developer's decision. A review's questions block it, as the checklist shows, until the
# developer's answer is recorded
task stage S7 active > /dev/null
output="$(task stage S7 completed)"
status=$?
expect "S7 needs a review of the candidate" test "$status" -eq 1 -a -n "$(grep -F "No review covers the candidate" <<< "$output")"
output="$(task stage S7 skipped)"
status=$?
expect "S7 isn't skipped without the developer's decision, which the refusal asks for" test "$status" -eq 1 \
  -a "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "Give the developer's decision: task.sh stage S7 skipped --reason <what they said>" <<< "$output")"
answer "[$(finding High)]" > /dev/null
output="$(task stage S7 completed)"
status=$?
expect "A Critical or High finding keeps S7 open" test "$status" -eq 1 -a -n "$(grep -F "F1 block the candidate" <<< "$output")"
answer '[]' '["Should the splits show the stations?"]' "[$(earlier F1 fixed)]" > /dev/null
output="$(task stage S7 completed)"
status=$?
expect "Questions for the developer keep S7 open" test "$status" -eq 1 \
  -a -n "$(grep -F "S7 is blocked: Review 1 asks the developer: Should the splits show the stations?" <<< "$output")" \
  -a -n "$(grep -F "answer 1 --reason <what they said>" <<< "$output")"
expect "The checklist shows S7 blocked on the review's questions" \
  test -n "$(task status | grep -F "[!] S7  Independent local review · blocked: Review 1 asks the developer: Should the splits show the stations?")"
task answer 1 --reason "No, the splits show no stations" > /dev/null
answer > /dev/null
echo "// later" >> "$REPO/HikeScreen.swift"
output="$(task stage S7 completed)"
status=$?
expect "An uncommitted change after the review keeps S7 open, naming its removal, or its commit before the return" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "The worktree holds changes no commit has, so it isn't candidate 1 (" <<< "$output")" \
  -a -n "$(grep -F "Remove what isn't the candidate's, such as a note of the session's, and run this again; or commit what is, then check it from S5: task.sh back S5 --reason <why>" <<< "$output")"
git -C "$REPO" checkout --quiet -- .
output="$(task stage S7 completed)"
status=$?
expect "An accepted review of the candidate completes S7" test "$status" -eq 0 \
  -a -n "$(task status | grep -F "[x] S7  Independent local review · reviewer · review 1, through codex: code accepted, UI/UX not applicable")"

# A review's answer recorded by hand is refused, and S7 still needs a review: only review.sh records one, and only
# publish.sh a PR
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
echo '{"summary": "The candidate", "code": {"summary": "The code", "findings": []},
  "ui": {"summary": "The UI", "findings": []}, "earlier": [], "questions": []}' > "$TMP/answer.json"
output="$(task reviewed 1 1 "$TMP/answer.json")"
status=$?
expect "A review's answer recorded by hand is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown command: reviewed" <<< "$output")" -a "$(state '.stages[6].review')" = "null"
output="$(task stage S7 completed)"
status=$?
expect "S7 still needs a review" test "$status" -eq 1 -a -n "$(grep -F "No review covers the candidate" <<< "$output")"
output="$(task published 151 https://github.com/example/summit-ios/pull/151)"
status=$?
expect "A PR recorded by hand is refused" test "$status" -eq 1 -a "$(state '.pr')" = "null" \
  -a -n "$(grep -F "Unknown command: published" <<< "$output")"

# A recheck that also names a finding it remembers from an earlier run, no longer open, passes: it accounts for
# every open one
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding High)]" > /dev/null
output="$(task back S4 --reason "Fix F1")"
expect "The checklist counts a review the return invalidated, though its stage was still active" \
  test "$(state '.stages[6].history[0].status')" = "active" \
  -a -n "$(task status | grep -E '\] S7 .*earlier results invalidated: 1')"
next_candidate
output="$(answer '[]' '[]' "[$(earlier F7 fixed)]")"
status=$?
expect "A recheck that leaves an open finding out is refused, whatever else it names" test "$status" -eq 1 \
  -a -n "$(grep -F "accounts for earlier findings [F7], not [F1]" <<< "$output")"
output="$(answer "[$(finding High F1)]" '[]' "[$(earlier F1 remains), $(earlier F1 fixed)]")"
status=$?
expect "One that gives an open finding two statuses is refused, and the finding stays open" test "$status" -eq 1 \
  -a -n "$(grep -F "gives F1 more than one status" <<< "$output")" \
  -a "$(state '[.findings[] | "\(.id) \(.status)"] | join(", ")')" = "F1 open"
output="$(answer '[]' '[]' "[$(earlier F1 fixed), $(earlier F7 fixed)]")"
status=$?
expect "One that accounts for every open finding and one no longer open passes" test "$status" -eq 0 \
  -a "$(state '[.findings[] | "\(.id) \(.status)"] | join(", ")')" = "F1 fixed" \
  -a "$(state '.stages[6].review.code.outcome')" = "accepted"

# S8 passes only a candidate whose review, checks, and material still cover the worktree, with no finding that
# needs action. A worker that exits normally with a blocking finding can't pass it.

reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding High), $(finding Low)]" > /dev/null
output="$(task stage S8 active)"
status=$?
expect "S8 waits for S7" test "$status" -eq 1 -a -n "$(grep -F "S7 is still active. Complete it first" <<< "$output")"
output="$(task stage S8 completed)"
status=$?
expect "A review with a blocking finding doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "S8 passes the candidate S7 reviewed" <<< "$output")"
output="$(task decide F1 reject)"
status=$?
expect "A decision records what the developer decided" test "$status" -eq 1 -a "$(state '.findings[0].decision')" = "null"
output="$(task decide F7 reject --reason "The developer: wrong")"
status=$?
expect "A decision needs an open finding" test "$status" -eq 1 -a -n "$(grep -F "No finding F7 is open: task.sh status lists the findings" <<< "$output")"
task back S4 --reason "Fix F1" > /dev/null
next_candidate
output="$(answer "[$(finding Medium)]")"
status=$?
expect "A recheck that doesn't say what became of each earlier finding is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "accounts for earlier findings [], not [F1, F2]" <<< "$output")" -a "$(state '.findings | length')" = "2"
output="$(answer "[$(finding High F1)]" '[]' "[$(earlier F1 fixed), $(earlier F2 remains)]")"
status=$?
expect "A recheck lists exactly the earlier findings that remain" test "$status" -eq 1 -a -n "$(grep -F "each earlier one that remains once" <<< "$output")"
output="$(answer "[$(finding Medium), $(finding Low F2)]" '[]' "[$(earlier F1 fixed), $(earlier F2 remains)]")"
status=$?
expect "A recheck keeps each finding's id, and numbers new ones on" test "$status" -eq 0 \
  -a "$(state '[.findings[] | "\(.id) \(.severity) \(.status)"] | join(", ")')" = "F1 High fixed, F2 Low open, F3 Medium open" \
  -a "$(state '.findings[1].notes | map("\(.candidate) \(.status)") | join(", ")')" = "2 remains" \
  -a -n "$(grep -F "Findings, after 1 of 2 rounds of fixes:" <<< "$output")" \
  -a -n "$(grep -xF "  F2 Low code · HikeScreen.swift:1 · unfixed" <<< "$output")"
expect "Only a finding the fix addressed counts an unsuccessful fix" test "$(state '[.findings[].attempts] | join(" ")')" = "0 0 0" \
  -a "$(state '.fixing')" = "[]"
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
output="$(task stage S8 completed)"
status=$?
expect "A Medium finding needs a fix or the developer's decision" test "$status" -eq 1 -a -n "$(grep -F "F3 still needs action" <<< "$output")"
task decide F3 accept --reason "The developer, in the chat: the re-sort is fine for 1.23" > /dev/null
echo "// later" >> "$REPO/HikeScreen.swift"
output="$(task stage S8 completed)"
status=$?
expect "An uncommitted change after the review doesn't pass S8, which says so" test "$status" -eq 1 \
  -a -n "$(grep -F "The worktree holds changes no commit has, so it isn't candidate 2 (" <<< "$output")"
git -C "$REPO" checkout --quiet -- .
echo "false" > "$TMP/checks/test"
task check test > /dev/null
output="$(task stage S8 completed)"
status=$?
expect "A check that failed on the candidate since doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "test didn't pass on" <<< "$output")"
echo "true" > "$TMP/checks/test"
task check test > /dev/null
DIFF_FILE="$(state '.candidates[-1].diff')"
cp "$DIFF_FILE" "$TMP/diff.saved"
echo "+// not reviewed" >> "$DIFF_FILE"
output="$(task stage S8 completed)"
status=$?
expect "A diff that isn't what S6 recorded doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "diff or captures aren't what was recorded" <<< "$output")"
cp "$TMP/diff.saved" "$DIFF_FILE"
output="$(task stage S8 completed)"
status=$?
expect "S8 passes a current review with every finding fixed, decided, or Low and unfixed" test "$status" -eq 0 \
  -a "$output" = "S8 completed. Then run flow.sh again." -a -n "$(task status | grep -F "[x] S8  Final local gate")" \
  -a -n "$(task status | grep -F "  F3 Medium code · HikeScreen.swift:1 · Accepted by the developer: The developer, in the chat: the re-sort is fine for 1.23")" \
  -a -n "$(task status | grep -F "  F2 Low code · HikeScreen.swift:1 · unfixed")"

# A change the developer asks for on the PR, exactly as asked, passes S7 without a review and adds no round of fixes
output="$(task back S4 --by developer --reason "The developer: sort the splits by station")"
status=$?
expect "A change the developer asks for comes from the PR, which this task has none of" test "$status" -eq 1 \
  -a -n "$(grep -F "this task has no PR yet" <<< "$output")" -a "$(state '.stages[3].status')" = "completed"
publish > /dev/null
task stage S9 active > /dev/null
output="$(task back S4 --by codex --reason "Codex asked")"
status=$?
expect "Only the developer directs a change" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "completed"
output="$(task back S4 --by developer --reason "The developer: sort the splits by station" --fix F2)"
status=$?
expect "A change the developer asks for fixes no finding" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "completed"
output="$(task back S1 --by developer --reason "The developer: another store")"
status=$?
expect "A change the developer asks for returns to S4, S5 or S6" test "$status" -eq 1 -a -n "$(grep -F "returns to S4, S5 or S6" <<< "$output")"
# A routine task has no design to return to, so its return to S2 or S3 names S1, which classifies it again
for stage in S2 S3; do
  output="$(task back "$stage" --reason "Another store")"
  status=$?
  expect "A routine task's back $stage is refused, naming back S1" test "$status" -eq 1 \
    -a -n "$(grep -F "A routine task skips S2 and S3. To design it: task.sh back S1 --reason <why>, then task.sh classify design" <<< "$output")"
done
expect "A return the task refuses asks GitHub for nothing, so the PR stays as it is" test ! -e "$TMP/pr-ready.log"
output="$(task back S4 --by developer --reason "The developer: sort the splits by station")"
status=$?
expect "A change the developer asks for is recorded for the next candidate" \
  test "$status" -eq 0 -a "$(state '.directed.reason')" = "The developer: sort the splits by station" \
  -a "$(state '[.events[] | select(.event == "back")][-1].by')" = "developer" \
  -a -n "$(task status | grep -F "Next candidate: the change the developer asked for")"
expect "and its return marks the PR a draft, as any return from a published candidate does" \
  test "$(cat "$TMP/pr-ready.log")" = "pr ready 151 --undo" \
  -a -n "$(grep -F "PR #151 is a draft until the next publish.sh" <<< "$output")"
task stage S4 completed > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
output="$(task back S4 --reason "A change of the session's own")"
status=$?
expect "A return without the developer clears it" test "$status" -eq 0 -a "$(state '.directed')" = "null"
task stage S4 completed > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
# The session's own change waits for its review, so the developer's goes in with it, not past S7 over it
output="$(task back S4 --by developer --reason "The developer: sort the splits by station")"
status=$?
expect "A change the developer asks for is refused while a return of the session's own waits for its review" \
  test "$status" -eq 1 -a "$(state '.directed')" = "null" \
  -a -n "$(grep -F "The session's own return since the last candidate S7 passed puts its change in the next candidate too, so that candidate gets the independent review: task.sh back S4 --reason <why>" <<< "$output")"
expect "A return the task refuses, and a task already back, ask GitHub for nothing more" \
  test "$(wc -l < "$TMP/pr-ready.log" | tr -d ' ')" = "1"
# Once the reviewer read the session's change and its candidate is published, theirs passes alone
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Low F2)]" "[]" "[$(earlier F2 remains), $(earlier F3 remains)]" > /dev/null
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
publish > /dev/null
task stage S9 active > /dev/null
REVIEWED="$(state '.reviewed | length')"
task back S4 --by developer --reason "The developer: sort the splits by station" > /dev/null
task stage S4 completed > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
task back S4 --by developer --reason "The developer: and by name within one" > /dev/null
expect "A second request before the first's candidate joins its words" \
  test "$(state '.directed.reason')" = "The developer: sort the splits by station; The developer: and by name within one"
next_candidate
output="$(task stage S7 completed)"
status=$?
expect "The candidate passes S7 without a review, and adds no round of fixes" test "$status" -eq 0 \
  -a "$(state '.candidates[-1].directed.reason')" = "The developer: sort the splits by station; The developer: and by name within one" \
  -a "$(state '.directed')" = "null" -a "$(state '.reviewed | length')" = "$REVIEWED" \
  -a -n "$(task status | grep -F "[x] S7  Independent local review · reviewer · candidate $(state '.candidates[-1].id'): the change the developer asked for, not independently reviewed")"
task stage S8 active > /dev/null
output="$(task stage S8 completed)"
status=$?
expect "S8 passes it on its checks" test "$status" -eq 0 -a -n "$(task status | grep -F "[x] S8  Final local gate")"

# Only merged.sh records the merge, once it checks GitHub and origin/main: task.sh refuses S9's completion and S10
for change in "S9 completed" "S10 completed" "S10 active"; do
  # shellcheck disable=SC2086
  output="$(task stage $change)"
  status=$?
  expect "task.sh doesn't record the merge: stage $change" test "$status" -eq 1 \
    -a "$(state '[.stages[-2:][] | .status] | join(" ")')" = "pending pending" \
    -a -n "$(grep -F "which only merged.sh records" <<< "$output")"
done

# dev deploy runs the project's deploy step, and only when asked: a skip or none is refused, and so is an argument
deploy() {
  (cd "$REPO" && DEV_FLOW_SCRIPTS="$REPO/Scripts" "$DEV_FLOW_TOOL" deploy "$@" 2>&1)
}
output="$(deploy now)"
status=$?
expect "A deploy given an argument it doesn't take is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown argument: now. See --help for what it takes" <<< "$output")"
configure '.steps.deploy = {skip: "Nothing ships from here"}'
output="$(deploy)"
status=$?
expect "A skipped deploy is refused with its reason" test "$status" -eq 1 \
  -a -n "$(grep -F "This project skips deploy: Nothing ships from here" <<< "$output")"
configure 'del(.steps.deploy)'
output="$(deploy)"
status=$?
expect "A project with no deploy step is refused the deploy" test "$status" -eq 1 \
  -a -n "$(grep -F "This project has no deploy step" <<< "$output")"
printf '#!/bin/bash\necho "shipped from $(pwd)"\n' > "$REPO/Scripts/deploy.sh"
chmod +x "$REPO/Scripts/deploy.sh"
output="$(deploy)"
status=$?
expect "Scripts/deploy.sh deploys by convention, from the worktree's root" test "$status" -eq 0 \
  -a -n "$(grep -F "deploy: ./Scripts/deploy.sh (convention)" <<< "$output")" -a -n "$(grep -F "shipped from $REPO" <<< "$output")"
rm "$REPO/Scripts/deploy.sh"

# A fix returns by its finding's route: a design finding to S1 or S2
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Medium "" design), $(finding Medium)]" > /dev/null
output="$(task back S4 --reason "Fix them")"
status=$?
expect "A design finding isn't fixed in S4, and the refusal names the developer's decisions" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "completed" \
  -a -n "$(grep -F "F1 change the design, so the fix starts from S1: task.sh back S1 --reason <why>, then task.sh classify design. Or the developer decides each: task.sh decide <id> <accept|reject> --reason <what they said>" <<< "$output")"
# A finding is rejected as wrong or accepted as right but not fixed here, and no other decision is taken
for removed in "F1 defer" "F1 extend" "extend" "F1 fix" "F1 implementation"; do
  # shellcheck disable=SC2086 # the decision's words
  output="$(task decide $removed --reason "The developer: yes")"
  status=$?
  expect "decide $removed is refused, naming the decisions a finding takes" test "$status" -eq 1 \
    -a -n "$(grep -F "Record what the developer decided: task.sh decide <id> <accept|reject> --reason <what they said>, reject for a finding that is wrong and accept for one that is right but not fixed here, or task.sh decide round --reason <what they said>" <<< "$output")" \
    -a "$(state '[.findings[].decision] | map(select(. != null)) | length')" = "0"
done
output="$(task back S1 --reason "Redesign the splits")"
status=$?
expect "A design finding goes back to S1 for a routine task" test "$status" -eq 0 -a "$(state '.stages[0].status')" = "active"
output="$(task classify routine --reason "Still routine")"
status=$?
expect "A design finding's fix can't skip the design" test "$status" -eq 1 -a "$(state '.stages[0].status')" = "active" \
  -a -n "$(grep -F "F1 change the design, so its fix needs a design and its review" <<< "$output")"

# A Low finding waits unless the fix names it
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Low)]" > /dev/null
output="$(task back S4 --reason "Fix the station names" --fix F2)"
status=$?
expect "A fix names open findings only" test "$status" -eq 1 -a -n "$(grep -F "No finding F2 is open: task.sh status lists the findings" <<< "$output")"
output="$(task back S4 --reason "Fix something else")"
status=$?
expect "A fix that leaves a Low finding unfixed doesn't need the developer" test "$status" -eq 0 -a "$(state '.fixing')" = "[]"
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Low "" design)]" > /dev/null
output="$(task back S4 --reason "Fix the splits' data" --fix F1)"
status=$?
expect "A Low design finding the fix names goes back to the design" test "$status" -eq 1 -a -n "$(grep -F "F1 change the design" <<< "$output")"
task back S1 --reason "Redesign the splits' data" --fix F1 > /dev/null
output="$(task classify routine --reason "Still routine")"
status=$?
expect "Nor can its fix skip the design" test "$status" -eq 1 -a -n "$(grep -F "F1 change the design, so its fix needs a design" <<< "$output")"

# The developer accepts a finding of any severity, a High one too, as right but not fixed here, such as another
# ticket's: it's no part of the fix, and the run's review offers it to log, as it does a Low nobody fixed
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding High "" design), $(finding Medium), $(finding Low)]" > /dev/null
output="$(task decide F1 accept --reason "The developer: the sync ticket's")"
status=$?
expect "decide accept takes a High finding" test "$status" -eq 0 \
  -a "$(state '.findings[0].decision | "\(.kind) \(.reason)"')" = "accept The developer: the sync ticket's" \
  -a -n "$(grep -F "The developer's decision on F1 is recorded: accept" <<< "$output")"
output="$(task status)"
expect "The checklist gives each decision with what the developer said" \
  test -n "$(grep -xF "  F1 High code · HikeScreen.swift:1 · Accepted by the developer: The developer: the sync ticket's" <<< "$output")" \
  -a -n "$(grep -xF "  F2 Medium code · HikeScreen.swift:1 · open" <<< "$output")"
output="$(task back S4 --reason "Fix F2")"
status=$?
expect "The accepted finding is no part of the fix, which returns to S4" test "$status" -eq 0 \
  -a "$(state '.fixing | join(" ")')" = "F2" -a "$(state '.stages[3].status')" = "active"
output="$(task run-review)"
expect "run-review lists the accepted finding and the Low left unfixed, to offer the developer" \
  test -n "$(grep -xF -- "- F1 High code · HikeScreen.swift:1 · accepted by the developer: The developer: the sync ticket's" <<< "$output")" \
  -a -n "$(grep -xF -- "- F3 Low code · HikeScreen.swift:1 · left unfixed: Sort them on load" <<< "$output")" \
  -a -n "$(grep -F "The findings the run leaves, each accepted one and each Low to offer the developer to log:" <<< "$output")"
reviews() {
  if [ -e "$RUNLOG" ]; then jq -s '[.[] | select(.kind == "review")] | length' "$RUNLOG"; else echo 0; fi
}
output="$(task run-review --nothing-to-log --reason "The record")"
status=$?
expect "and records the run's review with an accepted finding left" test "$status" -eq 0 -a "$(reviews)" = "1" \
  -a -n "$(grep -F "The run's review is recorded: nothing to log: The record" <<< "$output")"
output="$(task decide F1 reject --reason "The developer: it never re-sorts")"
status=$?
expect "A later decision replaces the earlier one" test "$status" -eq 0 \
  -a "$(state '.findings[0].decision | "\(.kind) \(.reason)"')" = "reject The developer: it never re-sorts"

# Two rounds of fixes run without the developer, and a third review that still needs action stops for them, leaving
# S7 active, as S3 stops at its cap: no return starts another round until they grant one or decide each finding
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding High)]" > /dev/null
for round in 1 2; do
  task back S4 --reason "Fix F1, round $round" > /dev/null
  next_candidate
  output="$(answer "[$(finding High F1)]" '[]' "[$(earlier F1 remains)]")"
  status=$?
done
expect "A third review that still needs action stops for the developer, and leaves S7 active" test "$status" -eq 2 \
  -a "$(state '.stages[6].status')" = "active" \
  -a "$(state '[.events[] | select(.event == "stage" and .stage == "S7")] | last | .status')" = "active" \
  -a "$(state '.findings[0].attempts')" = "2" \
  -a -n "$(grep -F "F1 still needs action after 2 rounds of fixes, the most without the developer, so the developer decides: another round" <<< "$output")"
output="$(task back S4 --reason "A third fix")"
status=$?
expect "No third round of fixes without the developer" test "$status" -eq 1 -a -n "$(grep -F "after 2 rounds of fixes, the most without the developer" <<< "$output")"
# S7 set active, which lifted the cap's block before the developer decided, has nothing to lift
task stage S7 active > /dev/null
output="$(task back S4 --reason "A third fix")"
status=$?
expect "S7 set active at the cap lifts nothing: it stays active, and the third round still waits for the developer" \
  test "$status" -eq 1 -a "$(state '.stages[6].status')" = "active" -a "$(state '.stages[3].status')" = "completed" \
  -a -n "$(grep -F "F1 still needs action after 2 rounds of fixes, the most without the developer. Ask the developer:" <<< "$output")"
output="$(task decide round)"
status=$?
expect "A round needs what the developer decided" test "$status" -eq 1 -a "$(state '.grants // [] | length')" = "0"
task decide round --reason "The developer: one more round" > /dev/null
output="$(task back S4 --reason "Move the sort to the store")"
status=$?
expect "The round the developer grants runs at once" test "$status" -eq 0 -a "$(state '.stages[3].status')" = "active"
next_candidate
output="$(answer "[$(finding Medium)]" '[]' "[$(earlier F1 fixed)]")"
expect "The rounds the developer grants don't reset the count" test "$(state '.stages[6].status')" = "active" \
  -a -n "$(grep -F "Findings, after 3 of 3 rounds of fixes:" <<< "$output")"

# Only captures of the candidate's source count: an exploratory one, taken before a change to its sources,
# stays behind
reset
at_s6
printf 'old' > "$TMP/before.png"
"$REPO/Scripts/evidence.sh" add preview "$TMP/before.png" --caption "The hike screen" --sources HikeScreen.swift > /dev/null
commit HikeScreen.swift "// a fix after the capture"
task back S4 --reason "The fix" > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
visual_at_s7
output="$(task captures)"
status=$?
expect "An exploratory capture doesn't satisfy the candidate" test "$status" -eq 1 -a "$(state '.candidates[0].ui.captures')" = "null" \
  -a -n "$(grep -F "No UI capture shows $(git -C "$REPO" rev-parse HEAD | cut -c 1-7)" <<< "$output")"
printf 'new' > "$TMP/after.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/after.png" --caption "The hike screen" --sources HikeScreen.swift > /dev/null
output="$(task captures)"
status=$?
expect "The candidate takes its own captures, as copies" test "$status" -eq 0 \
  -a "$(state '.candidates[0].ui | "\(.applies) \([.captures[] | "\(.id) \(.kind)"] | join(","))"')" = "true 2 simulator" \
  -a "$(cat "$(state '.candidates[0].ui.captures[0].copy')")" = "new" \
  -a "$(state '.candidates[0].ui.captures[0].sha')" = "$(shasum -a 256 < "$TMP/after.png" | cut -d' ' -f1)" \
  -a "$(state '.candidates[0].diffSha')" = "$(shasum -a 256 < "$(state '.candidates[0].diff')" | cut -d' ' -f1)"
task back S4 --reason "A change to the totals" > /dev/null
commit HikeTotals.swift "struct HikeTotals {}"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
visual_at_s7
output="$(task captures)"
status=$?
expect "A capture whose sources a later commit didn't touch counts for it, as one taken earlier" test "$status" -eq 0 \
  -a "$(state '.candidates[1].ui.captures | map(.id) | join(",")')" = "2" \
  -a "$(state '.candidates[1].ui.captures[0].tree')" != "$(state '.candidates[1].tree')"

# Every command answers --help, with the risks a classification takes
output="$(task classify --help)"
status=$?
expect "A command's --help shows the usage and the risks" test "$status" -eq 0 \
  -a -n "$(grep -F "classify --amend --reason <why>" <<< "$output")" \
  -a -n "$(grep -F "Risks, for classify --risk <kind>:" <<< "$output")" -a -n "$(grep -E "^  schema +a SwiftData schema" <<< "$output")"

# The classification's reason is amended while S4 is active, keeping the one it replaces
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "Tiles, rows, and a toolbar button inset" > /dev/null
output="$(task classify --amend --reason "Tiles and rows")"
status=$?
expect "A classification is amended only while S4 is active" test "$status" -eq 1 \
  -a "$(state '.classification.reason')" = "Tiles, rows, and a toolbar button inset"
task stage S4 active > /dev/null
output="$(task classify --amend routine --reason "Tiles and rows")"
status=$?
expect "An amendment changes the reason alone" test "$status" -eq 1
output="$(task classify --amend --reason "Tiles and rows")"
status=$?
expect "An amendment keeps the reason it replaces, and the skipped stages give the new one" test "$status" -eq 0 \
  -a "$(state '.classification.reason')" = "Tiles and rows" \
  -a "$(state '.classification.amendments[0].reason')" = "Tiles, rows, and a toolbar button inset" \
  -a "$(state '.stages[1].reason')" = "Routine: Tiles and rows" \
  -a "$output" = "The classification's reason is amended, keeping the one it replaces. Then run flow.sh again." \
  -a -n "$(task status | grep -F "Classification: routine (amended): Tiles and rows")"

# A question asked in the chat is no wait of task.sh's: flow.sh records one at its stops
output="$(task wait --reason "Leave the Start button over Duration?")"
status=$?
expect "task.sh has no wait command" test "$status" -eq 1 -a "$(state '.waiting')" = "null" \
  -a -n "$(grep -F "Unknown command: wait. See: task.sh --help" <<< "$output")"

# The timings replay the events: each stage's time and visits, the checks, and the summary line
reset
at_s6
T='["2026-10-26T10:00:00Z", "2026-10-26T10:03:00Z", "2026-10-26T10:03:00Z", "2026-10-26T10:51:00Z", "2026-10-26T10:51:00Z",
  "2026-10-26T10:55:00Z", "2026-10-26T10:58:00Z", "2026-10-26T11:03:00Z", "2026-10-26T11:03:00Z", "2026-10-26T11:03:00Z"]'
jq --argjson t "$T" '.events |= [to_entries[] | .value + {at: $t[.key]}]
  | .checks |= [to_entries[] | .value + {started: $t[.key + 4], at: $t[.key + 5]}]' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
task back S4 --reason "Another change" > /dev/null
output="$(task timings)"
status=$?
expect "The timings give each stage's time, its visits, and the checks" test "$status" -eq 0 \
  -a -n "$(grep -xF "  S1  Requirements and risk assessment · 3m" <<< "$output")" \
  -a -n "$(grep -xF "  S4  Implementation and tests · 48m · 2 visits" <<< "$output")" \
  -a -n "$(grep -xF "  S5  Local automated checks · 12m" <<< "$output")" \
  -a -n "$(grep -F "Reviews: 0 runs, 0s · Checks: 3 runs, 12m" <<< "$output")"
output="$(task timings --summary)"
status=$?
expect "The summary is one line" test "$status" -eq 0 -a "$(wc -l <<< "$output" | tr -d ' ')" = "1" \
  -a -n "$(grep -F "S1 3m, S4 48m, S5 12m" <<< "$output")" -a -n "$(grep -F "3 check runs, 12m; 0s waiting on the developer" <<< "$output")"

# A risk whose logic the changes keep shares its PR, as a formatter's pass over the models and a view does
reset
task start --model claude-opus-5-5 --effort high > /dev/null
change GuideKit/Sources/GuideKit/Models/Goals/HikeGoal.swift '    @Attribute(.unique) var hikeID: UUID'
change HikeKit/Sources/HikeKit/HikeView.swift 'struct HikeView {}'
task classify routine --logic-unchanged schema --reason "A formatter's pass" > /dev/null
task stage S4 active > /dev/null
output="$(task stage S4 completed)"
status=$?
expect "A schema change whose logic is kept lands with other paths" test "$status" -eq 0

# More than the lines in each of enough Kits' sources shows a substantial change across several Kits. The sample
# config takes 40 lines in 3 Kits, and these cases 3 in 2. A Kit is a package, with its Package.swift, and the app's
# sources are in none
reset
configure '.risks.kits.detect = {kits: 2, lines: 3}'
task start --model claude-opus-5-5 --effort high > /dev/null
change AlphaKit/Package.swift "// swift-tools-version: 6.0"
change BetaKit/Package.swift "// swift-tools-version: 6.0"
change AlphaKit/Sources/AlphaKit/Alpha.swift "$(printf 'let alpha%s = 1\n' 1 2 3 4)"
change BetaKit/Sources/BetaKit/Beta.swift "$(printf 'let beta%s = 1\n' 1 2 3)"
change BetaKit/Tests/BetaKitTests/BetaTests.swift "$(printf 'let test%s = 1\n' 1 2 3 4)"
change Summit/Sources/Summit.swift "$(printf 'let app%s = 1\n' 1 2 3 4)"
output="$(task classify routine --reason "Two Kits, one with three lines")"
status=$?
expect "Three lines in a second Kit, with its tests and the app's, aren't a substantial change" test "$status" -eq 0 \
  -a "$(state '.classification.detected | length')" = "0"
task back S1 --reason "One more line" > /dev/null
change BetaKit/Sources/BetaKit/Beta.swift "$(printf 'let beta%s = 1\n' 1 2 3 4)"
output="$(task classify routine --reason "Two Kits")"
status=$?
expect "Four lines in each of two Kits are" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a substantial change across several Kits (AlphaKit (4 lines), BetaKit (4 lines)), so classify with: task.sh classify design --risk kits" <<< "$output")"
output="$(task classify routine --logic-unchanged kits --reason "A rename across two Kits")"
status=$?
expect "--logic-unchanged applies to the Kits' detector" test "$status" -eq 0 \
  -a "$(state '.classification.unchanged | join(",")')" = "kits"

# The detector counts by the config the task started with, so an edit of the size rules after the start can't hide
# a substantial change across Kits from S4
reset
configure '.risks.kits.detect = {kits: 2, lines: 3}'
cp "$CONFIG" "$TMP/started.json"
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "Two Kits, before any change" > /dev/null
task stage S4 active > /dev/null
change AlphaKit/Package.swift "// swift-tools-version: 6.0"
change BetaKit/Package.swift "// swift-tools-version: 6.0"
change AlphaKit/Sources/AlphaKit/Alpha.swift "$(printf 'let alpha%s = 1\n' 1 2 3 4)"
change AlphaKit/Tests/AlphaKitTests/AlphaTests.swift "// Alpha's tests"
change BetaKit/Sources/BetaKit/Beta.swift "$(printf 'let beta%s = 1\n' 1 2 3 4)"
change BetaKit/Tests/BetaKitTests/BetaTests.swift "// Beta's tests"
for edit in '.tests = "^(AlphaKit|BetaKit)/"' '.size.uncounted = ["AlphaKit/", "BetaKit/"]'; do
  cp "$TMP/started.json" "$CONFIG"
  configure "$edit"
  output="$(task stage S4 completed)"
  status=$?
  expect "An edit of the config after the start can't hide a substantial change across Kits from S4: $edit" \
    test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" \
    -a -n "$(grep -F "a substantial change across several Kits (AlphaKit (4 lines), BetaKit (4 lines)), which the classification left out" <<< "$output")"
done

# git_commit <message>: commits everything on the branch checked out
git_commit() {
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "$1"
}

# A file that moves hides no risk: the changes read it as its old path's deletion and its new one's addition, every
# line included, and the Kits' detector counts its every line in its new Kit. origin/main holds the files each case
# moves, and the branch takes them in; the cases leave both as they found them
reset
moves_head="$(git -C "$REPO" rev-parse HEAD)"
moves_main="$(git -C "$REPO" rev-parse origin/main)"
git -C "$REPO" checkout --quiet -B others origin/main
change GuideKit/Sources/GuideKit/Models/Hike.swift "$(printf '@Model\nfinal class Hike {\n  var name = ""\n}')"
change Sources/DevFlow/Core/Helper.swift "struct Helper {}"
change AlphaKit/Package.swift "// swift-tools-version: 6.0"
change BetaKit/Package.swift "// swift-tools-version: 6.0"
change AlphaKit/Sources/AlphaKit/Shared.swift "$(printf 'let shared%s = 1\n' 1 2 3 4)"
git_commit "The files the cases move"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet chore/hike-screen
git -C "$REPO" branch --quiet -D others
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-edit origin/main
# moved <name> <risk's title> <what its detector finds> <configure filter> <command>...: a routine task whose S4 the
# command's move can't complete, with what the refusal names and both ways on
moved() {
  local name="$1" title="$2" found="$3"
  shift
  reset
  configure "$3"
  task start --model claude-opus-5-5 --effort high > /dev/null
  task classify routine --reason "A fix on an established pattern" > /dev/null
  task stage S4 active > /dev/null
  (cd "$REPO" && eval "$4")
  output="$(task stage S4 completed)"
  status=$?
  expect "$name can't complete S4 as routine" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" \
    -a -n "$(grep -F "The changes show $title ($found), which the classification left out. Classify again: task.sh back S1 --reason <why>, or take the change out and complete S4 again" <<< "$output")"
  git -C "$REPO" reset --quiet --hard
}
moved "A SwiftData model moved out of Models/ and renamed" "a SwiftData schema or migration change" \
  "GuideKit/Sources/GuideKit/Models/Hike.swift" . \
  'mkdir -p GuideKit/Sources/GuideKit/Entities && git mv GuideKit/Sources/GuideKit/Models/Hike.swift GuideKit/Sources/GuideKit/Entities/Event.swift && sed -i "" "s/class Hike/class Event/" GuideKit/Sources/GuideKit/Entities/Event.swift'
moved "A file moved from the engine into the Apple layer" "a change across the engine and the Apple layer" \
  "Sources/DevFlow/Core/Helper.swift and Sources/DevFlowApple/Helper.swift" \
  '.risks.modules = {title: "a change across the engine and the Apple layer", detect: "^Sources/DevFlowApple/[\\s\\S]*^Sources/(DevFlow|TaskEngine)/|^Sources/(DevFlow|TaskEngine)/[\\s\\S]*^Sources/DevFlowApple/"}' \
  'mkdir -p Sources/DevFlowApple && git mv Sources/DevFlow/Core/Helper.swift Sources/DevFlowApple/Helper.swift'
moved "A file moved unchanged into another Kit, past the detector's lines" "a substantial change across several Kits" \
  "AlphaKit (4 lines), BetaKit (4 lines)" \
  '.risks.kits.detect = {kits: 2, lines: 3}' \
  'mkdir -p BetaKit/Sources/BetaKit && git mv AlphaKit/Sources/AlphaKit/Shared.swift BetaKit/Sources/BetaKit/Shared.swift && printf "let gamma%s = 1\n" 1 2 3 4 > AlphaKit/Sources/AlphaKit/Gamma.swift'
git -C "$REPO" push --quiet --force origin "$moves_main:main"
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" checkout --quiet -B chore/hike-screen "$moves_head"

# A change inside a public protocol in a package's sources shows a change to a shared service contract
reset
task start --model claude-opus-5-5 --effort high > /dev/null
change LedgerKit/Package.swift "// swift-tools-version: 6.0"
change LedgerKit/Sources/LedgerKit/Ledger.swift "$(printf 'protocol Ledger {\n  func record()\n}')"
output="$(task classify routine --reason "An internal protocol")"
status=$?
expect "An internal protocol is no shared contract" test "$status" -eq 0 -a "$(state '.classification.detected | length')" = "0"
task stage S4 active > /dev/null
change LedgerKit/Sources/LedgerKit/Ledger.swift "$(printf 'public protocol Ledger {\n  func record()\n}')"
output="$(task stage S4 completed)"
status=$?
expect "A public protocol's requirements are a shared contract, which S4 refuses once left out, by its file and its line" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "a change to a shared service contract (LedgerKit/Sources/LedgerKit/Ledger.swift: public protocol Ledger {), which the classification left out" <<< "$output")"
task back S1 --reason "It's public" > /dev/null
output="$(task classify routine --reason "A public protocol")"
status=$?
expect "Classifying it routine names the risk, with the protocol's file and line" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a change to a shared service contract (LedgerKit/Sources/LedgerKit/Ledger.swift: public protocol Ledger {), so classify with: task.sh classify design --risk contracts" <<< "$output")"
output="$(task classify routine --logic-unchanged contracts --reason "Its doc comments only")"
status=$?
expect "--logic-unchanged applies to the protocols' detector" test "$status" -eq 0

# A pattern's match on a changed line names the line after its file, in an untracked file at the classification and
# in a committed one at S4, and each refusal gives both ways on
reset
task start --model claude-opus-5-5 --effort high > /dev/null
draft="$(printf 'import SwiftData\n\n@Model\nfinal class Draft {}')"
change DraftKit/Sources/DraftKit/Draft.swift "$draft"
output="$(task classify routine --reason "A draft")"
status=$?
expect "A pattern's match in an untracked file's content names the file and the line, with both ways on" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a SwiftData schema or migration change (DraftKit/Sources/DraftKit/Draft.swift: +@Model), so classify with: task.sh classify design --risk schema --reason <why>, or --logic-unchanged <kind> for one whose logic they keep, or take the change out" <<< "$output")"
rm -r "$REPO/DraftKit"
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change DraftKit/Sources/DraftKit/Draft.swift "$draft"
git_commit "A draft"
output="$(task stage S4 completed)"
status=$?
expect "A pattern's match in a committed file's content names the file and the line at S4, with both ways on" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a SwiftData schema or migration change (DraftKit/Sources/DraftKit/Draft.swift: +@Model), which the classification left out. Classify again: task.sh back S1 --reason <why>, or take the change out and complete S4 again" <<< "$output")"
git -C "$REPO" reset --quiet --hard HEAD~1

# S4 refuses no change of the main checkout's own: working only in the worktree is the AGENTS.md block's rule
echo "struct Stray {}" > "$MAIN/Stray.swift"
output="$(task stage S4 completed)"
status=$?
expect "S4 completes while the main checkout has a change of its own" test "$status" -eq 0
rm "$MAIN/Stray.swift"

# The root's own package, as a package repository keeps it, is a package too
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change Package.swift "// swift-tools-version: 6.0"
change Sources/Ledger/Ledger.swift "$(printf 'public protocol Ledger {\n  func record()\n}')"
output="$(task stage S4 completed)"
status=$?
expect "A public protocol in the root package is a shared contract" test "$status" -eq 1 \
  -a -n "$(grep -F "a change to a shared service contract (Sources/Ledger/Ledger.swift: public protocol Ledger {), which the classification left out" <<< "$output")"
rm -rf "$REPO/Package.swift" "$REPO/Sources"

# A package the branch deletes whole, its manifest with it, is still one by its manifest at the base, so the public
# protocol it deletes is a shared contract's change. Its main commits the package, on branches of their own, and
# origin's main goes back after
MAIN_HEAD="$(git -C "$REPO" rev-parse origin/main)"
git -C "$REPO" checkout --quiet -b ledger-main origin/main
change LedgerKit/Package.swift "// swift-tools-version: 6.0"
change LedgerKit/Sources/LedgerKit/Balance.swift 'public func balance(_ account: String) -> Int { 0 }'
commit LedgerKit/Sources/LedgerKit/Ledger.swift "$(printf 'public protocol Ledger {\n  func record()\n}')"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -b chore/drop-ledger
# With the public API's detector, a public function's parameter renamed names its file and its line as the base has
# it, which the classification of dev-flow's PR #107 had to find in the detector's source
configure '.risks.contracts.detect.publicAPI = true'
task start --model claude-opus-5-5 --effort high > /dev/null
sed -i '' 's/balance(_ account: String)/balance(_: String)/' "$REPO/LedgerKit/Sources/LedgerKit/Balance.swift"
output="$(task classify routine --reason "A parameter's name")"
status=$?
expect "A public function's renamed parameter names its file and its line as the base has it" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a change to a shared service contract (LedgerKit/Sources/LedgerKit/Balance.swift: public func balance(_ account: String) -> Int { 0 }), so classify with: task.sh classify design --risk contracts" <<< "$output")"
rm -rf "$REPO/.dev/tasks/chore-drop-ledger.json" "$REPO/.dev/tasks/chore-drop-ledger"
git -C "$REPO" checkout --quiet -- LedgerKit
cp "$TMP/workflow.json" "$CONFIG"
task start --model claude-opus-5-5 --effort high > /dev/null
git -C "$REPO" rm --quiet -r LedgerKit
output="$(task classify routine --reason "The ledger goes")"
status=$?
expect "Deleting a package with its public protocol is a shared contract, by the protocol's line at the base" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a change to a shared service contract (LedgerKit/Sources/LedgerKit/Ledger.swift: public protocol Ledger {), so classify with: task.sh classify design --risk contracts" <<< "$output")"
rm -rf "$REPO/.dev/tasks/chore-drop-ledger.json" "$REPO/.dev/tasks/chore-drop-ledger"
git -C "$REPO" reset --quiet --hard
git -C "$REPO" checkout --quiet chore/hike-screen
git -C "$REPO" branch --quiet -D ledger-main chore/drop-ledger
git -C "$REPO" push --quiet --force origin "$MAIN_HEAD:main"

# The gates read the branch's changes since origin/main, so their cases run on a branch of their own, from a main
# that has a view with previews, a source, and its test. gstate reads its task, and gates_task starts it again.
git -C "$REPO" checkout --quiet -b gates-main origin/main
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Views" "$REPO/SummitKit/Sources/SummitKit/Models" "$REPO/SummitKit/Tests/SummitKitTests"
printf 'struct HikeRow: View {\n  var body: some View { Text("Hike") }\n}\n\n#Preview { HikeRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/HikeRow.swift"
commit SummitKit/Sources/SummitKit/Models/Hike.swift "struct Hike {}"
commit SummitKit/Tests/SummitKitTests/HikeTests.swift "// Hike's tests"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -b chore/gates
GATES="$REPO/.dev/tasks/chore-gates.json"
gstate() {
  jq -r "$1" "$GATES"
}
gates_task() {
  rm -rf "$GATES" "$REPO/.dev/tasks/chore-gates"
  task start --model claude-opus-5-5 --effort high > /dev/null
  task classify routine --reason "A fix on an established pattern" > /dev/null
  task stage S4 active > /dev/null
}

# A Swift file whose name git quotes, as one with an accent, counts like any other, committed or not
gates_task
echo "struct Café {}" > "$REPO/SummitKit/Sources/SummitKit/Models/Café.swift"
output="$(task stage S4 completed)"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A café"
output+="$(task stage S4 completed)"
status=$?
expect "A Swift file named with an accent needs a test too, untracked or committed" test "$status" -eq 1 \
  -a "$(grep -o -F "Swift outside tests (SummitKit/Sources/SummitKit/Models/Café.swift) and no test" <<< "$output" | wc -l | tr -d ' ')" = "2"
git -C "$REPO" reset --quiet --hard HEAD~1

# S4 needs a test with a change to Swift outside tests, a deletion too, unless the session says why none
gates_task
output="$(task stage S4 completed --no-tests --reason "Nothing to test")"
status=$?
expect "--no-tests is refused when no source needs it, and saves no reason" test "$status" -eq 1 \
  -a "$(gstate '.stages[3] | "\(.status) \(.reason)"')" = "active null" \
  -a -n "$(grep -F "No Swift source outside tests changed without a test, so --no-tests has nothing to excuse: task.sh stage S4 completed" <<< "$output")"
git -C "$REPO" rm --quiet SummitKit/Sources/SummitKit/Models/Hike.swift
output="$(task stage S4 completed)"
status=$?
expect "A deletion of Swift outside tests needs a test too" test "$status" -eq 1 -a "$(gstate '.stages[3].status')" = "active" \
  -a -n "$(grep -F "The changes touch Swift outside tests (SummitKit/Sources/SummitKit/Models/Hike.swift) and no test" <<< "$output")" \
  -a -n "$(grep -F "stage S4 completed --no-tests --reason <why>" <<< "$output")"
output="$(task stage S4 completed --no-tests)$(task stage S5 active --no-tests --reason "Dead code")"
status=$?
expect "--no-tests completes S4 only, with its reason" test "$status" -eq 1 -a "$(gstate '.stages[3].status')" = "active" \
  -a "$(grep -o -F "stage S4 completed --no-tests --reason <why>" <<< "$output" | wc -l | tr -d ' ')" = "2"
output="$(task stage S4 completed --no-tests --reason "Dead code removed")"
status=$?
expect "--no-tests records why on S4, with the sources it covers" test "$status" -eq 0 \
  -a "$(gstate '.stages[3].tests | "\(.none) \(.sources | join(","))"')" = "Dead code removed SummitKit/Sources/SummitKit/Models/Hike.swift" \
  -a -n "$(task status | grep -F "[x] S4  Implementation and tests · no tests: Dead code removed")"
task stage S5 active > /dev/null
task back S4 --reason "Its tests go too" > /dev/null
git -C "$REPO" rm --quiet SummitKit/Tests/SummitKitTests/HikeTests.swift
output="$(task stage S4 completed)"
status=$?
expect "A deleted test doesn't count, and the return keeps the earlier reason in S4's history" test "$status" -eq 1 \
  -a -n "$(grep -F "Swift outside tests (SummitKit/Sources/SummitKit/Models/Hike.swift) and no test" <<< "$output")" \
  -a "$(gstate '.stages[3].history[0].tests.none')" = "Dead code removed"
mkdir -p "$REPO/SummitKit/Tests/SummitKitTests"
echo "// The hike's removal" > "$REPO/SummitKit/Tests/SummitKitTests/HikeRemovalTests.swift"
output="$(task stage S4 completed)"
status=$?
expect "A test the change adds, uncommitted too, completes S4 with nothing to record" test "$status" -eq 0 \
  -a "$(gstate '.stages[3].tests // "none"')" = "none" -a -z "$(grep -F "no tests:" <<< "$output")"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Remove the hike"

# A path the config's tests pattern matches holds tests for S4, as the task started with it, so an edit after the
# start can't loosen S4. Its branch has no other test, as the gates' branch has by now
git -C "$REPO" checkout --quiet -b chore/size-tests origin/main
SIZE_TESTS="$REPO/.dev/tasks/chore-size-tests.json"
configure '.tests = "^Fixtures/"'
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change Sources/X.swift "struct X {}"
change Fixtures/Helper.swift "// The fixtures' helper"
output="$(task stage S4 completed)"
status=$?
expect "A change in a path the tests pattern matches is a test for S4" test "$status" -eq 0 \
  -a "$(jq -r '.stages[3].status' "$SIZE_TESTS")" = "completed"
rm -rf "$SIZE_TESTS" "$REPO/Sources" "$REPO/Fixtures"
cp "$TMP/workflow.json" "$CONFIG"
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change Sources/X.swift "struct X {}"
change Fixtures/Helper.swift "// The fixtures' helper"
configure '.tests = "^Fixtures/"'
output="$(task stage S4 completed)"
status=$?
expect "but not once the config says so only after the start, since S4 reads the config the task started with" \
  test "$status" -eq 1 -a "$(jq -r '.stages[3].status' "$SIZE_TESTS")" = "active" \
  -a -n "$(grep -F "Swift outside tests (Fixtures/Helper.swift, Sources/X.swift) and no test" <<< "$output")"
rm -rf "$SIZE_TESTS" "$REPO/.dev/tasks/chore-size-tests" "$REPO/Sources" "$REPO/Fixtures"
cp "$TMP/workflow.json" "$CONFIG"
git -C "$REPO" checkout --quiet chore/gates
git -C "$REPO" branch --quiet -D chore/size-tests

# ui.detect reads the changes outside Scripts/ and .dev/, the flow's tooling, which no screen shows. A match only
# there, as each migration's deleted engine under Scripts/Tool matched Text\( with a line like this one, needs no
# capture and no --no-ui-reason, while a deleted line elsewhere still does. The branch is off a main with both lines
GATES_MAIN="$(git -C "$REPO" rev-parse origin/main)"
TOOLING="$REPO/.dev/tasks/chore-tooling.json"
git -C "$REPO" checkout --quiet -b tooling-main origin/main
change Scripts/Tool/Sources/Engine/Show.swift "let line = state.timingsText(now)"
printf 'struct Hike {}\nlet title = Text("Hike")\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Hike.swift"
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Views" && printf 'struct Splits {}\n' > "$REPO/SummitKit/Sources/SummitKit/Views/Splits.swift"
git -C "$REPO" add -f Scripts/Tool/Sources/Engine/Show.swift SummitKit/Sources/SummitKit/Views/Splits.swift
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "An engine, and a hike's title"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -b chore/tooling
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A migration" > /dev/null
task stage S4 active > /dev/null
git -C "$REPO" rm --quiet Scripts/Tool/Sources/Engine/Show.swift
change .dev/notes/HikeView.swift 'var body: some View { Text("Hike") }'
git -C "$REPO" add -f .dev/notes/HikeView.swift
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Drop the engine"
to_candidate() {
  for step in "stage S4 completed --no-tests --reason Tooling" "stage S5 active" "check" "stage S5 completed" \
    "stage S6 active"; do
    task $step > /dev/null
  done
}
to_candidate
output="$(task candidate --no-ui --reason "Only the flow's tooling changed")"
status=$?
expect "A match only under Scripts/ and .dev/ needs no capture and no --no-ui-reason" test "$status" -eq 0 \
  -a "$(jq -r '.candidates[0].ui | "\(.applies) \(.reason) \(.detected // "none")"' "$TOOLING")" \
  = "false Only the flow's tooling changed none"
task back S4 --reason "The title goes too" > /dev/null
printf 'struct Hike {}\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Hike.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Drop the title"
to_candidate
output="$(task candidate --no-ui --reason "Only the flow's tooling changed")"
status=$?
expect "but a deleted line elsewhere still does" test "$status" -eq 1 -a "$(jq -r '.candidates | length' "$TOOLING")" = "1" \
  -a -n "$(grep -F 'The changes match ui.detect, so a screen may show them: -let title = Text("Hike"). Record the candidate as visual' <<< "$output")"
# A file moved unchanged out of a path ui.detect matches still shows it, by its old path's deletion
task back S4 --reason "The title stays, and the splits move" > /dev/null
printf 'struct Hike {}\nlet title = Text("Hike")\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Hike.swift"
git -C "$REPO" mv SummitKit/Sources/SummitKit/Views/Splits.swift SummitKit/Sources/SummitKit/Models/Splits.swift
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Move the splits"
to_candidate
output="$(task candidate --no-ui --reason "Only the flow's tooling changed")"
status=$?
expect "and so does a file moved unchanged out of a path it matches" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes match ui.detect, so a screen may show them: SummitKit/Sources/SummitKit/Views/Splits.swift. Record the candidate as visual" <<< "$output")"
git -C "$REPO" reset --quiet --hard
git -C "$REPO" checkout --quiet chore/gates
git -C "$REPO" branch --quiet -D tooling-main chore/tooling
git -C "$REPO" push --quiet --force origin "$GATES_MAIN:main"
rm -rf "$TOOLING" "$REPO/.dev/tasks/chore-tooling"

# A candidate without UI whose changes ui.detect matches says what keeps every screen the same
gates_task
printf 'struct HikeRow: View {\n  var body: some View { Text("Hikes") }\n}\n\n#Preview { HikeRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/HikeRow.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Rename the row's title"
for step in "stage S4 completed" "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "A change ui.detect matches refuses a candidate without UI, naming what matched" test "$status" -eq 1 \
  -a "$(gstate '.candidates // [] | length')" = "0" \
  -a -n "$(grep -F "The changes match ui.detect, so a screen may show them: SummitKit/Sources/SummitKit/Views/HikeRow.swift; -  var body" <<< "$output")" \
  -a -n "$(grep -F "; +  var body: some View { Text(\"Hikes\") }. Record the candidate as visual, whose captures follow its code review" <<< "$output")" \
  -a -n "$(grep -F -- "task.sh candidate --no-ui --reason <why> --no-ui-reason <what>" <<< "$output")"
output="$(task candidate --no-ui-reason "The title's wording only")"
status=$?
expect "--no-ui-reason is for a candidate without UI" test "$status" -eq 1 -a -n "$(grep -F -- "--no-ui-reason says what keeps the screen the same" <<< "$output")"
output="$(task candidate --no-ui --no-ui-reason "A test target's row, which no screen shows")"
status=$?
expect "--no-ui-reason records the override with what matched, and stands for the reason" test "$status" -eq 0 \
  -a "$(gstate '.candidates[0].ui | "\(.applies) \(.reason) | \(.override) | \(.detected[0])"')" \
  = "false A test target's row, which no screen shows | A test target's row, which no screen shows | SummitKit/Sources/SummitKit/Views/HikeRow.swift"

# A visual candidate's captures record each changed file with #Preview that no preview capture names as its source,
# for the reviewer to check its captures against
task stage S6 active > /dev/null
printf "shot" > "$TMP/row.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/row.png" --caption "The hikes row" --sources SummitKit/Sources/SummitKit/Views/HikeRow.swift > /dev/null 2>&1
visual_at_s7
output="$(task captures)"
status=$?
expect "A changed file with previews and no preview capture naming it is recorded as uncovered" test "$status" -eq 0 \
  -a "$(gstate '.candidates[1].ui.previews | "\(.files | join(",")) | \(.uncovered | join(","))"')" \
  = "SummitKit/Sources/SummitKit/Views/HikeRow.swift | SummitKit/Sources/SummitKit/Views/HikeRow.swift"
task back S6 --reason "A preview capture of the row" > /dev/null
"$REPO/Scripts/evidence.sh" add preview "$TMP/row.png" --caption "The row's preview" --sources SummitKit/Sources/SummitKit/Views > /dev/null 2>&1
visual_at_s7
output="$(task captures)"
status=$?
expect "A preview capture naming the file's folder covers it" test "$status" -eq 0 \
  -a "$(gstate '.candidates[2].ui.previews.uncovered | length')" = "0"
task back S4 --reason "A café row" > /dev/null
printf 'struct CaféRow: View {\n  var body: some View { Text("Café") }\n}\n\n#Preview { CaféRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/CaféRow.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A café row"
for step in "stage S4 completed" "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
visual_at_s7
output="$(task captures)"
status=$?
expect "A changed file with previews named with an accent is read too" test "$status" -eq 0 \
  -a "$(gstate '.candidates | length')" = "4" \
  -a "$(gstate '.candidates[3].ui.previews.uncovered | index("SummitKit/Sources/SummitKit/Views/CaféRow.swift") != null')" = "true"
task back S6 --reason "A preview capture of the rows" > /dev/null
"$REPO/Scripts/evidence.sh" add preview "$TMP/row.png" --caption "The rows' previews" --sources ./SummitKit/Sources/SummitKit/Views/ > /dev/null 2>&1
visual_at_s7
output="$(task captures)"
status=$?
expect "A source given from ./ covers the files in it" test "$status" -eq 0 \
  -a "$(gstate '.candidates[4].ui.previews | "\(.files | length) \(.uncovered | length)"')" = "2 0"

# A file declares a preview with a line that starts with #Preview, indented in #if DEBUG too: a mention in a string
# or a comment declares none
task back S4 --reason "A badge, and a rule that names previews" > /dev/null
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Models"
printf 'let rule = "Each #Preview renders"\n// #Preview them all before the simulator\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Models/PreviewRule.swift"
printf 'struct HikeBadge: View {\n  var body: some View { Text("Badge") }\n}\n\n#if DEBUG\n  #Preview { HikeBadge() }\n#endif\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/HikeBadge.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A badge"
task stage S4 completed > /dev/null
for step in "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
"$REPO/Scripts/evidence.sh" add simulator "$TMP/row.png" --caption "The hike badge" > /dev/null 2>&1
visual_at_s7
output="$(task captures)"
status=$?
expect "Only a line that starts with #Preview declares a preview" test "$status" -eq 0 \
  -a "$(gstate '.candidates | length')" = "6" \
  -a -n "$(git -C "$REPO" show --name-only --format= HEAD | grep -F "Models/PreviewRule.swift")" \
  -a "$(gstate '.candidates[5].ui.previews.files | index("SummitKit/Sources/SummitKit/Views/HikeBadge.swift") != null')" = "true" \
  -a "$(gstate '[.candidates[5].ui.previews.files[] | select(endswith("PreviewRule.swift"))] | length')" = "0"

# The candidate is of a branch that merges cleanly into origin/main as it is now, fetched
task back S6 --reason "The branch against main" > /dev/null
git -C "$REPO" checkout --quiet gates-main
printf 'struct HikeRow: View {\n  var body: some View { Text("Hike list") }\n}\n' > "$REPO/SummitKit/Sources/SummitKit/Views/HikeRow.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Rename the row on main"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet chore/gates
output="$(task candidate)"
status=$?
expect "A branch that conflicts with origin/main, as fetched, is refused its candidate, naming the files" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "6" \
  -a -n "$(grep -F "This branch conflicts with origin/main in SummitKit/Sources/SummitKit/Views/HikeRow.swift" <<< "$output")"
git -C "$REPO" remote set-url origin "$TMP/missing.git"
output="$(task candidate)"
status=$?
expect "A fetch that fails refuses the candidate" test "$status" -eq 1 -a "$(gstate '.candidates | length')" = "6" \
  -a -n "$(grep -F "Couldn't fetch origin main" <<< "$output")"
git -C "$REPO" remote set-url origin "$TMP/origin.git"

# A detached HEAD has no ticket
git -C "$REPO" checkout --quiet --detach
output="$(task status)"
status=$?
expect "A detached HEAD is refused" test "$status" -eq 1 -a -n "$(grep -F "detached HEAD" <<< "$output")"

# The start refuses only what a task can't run without, every problem at once, and saves nothing: what an agent's
# start should be, its branch, its base, its synced files, its model and Xcode's permission, is the AGENTS.md block's
# rule. These cases run a chore's flow.sh start, or a release's task.sh start in the main checkout, as they are, from
# Claude Code (claude) or another shell, with the fakes first on the PATH, on a branch fresh from origin/main
git -C "$REPO" checkout --quiet -B chore/start-gates origin/main
START="$REPO/.dev/tasks/chore-start-gates.json"
start_from() {
  local shell="$1" start=("$REPO/Scripts/flow.sh" start)
  shift
  [[ " $* " != *" --release "* ]] || start=("$MAIN/Scripts/task.sh" start)
  [[ " $* " == *" --release "* ]] || set -- "$@" --no-ticket --context "$TMP/ticket.md"
  if [ "$shell" = "claude" ]; then
    env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 PATH="$TMP/bin:$PATH" "${start[@]}" "$@" 2>&1
  else
    env -u CLAUDECODE -u CODEX_THREAD_ID -u CLAUDE_EFFORT PATH="$TMP/bin:$PATH" "${start[@]}" "$@" 2>&1
  fi
}
# A fake xcrun: Xcode's MCP server status, what $TMP/fake/xcode holds
mkdir -p "$TMP/bin" "$TMP/fake"
cat > "$TMP/bin/xcrun" <<XCRUN
#!/bin/bash
[ "\$*" != "mcp-server status --format json" ] || cat "$TMP/fake/xcode" 2> /dev/null
XCRUN
chmod +x "$TMP/bin/xcrun"
# started <name>: the start passed and saved its task, which goes for the next case
started() {
  expect "$1" test "$status" -eq 0 -a -e "$START"
  rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
}

output="$(start_from claude --model gpt-6.1-sol --effort high)"
status=$?
started "A start from Claude Code with another family's model starts"
output="$(start_from other --model claude-opus-5-5 --effort high)"
status=$?
started "and so does one from a shell no family's CLI runs"
git -C "$REPO" checkout --quiet -b start-gates origin/main
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A branch named outside <type>/<kebab-slug> starts" test "$status" -eq 0 -a -e "$REPO/.dev/tasks/start-gates.json"
rm -rf "$REPO/.dev/tasks/start-gates.json" "$REPO/.dev/tasks/start-gates"
git -C "$REPO" checkout --quiet chore/start-gates
git -C "$REPO" branch --quiet -D start-gates
commit HikeScreen.swift "// started before its task"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
started "A branch with a commit before its task starts"
git -C "$REPO" reset --quiet --hard origin/main
git -C "$REPO" remote set-url origin "$TMP/missing.git"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
started "A start fetches nothing, so an origin it can't reach refuses nothing"
git -C "$REPO" remote set-url origin "$TMP/origin.git"

# A linked worktree missing a file the main checkout has and the config syncs starts: wt.sh new syncs it. Its path
# has a space
LINKED="$TMP/linked worktree"
git -C "$REPO" worktree add --quiet -b chore/linked "$LINKED" origin/main
cp -R "$REPO/Scripts" "$LINKED/"
mkdir -p "$LINKED/.dev" && cp "$CONFIG" "$LINKED/.dev/config.json"
echo "SUMMIT_API=dev" > "$MAIN/.env"
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 ./Scripts/flow.sh start \
  --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A worktree missing a file the config syncs starts" test "$status" -eq 0 -a -e "$LINKED/.dev/tasks/chore-linked.json"
git -C "$REPO" worktree remove --force "$LINKED"
git -C "$REPO" branch --quiet -D chore/linked
rm -f "$MAIN/.env"

# Xcode's permission, when the project's agents use its MCP server, is the developer's one-time setup
printf '{"mcpServers": {"xcode": {"type": "stdio", "command": "xcrun", "args": ["mcpbridge"]}}}\n' > "$REPO/.mcp.json"
printf '{"openWorkspaces": [], "permission": {"enabled": true, "permittedFolders": [{"id": "A", "subtreeRoot": "/Users/summit/Code/other-ios"}]}, "running": true}\n' \
  > "$TMP/fake/xcode"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
started "A main checkout outside the folders Xcode permits starts"
rm -f "$REPO/.mcp.json"

# What it refuses, it refuses at once: a missing after-merge step and a reviewer that can't run here
cp "$CONFIG" "$TMP/gates-config.json"
configure 'del(.steps["after-merge"])'
cp "$MAIN/.dev/.env" "$TMP/gates-env" 2> /dev/null || : > "$TMP/gates-env"
echo "DEV_FLOW_REVIEW_GPT=$TMP/missing-review.sh" > "$MAIN/.dev/.env"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "Every problem shows in one refusal" test "$status" -eq 1 -a ! -e "$START" \
  -a -n "$(grep -F "Nothing was started:" <<< "$output")" -a "$(grep -c '^- ' <<< "$output")" = "2"
cp "$TMP/gates-config.json" "$CONFIG"
cp "$TMP/gates-env" "$MAIN/.dev/.env"
# A release starts in the main checkout: a linked worktree, whose record merged.sh removes with it, starts nothing.
# Its main checkout at origin/main's head is the block's rule
output="$(env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 \
  "$REPO/Scripts/task.sh" start --release 1.24.0 --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "A release's start in a linked worktree is refused, naming the main checkout, and starts nothing" \
  test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/release-1.24.0.json" -a ! -e "$MAIN/.dev/tasks/release-1.24.0.json" \
  -a -n "$(grep -F "This is a linked worktree, whose record merged.sh removes with it, on a branch S11 would validate: a release's task runs in the main checkout" <<< "$output")"
output="$(start_from claude --release 1.24.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release's start in the main checkout starts, whether or not it's at origin/main's head" \
  test "$status" -eq 0 -a -e "$MAIN/.dev/tasks/release-1.24.0.json"
git -C "$MAIN" merge --quiet --ff-only origin/main

# A task keeps the config HEAD commits, when it commits one: an edit to it is warned of and left in the worktree, and no
# variable names another. This case commits the config, which no case after it sees
git -C "$REPO" checkout --quiet -B chore/start-gates origin/main
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
git -C "$REPO" add -f .dev/config.json
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Commit the config"
git -C "$REPO" push --quiet origin HEAD:main
configure '.risks.schema.detect = "^Nothing/"'
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "An edit of the config HEAD doesn't commit is warned of, and the task starts on HEAD's, leaving the edit" \
  test "$status" -eq 0 -a "$(jq -r '.config.risks.schema.detect' "$START")" != "^Nothing/" \
  -a "$(jq -r '.risks.schema.detect' "$CONFIG")" = "^Nothing/" \
  -a -n "$(grep -F ".dev/config.json has an edit HEAD doesn't commit, which a task doesn't take, so this one starts on HEAD's" <<< "$output")"
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
git -C "$REPO" checkout HEAD -- .dev/config.json
jq '.families.claude.reviewer = {model: "gpt-7", effort: "low"}' "$CONFIG" > "$TMP/other-config.json"
output="$(DEV_FLOW_CONFIG="$TMP/other-config.json" start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "HEAD's config starts, whatever DEV_FLOW_CONFIG names" test "$status" -eq 0 \
  -a "$(jq -r '.reviewer.model' "$START")" = "gpt-6.1-sol"
# One HEAD commits that doesn't parse refuses the start, whatever the worktree's edit of it says: before, the start
# took that edit without a word, the session's own reviewer included
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
cp "$CONFIG" "$TMP/good-config.json"
echo "{" > "$CONFIG"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Break the config"
git -C "$REPO" push --quiet origin HEAD:main
jq '.families.claude.reviewer = {model: "claude-opus-5-5", effort: "low", reason: "mine"}' "$TMP/good-config.json" > "$CONFIG"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A config HEAD commits that doesn't parse refuses the start, for the developer, whatever the worktree's edit says" \
  test "$status" -eq 2 -a ! -e "$START" \
  -a -n "$(grep -F "HEAD's .dev/config.json doesn't parse, and every start reads it, so no task can start to fix it: ask the developer" <<< "$output")"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All task.sh tests passed"
