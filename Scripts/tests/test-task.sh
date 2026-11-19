#!/bin/bash
# Regression tests for task.sh: the settings a task saves, its checklist, and what it refuses
#
# Usage: ./Scripts/tests/test-task.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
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
if [[ " \$* " == *" mcp list "* ]]; then echo '[]'; exit 0; fi
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && answer_file="\$2"; shift; done
echo '{"type":"thread.started","thread_id":"thread-7"}'
cat "$TMP/fake/answer" > "\$answer_file"
EOF
printf '#!/bin/bash\n' > "$TMP/agents/claude"
chmod +x "$TMP/agents/codex" "$TMP/agents/claude"
export PATH="$TMP/agents:$PATH"
unset CODEX_THREAD_ID
# The session a start's agents' hook and its shell share (hook_sees), never the one that runs this suite
unset CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout. The main
# checkout's .dev/.env is the one every worktree reads
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)"
mkdir -p "$MAIN/.dev"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
# Its origin, a bare repository whose main is that first commit, which the candidate fetches and merges with
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/race-screen "$TMP/worktree" origin/main
REPO="$(cd "$TMP/worktree" && pwd -P)"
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
printf '# Ticket\n\nThe race screen shows the splits.\n' > "$TMP/ticket.md"
# A stand-in gh for publish.sh, so nothing reaches GitHub: the branch has no open PR, the one it creates, the PR's head
# for mark-viewed, and no files for it to tick
cat > "$TMP/agents/gh" <<EOF
#!/bin/bash
case "\$*" in
  "pr list"*) echo null ;;
  "pr create"*) echo "https://github.com/example/summit-ios/pull/151" ;;
  "pr view"*headRefOid*) git -C "$REPO" rev-parse HEAD ;;
  # A return asks for the PR to be a draft, which pr-ready.log keeps
  "pr ready"*) echo "\$*" >> "$TMP/pr-ready.log" ;;
  "api graphql"*) ;;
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
  git -C "$REPO" checkout --quiet chore/race-screen
  git -C "$REPO" clean --quiet -fd -e Scripts
}

# commit <file> <line>: commits a change on the ticket's branch
commit() {
  echo "$2" >> "$REPO/$1"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change $1"
}

# The ticket's branch changes a test, so S4's tests gate passes the cases below; the gates' own cases are at the end
mkdir -p "$REPO/SummitTests" && commit SummitTests/RaceScreenTests.swift "// The race screen's tests"

# finding <severity> [id] [route] [in scope]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" --arg route "${3:-implementation}" --argjson scope "${4:-true}" \
    '{id: $id, severity: $severity, location: "RaceScreen.swift:1", evidence: "The splits re-sort on every render",
      expected: "They sort once", remedy: "Sort them on load", route: $route, inScope: $scope}'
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
  printf '## Ticket\n\nNone\n\n## Why\n\nThe race screen\n\n## What changed\n\nThe splits.\n\n## Flags\n\nNone\n\n## Schema change\n\nNo\n\n## Size\n\n%s added lines of logic and infrastructure\n\n## How to verify\n\nThe suites.\n' \
    "$size" > "$TMP/template.md"
  (cd "$REPO" && ./Scripts/publish.sh --title "Race screen" --body "$TMP/template.md" 2>&1)
}

# earlier <id> <fixed|remains>: what a recheck says became of an earlier finding
earlier() {
  echo "{\"id\": \"$1\", \"status\": \"$2\", \"note\": \"The splits $2\"}"
}

# next_candidate: a fix committed from S4, checked, and recorded as the next candidate, with S7 active
next_candidate() {
  commit RaceScreen.swift "// fix $RANDOM"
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
  at_s4
  from_s4
}

# at_s4: a started routine task with its change committed, at S4
at_s4() {
  task start --model claude-opus-5-5 --effort high > /dev/null
  task classify routine --reason "A fix on an established pattern" > /dev/null
  commit RaceScreen.swift "struct RaceScreen {}"
  task stage S4 active > /dev/null
}

# from_s4 [option]...: completes S4 with the options given, and S5, with S6 active
from_s4() {
  task stage S4 completed "$@" > /dev/null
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
    "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
}

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder, with
# the suite's session, HOOK_SESSION, which stamps a start's own call in its worktree for the start to find
hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# task <args...>: the stand-in's task.sh. Its start is a ticket's, a chore's with its note, through flow.sh start,
# or a release's, through task.sh start --release. Every call of a release's runs the main checkout's task.sh, where
# its task runs, at origin/main's head. The start runs as wt new leaves a worktree, with the branch at
# origin/main's head and its work back on it afterwards, and from a session of the model's family: Claude Code's,
# which sets CLAUDECODE, for a Claude model, Codex's, which sets CODEX_THREAD_ID, for a GPT one, each after its
# agents' hook saw the start, with HOOK_SESSION as the session's id, and for an other- model the CLI .dev/.env names,
# which sets OTHER_CLI and runs no hook. The start's own refusals are at the end, through start_from.
task() {
  local root="$REPO"
  [[ " $* " != *" --release "* ]] || root="$MAIN"
  # A switch, as the start, from a session of the new model's family
  if [ "${1:-}" = "switch" ] && [[ " $* " == *" --model gpt-"* ]]; then
    env -u CLAUDECODE CODEX_THREAD_ID=thread-test "$root/Scripts/task.sh" "$@" 2>&1
    return
  elif [ "${1:-}" = "switch" ]; then
    env -u CODEX_THREAD_ID CLAUDECODE=1 "$root/Scripts/task.sh" "$@" 2>&1
    return
  fi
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
    hook_sees "$root" "${start[@]}"
    env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" "${start[@]}" 2>&1
  elif [[ " $* " == *" --model other-"* ]]; then
    env -u CLAUDECODE -u CODEX_THREAD_ID -u CLAUDE_EFFORT OTHER_CLI=1 "${start[@]}" 2>&1
  else
    hook_sees "$root" "${start[@]}"
    env -u CLAUDECODE -u CLAUDE_EFFORT CODEX_THREAD_ID=thread-test CODEX_SESSION_ID="$HOOK_SESSION" "${start[@]}" 2>&1
  fi
  status=$?
  git -C "$REPO" checkout --quiet -B "$branch" "$work"
  return "$status"
}

# state <jq filter>: reads the branch's saved task
state() {
  jq -r "$1" "$REPO/.dev/tasks/chore-race-screen.json"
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
  -a "$(state '.branch')" = "chore/race-screen"

# Every stage the session works runs at its model and effort, never Sonnet or a lower effort, and the
# reviewer's stages run at the reviewer's, through a design and its review
printf '# Design\n' > "$TMP/design.md"
task classify design --risk contracts --reason "It changes the store protocol" > /dev/null
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
accept_design
task stage S3 completed > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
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
  expect "$name" test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "$message" <<< "$output")"
}

# wedged <name> <message> <start options>...: as refused, for a config the start refuses, which refuses every start,
# its fix's included, so the way out it names is the developer's, with exit 2
wedged() {
  local name="$1" message="$2"
  shift 2
  output="$(task start "$@")"
  status=$?
  expect "$name" test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" -a -n "$(grep -F "$message" <<< "$output")" \
    -a -n "$(grep -F "It's HEAD's .dev/config.json, which every start reads, so no task can start to fix it: ask the developer to fix it on a branch they push themselves" <<< "$output")"
}

reset
refused "A missing model is refused, not guessed" "Never guess them from a settings file" --effort high
refused "--no-hook needs its reason" \
  "flow.sh start, saying why no agents' hook sees it: flow.sh start … --no-hook --reason <what the developer said>" \
  --model claude-opus-5-5 --effort high --no-hook
output="$(task status --no-hook --reason "No hooks here")"
status=$?
expect "and goes with the start only" test "$status" -eq 1 -a -n "$(grep -F "start --no-hook --reason <what the developer said>" <<< "$output")"
output="$(task start --model claude-opus-5-5)"
status=$?
expect "A session with no way to read its effort starts without one" test "$status" -eq 0 \
  -a "$(state '.session.effort')" = "null" -a "$(state '.reviewer.effort')" = "high" \
  -a -n "$(grep -F "Session: claude-opus-5-5, effort unknown. Reviewer: gpt-6.1-sol at high." <<< "$output")"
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
  -a -n "$(grep -F "Reviewer: claude-opus-5-5 at high, of the session's own family: Only Claude is set up here." <<< "$output")"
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
printf '#!/bin/bash\n' > "$TMP/review-other.sh" && chmod +x "$TMP/review-other.sh"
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
refused "A family this computer names no shell variable for is refused, naming its line" \
  "set DEV_FLOW_SHELL_OTHER=<variable> in $MAIN/.dev/.env" --model other-2 --effort high \
  --no-hook --reason "The other CLI runs no hooks"
echo "DEV_FLOW_SHELL_OTHER=OTHER_CLI" > "$MAIN/.dev/.env"
output="$(task start --model other-2 --effort high --no-hook --reason "The other CLI runs no hooks")"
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
configure '.checklists.ticket[3].owner = "claude-sonnet-5-5"'
wedged "A stage owned by a model instead of a role is refused" "owned by the session, the reviewer, or the developer" \
  --model claude-opus-5-5 --effort high
reset
configure '.steps.check = []'
wedged "A config without the checks S5 runs is refused" "needs steps.check" --model claude-opus-5-5 --effort high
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
configure '.size.counted = "("'
wedged "A size pattern that doesn't compile is refused at the start" \
  "size.counted in .dev/config.json isn't a pattern the size count can match: (" --model claude-opus-5-5 --effort high
reset
configure '.size.uncounted += [{pattern: "("}]'
wedged "An uncounted pattern that doesn't compile is refused at the start" \
  'size.uncounted[2] in .dev/config.json is neither a path prefix nor {"pattern": <a pattern the size count can match>}' \
  --model claude-opus-5-5 --effort high
reset
configure '.size.uncounted += [{patern: "^AlphaKit/"}]'
wedged "An uncounted entry that's neither a prefix nor a pattern is refused at the start" \
  "size.uncounted[2] in .dev/config.json is neither a path prefix nor" --model claude-opus-5-5 --effort high
reset
configure '.size.uncounted += [{pattern: "^[A-Za-z]+Kit/SourceryTemplates/"}]'
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "An uncounted pattern beside the prefixes starts the task" test "$status" -eq 0 \
  -a "$(state '.config.size.uncounted[2].pattern')" = "^[A-Za-z]+Kit/SourceryTemplates/"
# An option of the wrong type in the main checkout's config, which the agents' hook reads pr.noTrace from, refuses a
# worktree's start whose own options are right, naming the main checkout, the developer's to fix
reset
configure '.pr = {noTrace: "true"}' "$MAIN/.dev/config.json"
output="$(task start --model claude-opus-5-5 --effort high)"
status=$?
expect "A worktree's start is refused an option of the wrong type in its main checkout's config, naming it" \
  test "$status" -eq 2 -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
  -a -n "$(grep -F "In the main checkout, $MAIN: pr.noTrace in .dev/config.json is \"true\": give true or false, and this worktree's install and the agents' hook read its options. Fix it there, then start again" <<< "$output")"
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
  -a -n "$(grep -F "Reviewer: gpt-6.1-sol at high." <<< "$output")" -a "$(state '.reviewer.model')" = "gpt-6.1-sol"
configure '.checklists.ticket[9].title = "The developer reviews the PR"'
output="$(task status)"
status=$?
expect "Only the stages' titles come from the configuration as it is now, by id" test "$status" -eq 0 \
  -a -n "$(grep -F "[ ] S9  The developer reviews the PR · developer" <<< "$output")" \
  -a "$(state '.config.checklists.ticket[9].title')" = "The developer's review" \
  -a -n "$(grep -F "Reviewer: gpt-6.1-sol at high." <<< "$output")"
git -C "$REPO" checkout --quiet -b chore/other
output="$(task start --model claude-opus-5-5 --effort high)"
expect "A new task gets the edited configuration" test -n "$(grep -F "Reviewer: gpt-7 at low." <<< "$output")"
git -C "$REPO" checkout --quiet chore/race-screen

# Starting again keeps the saved task as it was
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(task start --model gpt-6.1-sol --effort low)"
status=$?
expect "Starting a task twice is refused and changes nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" -a -n "$(grep -F "already started" <<< "$output")"
expect "Each branch's task has its own state" test -f "$REPO/.dev/tasks/chore-other.json" \
  -a "$(task path)" = "$REPO/.dev/tasks/chore-race-screen.json"

# The checklist shows every stage's status, who works it when that isn't the session on the header's settings, and
# why a stage is skipped, a routine skip's reason on the classification's line. A change prints one line. Only a
# review's questions block a stage, as S7's cases show, so a block set by hand is refused: a question asked in the
# chat is a wait
reset
task start --model claude-opus-5-5 --effort high > /dev/null
output="$(task classify routine --reason "A fix on an established pattern")"
expect "A classification prints one line of what it recorded" \
  test "$output" = "S1 completed: routine, so S2 and S3 are skipped. Then run flow.sh again."
output="$(task stage S4 active)"
status=$?
expect "A stage change prints one line of what it recorded" test "$status" -eq 0 \
  -a "$output" = "S4 is active. Then run flow.sh again."
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(task stage S4 blocked --reason "Waiting for the developer's answer")"
status=$?
expect "A stage blocked by hand is refused, naming the wait on the developer, and changes nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" \
  -a -n "$(grep -F "A stage is blocked only on a review's questions. To wait on the developer's answer in the chat: task.sh wait start --reason <what's asked>" <<< "$output")"
expected="chore-race-screen (ticket, started $(state .created))
Session: claude-opus-5-5 at high. Reviewer: gpt-6.1-sol at high.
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
  -a -n "$(grep -F "Give the developer's decision: task.sh stage S5 skipped --reason <the developer's words>" <<< "$output")"
output="$(task stage S9 done)"
status=$?
expect "An unknown status is refused" test "$status" -eq 1
output="$(task stage S99 active)"
status=$?
expect "An unknown stage is refused" test "$status" -eq 1 -a -n "$(grep -F "no stage S99" <<< "$output")"
output="$(task stage S5 active)"
status=$?
expect "Only one stage is active at a time, and the refusal names flow.sh" test "$status" -eq 1 \
  -a -n "$(grep -F "S4 is still active. Complete or skip it first: flow.sh names its step" <<< "$output")"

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
  before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
  # shellcheck disable=SC2086
  output="$(task stage $change)"
  status=$?
  expect "Changing an earlier stage with later results needs back: stage $change" test "$status" -eq 1 \
    -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" -a -n "$(grep -F "back ${change%% *}" <<< "$output")"
done

output="$(task back S4 --reason "Again")"
status=$?
expect "Going back with no later results is refused" test "$status" -eq 1

# A switch the developer asks for is recorded, and the reviewer follows the new family
output="$(task switch --model gpt-6.1-sol --effort high)"
status=$?
expect "A switch needs the reason the developer gave" test "$status" -eq 1 -a "$(state '.session.model')" = "claude-opus-5-5"
# A switch takes the start's gates before it saves anything: a model of another family than the shell's, and a
# reviewer this computer has no working review command for
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 "$REPO/Scripts/task.sh" switch --model gpt-6.1-sol --effort high \
  --reason "The developer asked for GPT" 2>&1)"
status=$?
expect "A switch to a model of another family than the shell's is refused, changing nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" -a -n "$(grep -F "Nothing was switched:" <<< "$output")" \
  -a -n "$(grep -F "CLAUDECODE is set, so the claude family's CLI runs this session, but gpt-6.1-sol is a gpt model: give the session's own model" <<< "$output")"
cp "$MAIN/.dev/.env" "$TMP/env.saved"
echo "DEV_FLOW_REVIEW_CLAUDE=no-such-reviewer" >> "$MAIN/.dev/.env"
output="$(task switch --model gpt-6.1-sol --effort high --reason "The developer asked for GPT")"
status=$?
cp "$TMP/env.saved" "$MAIN/.dev/.env"
expect "A switch to a reviewer this computer can't run is refused, changing nothing" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" \
  -a -n "$(grep -F "no-such-reviewer isn't installed or can't run here, so no claude-opus-5-5 review can run at S3 or S7" <<< "$output")"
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
change WorkoutDashboardKit/Sources/WorkoutDashboardKit/Views/DashboardView.swift "$(for i in $(seq 1 600); do echo "    Text(\"Row $i\")"; done)"
output="$(task classify routine --reason "A long screen on the established List pattern")"
status=$?
expect "A long UI change on an established pattern can skip S2–S3" test "$status" -eq 0 \
  -a "$(state '[.stages[1:3][] | .status] | join(" ")')" = "skipped skipped" -a "$(state '.classification.detected | length')" = "0"
task back S1 --reason "The developer added a field" > /dev/null
change ModelKit/Sources/ModelKit/Models/Goals/RaceGoal.swift '    @Attribute(.unique) var raceID: UUID'
output="$(task classify routine --reason "One line")"
status=$?
expect "A one-line schema change is detected and can't be routine" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a SwiftData schema or migration change, so classify with: task.sh classify design --risk schema" <<< "$output")"
output="$(task classify routine --logic-unchanged schema --reason "A formatter's pass")"
status=$?
expect "A risk whose logic the changes keep is routine, and the checklist names it for the reviewer" test "$status" -eq 0 \
  -a "$(state '.classification.unchanged | join(",")')" = "schema" \
  -a -n "$(task status | grep -F "Logic unchanged in the paths of a SwiftData schema or migration change: the reviewer checks")"
task stage S4 active > /dev/null
change SyncKit/Sources/SyncKit/SyncEngine.swift "final class SyncEngine {}"
output="$(task stage S4 completed)"
status=$?
expect "Logic unchanged in one risk's paths doesn't cover another's" test "$status" -eq 1 \
  -a -n "$(grep -F "a change to sync behavior, which the classification left out" <<< "$output")"
rm -r "$REPO/SyncKit"
output="$(task stage S4 completed)"
status=$?
expect "S4 completes when the risk it shows had its logic kept" test "$status" -eq 0
task back S1 --reason "The model changes after all" > /dev/null
rm -r "$REPO/ModelKit"
change SyncKit/Sources/SyncKit/SyncEngine.swift "final class SyncEngine {}"
change ModelKit/Package.swift '        .product(name: "FormattingKit", package: "FormattingKit"),'
change Project.swift '        .package(product: "FormattingKit", type: .runtime),'
output="$(task classify design --risk sync --reason "Sync only")"
status=$?
expect "A Kit dependency the layer rules allow is no risk, since kit-deps.sh checks it" test "$status" -eq 0 \
  -a "$(state '.classification.detected | join(",")')" = "sync"
task back S1 --reason "The layer rules change too" > /dev/null
# The layer rules live under .dev/, which the stand-in excludes, so their change is committed
echo "SyncKit -> ModelKit" > "$REPO/.dev/kit-dependencies.txt"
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
rm -r "$REPO/SyncKit" "$REPO/ModelKit" "$REPO/Project.swift"

# Each design is a new version, with a copy and its content hash. S2 needs one, and an edit after it was
# recorded isn't covered by any review.
output="$(task stage S2 completed)"
status=$?
expect "S2 needs a recorded design" test "$status" -eq 1 -a -n "$(grep -F "No design is recorded" <<< "$output")"
printf '# Design\nOne engine.\n' > "$REPO/design.md"
output="$(task design "$REPO/design.md")"
status=$?
rm "$REPO/design.md"
expect "A design in the worktree that git neither tracks nor ignores is refused, as --context is" test "$status" -eq 1 \
  -a "$(state '.designs | length')" = "0" \
  -a -n "$(grep -F "/worktree/design.md is in the worktree, which git neither tracks nor ignores, so it would go into the PR" <<< "$output")"
printf '# Design\nOne engine.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
printf '# Design\nTwo engines.\n' > "$TMP/design.md"
output="$(task design "$TMP/design.md")"
expect "Each design is recorded as a new version, with a copy of what was recorded" \
  test "$(state '[.designs[].version] | join(",")')" = "1,2" -a "$(cat "$REPO/.dev/tasks/chore-race-screen/designs/v1.md" | tail -1)" = "One engine." \
  -a "$output" = "Design v2 recorded. Then run flow.sh again." -a -n "$(task status | grep -E "^Design: v2, from /.*/design.md$")"
echo "Three engines." >> "$TMP/design.md"
output="$(task stage S2 completed)"
status=$?
expect "A design edited after it was recorded can't complete S2" test "$status" -eq 1 -a -n "$(grep -F "changed after design v2 was recorded" <<< "$output")"
task design "$TMP/design.md" > /dev/null
# A design file gone from its path once recorded, as one in the worktree is once removed, reads as its copy
mv "$TMP/design.md" "$TMP/design-gone.md"
output="$(task stage S2 completed)"
status=$?
expect "A design file gone from its path once recorded reads as its copy, which completes S2" test "$status" -eq 0
mv "$TMP/design-gone.md" "$TMP/design.md"
output="$(task design "$TMP/design.md")"
status=$?
expect "A design is recorded only while S2 is active" test "$status" -eq 1 -a "$(state '.designs | length')" = "3"
task stage S3 active > /dev/null
output="$(task stage S3 completed)"
status=$?
expect "S3 needs a review that accepted the design" test "$status" -eq 1 -a -n "$(grep -F "No architecture review accepted design v3" <<< "$output")"
accept_design 1
output="$(task stage S3 completed)"
status=$?
expect "A Medium finding needs the developer's decision" test "$status" -eq 1 -a -n "$(grep -F "give the developer's decision" <<< "$output")"
task decide F1 accept --reason "The developer accepted one engine per store" > /dev/null
task stage S3 completed > /dev/null
output="$(task stage S4 active)"
status=$?
expect "S4 starts once S3 accepted the design" test "$status" -eq 0
change SyncKit/Sources/SyncKit/SyncEngine.swift "final class SyncEngine {}"
change ModelKit/Sources/ModelKit/Models/Goals/RaceGoal.swift '    @Model final class RaceGoal {}'
output="$(task stage S4 completed)"
status=$?
expect "A risk the changes show after S1 sends the task back to classify" test "$status" -eq 1 \
  -a -n "$(grep -F "a SwiftData schema or migration change, which the classification left out" <<< "$output")"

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
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(task start --release 1.23.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release saves its own S11–S12 checklist, and its start prints it" test "$status" -eq 0 \
  -a "$(jq -r '[.stages[].id] | join(" ")' "$MAIN/.dev/tasks/release-1.23.0.json")" = "S11 S12" \
  -a -n "$(grep -F "[>] S11 Release validation" <<< "$output")" -a -n "$(grep -F "[ ] S12 Deploy and monitor · developer" <<< "$output")" \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(task status --release 1.23)"
status=$?
expect "A release is named by its version" test "$status" -eq 1
output="$(task --release 1.23.0 status)"
status=$?
expect "--release before the command reads as after it" test "$status" -eq 0 \
  -a -n "$(grep -F "S11 Release validation" <<< "$output")"
hook_sees "$MAIN" "$MAIN/Scripts/task.sh" --release 9.9.9 start --model claude-opus-5-5 --effort high
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" \
  "$MAIN/Scripts/task.sh" --release 9.9.9 start --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "A release started with --release before start is the call the hook stamped, and starts" test "$status" -eq 0 \
  -a -e "$MAIN/.dev/tasks/release-9.9.9.json"
hook_sees "$MAIN" "$MAIN/Scripts/task.sh" start --release 9.9.8 --model claude-opus-5-5
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 CLAUDE_EFFORT=xhigh CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" \
  "$MAIN/Scripts/task.sh" start --release 9.9.8 --model claude-opus-5-5 2>&1)"
status=$?
expect "A release's start from Claude Code reads its effort from CLAUDE_EFFORT, as flow.sh start does" \
  test "$status" -eq 0 -a "$(jq -r .session.effort "$MAIN/.dev/tasks/release-9.9.8.json")" = "xhigh"
task stage S11 completed --release 1.23.0 > /dev/null
task stage S12 active --release 1.23.0 > /dev/null
output="$(task back S11 --release 1.23.0 --reason "Release validation needs another pass")"
status=$?
expect "A release returns to S11, and says so in one line, naming no flow.sh, which doesn't run a release" \
  test "$status" -eq 0 -a "$(jq -r '[.stages[].status] | join(" ")' "$MAIN/.dev/tasks/release-1.23.0.json")" = "active pending" \
  -a "$output" = "Back at S11: its results and every later stage's are invalidated."

# S11 completes only after the project's validate-release step: a release doesn't start without one, a failure leaves
# S11 active, a pass completes it, and the skip above was recorded with its reason
expect "A skipped validate-release is recorded when S11 completes" \
  test "$(jq -r '.steps[0] | "\(.name) \(.stage) \(.status) \(.reason)"' "$MAIN/.dev/tasks/release-1.23.0.json")" = "validate-release S11 skipped A stand-in has no release"
configure 'del(.steps["validate-release"])' "$MAIN/.dev/config.json"
output="$(task start --release 1.24.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release doesn't start without a validate-release step, naming it, the developer's to fix" test "$status" -eq 2 \
  -a ! -e "$MAIN/.dev/tasks/release-1.24.0.json" \
  -a -n "$(grep -F '.dev/config.json needs steps.validate-release: its command, or {"skip": "<why>"}' <<< "$output")"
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
expect "A validate-release that passes completes S11" test "$status" -eq 0 -a "$(tail -n 1 <<< "$output")" = "S11 completed." \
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
hook_sees "$REPO" "$REPO/Scripts/task.sh" start --model claude-opus-5-5 --effort high
output="$(env -u CODEX_THREAD_ID CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" "$REPO/Scripts/task.sh" start \
  --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "task.sh start without --release is refused, naming flow.sh start, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen.json" \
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
RUNLOG="$REPO/.dev/tasks/chore-race-screen/run.jsonl"
reset
task start --model claude-opus-5-5 --effort high > /dev/null
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
output="$(task note "The start refused" "the variable's path")"
status=$?
expect "A note is logged as one line with the stage, and leaves the state as it was" test "$status" -eq 0 \
  -a "$(jq -sr '.[0] | "\(.kind) \(.stage) \(.text)"' "$RUNLOG")" = "note S1 The start refused the variable's path" \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" -a -n "$(grep -F "Noted at S1" <<< "$output")"
output="$(task note " ")"
status=$?
expect "An empty note is refused, naming a skill lesson as well as a flow break, and task.sh note" test "$status" -eq 1 \
  -a -n "$(grep -F 'Say what broke or needed a workaround, or what a skill should have told you: task.sh note "<what happened>"' <<< "$output")"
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
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
echo "exit 1" > "$TMP/checks/test"
task check > /dev/null
echo "true" > "$TMP/checks/test"
checked="$(git -C "$REPO" rev-parse HEAD | cut -c 1-7)"
output="$(task run-review)"
status=$?
lines="$(grep '^- ' <<< "$output")"
expect "run-review lists the notes, the denials, the start with no ticket and a failed check, oldest first, with no review yet" \
  test "$status" -eq 0 -a "$(wc -l <<< "$lines" | tr -d ' ')" = "6" \
  -a -n "$(grep -F "Started with --no-ticket, as a chore with no ticket's gates: " <<< "$lines")" \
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
task classify routine --reason "A fix on an established pattern" > /dev/null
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
mkdir -p "$REPO/.dev/tasks/chore-race-screen"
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
task stage S12 active --release 1.27.0 > /dev/null
output="$(task stage S12 completed --release 1.27.0)"
status=$?
expect "A release's S12, the developer's, completes only on their words" test "$status" -eq 1 \
  -a "$(jq -r '.stages[1].status' "$MAIN/.dev/tasks/release-1.27.0.json")" = "active" \
  -a -n "$(grep -F "S12 is the developer's: complete it with their words, task.sh stage S12 completed --release <version> --reason <the developer's words>" <<< "$output")"
output="$(task stage S12 completed --release 1.27.0 --reason "1.27.0 is out and fine")"
status=$?
expect "A release's S12 completion prints its notes, not reviewed yet, and how to record the review" \
  test "$status" -eq 0 -a -n "$(grep -F "Note at S11: The archive's upload stalled" <<< "$output")" \
  -a -n "$(grep -F "Note at S11: -x was refused" <<< "$output")" \
  -a -n "$(grep -F "The run's review: not reviewed" <<< "$output")" -a -n "$(grep -F "Record it once reviewed" <<< "$output")"
output="$(task run-review --release 1.27.0 --nothing-to-log --reason "the release's record")"
status=$?
expect "A release's review is recorded after its S12, on its own log" test "$status" -eq 0 \
  -a "$(jq -sr '.[-1].kind' "$MAIN/.dev/tasks/release-1.27.0/run.jsonl")" = "review"

# Checks run on a commit, record each result with it, and S5 completes only when every one passed on it
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
echo "struct RaceSplits {}" > "$REPO/RaceSplits.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Add the splits"
HEAD_COMMIT="$(git -C "$REPO" rev-parse HEAD)"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
echo "// not committed" >> "$REPO/RaceSplits.swift"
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
  -a -n "$(grep -F "Its log: .dev/tasks/chore-race-screen/checks/2-build.log" <<< "$output")" \
  -a -n "$(grep -x "✅ check passed" <<< "$output")" -a -z "$(grep -F "The log is in" <<< "$output")"
output="$(task stage S5 completed)"
status=$?
expect "S5 can't complete with a check that didn't pass on the commit" test "$status" -eq 1 \
  -a -n "$(grep -F "build, test didn't pass on ${HEAD_COMMIT:0:7}" <<< "$output")"
# Each check's command runs with DEV_FLOW_CHECK, its name, so what it runs can tell only the check's log shows it
echo "echo \"\$DEV_FLOW_CHECK\" > $TMP/check-name" > "$TMP/checks/build"
output="$(task check build test)"
status=$?
expect "The checks named run again, and S5 completes on their last results" test "$status" -eq 0 \
  -a "$(cat "$TMP/check-name")" = "build" \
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
echo "echo '// formatted' >> RaceScreen.swift" > "$TMP/checks/check"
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

# S4 records the tree its rules read, and S5 and the candidate refuse a commit S4 didn't complete on, which goes back
# through S4 first
reset
at_s6
expect "S4 records the tree it completed on" test "$(state '.stages[3].tree')" = "$(git -C "$REPO" rev-parse 'HEAD^{tree}')"
task back S5 --reason "A late fix" > /dev/null
commit RaceScreen.swift "// a late fix"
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
commit RaceScreen.swift "// a note at S6"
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
output="$(task candidate)"
status=$?
expect "A candidate with UI needs a capture of it" test "$status" -eq 1 -a -n "$(grep -F "No UI capture shows ${CANDIDATE:0:7}" <<< "$output")"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "The candidate records the commit, its base, its checks, and its diff" test "$status" -eq 0 \
  -a "$(state '.candidates[0] | "\(.id) \(.commit) \(.base) \(.ui.applies) \([.checks[].name] | join(","))"')" \
  = "1 $CANDIDATE $(git -C "$REPO" merge-base origin/main HEAD) false build,check,test" \
  -a "$(state '.stages[5] | "\(.status) \(.candidate)"')" = "completed $CANDIDATE" \
  -a "$output" = "Candidate 1 recorded: ${CANDIDATE:0:7}, without UI. Then run flow.sh again." \
  -a -n "$(task status | grep -F "[x] S6  Review candidate snapshot · ${CANDIDATE:0:7}")" \
  -a -n "$(grep "^+struct RaceScreen {}" "$(state '.candidates[0].diff')")"
expect "A project's candidate records no changelog reason, since only the framework keeps changelog files" \
  test "$(state '.candidates[0].changelog')" = "null"
reset
at_s4
for flag in --no-changelog-reason --no-pages-reason; do
  output="$(task stage S4 completed $flag "Only a suite changed")"
  status=$?
  expect "In a project, $flag is refused" test "$status" -eq 1 \
    -a "$(state '.stages[] | select(.id == "S4") | .status')" = "active" \
    -a -n "$(grep -F -- "$flag is for a branch of dev-flow-work's own checkout" <<< "$output")"
done

# In a project, the checks run on a commit that holds what install writes from its config and its pinned framework,
# here this repository's files, which a thin package's checkout links to: a config that changes it, as a check added
# without install, fails before any check runs, naming the file and install, and passes once install's changes are
# committed. Under DEV_FLOW_PATH, whose tool is built from the override, the comparison is refused, and a link install
# wrote under it fails once it's unset, naming install. Every case above has neither a framework linked nor a thin
# package, so nothing is compared. The case leaves the branch, its hooks and the link as it found them
reset
setup_head="$(git -C "$REPO" rev-parse HEAD)"
FRAMEWORK="$(cd "$SCRIPTS/.." && pwd -P)"
mkdir -p "$REPO/Scripts/Tool/.build/checkouts"
printf '// swift-tools-version: 5.9\nimport PackageDescription\n\nlet package = Package(name: "Tool")\n' \
  > "$REPO/Scripts/Tool/Package.swift"
ln -s "$FRAMEWORK" "$REPO/Scripts/Tool/.build/checkouts/dev-flow-work"
# An override, a copy of what install reads, whose block has a rule the pin's doesn't
OVERRIDE="$TMP/override"
mkdir -p "$OVERRIDE"
cp -R "$FRAMEWORK/CHANGELOG.md" "$FRAMEWORK/Scripts" "$FRAMEWORK/Skills" "$FRAMEWORK/Templates" "$FRAMEWORK/Docs" "$OVERRIDE/"
echo "- A rule only the override has." >> "$OVERRIDE/Templates/AGENTS.md"
# install_setup [override]: install, on the pinned checkout or the override given, and its changes committed with
# the git hooks it sets skipped
install_setup() {
  (cd "$REPO" && DEV_FLOW_PATH="${1:-}" ./Scripts/dev install > /dev/null 2>&1)
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --no-verify -m "Set up on the framework"
}
install_setup
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
task stage S4 active > /dev/null
# The git hooks run only while core.hooksPath names the flow's, which S4 and S5 check as doctor does
git -C "$REPO" config --unset core.hooksPath
output="$(task stage S4 completed)"
status=$?
expect "A checkout whose core.hooksPath isn't the flow's fails S4's setup check, naming it and install" test "$status" -eq 1 \
  -a -n "$(grep -F "The git hooks aren't installed: core.hooksPath isn't Scripts/hooks" <<< "$output")" \
  -a -n "$(grep -F "Run ./Scripts/dev install, then commit what it changes" <<< "$output")"
git -C "$REPO" config core.hooksPath Scripts/hooks
output="$(DEV_FLOW_PATH="$OVERRIDE" task stage S4 completed)"
status=$?
expect "Under DEV_FLOW_PATH, whose tool is built from the override, S4's setup check is refused, naming it" \
  test "$status" -eq 1 -a "$(state '.stages[] | select(.id == "S4") | .status')" = "active" \
  -a -n "$(grep -F "DEV_FLOW_PATH names $OVERRIDE, so this tool is built from it, and only the pinned tool tells the setup the pin writes: unset DEV_FLOW_PATH, then run this again" <<< "$output")"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
output="$(DEV_FLOW_PATH="$OVERRIDE" task check)"
status=$?
expect "and so is S5's, before any check runs" test "$status" -eq 1 -a "$(state '.checks // [] | length')" = "0" \
  -a -n "$(grep -F "DEV_FLOW_PATH names $OVERRIDE" <<< "$output")"
output="$(task check)"
status=$?
expect "A project's checks pass on a commit that holds what install writes from the pin" \
  test "$status" -eq 0 -a "$(state '.checks | length')" = "3"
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
# Install under the override writes its block and links it, which the pin doesn't: once it's unset, S5 names install
install_setup "$OVERRIDE"
output="$(task check)"
status=$?
expect "A setup install wrote under DEV_FLOW_PATH fails before any check runs once it's unset, naming install" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "6" \
  -a -n "$(grep -F ".dev/framework links to $OVERRIDE, which DEV_FLOW_PATH named, not the pin's checkout: run ./Scripts/dev install with DEV_FLOW_PATH unset" <<< "$output")"
# A thin package pins the framework install links, so a project's checkout without the link was never set up
rm "$REPO/.dev/framework"
output="$(task check)"
status=$?
expect "A thin package with no framework linked fails before any check runs, naming the link and install" \
  test "$status" -eq 1 -a "$(state '.checks | length')" = "6" \
  -a -n "$(grep -F "No framework is linked at .dev/framework, so the setup can't be compared with what install writes: run ./Scripts/dev install" <<< "$output")"
git -C "$REPO" config --unset core.hooksPath
rm -r "$REPO/Scripts/Tool" "$OVERRIDE"
git -C "$REPO" reset --quiet --hard "$setup_head"

# A config a start would refuse: S4's completion refuses it, naming what the start refuses, and so does S5 before
# any check runs, so no ticket merges a config that refuses every later start, its fix's included
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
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

# In the framework's own checkout, the branch adds its changelog entry, Changes/<branch>.md, which the candidate
# reads as the release does, or says why it needs none. A release's branch, whose CHANGELOG.md names another first
# version than its base's, needs none. The stand-in is the framework's while it has Sources/DevFlow/Tool.swift, and
# these cases leave the branch and origin/main as they found them
case_head="$(git -C "$REPO" rev-parse HEAD)"
old_main="$(git -C "$REPO" rev-parse origin/main)"
cp "$MAIN/.git/info/exclude" "$TMP/exclude"
printf '/Sources/DevFlow/Tool.swift\n' >> "$MAIN/.git/info/exclude"
mkdir -p "$REPO/Sources/DevFlow" && echo "// The tool" > "$REPO/Sources/DevFlow/Tool.swift"
# Its release starts as a chore, never as a release's task in its main checkout
mkdir -p "$MAIN/Sources/DevFlow" && echo "// The tool" > "$MAIN/Sources/DevFlow/Tool.swift"
output="$(task start --release 1.50.0 --model claude-opus-5-5 --effort high)"
status=$?
rm -r "$MAIN/Sources/DevFlow" && rmdir "$MAIN/Sources"
expect "dev-flow-work's main checkout refuses a release's task, naming the chore a release starts as" test "$status" -eq 1 \
  -a ! -e "$MAIN/.dev/tasks/release-1.50.0.json" \
  -a -n "$(grep -F "dev-flow-work's release starts as a chore, not a release's task: ./Scripts/wt.sh new chore/release-<x-y-z>, then ./Scripts/flow.sh start --no-ticket" <<< "$output")"
# git_commit <message>: commits everything on the branch checked out
git_commit() {
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "$1"
}
# entry <content>: commits the branch's changelog file with the content given
entry() {
  mkdir -p "$REPO/Changes"
  printf '%b' "$1" > "$REPO/Changes/chore-race-screen.md"
  git_commit "The changelog entry"
}
# on_main <file> <content>...: pushes another PR's changelog files to origin/main, and merges it into the branch
on_main() {
  git -C "$REPO" checkout --quiet -B others origin/main
  mkdir -p "$REPO/Changes"
  while [ "$#" -gt 1 ]; do
    printf '%b' "$2" > "$REPO/Changes/$1"
    shift 2
  done
  git_commit "Other PRs' entries"
  git -C "$REPO" push --quiet origin HEAD:main
  git -C "$REPO" checkout --quiet chore/race-screen
  git -C "$REPO" branch --quiet -D others
  git -C "$REPO" fetch --quiet origin main
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-edit origin/main
}
# s4 <jq path>: S4's record, as the gates leave it
s4() {
  state ".stages[] | select(.id == \"S4\") | $1"
}
# S4 refuses what the gates refuse, before any check runs, and takes their escapes, which it records for the candidate
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "S4 refuses a framework branch without its changelog entry, naming the file and its flag" \
  test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "This branch adds no changelog entry. Write it in Changes/chore-race-screen.md" <<< "$output")" \
  -a -n "$(grep -F -- "task.sh stage S4 completed --no-changelog-reason <why>" <<< "$output")"
output="$(task stage S4 completed --no-changelog-reason "Only a suite changed" --no-pages-reason "Nothing they describe")"
status=$?
expect "--no-pages-reason on a branch that has no entry is refused, since it needs no page changed" \
  test "$status" -eq 1 -a -n "$(grep -F "and this one has no entry" <<< "$output")"
output="$(task stage S5 active --no-changelog-reason "Only a suite changed")"
status=$?
expect "--no-changelog-reason goes with S4's completion alone" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--no-changelog-reason completes S4, which records it for the candidate" <<< "$output")"
from_s4 --no-changelog-reason "Only a suite changed"
expect "--no-changelog-reason passes it, and S4 records why" test "$(s4 .changelog.reason)" = "Only a suite changed" \
  -a "$(s4 .pages)" = "null" -a "$(state '.stages[] | select(.id == "S6") | .status')" = "active"
output="$(task candidate --no-ui --reason "Only the store changed" --no-changelog-reason "Only a suite changed")"
status=$?
expect "The candidate takes no escape of its own, naming S4's" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--no-changelog-reason completes S4, which records it for the candidate: task.sh stage S4 completed --no-changelog-reason <why>" <<< "$output")"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "The candidate's gates read S4's reason, and the candidate records it" \
  test "$status" -eq 0 -a "$(state '.candidates[0].changelog.reason')" = "Only a suite changed" \
  -a "$(state '.candidates[0].pages')" = "null"
reset
entry '- No kind\n'
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A changelog file the release couldn't read is refused, naming it" test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "Changes/chore-race-screen.md names no kind on its first line" <<< "$output")"
# S4 reads the worktree as the commit it would be, untracked files included
reset
at_s4
mkdir -p "$REPO/Changes" && printf -- '- Not committed, with no kind\n' > "$REPO/Changes/chore-race-screen.md"
output="$(task stage S4 completed)"
status=$?
rm "$REPO/Changes/chore-race-screen.md"
expect "and so is one not committed yet" test "$status" -eq 1 \
  -a -n "$(grep -F "Changes/chore-race-screen.md names no kind on its first line" <<< "$output")"
# Every file says what a project does on the version that ships it, and a major one, which a project migrates, more
# than none, as the release reads none: alone, on its line or under it
reset
entry 'Kind: minor\n\n- The race screen shows the splits\n'
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A changelog file with no Migration bullet is refused, naming it and the install every bump runs" \
  test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "Changes/chore-race-screen.md has no - Migration: bullet, or an empty one: say what a project does on the version that ships it beyond the bump's dev install, or - Migration: none. when nothing remains, as for a change that reaches a project only through what install writes, such as the AGENTS.md block or a skill" <<< "$output")"
for migration in '- Migration: None.\n' '- Migration:\n  none.\n'; do
  reset
  entry "Kind: major\n\n- The race screen drops its splits key\n$migration"
  at_s4
  output="$(task stage S4 completed)"
  status=$?
  expect "A major one whose Migration bullet says none is refused: $migration" test "$status" -eq 1 \
    -a -n "$(grep -F "Changes/chore-race-screen.md is Kind: major, a change a project must migrate, so its - Migration: bullet gives the commands and config edits, never none" <<< "$output")"
done
reset
entry 'Kind: major\n\n- The race screen drops its splits key\n- Migration: None needed, the key was never read.\n'
at_s4
output="$(task stage S4 completed --no-pages-reason "Only a suite changed")"
status=$?
expect "and one that says more than none passes, as the release lists it" test "$status" -eq 0 \
  -a "$(s4 .status)" = "completed"
for migration in '- Migration:\n' '- Migration:\n\n- The race screen drops its splits key\n'; do
  reset
  entry "Kind: minor\n\n- The race screen shows the splits\n$migration"
  at_s4
  output="$(task stage S4 completed)"
  status=$?
  expect "An empty Migration bullet is refused: $migration" test "$status" -eq 1 \
    -a -n "$(grep -F "Changes/chore-race-screen.md has no - Migration: bullet, or an empty one" <<< "$output")"
done
reset
entry 'Kind: minor\n\n- The race screen shows the splits\n- Migration: none.\n'
at_s4
output="$(task stage S4 completed --no-changelog-reason "Only a suite changed")"
status=$?
expect "--no-changelog-reason on a branch that adds its entry is refused" \
  test "$status" -eq 1 -a -n "$(grep -F "and this one has Changes/chore-race-screen.md" <<< "$output")"
output="$(task stage S4 completed)"
status=$?
expect "A branch that adds its entry and changes neither page that describes the flow is refused, naming both and the flag" \
  test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "changes neither README.md nor Docs/development-flow.html, which describe the flow" <<< "$output")" \
  -a -n "$(grep -F -- "task.sh stage S4 completed --no-pages-reason <why>" <<< "$output")"
from_s4 --no-pages-reason "Only a suite changed"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "--no-pages-reason passes it, and S4 and the candidate record why" \
  test "$status" -eq 0 -a "$(s4 .pages.reason)" = "Only a suite changed" \
  -a "$(state '.candidates[0].pages.reason')" = "Only a suite changed" -a "$(state '.candidates[0].changelog')" = "null"
mkdir -p "$REPO/Docs" && echo "<p>The race screen</p>" >> "$REPO/Docs/development-flow.html"
git_commit "The flow page"
reset
at_s4
output="$(task stage S4 completed --no-pages-reason "Only a suite changed")"
status=$?
expect "--no-pages-reason on a branch that changes a page is refused, naming it" \
  test "$status" -eq 1 -a -n "$(grep -F "and this one changes Docs/development-flow.html" <<< "$output")"
from_s4
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "A branch that adds its entry and changes a page passes, with no reason recorded" \
  test "$status" -eq 0 -a "$(s4 .changelog)" = "null" -a "$(s4 .pages)" = "null" \
  -a "$(state '.candidates[0].changelog')" = "null" -a "$(state '.candidates[0].pages')" = "null"
# Only a release's branch writes CHANGELOG.md
printf '# Changelog\n\n## Unreleased\n\n- The race screen shows the splits\n' > "$REPO/CHANGELOG.md"
git_commit "Write the changelog"
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A branch other than a release's that changes CHANGELOG.md is refused, naming the checkout that puts it back" \
  test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "This branch changes CHANGELOG.md, which only a release's branch writes: git checkout $(git -C "$REPO" merge-base origin/main HEAD) -- CHANGELOG.md puts it back, and the change's entry goes in Changes/chore-race-screen.md" <<< "$output")"
git -C "$REPO" rm --quiet CHANGELOG.md
git_commit "No changelog"
# Two other PRs' files reach origin/main, and the branch takes them in. Deleting one, a rename included, is refused
# whether or not the branch adds its own file, naming the checkout that puts it back, unless the reason says why it
# goes, as a revert of that PR does
on_main feat-other.md 'Kind: patch\n\n- Other\n- Migration: none.\n' fix-more.md 'Kind: patch\n\n- More\n- Migration: none.\n'
git -C "$REPO" mv Changes/feat-other.md Changes/feat-renamed.md
git_commit "Rename another PR's file"
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A branch that renames another PR's waiting file is refused with its own entry, naming the checkout that puts it back" \
  test "$status" -eq 1 -a "$(s4 .status)" = "active" \
  -a -n "$(grep -F "This branch deletes another PR's entry waiting for the release, Changes/feat-other.md: git checkout $(git -C "$REPO" rev-parse origin/main) -- Changes/feat-other.md puts it back" <<< "$output")" \
  -a -n "$(grep -F -- "Or say why, as a revert of that PR does: task.sh stage S4 completed --no-changelog-reason <why>" <<< "$output")"
from_s4 --no-changelog-reason "It reverts feat/other"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "--no-changelog-reason says why it goes, beside the branch's own entry, and the candidate records it" \
  test "$status" -eq 0 -a "$(state '.candidates[0].changelog.reason')" = "It reverts feat/other"
# An edit of another PR's entry, as a PR that replaces what it says makes, is taken, and read as the release reads it
git -C "$REPO" mv Changes/feat-renamed.md Changes/feat-other.md
printf 'Kind: patch\n\n- Other, as a later PR says it\n- Migration: none.\n' > "$REPO/Changes/feat-other.md"
git_commit "Edit another PR's entry"
reset
at_s6
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "A branch's edit of another PR's entry is taken" test "$status" -eq 0 -a "$(state '.candidates[0].changelog')" = "null"
# and is the branch's entry, with no file of its own, for both gates
edited="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" rm --quiet Changes/chore-race-screen.md Docs/development-flow.html
git_commit "Only the edit, and no page"
reset
at_s4
output="$(task stage S4 completed --no-changelog-reason "Only a suite changed")"
status=$?
expect "An edit of another PR's entry alone is the branch's entry" test "$status" -eq 1 \
  -a -n "$(grep -F "and this one has Changes/feat-other.md" <<< "$output")"
output="$(task stage S4 completed)"
status=$?
expect "and the pages' gate reads it so" test "$status" -eq 1 \
  -a -n "$(grep -F "This branch has its changelog entry, a change every project sees, and changes neither" <<< "$output")"
output="$(task stage S4 completed --no-pages-reason "Only a suite changed")"
status=$?
expect "which its escape passes" test "$status" -eq 0 -a "$(s4 .pages.reason)" = "Only a suite changed"
git -C "$REPO" checkout --quiet "$edited" -- Changes/chore-race-screen.md Docs/development-flow.html
git_commit "The branch's entry and page back"
printf -- '- Other, with no kind\n' > "$REPO/Changes/feat-other.md"
git_commit "Break another PR's entry"
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "and read as the release reads it" test "$status" -eq 1 \
  -a -n "$(grep -F "Changes/feat-other.md names no kind on its first line" <<< "$output")"
printf 'Kind: patch\n\n- Other\n- Migration: none.\n' > "$REPO/Changes/feat-other.md"
git_commit "Restore another PR's entry"
# Deleting every file is no release while CHANGELOG.md names the base's version: a release names its own
git -C "$REPO" rm --quiet Changes/feat-other.md Changes/fix-more.md Changes/chore-race-screen.md
git_commit "Gather all"
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A branch that deletes every file, its changelog naming no other version, is no release" test "$status" -eq 1 \
  -a -n "$(grep -F "This branch deletes other PRs' entries waiting for the release, Changes/feat-other.md, Changes/fix-more.md:" <<< "$output")"
# A release gathered and not committed yet is one, as S4 reads the commit its worktree would be
reset
at_s4
printf '# Changelog\n\n## 1.1.0\n\n- Other\n- More\n' > "$REPO/CHANGELOG.md"
output="$(task stage S4 completed)"
status=$?
expect "A release's branch, whose changelog names another first version than its base's, needs no entry, before its commit too" \
  test "$status" -eq 0 -a "$(s4 .changelog)" = "null"
git_commit "Release 1.1.0"
reset
at_s6
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "and its candidate needs none" test "$status" -eq 0 -a "$(state '.candidates[0].changelog')" = "null"
# A PR merges its file into origin/main after the release gathered the others: publish.sh, after its fetch, the
# candidate, though S4 passed before, and S4 refuse the release, its escape or not, naming the file and the remedy
reset
at_s6
git -C "$REPO" checkout --quiet -B others origin/main
printf 'Kind: patch\n\n- Later\n' > "$REPO/Changes/fix-later.md"
git_commit "A later PR's entry"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet chore/race-screen
git -C "$REPO" branch --quiet -D others
remedy="This release's merge with origin/main holds Changes/fix-later.md, which a PR merged after the release gathered the others. Revert the release's commits, merge origin/main, run ./Scripts/changes.sh release again, then write the version's intro and its pin in Templates/Tool/Package.swift again"
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "The candidate refuses a release whose merge with origin/main holds a file, naming the file and the remedy" \
  test "$status" -eq 1 -a "$(state '.candidates // [] | length')" = "0" -a -n "$(grep -F "$remedy" <<< "$output")"
output="$(publish)"
status=$?
expect "and so does publish.sh, after its fetch" test "$status" -eq 1 -a -n "$(grep -F "$remedy" <<< "$output")"
for reason in "" "Only a suite changed"; do
  reset
  at_s4
  output="$(task stage S4 completed ${reason:+--no-changelog-reason "$reason"})"
  status=$?
  expect "and so does S4${reason:+, with --no-changelog-reason}" test "$status" -eq 1 -a -n "$(grep -F "$remedy" <<< "$output")"
done
git -C "$REPO" rm --quiet CHANGELOG.md
git -C "$REPO" checkout --quiet origin/main -- Changes/feat-other.md Changes/fix-more.md
git_commit "No release, and the other PRs' files back"
# An earlier PR of this branch's name left its file waiting on origin/main: the branch can't add its own, nor pass
# by changing that one, which would lose its entry
on_main chore-race-screen.md 'Kind: patch\n\n- An earlier PR of this name\n- Migration: none.\n'
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "A branch whose file an earlier PR's waiting entry holds is refused, naming a fresh branch" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "Changes/chore-race-screen.md holds an earlier PR's entry, waiting for its release" <<< "$output")" \
  -a -n "$(grep -F "wt.sh new <type>/<slug>" <<< "$output")"
printf -- '- This PR'"'"'s entry\n' >> "$REPO/Changes/chore-race-screen.md"
git_commit "Change the earlier entry"
reset
at_s4
output="$(task stage S4 completed)"
status=$?
expect "and changing that file doesn't pass for the branch's own entry" \
  test "$status" -eq 1 -a -n "$(grep -F "holds an earlier PR's entry" <<< "$output")"
git -C "$REPO" push --quiet --force origin "$old_main:main"
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" checkout --quiet -B chore/race-screen "$case_head"
rm -rf "$REPO/Sources/DevFlow" "$REPO/Changes"
rmdir "$REPO/Sources" 2> /dev/null
cp "$TMP/exclude" "$MAIN/.git/info/exclude"

# A visual candidate's captures are the ones the session kept with evidence.sh add, and the candidate runs no step for
# them: a config's verify-ui, which an earlier version ran, is read by nothing
reset
configure '.steps["verify-ui"] = "false"'
at_s6
printf "shot" > "$TMP/shot.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "A visual candidate takes the captures the session kept, and runs no step, a config's verify-ui included" \
  test "$status" -eq 0 \
  -a "$(state '.candidates[0].ui | "\(.applies) \(.captures | length) \(.captures[0].kind) \(.captures[0].caption) \(.step // "none")"')" = "true 1 simulator Home none" \
  -a "$(state '.steps // [] | length')" = "0" -a -n "$(grep -F "with 1 capture(s)" <<< "$output")"
# The candidate's gates that read no capture, as every check passed on the commit, pass before it writes anything
reset
at_s6
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Later"
output="$(task candidate)"
status=$?
expect "A commit no check passed on is refused its candidate, which writes nothing" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/chore-race-screen/candidates" \
  -a -n "$(grep -F "didn't pass on $(git -C "$REPO" rev-parse --short=7 HEAD). Run: task.sh check" <<< "$output")"
# A capture the session drops leaves the candidate, which records it for the reviewer; alone, once dropped, it leaves
# no capture
reset
at_s6
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Settings" > /dev/null 2>&1
"$REPO/Scripts/evidence.sh" drop 2 --reason "Not this change's screen" > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "A dropped capture leaves the candidate, which records it" test "$status" -eq 0 \
  -a "$(state '[.candidates[0].ui.captures[].id] | map(tostring) | join(" ")')" = "1" \
  -a "$(state '[.candidates[0].ui.dropped[] | "\(.id) \(.dropped.reason)"] | join(", ")')" = "2 Not this change's screen"
reset
at_s6
"$REPO/Scripts/evidence.sh" add simulator "$TMP/shot.png" --caption "Home" > /dev/null 2>&1
"$REPO/Scripts/evidence.sh" drop 1 --reason "Not this change's screen" > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "and with its only capture dropped, the candidate has none" test "$status" -eq 1 \
  -a -n "$(grep -F "No UI capture shows" <<< "$output")" -a "$(state '.candidates // [] | length')" = "0"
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
  -a -n "$(grep -F "Give the developer's decision: task.sh stage S7 skipped --reason <the developer's words>" <<< "$output")"
answer "[$(finding High)]" > /dev/null
output="$(task stage S7 completed)"
status=$?
expect "A Critical or High finding keeps S7 open" test "$status" -eq 1 -a -n "$(grep -F "F1 block the candidate" <<< "$output")"
answer '[]' '["Should the splits show the stations?"]' "[$(earlier F1 fixed)]" > /dev/null
output="$(task stage S7 completed)"
status=$?
expect "Questions for the developer keep S7 open" test "$status" -eq 1 \
  -a -n "$(grep -F "S7 is blocked: Review 1 asks the developer: Should the splits show the stations?" <<< "$output")" \
  -a -n "$(grep -F "answer 1 --reason <the developer's words>" <<< "$output")"
expect "The checklist shows S7 blocked on the review's questions" \
  test -n "$(task status | grep -F "[!] S7  Independent local review · blocked: Review 1 asks the developer: Should the splits show the stations?")"
task answer 1 --reason "No, the splits show no stations" > /dev/null
answer > /dev/null
echo "// later" >> "$REPO/RaceScreen.swift"
output="$(task stage S7 completed)"
status=$?
expect "A change after the review keeps S7 open" test "$status" -eq 1 -a -n "$(grep -F "isn't candidate 1 anymore" <<< "$output")"
git -C "$REPO" checkout --quiet -- .
output="$(task stage S7 completed)"
status=$?
expect "An accepted review of the candidate completes S7" test "$status" -eq 0 \
  -a -n "$(task status | grep -F "[x] S7  Independent local review · reviewer · review 1: code accepted, UI/UX not applicable")"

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
expect "S8 waits for S7" test "$status" -eq 1
output="$(task stage S8 completed)"
status=$?
expect "A review with a blocking finding doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "S8 passes the candidate S7 reviewed" <<< "$output")"
output="$(task decide F1 accept --reason "The developer: fine for now")"
status=$?
expect "The developer accepts the risk of a Medium finding only" test "$status" -eq 1 -a -n "$(grep -F "Medium finding only. F1 is High: it gets fixed, task.sh back S4 --reason <why>, unless the developer rejects it as wrong, task.sh decide F1 reject --reason <the developer's words>" <<< "$output")" \
  -a "$(state '.findings[0].decision')" = "null"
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
  -a -n "$(grep -xF "  F2 Low code · RaceScreen.swift:1 · deferred" <<< "$output")"
expect "Only a finding the fix addressed counts an unsuccessful fix" test "$(state '[.findings[].attempts] | join(" ")')" = "0 0 0" \
  -a "$(state '.fixing')" = "[]"
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
output="$(task stage S8 completed)"
status=$?
expect "A Medium finding needs a fix or the developer's decision" test "$status" -eq 1 -a -n "$(grep -F "F3 still need action" <<< "$output")"
task decide F3 accept --reason "The developer, in the chat: the re-sort is fine for 1.23" > /dev/null
echo "// later" >> "$REPO/RaceScreen.swift"
output="$(task stage S8 completed)"
status=$?
expect "A change after the review doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "The worktree changed after review 1" <<< "$output")"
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
expect "A diff that isn't what S6 recorded doesn't pass S8" test "$status" -eq 1 -a -n "$(grep -F "diff or captures aren't what S6 recorded" <<< "$output")"
cp "$TMP/diff.saved" "$DIFF_FILE"
output="$(task stage S8 completed)"
status=$?
expect "S8 passes a current review with every finding fixed, decided, or Low and deferred" test "$status" -eq 0 \
  -a "$output" = "S8 completed. Then run flow.sh again." -a -n "$(task status | grep -F "[x] S8  Final local gate")" \
  -a -n "$(task status | grep -F "  F3 Medium code · RaceScreen.swift:1 · accept by the developer: The developer, in the chat: the re-sort is fine for 1.23")" \
  -a -n "$(task status | grep -F "  F2 Low code · RaceScreen.swift:1 · deferred")"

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
output="$(task back S4 --by developer --reason "The developer: sort the splits by station")"
status=$?
expect "A second change the developer asks for, with no return of the session's own between them, is theirs too" \
  test "$status" -eq 0 -a "$(state '.directed.reason')" = "The developer: sort the splits by station"
expect "A task already back, whose PR is a draft, asks GitHub for nothing more" \
  test "$(wc -l < "$TMP/pr-ready.log" | tr -d ' ')" = "1"
next_candidate
output="$(task stage S7 completed)"
status=$?
expect "The candidate passes S7 without a review, and adds no round of fixes" test "$status" -eq 0 \
  -a "$(state '.candidates[-1].directed.reason')" = "The developer: sort the splits by station" -a "$(state '.directed')" = "null" \
  -a "$(state '.reviewed | length')" = "2" \
  -a -n "$(task status | grep -F "[x] S7  Independent local review · reviewer · candidate 3: the change the developer asked for, not independently reviewed")"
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

# A return of the session's own clears the developer's direction, and until the next publish, a change the developer
# asks for goes in a candidate the reviewer reads with it
output="$(task back S4 --reason "A change of the session's own")"
status=$?
expect "A return without the developer clears it" test "$status" -eq 0 -a "$(state '.directed')" = "null"
task stage S4 completed > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
output="$(task back S4 --by developer --reason "The developer: sort the splits by station")"
status=$?
expect "and the developer's return after it is refused, naming the session's, so the next candidate gets the reviewer" \
  test "$status" -eq 1 -a "$(state '.directed')" = "null" -a "$(state '.stages[5].status')" = "active" \
  -a -n "$(grep -F "The session's own return to S4 since the PR's last publish (A change of the session's own) puts its change in the next candidate too, which gets the independent review: task.sh back S4 --reason <why>" <<< "$output")"

# dev deploy runs the project's deploy step, only as approved.sh's step on the developer's yes, which sets its marker,
# and only in the main checkout, with no changes, at origin/main's head, which must be the commit the release's S11
# validated, recorded on its task: any other call is refused, naming what's wrong
deploy() {
  local root="${DEPLOY_FROM:-$MAIN}"
  (cd "$root" && DEV_FLOW_SCRIPTS="$root/Scripts" DEV_FLOW_APPROVED="${APPROVED-A1}" "$DEV_FLOW_TOOL" deploy "$@" 2>&1)
}
release() {
  jq -r "$1" "$MAIN/.dev/tasks/release-1.40.0.json"
}
reset
git -C "$MAIN" fetch --quiet origin main && git -C "$MAIN" merge --quiet --ff-only origin/main
validated="$(git -C "$MAIN" rev-parse HEAD)"
printf '#!/bin/bash\necho "shipped from $(pwd)"\n' > "$MAIN/Scripts/deploy.sh"
chmod +x "$MAIN/Scripts/deploy.sh"
echo "true" > "$TMP/validate"
configure ".steps.deploy = \"./Scripts/deploy.sh\" | .steps[\"validate-release\"] = \"bash $TMP/validate\"" "$MAIN/.dev/config.json"
output="$(APPROVED='' deploy --release 1.40.0)"
status=$?
expect "A deploy approved.sh doesn't run is refused, naming its call" test "$status" -eq 1 \
  -a -n "$(grep -F 'A deploy is the developer'"'"'s: ask them, and on their yes run ./Scripts/approved.sh --reason "<their words>" -- ./Scripts/dev deploy --release <version>' <<< "$output")"
output="$(deploy now)"
status=$?
expect "A deploy that names no release is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "Give the release whose task validated what ships, and nothing else: dev deploy --release <version>" <<< "$output")"
output="$(DEPLOY_FROM="$REPO" deploy --release 1.40.0)"
status=$?
expect "A deploy from a linked worktree is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "a release's task and its deploy run in the main checkout, at origin/main" <<< "$output")"
output="$(deploy --release 1.40.0)"
status=$?
expect "A deploy with no release's task is refused, naming how it starts" test "$status" -eq 1 \
  -a -n "$(grep -F "No task is saved for release-1.40.0. Start it with: task.sh start --release <version>" <<< "$output")" \
  -a -z "$(grep -F "shipped from" <<< "$output")"
task start --release 1.40.0 --model claude-opus-5-5 --effort high > /dev/null
output="$(deploy --release 1.40.0)"
status=$?
expect "and so is one before its S11 completed" test "$status" -eq 1 \
  -a -n "$(grep -F "release-1.40.0's S11 is active: a deploy ships the commit S11 validated" <<< "$output")"
# S11 validates a commit: not a checkout with changes, before its step runs, nor one that moves while it runs
touch "$MAIN/stray.txt"
output="$(task stage S11 completed --release 1.40.0)"
status=$?
rm "$MAIN/stray.txt"
expect "S11 is refused on a main checkout with changes, before its step runs" test "$status" -eq 1 \
  -a "$(release '.stages[0].status')" = "active" -a "$(release '.steps | length')" = "0" \
  -a -n "$(grep -F "S11 validates the commit the release ships, and the main checkout has changes no commit holds" <<< "$output")"
printf 'git -C "%s" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m Moved\n' "$MAIN" \
  > "$TMP/validate"
output="$(task stage S11 completed --release 1.40.0)"
status=$?
moved="$(git -C "$MAIN" rev-parse HEAD)"
expect "S11 whose checkout moved while its step ran stays active, naming both commits, and records none" \
  test "$status" -eq 1 -a "$(release '.stages[0].status')" = "active" -a "$(release '.stages[0].commit')" = "null" \
  -a -n "$(grep -F "The main checkout moved from ${validated:0:7} to ${moved:0:7} while validate-release ran" <<< "$output")"
git -C "$MAIN" reset --quiet --hard "$validated"
echo "true" > "$TMP/validate"
task stage S11 completed --release 1.40.0 > /dev/null
expect "S11 records the commit it validated" test "$(release '.stages[0].commit')" = "$validated"
touch "$MAIN/stray.txt"
output="$(deploy --release 1.40.0)"
status=$?
rm "$MAIN/stray.txt"
expect "A deploy from a main checkout with changes is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "The main checkout has changes no commit holds, which a deploy would ship with the release" <<< "$output")"
# origin/main moved past what S11 validated: at its head, the deploy is refused, as the developer decided, and behind
# it too
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Merged after S11"
git -C "$MAIN" push --quiet origin HEAD:main
next="$(git -C "$MAIN" rev-parse HEAD)"
output="$(deploy --release 1.40.0)"
status=$?
expect "A deploy of a commit S11 didn't validate is refused, naming both" test "$status" -eq 1 \
  -a -n "$(grep -F "release-1.40.0's S11 validated ${validated:0:7}, and HEAD is ${next:0:7}, origin/main's head: a deploy ships only the commit its release validated, so the commits since go in the next release's task" <<< "$output")" \
  -a "$(release '[.events[] | select(.event == "deploy")] | length')" = "0"
git -C "$MAIN" reset --quiet --hard "$validated"
output="$(deploy --release 1.40.0)"
status=$?
expect "and so is a deploy from behind origin/main" test "$status" -eq 1 \
  -a -n "$(grep -F "HEAD is ${validated:0:7}, not origin/main's head ${next:0:7}" <<< "$output")"
git -C "$MAIN" push --quiet --force origin HEAD:main
output="$(deploy --release 1.40.0)"
status=$?
expect "The commit S11 validated deploys from the main checkout, recorded on the release's task, whose S12 starts" \
  test "$status" -eq 0 -a -n "$(grep -F "deploy: ./Scripts/deploy.sh, from $MAIN at ${validated:0:7}" <<< "$output")" \
  -a -n "$(grep -F "shipped from $MAIN" <<< "$output")" -a "$(release '.stages[1].status')" = "active" \
  -a "$(release '[.events[] | select(.event == "deploy")][0] | "\(.commit) \(.command)"')" = "$validated ./Scripts/deploy.sh"
configure '.steps.deploy = {skip: "Nothing ships from here"}' "$MAIN/.dev/config.json"
output="$(deploy --release 1.40.0)"
status=$?
expect "A skipped deploy is refused with its reason" test "$status" -eq 1 \
  -a -n "$(grep -F "This project skips deploy: Nothing ships from here" <<< "$output")"
# A Scripts/deploy.sh the config doesn't name is no step: the flow finds no script by convention
configure 'del(.steps.deploy)' "$MAIN/.dev/config.json"
output="$(deploy --release 1.40.0)"
status=$?
expect "A project with no deploy step is refused the deploy, with a Scripts/deploy.sh there too" test "$status" -eq 1 \
  -a -n "$(grep -F 'This project has no deploy step. Give steps.deploy in .dev/config.json, its command or {"skip": "<why>"}' <<< "$output")" \
  -a -z "$(grep -F "shipped from" <<< "$output")"
rm "$MAIN/Scripts/deploy.sh"

# A fix returns by its finding's route: a design finding to S1 or S2, and a fix beyond the ticket only once
# The developer extends it
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Medium "" design), $(finding Medium "" implementation false)]" > /dev/null
output="$(task back S4 --reason "Fix them")"
status=$?
expect "A design finding isn't fixed in S4" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "completed" \
  -a -n "$(grep -F "F1 change the design, so the fix starts from S1: task.sh back S1 --reason <why>, then task.sh classify design" <<< "$output")"
output="$(task back S1 --reason "Redesign the splits")"
status=$?
expect "A fix beyond the ticket waits for the developer" test "$status" -eq 1 -a -n "$(grep -F "Fixing F2 goes beyond the ticket" <<< "$output")"
output="$(task decide F1 extend --reason "The developer: yes")"
status=$?
expect "Only a fix beyond the ticket is extended, and an in-scope finding's refusal names the form with no id" \
  test "$status" -eq 1 -a -n "$(grep -F "Fixing F1 is within the ticket. A fix beyond it, or one no finding names, is recorded with task.sh decide extend --reason <the developer's words>" <<< "$output")" \
  -a "$(state '.findings[0].decision')" = "null"
# A fix beyond an in-scope finding's own, or one no finding names, is the developer's word with no finding's id
output="$(task decide extend --reason "The developer: deny gh release create too")"
status=$?
expect "decide extend records the developer's word on a fix beyond the ticket, with its stage and time" \
  test "$status" -eq 0 -a "$(state '.extended[0] | "\(.stage) \(.reason) \(.at | test("^2"))"')" = "S7 The developer: deny gh release create too true" \
  -a "$(state '[.findings[].decision] | map(select(. != null)) | length')" = "0"
output="$(task decide extend F1 --reason "Yes")"
expect "decide extend takes no id after it" test $? -eq 1 -a -n "$(grep -F "decide extend --reason <the developer's words> for a fix beyond the ticket" <<< "$output")"
task decide F2 extend --reason "The developer: fix the station names here too" > /dev/null
output="$(task back S1 --reason "Redesign the splits")"
status=$?
expect "A design finding goes back to S1 for a routine task" test "$status" -eq 0 -a "$(state '.stages[0].status')" = "active"
output="$(task classify routine --reason "Still routine")"
status=$?
expect "A design finding's fix can't skip the design" test "$status" -eq 1 -a "$(state '.stages[0].status')" = "active" \
  -a -n "$(grep -F "F1 change the design, so its fix needs a design and its review" <<< "$output")"

# A Low finding waits unless the fix names it, and then a fix beyond the ticket still needs the developer
reset
at_s6
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
answer "[$(finding Low "" implementation false)]" > /dev/null
output="$(task back S4 --reason "Fix the station names" --fix F2)"
status=$?
expect "A fix names open findings only" test "$status" -eq 1 -a -n "$(grep -F "No finding F2 is open: task.sh status lists the findings" <<< "$output")"
output="$(task back S4 --reason "Fix the station names" --fix F1)"
status=$?
expect "Fixing a Low finding beyond the ticket needs the developer" test "$status" -eq 1 -a -n "$(grep -F "Fixing F1 goes beyond the ticket" <<< "$output")"
output="$(task back S4 --reason "Fix something else")"
status=$?
expect "A fix that leaves a Low finding deferred doesn't need the developer" test "$status" -eq 0 -a "$(state '.fixing')" = "[]"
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
  -a -n "$(grep -F "F1 still need action after 2 rounds of fixes, the most without the developer, so the developer decides: another round" <<< "$output")"
output="$(task back S4 --reason "A third fix")"
status=$?
expect "No third round of fixes without the developer" test "$status" -eq 1 -a -n "$(grep -F "after 2 rounds of fixes, the most without the developer" <<< "$output")"
# S7 set active, which lifted the cap's block before the developer decided, has nothing to lift
task stage S7 active > /dev/null
output="$(task back S4 --reason "A third fix")"
status=$?
expect "S7 set active at the cap lifts nothing: it stays active, and the third round still waits for the developer" \
  test "$status" -eq 1 -a "$(state '.stages[6].status')" = "active" -a "$(state '.stages[3].status')" = "completed" \
  -a -n "$(grep -F "F1 still need action after 2 rounds of fixes, the most without the developer. Ask the developer:" <<< "$output")"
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
"$REPO/Scripts/evidence.sh" add preview "$TMP/before.png" --caption "The race screen" --sources RaceScreen.swift > /dev/null
commit RaceScreen.swift "// a fix after the capture"
output="$(task candidate)"
status=$?
expect "An exploratory capture doesn't satisfy the candidate" test "$status" -eq 1 -a "$(state '.candidates // [] | length')" = "0"
task back S4 --reason "The fix" > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
printf 'new' > "$TMP/after.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/after.png" --caption "The race screen" --sources RaceScreen.swift > /dev/null
output="$(task candidate)"
status=$?
expect "The candidate takes its own captures, as copies" test "$status" -eq 0 \
  -a "$(state '.candidates[0].ui | "\(.applies) \([.captures[] | "\(.id) \(.kind)"] | join(","))"')" = "true 2 simulator" \
  -a "$(cat "$(state '.candidates[0].ui.captures[0].copy')")" = "new" \
  -a "$(state '.candidates[0].ui.captures[0].sha')" = "$(shasum -a 256 < "$TMP/after.png" | cut -d' ' -f1)" \
  -a "$(state '.candidates[0].diffSha')" = "$(shasum -a 256 < "$(state '.candidates[0].diff')" | cut -d' ' -f1)"
task back S4 --reason "A change to the totals" > /dev/null
commit RaceTotals.swift "struct RaceTotals {}"
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task check > /dev/null
task stage S5 completed > /dev/null
task stage S6 active > /dev/null
output="$(task candidate)"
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

# A wait on the developer's answer in the chat shows on the checklist, and the timings count it as waiting on them
output="$(task wait end)"
status=$?
expect "A wait that didn't start can't end" test "$status" -eq 1
output="$(task wait start)"
status=$?
expect "A wait says what the developer is asked" test "$status" -eq 1
output="$(task wait start --reason "Leave the Start button over Duration?")"
status=$?
expect "A wait shows on the checklist" test "$status" -eq 0 \
  -a "$output" = "The wait on the developer's answer is recorded. Then ask them." \
  -a -n "$(task status | grep -F "Waiting on the developer in the chat: Leave the Start button over Duration?")"
output="$(task wait start --reason "Another question")"
status=$?
expect "One wait at a time" test "$status" -eq 1
output="$(task wait end)"
status=$?
expect "Ending the wait clears it" test "$status" -eq 0 -a "$(state '.waiting')" = "null" \
  -a -z "$(grep -F "Waiting on the developer in the chat" <<< "$output")"
T='["2026-10-26T10:00:00Z", "2026-10-26T10:01:00Z", "2026-10-26T10:02:00Z", "2026-10-26T10:03:00Z", "2026-10-26T10:05:00Z",
  "2026-10-26T10:15:00Z"]'
jq --argjson t "$T" '.events |= [to_entries[] | .value + {at: $t[.key]}]' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(task timings)"
expect "The wait counts as waiting on the developer, and pauses the stage" \
  test -n "$(grep -F "  Waiting on the developer's answer in the chat · 10m" <<< "$output")" \
  -a -n "$(grep -E "^chore-race-screen: .*, 10m waiting on the developer" <<< "$output")" \
  -a -n "$(grep -F "  S4  Implementation and tests · " <<< "$output")" -a -z "$(grep -F "visits" <<< "$output")"

# A stage that changes during a wait doesn't take the wait's time, and the wait's end resumes the stage active then
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
task stage S4 active > /dev/null
task wait start --reason "Leave the Start button over Duration?" > /dev/null
task stage S4 completed > /dev/null
task stage S5 active > /dev/null
task wait end > /dev/null
T='["2026-10-26T10:00:00Z", "2026-10-26T10:01:00Z", "2026-10-26T10:02:00Z", "2026-10-26T10:05:00Z", "2026-10-26T10:07:00Z",
  "2026-10-26T10:08:00Z", "2026-10-26T10:15:00Z"]'
jq --argjson t "$T" '.events |= [to_entries[] | .value + {at: $t[.key]}]' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(task timings)"
expect "A wait keeps its time while the stages change under it, and its end resumes the stage active then" \
  test -n "$(grep -F "  S4  Implementation and tests · 3m" <<< "$output")" \
  -a -n "$(grep -F "  Waiting on the developer's answer in the chat · 10m" <<< "$output")" \
  -a -n "$(grep -F "  S5  Local automated checks · " <<< "$output")" -a -z "$(grep -F "S5  Local automated checks · 0s" <<< "$output")"

# The command that records the developer's answer ends a wait started by hand, so the session's own end after it passes
reset
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
commit RaceScreen.swift "struct RaceScreen {}"
task stage S4 active > /dev/null
task wait start --reason "Deny gh release create too?" > /dev/null
task decide extend --reason "The developer: deny it here" > /dev/null
output="$(task wait end)"
status=$?
expect "A wait end after the answer ended the wait passes, says so, and records no other end" test "$status" -eq 0 \
  -a "$output" = "The wait on the developer's answer ended already, with the command that recorded it." \
  -a "$(state '[.events[] | select(.event == "wait") | .status] | join(",")')" = "start,end"
task wait start --reason "Which title the screen takes?" > /dev/null
task wait end > /dev/null
output="$(task wait end)"
expect "A wait that wait end ended can't end again" test $? -eq 1 -a -n "$(grep -F "Nothing is waiting on the developer" <<< "$output")"

# The timings replay the events: each stage's time and visits, the checks, and the summary line
reset
at_s6
T='["2026-10-26T10:00:00Z", "2026-10-26T10:03:00Z", "2026-10-26T10:03:00Z", "2026-10-26T10:51:00Z", "2026-10-26T10:51:00Z",
  "2026-10-26T10:55:00Z", "2026-10-26T10:58:00Z", "2026-10-26T11:03:00Z", "2026-10-26T11:03:00Z", "2026-10-26T11:03:00Z"]'
jq --argjson t "$T" '.events |= [to_entries[] | .value + {at: $t[.key]}]
  | .checks |= [to_entries[] | .value + {started: $t[.key + 4], at: $t[.key + 5]}]' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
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

# A risk that lands in a PR of its own: S4 refuses the paths outside its ownPR, unless --shared-pr says why they
# land with it. The sample config's schema lands with ModelKit's sources and tests, and the datasets.
reset
task start --model claude-opus-5-5 --effort high > /dev/null
change ModelKit/Sources/ModelKit/Models/Goals/RaceGoal.swift '    @Attribute(.unique) var raceID: UUID'
task classify design --risk schema --reason "A race goal's model" > /dev/null
printf '# Design\nA RaceGoal model.\n' > "$TMP/design.md"
task design "$TMP/design.md" > /dev/null
task stage S2 completed > /dev/null
task stage S3 active > /dev/null
accept_design
task stage S3 completed > /dev/null
task approve schema --reason "The developer approved the RaceGoal model" > /dev/null
task stage S4 active > /dev/null
change ModelKit/Tests/ModelKitTests/RaceGoalTests.swift '// The race goal'
change RaceKit/Sources/RaceKit/RaceView.swift 'struct RaceView {}'
output="$(task stage S4 completed)"
status=$?
expect "A schema change lands in its own PR: S4 names the paths outside it, and the escape" test "$status" -eq 1 \
  -a "$(state '.stages[3].status')" = "active" \
  -a -n "$(grep -F "A PR with a SwiftData schema or migration change touches only its own paths, and these changes also touch RaceKit/Sources/RaceKit/RaceView.swift, RaceScreen.swift" <<< "$output")" \
  -a -n "$(grep -F "Move them to another ticket, or say why they land together: task.sh stage S4 completed --shared-pr <why>" <<< "$output")"
output="$(task stage S4 active --shared-pr "Its view")"
status=$?
expect "--shared-pr completes S4 only" test "$status" -eq 1 \
  -a -n "$(grep -F -- "--shared-pr completes S4, saying why a risk's own PR shares other paths" <<< "$output")"
output="$(task stage S4 completed --shared-pr "The view reads the new field, so it can't compile without it")"
status=$?
expect "--shared-pr records why on S4, with the risk and the paths, and the checklist shows it" test "$status" -eq 0 \
  -a "$(state '.stages[3].sharedPR | "\(.risks | join(",")) \(.paths | index("RaceKit/Sources/RaceKit/RaceView.swift"))"')" = "schema 0" \
  -a -n "$(task status | grep -F "· shared PR: The view reads the new field, so it can't compile without it")"

# A risk whose logic the changes keep shares its PR, as a formatter's pass over the models and a view does
reset
task start --model claude-opus-5-5 --effort high > /dev/null
change ModelKit/Sources/ModelKit/Models/Goals/RaceGoal.swift '    @Attribute(.unique) var raceID: UUID'
change RaceKit/Sources/RaceKit/RaceView.swift 'struct RaceView {}'
task classify routine --logic-unchanged schema --reason "A formatter's pass" > /dev/null
task stage S4 active > /dev/null
output="$(task stage S4 completed)"
status=$?
expect "A schema change whose logic is kept lands with other paths" test "$status" -eq 0 \
  -a "$(state '.stages[3].sharedPR // "none"')" = "none"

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
  -a -n "$(grep -F "The changes show a substantial change across several Kits, so classify with: task.sh classify design --risk kits" <<< "$output")"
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
for edit in '.size.tests = "^(AlphaKit|BetaKit)/"' '.size.snapshots = "^(AlphaKit|BetaKit)/"' \
  '.size.uncounted += ["AlphaKit/", "BetaKit/"]'; do
  cp "$TMP/started.json" "$CONFIG"
  configure "$edit"
  output="$(task stage S4 completed)"
  status=$?
  expect "An edit of the size rules after the start can't hide a substantial change across Kits from S4: $edit" \
    test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" \
    -a -n "$(grep -F "a substantial change across several Kits, which the classification left out" <<< "$output")"
done

# A file that moves hides no risk: the changes read it as its old path's deletion and its new one's addition, every
# line included, and the Kits' detector counts its every line in its new Kit. origin/main holds the files each case
# moves, and the branch takes them in; the cases leave both as they found them
reset
moves_head="$(git -C "$REPO" rev-parse HEAD)"
moves_main="$(git -C "$REPO" rev-parse origin/main)"
git -C "$REPO" checkout --quiet -B others origin/main
change ModelKit/Sources/ModelKit/Models/Race.swift "$(printf '@Model\nfinal class Race {\n  var name = ""\n}')"
change Sources/DevFlow/Core/Helper.swift "struct Helper {}"
change AlphaKit/Package.swift "// swift-tools-version: 6.0"
change BetaKit/Package.swift "// swift-tools-version: 6.0"
change AlphaKit/Sources/AlphaKit/Shared.swift "$(printf 'let shared%s = 1\n' 1 2 3 4)"
git_commit "The files the cases move"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet chore/race-screen
git -C "$REPO" branch --quiet -D others
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-edit origin/main
# moved <name> <risk's title> <configure filter> <command>...: a routine task whose S4 the command's move can't complete
moved() {
  local name="$1" title="$2"
  reset
  configure "$3"
  task start --model claude-opus-5-5 --effort high > /dev/null
  task classify routine --reason "A fix on an established pattern" > /dev/null
  task stage S4 active > /dev/null
  (cd "$REPO" && eval "$4")
  output="$(task stage S4 completed)"
  status=$?
  expect "$name can't complete S4 as routine" test "$status" -eq 1 -a "$(state '.stages[3].status')" = "active" \
    -a -n "$(grep -F "The changes show $title, which the classification left out" <<< "$output")"
  git -C "$REPO" reset --quiet --hard
}
moved "A SwiftData model moved out of Models/ and renamed" "a SwiftData schema or migration change" . \
  'mkdir -p ModelKit/Sources/ModelKit/Entities && git mv ModelKit/Sources/ModelKit/Models/Race.swift ModelKit/Sources/ModelKit/Entities/Event.swift && sed -i "" "s/class Race/class Event/" ModelKit/Sources/ModelKit/Entities/Event.swift'
moved "A file moved from the engine into the Apple layer" "a change across the engine and the Apple layer" \
  '.risks.modules = {title: "a change across the engine and the Apple layer", detect: "^Sources/DevFlowApple/[\\s\\S]*^Sources/(DevFlow|TaskEngine)/|^Sources/(DevFlow|TaskEngine)/[\\s\\S]*^Sources/DevFlowApple/"}' \
  'mkdir -p Sources/DevFlowApple && git mv Sources/DevFlow/Core/Helper.swift Sources/DevFlowApple/Helper.swift'
moved "A file moved unchanged into another Kit, past the detector's lines" "a substantial change across several Kits" \
  '.risks.kits.detect = {kits: 2, lines: 3}' \
  'mkdir -p BetaKit/Sources/BetaKit && git mv AlphaKit/Sources/AlphaKit/Shared.swift BetaKit/Sources/BetaKit/Shared.swift && printf "let gamma%s = 1\n" 1 2 3 4 > AlphaKit/Sources/AlphaKit/Gamma.swift'
git -C "$REPO" push --quiet --force origin "$moves_main:main"
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" checkout --quiet -B chore/race-screen "$moves_head"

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
expect "A public protocol's requirements are a shared contract, which S4 refuses once left out" test "$status" -eq 1 \
  -a -n "$(grep -F "a change to a shared service contract, which the classification left out" <<< "$output")"
task back S1 --reason "It's public" > /dev/null
output="$(task classify routine --reason "A public protocol")"
status=$?
expect "Classifying it routine names the risk" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a change to a shared service contract, so classify with: task.sh classify design --risk contracts" <<< "$output")"
output="$(task classify routine --logic-unchanged contracts --reason "Its doc comments only")"
status=$?
expect "--logic-unchanged applies to the protocols' detector" test "$status" -eq 0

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
  -a -n "$(grep -F "a change to a shared service contract, which the classification left out" <<< "$output")"
rm -rf "$REPO/Package.swift" "$REPO/Sources"

# A package the branch deletes whole, its manifest with it, is still one by its manifest at the base, so the public
# protocol it deletes is a shared contract's change. Its main commits the package, on branches of their own, and
# origin's main goes back after
MAIN_HEAD="$(git -C "$REPO" rev-parse origin/main)"
git -C "$REPO" checkout --quiet -b ledger-main origin/main
change LedgerKit/Package.swift "// swift-tools-version: 6.0"
mkdir -p "$REPO/LedgerKit/Sources/LedgerKit"
commit LedgerKit/Sources/LedgerKit/Ledger.swift "$(printf 'public protocol Ledger {\n  func record()\n}')"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -b chore/drop-ledger
task start --model claude-opus-5-5 --effort high > /dev/null
git -C "$REPO" rm --quiet -r LedgerKit
output="$(task classify routine --reason "The ledger goes")"
status=$?
expect "Deleting a package with its public protocol is a shared contract" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes show a change to a shared service contract, so classify with: task.sh classify design --risk contracts" <<< "$output")"
rm -rf "$REPO/.dev/tasks/chore-drop-ledger.json" "$REPO/.dev/tasks/chore-drop-ledger"
git -C "$REPO" reset --quiet --hard
git -C "$REPO" checkout --quiet chore/race-screen
git -C "$REPO" branch --quiet -D ledger-main chore/drop-ledger
git -C "$REPO" push --quiet --force origin "$MAIN_HEAD:main"

# The gates read the branch's changes since origin/main, so their cases run on a branch of their own, from a main
# that has a view with previews, a source, and its test. gstate reads its task, and gates_task starts it again.
git -C "$REPO" checkout --quiet -b gates-main origin/main
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Views" "$REPO/SummitKit/Sources/SummitKit/Models" "$REPO/SummitKit/Tests/SummitKitTests"
printf 'struct RaceRow: View {\n  var body: some View { Text("Race") }\n}\n\n#Preview { RaceRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/RaceRow.swift"
commit SummitKit/Sources/SummitKit/Models/Race.swift "struct Race {}"
commit SummitKit/Tests/SummitKitTests/RaceTests.swift "// Race's tests"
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
git -C "$REPO" rm --quiet SummitKit/Sources/SummitKit/Models/Race.swift
output="$(task stage S4 completed)"
status=$?
expect "A deletion of Swift outside tests needs a test too" test "$status" -eq 1 -a "$(gstate '.stages[3].status')" = "active" \
  -a -n "$(grep -F "The changes touch Swift outside tests (SummitKit/Sources/SummitKit/Models/Race.swift) and no test" <<< "$output")" \
  -a -n "$(grep -F "stage S4 completed --no-tests --reason <why>" <<< "$output")"
output="$(task stage S4 completed --no-tests)$(task stage S5 active --no-tests --reason "Dead code")"
status=$?
expect "--no-tests completes S4 only, with its reason" test "$status" -eq 1 -a "$(gstate '.stages[3].status')" = "active" \
  -a "$(grep -o -F "stage S4 completed --no-tests --reason <why>" <<< "$output" | wc -l | tr -d ' ')" = "2"
output="$(task stage S4 completed --no-tests --reason "Dead code removed")"
status=$?
expect "--no-tests records why on S4, with the sources it covers" test "$status" -eq 0 \
  -a "$(gstate '.stages[3].tests | "\(.none) \(.sources | join(","))"')" = "Dead code removed SummitKit/Sources/SummitKit/Models/Race.swift" \
  -a -n "$(task status | grep -F "[x] S4  Implementation and tests · no tests: Dead code removed")"
task stage S5 active > /dev/null
task back S4 --reason "Its tests go too" > /dev/null
git -C "$REPO" rm --quiet SummitKit/Tests/SummitKitTests/RaceTests.swift
output="$(task stage S4 completed)"
status=$?
expect "A deleted test doesn't count, and the return keeps the earlier reason in S4's history" test "$status" -eq 1 \
  -a -n "$(grep -F "Swift outside tests (SummitKit/Sources/SummitKit/Models/Race.swift) and no test" <<< "$output")" \
  -a "$(gstate '.stages[3].history[0].tests.none')" = "Dead code removed"
mkdir -p "$REPO/SummitKit/Tests/SummitKitTests"
echo "// The race's removal" > "$REPO/SummitKit/Tests/SummitKitTests/RaceRemovalTests.swift"
output="$(task stage S4 completed)"
status=$?
expect "A test the change adds, uncommitted too, completes S4 with nothing to record" test "$status" -eq 0 \
  -a "$(gstate '.stages[3].tests // "none"')" = "none" -a -z "$(grep -F "no tests:" <<< "$output")"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Remove the race"

# A path the config's size.tests matches holds tests for S4, as the task started with it, so an edit after the
# start can't loosen S4. Its branch has no other test, as the gates' branch has by now
git -C "$REPO" checkout --quiet -b chore/size-tests origin/main
SIZE_TESTS="$REPO/.dev/tasks/chore-size-tests.json"
configure '.size.tests = "^Fixtures/|^SyncKit/Sources/SyncKit/Fakes/"'
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change Sources/X.swift "struct X {}"
change Fixtures/Helper.swift "@Model final class FakeRace {}"
change SyncKit/Sources/SyncKit/Fakes/FakeSync.swift "struct FakeSync {}"
output="$(task stage S4 completed)"
status=$?
expect "A change in a path size.tests matches is a test for S4, whose path and lines no risk's pattern reads" \
  test "$status" -eq 0 -a "$(jq -r '.stages[3].status' "$SIZE_TESTS")" = "completed"
rm -rf "$SIZE_TESTS" "$REPO/Sources" "$REPO/Fixtures" "$REPO/SyncKit/Sources/SyncKit/Fakes"
cp "$TMP/workflow.json" "$CONFIG"
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
change Sources/X.swift "struct X {}"
change Fixtures/Helper.swift "// The fixtures' helper"
configure '.size.tests = "^Fixtures/"'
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
printf 'struct Race {}\nlet title = Text("Race")\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Race.swift"
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Views" && printf 'struct Splits {}\n' > "$REPO/SummitKit/Sources/SummitKit/Views/Splits.swift"
git -C "$REPO" add -f Scripts/Tool/Sources/Engine/Show.swift SummitKit/Sources/SummitKit/Views/Splits.swift
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "An engine, and a race's title"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -b chore/tooling
task start --model claude-opus-5-5 --effort high > /dev/null
task classify routine --reason "A migration" > /dev/null
task stage S4 active > /dev/null
git -C "$REPO" rm --quiet Scripts/Tool/Sources/Engine/Show.swift
change .dev/notes/RaceView.swift 'var body: some View { Text("Race") }'
git -C "$REPO" add -f .dev/notes/RaceView.swift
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
printf 'struct Race {}\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Race.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Drop the title"
to_candidate
output="$(task candidate --no-ui --reason "Only the flow's tooling changed")"
status=$?
expect "but a deleted line elsewhere still does" test "$status" -eq 1 -a "$(jq -r '.candidates | length' "$TOOLING")" = "1" \
  -a -n "$(grep -F 'The changes match ui.detect, so a screen may show them: -let title = Text("Race"). Take' <<< "$output")"
# A file moved unchanged out of a path ui.detect matches still shows it, by its old path's deletion
task back S4 --reason "The title stays, and the splits move" > /dev/null
printf 'struct Race {}\nlet title = Text("Race")\n' > "$REPO/SummitKit/Sources/SummitKit/Models/Race.swift"
git -C "$REPO" mv SummitKit/Sources/SummitKit/Views/Splits.swift SummitKit/Sources/SummitKit/Models/Splits.swift
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Move the splits"
to_candidate
output="$(task candidate --no-ui --reason "Only the flow's tooling changed")"
status=$?
expect "and so does a file moved unchanged out of a path it matches" test "$status" -eq 1 \
  -a -n "$(grep -F "The changes match ui.detect, so a screen may show them: SummitKit/Sources/SummitKit/Views/Splits.swift. Take" <<< "$output")"
git -C "$REPO" reset --quiet --hard
git -C "$REPO" checkout --quiet chore/gates
git -C "$REPO" branch --quiet -D tooling-main chore/tooling
git -C "$REPO" push --quiet --force origin "$GATES_MAIN:main"
rm -rf "$TOOLING" "$REPO/.dev/tasks/chore-tooling"

# A candidate without UI whose changes ui.detect matches says what keeps every screen the same
gates_task
printf 'struct RaceRow: View {\n  var body: some View { Text("Races") }\n}\n\n#Preview { RaceRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/RaceRow.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Rename the row's title"
for step in "stage S4 completed" "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
output="$(task candidate --no-ui --reason "Only the store changed")"
status=$?
expect "A change ui.detect matches refuses a candidate without UI, naming what matched" test "$status" -eq 1 \
  -a "$(gstate '.candidates // [] | length')" = "0" \
  -a -n "$(grep -F "The changes match ui.detect, so a screen may show them: SummitKit/Sources/SummitKit/Views/RaceRow.swift; -  var body" <<< "$output")" \
  -a -n "$(grep -F "; +  var body: some View { Text(\"Races\") }. Take this commit's captures" <<< "$output")" \
  -a -n "$(grep -F -- "task.sh candidate --no-ui --reason <why> --no-ui-reason <what>" <<< "$output")"
output="$(task candidate --no-ui-reason "The title's wording only")"
status=$?
expect "--no-ui-reason is for a candidate without UI" test "$status" -eq 1 -a -n "$(grep -F -- "--no-ui-reason says what keeps the screen the same" <<< "$output")"
output="$(task candidate --no-ui --no-ui-reason "A test target's row, which no screen shows")"
status=$?
expect "--no-ui-reason records the override with what matched, and stands for the reason" test "$status" -eq 0 \
  -a "$(gstate '.candidates[0].ui | "\(.applies) \(.reason) | \(.override) | \(.detected[0])"')" \
  = "false A test target's row, which no screen shows | A test target's row, which no screen shows | SummitKit/Sources/SummitKit/Views/RaceRow.swift"

# A visual candidate has a preview capture naming each changed file with #Preview as its source, unless the
# session says why its previews can't show the change
task stage S6 active > /dev/null
printf "shot" > "$TMP/row.png"
"$REPO/Scripts/evidence.sh" add simulator "$TMP/row.png" --caption "The races row" --sources SummitKit/Sources/SummitKit/Views/RaceRow.swift > /dev/null 2>&1
output="$(task candidate --no-ui --no-ui-reason "A test target's row, which no screen shows")"
status=$?
expect "A candidate without UI is refused while a capture of its source is kept, naming evidence.sh drop" \
  test "$status" -eq 1 -a "$(gstate '.candidates | length')" = "1" \
  -a -n "$(grep -F "of this commit's source is kept, so a screen may show the change: record a visual candidate, task.sh candidate, or drop each capture the candidate shouldn't have, evidence.sh drop <id>... --reason <why>" <<< "$output")"
output="$(task candidate)"
status=$?
expect "A changed file with previews and no preview capture naming it refuses the candidate" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "1" \
  -a -n "$(grep -F "SummitKit/Sources/SummitKit/Views/RaceRow.swift changed and have previews, and no preview capture of this candidate names them as its source" <<< "$output")"
output="$(task candidate --no-preview)$(task candidate --no-ui --no-preview --reason "No store")"
status=$?
expect "--no-preview is for a visual candidate, with its reason" test "$status" -eq 1 -a "$(gstate '.candidates | length')" = "1" \
  -a "$(grep -o -F -- "--no-preview is for a visual candidate" <<< "$output" | wc -l | tr -d ' ')" = "2"
output="$(task candidate --no-preview --reason "Its previews have no races to show")"
status=$?
expect "--no-preview records why, with the files no preview capture names" test "$status" -eq 0 \
  -a "$(gstate '.candidates[1].ui.previews | "\(.files | join(",")) | \(.uncovered | join(",")) | \(.reason)"')" \
  = "SummitKit/Sources/SummitKit/Views/RaceRow.swift | SummitKit/Sources/SummitKit/Views/RaceRow.swift | Its previews have no races to show"
task stage S6 active > /dev/null
"$REPO/Scripts/evidence.sh" add preview "$TMP/row.png" --caption "The kit's previews" --sources SummitKit/Sources . \
  > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "A preview capture naming a folder further up, or the root, covers no file under it" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "2" \
  -a -n "$(grep -F "SummitKit/Sources/SummitKit/Views/RaceRow.swift changed and have previews, and no preview capture" <<< "$output")"
"$REPO/Scripts/evidence.sh" drop "$(jq '.[-1].id' "$REPO/.dev/tasks/chore-gates/evidence/evidence.json")" \
  --reason "It names no changed file's own folder" > /dev/null 2>&1
"$REPO/Scripts/evidence.sh" add preview "$TMP/row.png" --caption "The row's preview" --sources SummitKit/Sources/SummitKit/Views > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "A preview capture naming the file's folder covers it" test "$status" -eq 0 \
  -a "$(gstate '.candidates[2].ui.previews | "\(.uncovered | length) \(.reason)"')" = "0 null"
task back S4 --reason "A café row" > /dev/null
printf 'struct CaféRow: View {\n  var body: some View { Text("Café") }\n}\n\n#Preview { CaféRow() }\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/CaféRow.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A café row"
for step in "stage S4 completed" "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
output="$(task candidate)"
status=$?
expect "A changed file with previews named with an accent needs its preview capture too" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "3" -a -n "$(grep -F "SummitKit/Sources/SummitKit/Views/CaféRow.swift" <<< "$output")"
"$REPO/Scripts/evidence.sh" add preview "$TMP/row.png" --caption "The rows' previews" --sources ./SummitKit/Sources/SummitKit/Views/ > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "A source given from ./ covers the files in it" test "$status" -eq 0 \
  -a "$(gstate '.candidates[3].ui.previews | "\(.files | length) \(.uncovered | length)"')" = "2 0"

# A file declares a preview with a line that starts with #Preview, indented in #if DEBUG too: a mention in a string
# or a comment declares none
task back S4 --reason "A badge, and a rule that names previews" > /dev/null
mkdir -p "$REPO/SummitKit/Sources/SummitKit/Models"
printf 'let rule = "Each #Preview renders"\n// #Preview them all before the simulator\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Models/PreviewRule.swift"
printf 'struct RaceBadge: View {\n  var body: some View { Text("Badge") }\n}\n\n#if DEBUG\n  #Preview { RaceBadge() }\n#endif\n' \
  > "$REPO/SummitKit/Sources/SummitKit/Views/RaceBadge.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "A badge"
task stage S4 completed --no-tests --reason "A badge and a rule, with no behavior to test" > /dev/null
for step in "stage S5 active" "check" "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
"$REPO/Scripts/evidence.sh" add simulator "$TMP/row.png" --caption "The race badge" > /dev/null 2>&1
output="$(task candidate)"
status=$?
expect "Only a line that starts with #Preview declares a preview" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "4" \
  -a -n "$(git -C "$REPO" show --name-only --format= HEAD | grep -F "Models/PreviewRule.swift")" \
  -a -n "$(grep -F "SummitKit/Sources/SummitKit/Views/RaceBadge.swift" <<< "$output")" \
  -a -z "$(grep -F "PreviewRule.swift" <<< "$output")"

# The candidate is of a branch that merges cleanly into origin/main as it is now, fetched
task stage S6 active > /dev/null
git -C "$REPO" checkout --quiet gates-main
printf 'struct RaceRow: View {\n  var body: some View { Text("Race list") }\n}\n' > "$REPO/SummitKit/Sources/SummitKit/Views/RaceRow.swift"
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -am "Rename the row on main"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet chore/gates
output="$(task candidate)"
status=$?
expect "A branch that conflicts with origin/main, as fetched, is refused its candidate, naming the files" test "$status" -eq 1 \
  -a "$(gstate '.candidates | length')" = "4" \
  -a -n "$(grep -F "This branch conflicts with origin/main in SummitKit/Sources/SummitKit/Views/RaceRow.swift" <<< "$output")"
git -C "$REPO" remote set-url origin "$TMP/missing.git"
output="$(task candidate)"
status=$?
expect "A fetch that fails refuses the candidate" test "$status" -eq 1 -a "$(gstate '.candidates | length')" = "4" \
  -a -n "$(grep -F "Couldn't fetch origin main" <<< "$output")"
git -C "$REPO" remote set-url origin "$TMP/origin.git"

# A detached HEAD has no ticket
git -C "$REPO" checkout --quiet --detach
output="$(task status)"
status=$?
expect "A detached HEAD is refused" test "$status" -eq 1 -a -n "$(grep -F "detached HEAD" <<< "$output")"

# The start refuses a session or a worktree that isn't as a task needs it, every problem at once, and saves
# nothing. These cases run a chore's flow.sh start, or a release's task.sh start in the main checkout, as they are,
# from Claude Code (claude), after its agents' hook saw the start, or another shell, with the fakes first on the PATH,
# on a branch fresh from origin/main
git -C "$REPO" checkout --quiet -B chore/start-gates origin/main
START="$REPO/.dev/tasks/chore-start-gates.json"
start_from() {
  local shell="$1" root="$REPO" start=("$REPO/Scripts/flow.sh" start)
  shift
  [[ " $* " != *" --release "* ]] || root="$MAIN" start=("$MAIN/Scripts/task.sh" start)
  [[ " $* " == *" --release "* ]] || set -- "$@" --no-ticket --context "$TMP/ticket.md"
  if [ "$shell" = "claude" ]; then
    hook_sees "$root" "${start[@]}" "$@"
    env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" PATH="$TMP/bin:$PATH" \
      "${start[@]}" "$@" 2>&1
  else
    env -u CLAUDECODE -u CODEX_THREAD_ID -u CLAUDE_EFFORT PATH="$TMP/bin:$PATH" "${start[@]}" "$@" 2>&1
  fi
}
# A fake xcrun: Xcode's MCP server status, what $TMP/fake/xcode holds, with the exit code $TMP/fake/xcode-exit gives
mkdir -p "$TMP/bin" "$TMP/fake"
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
if [ "\$*" = "mcp-server status --format json" ]; then
  cat "$TMP/fake/xcode" 2> /dev/null
  exit "\$(cat "$TMP/fake/xcode-exit" 2> /dev/null || echo 0)"
fi
EOF
chmod +x "$TMP/bin/xcrun"
# xcode_permits <folder>: the status as Xcode answered on 2026-11-04, permitting that folder
xcode_permits() {
  printf '{"openWorkspaces": [], "permission": {"enabled": true, "permittedFolders": [{"id": "A", "subtreeRoot": "%s"}]}, "running": true}\n' \
    "$1" > "$TMP/fake/xcode"
  echo 0 > "$TMP/fake/xcode-exit"
}

output="$(start_from claude --model gpt-6.1-sol --effort high)"
status=$?
expect "A start from Claude Code with another family's model is refused, and saves nothing" test "$status" -eq 1 \
  -a ! -e "$START" -a -n "$(grep -F "CLAUDECODE is set, so the claude family's CLI runs this session, but gpt-6.1-sol is a gpt model" <<< "$output")"
output="$(start_from other --model claude-opus-5-5 --effort high --no-hook --reason "No CLI runs this shell")"
status=$?
expect "A start from another shell with a Claude model is refused" test "$status" -eq 1 -a ! -e "$START" \
  -a -n "$(grep -F "CLAUDECODE isn't set, so the claude family's CLI doesn't run this session" <<< "$output")"

git -C "$REPO" checkout --quiet -b start-gates origin/main
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A branch named outside <type>/<kebab-slug> is refused, naming wt new" test "$status" -eq 1 \
  -a ! -e "$REPO/.dev/tasks/start-gates.json" \
  -a -n "$(grep -F "The branch start-gates isn't <type>/<kebab-slug>" <<< "$output")" -a -n "$(grep -F "wt.sh new" <<< "$output")"
git -C "$REPO" checkout --quiet chore/start-gates
git -C "$REPO" branch --quiet -D start-gates

commit RaceScreen.swift "// started before its task"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A branch with a commit before its task starts is refused, with the way to start it" test "$status" -eq 1 \
  -a ! -e "$START" -a -n "$(grep -F "not origin/main's head" <<< "$output")" \
  -a -n "$(grep -F "git rebase origin/main, ./Scripts/sync-worktrees.sh $REPO, ./Scripts/install.sh, ./Scripts/generate.sh --auto, git reset origin/main, which keeps the work uncommitted, the start again" <<< "$output")" \
  -a -n "$(grep -F "the work committed again at S4, then, when the branch is on origin, git merge -s ours origin/chore/start-gates before the candidate" <<< "$output")" \
  -a -z "$(grep -F "git merge --ff-only" <<< "$output")"
# The way it names: the branch back at origin/main's head, with its work uncommitted
git -C "$REPO" reset --quiet origin/main
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A worktree at origin/main's head with uncommitted changes starts" test "$status" -eq 0 -a -e "$START" \
  -a -n "$(git -C "$REPO" status --porcelain RaceScreen.swift)"
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates" "$REPO/RaceScreen.swift"
# origin/main moves on after the worktree's last fetch, which the start's own fetch finds
git -C "$REPO" checkout --quiet -B chore/start-gates origin/main
commit RaceScreen.swift "// main moved on"
git -C "$REPO" push --quiet origin HEAD:main
git -C "$REPO" checkout --quiet -B chore/start-gates HEAD~1
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A worktree behind origin/main as the start fetches it is refused, with the fast-forward" test "$status" -eq 1 \
  -a ! -e "$START" -a -n "$(grep -F "git merge --ff-only origin/main" <<< "$output")" \
  -a -z "$(grep -F "git rebase" <<< "$output")"
git -C "$REPO" merge --quiet --ff-only origin/main
git -C "$REPO" remote set-url origin "$TMP/missing.git"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A fetch that fails refuses the start" test "$status" -eq 1 -a ! -e "$START" \
  -a -n "$(grep -F "Couldn't fetch origin/main, so the task's base can't be checked" <<< "$output")"
git -C "$REPO" remote set-url origin "$TMP/origin.git"

# A linked worktree misses a file the main checkout has and the config syncs
# Its path has a space, which the remedies quote
LINKED="$TMP/linked worktree"
git -C "$REPO" worktree add --quiet -b chore/linked "$LINKED" origin/main
cp -R "$REPO/Scripts" "$LINKED/"
mkdir -p "$LINKED/.dev" && cp "$CONFIG" "$LINKED/.dev/config.json"
echo "SUMMIT_API=dev" > "$MAIN/.env.dev"
hook_sees "$LINKED" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md"
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/flow.sh start \
  --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A worktree missing a file the config syncs is refused, naming it and the sync" test "$status" -eq 1 \
  -a ! -e "$LINKED/.dev/tasks/chore-linked.json" \
  -a -n "$(grep -F "from the main checkout: .env.dev. Copy them in: ./Scripts/sync-worktrees.sh '$LINKED'" <<< "$output")"
cp "$MAIN/.env.dev" "$LINKED/"
hook_sees "$LINKED" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md"
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/flow.sh start \
  --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "Synced, it starts" test "$status" -eq 0 -a -e "$LINKED/.dev/tasks/chore-linked.json"
# A config without sync syncs nothing, where it synced four files before 3.0.0, .env.dev among them
rm "$LINKED/.dev/tasks/chore-linked.json" "$LINKED/.env.dev"
jq 'del(.sync)' "$CONFIG" > "$LINKED/.dev/config.json"
hook_sees "$LINKED" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md"
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/flow.sh start \
  --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A config without sync syncs nothing, so the start passes without the main checkout's .env.dev" \
  test "$status" -eq 0 -a -e "$LINKED/.dev/tasks/chore-linked.json"
# A linked worktree's branch with a commit of its own is told its sync too, by its folder's name
rm "$LINKED/.dev/tasks/chore-linked.json"
git -C "$LINKED" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Parked work"
hook_sees "$LINKED" ./Scripts/flow.sh start --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md"
output="$(cd "$LINKED" && env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" ./Scripts/flow.sh start \
  --model claude-opus-5-5 --effort high --no-ticket --context "$TMP/ticket.md" 2>&1)"
status=$?
expect "A linked worktree's branch with a commit is refused, with the setup wt new gives as its commands" \
  test "$status" -eq 1 -a ! -e "$LINKED/.dev/tasks/chore-linked.json" \
  -a -n "$(grep -F "git rebase origin/main, ./Scripts/sync-worktrees.sh '$LINKED', ./Scripts/install.sh, ./Scripts/generate.sh --auto, git reset origin/main" <<< "$output")"
git -C "$REPO" worktree remove --force "$LINKED"
git -C "$REPO" branch --quiet -D chore/linked
rm -f "$MAIN/.env.dev"

# Xcode's permission, when the project's agents use its MCP server
printf '{"mcpServers": {"xcode": {"type": "stdio", "command": "xcrun", "args": ["mcpbridge"]}}}\n' > "$REPO/.mcp.json"
xcode_permits "/Users/summit/Code/other-ios"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A main checkout Xcode doesn't permit is the developer's to fix, exit 2, with the command they run" test "$status" -eq 2 \
  -a ! -e "$START" -a -n "$(grep -F "Ask the developer to run: sudo xcrun mcp-server allow-folder $MAIN --always" <<< "$output")"
xcode_permits "$TMP"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A main checkout in a folder Xcode permits starts" test "$status" -eq 0 -a -e "$START"
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
: > "$TMP/fake/xcode"
echo 72 > "$TMP/fake/xcode-exit"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A status Xcode can't give is a warning, and the task starts" test "$status" -eq 0 -a -e "$START" \
  -a -n "$(grep -F "couldn't be read, so whether it permits $MAIN wasn't checked" <<< "$output")"
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates"
printf '{"permission": {"enabled": true, "permittedFolders": [{"id": "A", "path": "/Users/summit/Code/other-ios"}]}}\n' \
  > "$TMP/fake/xcode"
echo 0 > "$TMP/fake/xcode-exit"
output="$(start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "A status whose folders have another shape is a warning too, not a refusal" test "$status" -eq 0 -a -e "$START" \
  -a -n "$(grep -F "couldn't be read" <<< "$output")"
rm -rf "$START" "$REPO/.dev/tasks/chore-start-gates" "$REPO/.mcp.json"

commit RaceScreen.swift "// started before its task"
output="$(start_from claude --model gpt-6.1-sol --effort high)"
status=$?
expect "Every problem shows in one refusal" test "$status" -eq 1 -a ! -e "$START" \
  -a -n "$(grep -F "Nothing was started:" <<< "$output")" -a "$(grep -c '^- ' <<< "$output")" = "2"
# A release, which validates and ships origin/main's head, starts in the main checkout at that head: a linked
# worktree, whose record merged.sh removes with it, or a main checkout behind origin/main as the start fetches it,
# starts nothing
hook_sees "$REPO" "$REPO/Scripts/task.sh" start --release 1.24.0 --model claude-opus-5-5 --effort high
output="$(env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" \
  "$REPO/Scripts/task.sh" start --release 1.24.0 --model claude-opus-5-5 --effort high 2>&1)"
status=$?
expect "A release's start in a linked worktree is refused, naming the main checkout, and starts nothing" \
  test "$status" -eq 1 -a ! -e "$REPO/.dev/tasks/release-1.24.0.json" -a ! -e "$MAIN/.dev/tasks/release-1.24.0.json" \
  -a -n "$(grep -F "This is a linked worktree, whose record merged.sh removes with it, on a branch S11 would validate: a release's task and its deploy run in the main checkout, at origin/main" <<< "$output")"
output="$(start_from claude --release 1.24.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release's start on a HEAD that isn't origin/main's is refused, naming the fast-forward, and starts nothing" \
  test "$status" -eq 1 -a ! -e "$MAIN/.dev/tasks/release-1.24.0.json" \
  -a -n "$(grep -F "HEAD is $(git -C "$MAIN" rev-parse HEAD | cut -c 1-7), not origin/main's head $(git -C "$MAIN" rev-parse origin/main | cut -c 1-7): a release validates and ships what origin/main holds, so bring the main checkout to it first, git merge --ff-only origin/main" <<< "$output")"
git -C "$MAIN" merge --quiet --ff-only origin/main
output="$(start_from claude --release 1.24.0 --model claude-opus-5-5 --effort high)"
status=$?
expect "A release, which has no branch of its own, starts once the main checkout is at origin/main's head" \
  test "$status" -eq 0 -a -e "$MAIN/.dev/tasks/release-1.24.0.json"
output="$(start_from claude --release 1.24.1 --model gpt-6.1-sol --effort high)"
status=$?
expect "A release's start still checks the family" test "$status" -eq 1 -a ! -e "$MAIN/.dev/tasks/release-1.24.1.json"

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
# and its ticket's estimate is read against that config's size target, which an uncommitted edit doesn't raise
configure '.size.target = 500'
printf -- '---\nstatus: ready-for-agent\nestimate: 380\n---\n\n# Race results\n' > "$TMP/race-results-01.md"
output="$(env -u CODEX_THREAD_ID -u CLAUDE_EFFORT CLAUDECODE=1 "$REPO/Scripts/flow.sh" start --model claude-opus-5-5 \
  --effort high --ticket "$TMP/race-results-01.md" 2>&1)"
status=$?
git -C "$REPO" checkout HEAD -- .dev/config.json
expect "A ticket's estimate is read against the size target HEAD's config gives, not an uncommitted edit's" \
  test "$status" -eq 1 -a ! -e "$START" \
  -a -n "$(grep -F "The ticket's estimate, 380 counted lines, is over the size target of 300" <<< "$output")"
jq '.families.claude.reviewer = {model: "gpt-7", effort: "low"}' "$CONFIG" > "$TMP/other-config.json"
output="$(DEV_FLOW_CONFIG="$TMP/other-config.json" start_from claude --model claude-opus-5-5 --effort high)"
status=$?
expect "HEAD's config starts, whatever DEV_FLOW_CONFIG names" test "$status" -eq 0 \
  -a "$(jq -r '.reviewer.model' "$START")" = "gpt-6.1-sol"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All task.sh tests passed"
