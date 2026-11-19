#!/bin/bash
# Regression tests for publish.sh: when a candidate may be published, opening its PR or updating the saved
# one, the report and screenshots it carries, and what it refuses
#
# Usage: ./Scripts/tests/test-publish.sh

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
# The session a start's agents' hook and its shell share (hook_sees), never the one that runs this suite
unset CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID
export HOOK_SESSION=hook-session-1

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout, and a bare
# repository as its origin. The git hooks run the main checkout's tool
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)"
mkdir -p "$MAIN/Scripts" && cp "$SCRIPTS/dev" "$MAIN/Scripts/"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/race-screen "$TMP/worktree" origin/main
REPO="$(cd "$TMP/worktree" && pwd -P)"
mkdir -p "$REPO/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/flow.sh" "$SCRIPTS/task.sh" "$SCRIPTS/evidence.sh" "$SCRIPTS/publish.sh" \
  "$SCRIPTS/pr-size.sh" "$SCRIPTS/review.sh" "$REPO/Scripts/"
printf '.dev/\nScripts/\n.github/\n' >> "$MAIN/.git/info/exclude"
# The git hooks, as install sets them, so publish's push goes through pre-push with its marker. The pushes to
# main below stand in for a merge on GitHub, past the hooks
mkdir -p "$REPO/Scripts/hooks"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$REPO/Scripts/hooks/"
git -C "$REPO" config core.hooksPath Scripts/hooks
mkdir -p "$REPO/.github"
cp "$SCRIPTS/../Templates/pull_request_template.md" "$REPO/.github/"
# Checks that pass at once
mkdir -p "$TMP/checks" "$TMP/bin" "$TMP/fake"
for name in check build test; do
  echo "true" > "$TMP/checks/$name"
done
mkdir -p "$REPO/.dev"
jq --arg dir "$TMP/checks" '.steps.check |= map(.command = "bash \($dir)/\(.name)")' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"

# A fake gh, so nothing reaches GitHub. It records each call's arguments, and for a create or an edit, its
# body and whether each attachment is there for it to upload. For the mark-viewed step it answers the PR's
# head and an empty file list, recording the PR asked about in viewed.log. $TMP/fake holds its switches:
# no-attach for a gh too old to attach images, attach-fails for an upload that fails, create-fails for a gh that
# publishes nothing, behind for a PR whose head
# GitHub doesn't show the push in yet, open-pr, the number of the branch's open PR, or open-prs, the branch's open PRs
# as gh lists them in JSON, which the call's --jq filters, and title, the PR's title.
# repos.log keeps the repository each call was told to run on, GH_REPO, or none.
unset GH_REPO
cat > "$TMP/bin/gh" <<EOF
#!/bin/bash
echo "\${GH_REPO:-none} \$1 \$2" >> "$TMP/repos.log"
case "\$*" in
  --version) echo "gh version 2.86.0 (2026-01-21)" ;;
  *--help)
    [ -e "$TMP/fake/no-attach" ] || echo "      --attach file   Attach an image or video file"
    # As long as gh's own help, so a reader that stops at --attach leaves gh writing to a closed pipe
    for i in \$(seq 2000); do echo "      --option-\$i   Another option"; done
    ;;
  "pr view"*headRefOid*)
    if [ -e "$TMP/fake/behind" ]; then echo 0000000000000000000000000000000000000000; else git -C "$REPO" rev-parse HEAD; fi
    ;;
  "pr view"*title*) cat "$TMP/fake/title" 2> /dev/null || echo "Publish the review package" ;;
  "pr list"*)
    # What a case does while publish prepares the PR, such as an edit of the ticket's note
    [ ! -s "$TMP/fake/during" ] || bash "$TMP/fake/during"
    prs="\$(cat "$TMP/fake/open-prs" 2> /dev/null || echo "[]")"
    [ ! -e "$TMP/fake/open-pr" ] || prs="[{\"number\": \$(cat "$TMP/fake/open-pr"), \"isCrossRepository\": false}]"
    while [ "\$#" -gt 1 ] && [ "\$1" != "--jq" ]; do shift; done
    jq -r "\$2" <<< "\$prs"
    ;;
  # With view-fails, GitHub can't be reached
  "pr view"*"--json state"*)
    if [ -e "$TMP/fake/view-fails" ]; then echo "error connecting to api.github.com" >&2; exit 1; fi
    cat "$TMP/fake/pr-state" 2> /dev/null || echo OPEN
    ;;
  "pr view"*) cat "$TMP/fake/body.md" ;;
  "api graphql"*)
    for arg in "\$@"; do case "\$arg" in number=*) echo "\${arg#number=}" >> "$TMP/viewed.log" ;; esac; done
    ;;
  # A PR marked ready, or with --undo a draft: with ready-fails, GitHub refuses it. during-ready is what a case does
  # once GitHub marked it, such as a disk that then refuses the task's save
  "pr ready"*)
    if [ -e "$TMP/fake/ready-fails" ]; then echo "GraphQL: Could not mark the pull request" >&2; exit 1; fi
    echo "\$*" >> "$TMP/calls.log"
    [ ! -s "$TMP/fake/during-ready" ] || bash "$TMP/fake/during-ready"
    ;;
  "pr create"* | "pr edit"*)
    if [ -e "$TMP/fake/create-fails" ]; then echo "pull request create failed: Head ref must be a branch" >&2; exit 1; fi
    echo "\$*" >> "$TMP/calls.log"
    # What a case does while gh updates the PR, as another session's return
    [ ! -s "$TMP/fake/during-edit" ] || bash "$TMP/fake/during-edit"
    while [ "\$#" -gt 0 ]; do
      case "\$1" in
        --body-file) cp "\$2" "$TMP/fake/body.md" ;;
        --attach) f="\${2%%#*}"; [ -f "\$f" ] && echo "\$2" >> "$TMP/attached.log" ;;
      esac
      shift
    done
    echo "https://github.com/example/summit-ios/pull/151"
    [ ! -e "$TMP/fake/attach-fails" ]
    ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/gh"
# A stand-in git for publish.sh, which runs what a case does while publish pushes, during-push, then the real git
cat > "$TMP/bin/git" <<EOF
#!/bin/bash
if [ "\$1" = push ] && [ -s "$TMP/fake/during-push" ]; then bash "$TMP/fake/during-push"; fi
exec "$(command -v git)" "\$@"
EOF
chmod +x "$TMP/bin/git"

printf 'not a screenshot\n' > "$TMP/after.png"
printf '# Ticket\n\nThe race screen shows the splits.\n' > "$TMP/ticket.md"
printf -- '---\nstatus: ready-for-agent\nestimate: 200\n---\n\n# Race screen\n' > "$TMP/race-screen-01.md"

# task <args...>: the stand-in's task.sh, with the stand-in gh, which a return asks to mark the PR a draft
task() {
  env PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" "$@" 2>&1
}

# hook_sees <folder> <word>...: the agents' hook as Claude Code runs it before a command run from that folder, with
# the suite's session, HOOK_SESSION, which stamps a start's own call in its worktree for the start to find
hook_sees() {
  python3 -I -c 'import json, os, shlex, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
    "session_id": os.environ["HOOK_SESSION"], "cwd": sys.argv[1], "tool_input": {"command": shlex.join(sys.argv[2:])}}))' \
    "$@" | "$DEV_FLOW_TOOL" pre-tool-use
}

# size: pr-size's count of the worktree, as a body's Size gives it
size() {
  (cd "$REPO" && ./Scripts/pr-size.sh 2>&1) | grep -oE '[0-9]+ / [0-9]+' | head -n 1
}

# body <file> <why>: the PR template filled in, with the count as it is now. TICKET, FLAGS and SCHEMA give their
# sections.
body() {
  printf '## Ticket\n\n%s\n\n## Why\n\n%s\n\n## What changed\n\nThe race screen shows the splits.\n\n## Flags\n\n%s\n\n## Schema change\n\n%s\n\n## Size\n\n%s added lines of logic and infrastructure\n\n## How to verify\n\nThe suites.\n' \
    "${TICKET:-None}" "$2" "${FLAGS:-None}" "${SCHEMA:-No}" "$(size)" > "$1"
}

# sized: the PR's body on GitHub with the count as it is now, as the body an update keeps has to say
sized() {
  sed -E "s|^[0-9]+ / [0-9]+ added lines|$(size) added lines|" "$TMP/fake/body.md" > "$TMP/sized.md"
  mv "$TMP/sized.md" "$TMP/fake/body.md"
}

# publish: publish.sh, with the bodies the session would write for the candidate, template.md and rewritten.md
publish() {
  body "$TMP/template.md" "The developer reviews a finished candidate."
  body "$TMP/rewritten.md" "The body, rewritten."
  (cd "$REPO" && env PATH="$TMP/bin:$PATH" ./Scripts/publish.sh "$@" 2>&1)
}

state() {
  jq -r "$1" "$REPO/.dev/tasks/chore-race-screen.json"
}

# commit <line>: commits a change on the ticket's branch
commit() {
  echo "$1" >> "$REPO/RaceScreen.swift"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change"
}

# finding <severity> [id]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" '{id: $id, severity: $severity, location: "RaceScreen.swift:1",
    evidence: "The splits re-sort on every render", expected: "They sort once", remedy: "Sort them on load.",
    route: "implementation", inScope: true}'
}

# review <code findings> [earlier]: a code review of the last candidate through review.sh, whose stand-in reviewer
# answers this: the task's first review, or a recheck that resumes it
review() {
  echo "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The splits are sound.\", \"findings\": $1},
    \"ui\": {\"summary\": \"The race screen reads well.\", \"findings\": []}, \"earlier\": ${2:-[]}, \"questions\": []}" \
    > "$TMP/answer.json"
  local review=(code)
  [ "$(state '.reviews // [] | length')" = "0" ] || review=(resume 1)
  (cd "$REPO" && env -u CODEX_THREAD_ID CLAUDECODE=1 ./Scripts/review.sh "${review[@]}" --context "$TMP/ticket.md" \
    --coverage full --reason "The suite rechecks the whole candidate") > /dev/null 2>&1
}

# to_s7 [--no-ui]: the next change committed, checked, and recorded as a candidate, with S7 active. A UI
# candidate gets a capture of its commit.
to_s7() {
  commit "// change $RANDOM"
  task stage S4 completed --no-tests --reason "A stand-in's change, with no behavior to test" > /dev/null
  task stage S5 active > /dev/null
  task check > /dev/null
  task stage S5 completed > /dev/null
  task stage S6 active > /dev/null
  if [ "${1:-}" = "--no-ui" ]; then
    task candidate --no-ui --reason "Only the store changed" > /dev/null
  else
    (cd "$REPO" && ./Scripts/evidence.sh add simulator "$TMP/after.png" --caption "The race screen [after], in dark mode") > /dev/null
    task candidate > /dev/null
  fi
  task stage S7 active > /dev/null
}

# to_s8 [findings] [earlier] [--no-ui]: the next candidate reviewed, with S7 and S8 completed
to_s8() {
  to_s7 "${3:-}"
  review "${1:-[]}" "${2:-[]}"
  task stage S7 completed > /dev/null
  task stage S8 active > /dev/null
  task stage S8 completed > /dev/null
}

# reset [note]: a new routine task at S4, a chore's or the note's, with no PR and nothing published, started from
# Claude Code, after its agents' hook saw the start, on the branch as wt new left it, at origin/main's head, with the
# branch's work back on it afterwards
reset() {
  local branch work start=("$REPO/Scripts/flow.sh" start --model claude-opus-5-5 --effort high)
  rm -rf "$REPO/.dev/tasks" "$REPO/.dev/review" "$TMP/fake/"* "$TMP/calls.log" "$TMP/attached.log" "$TMP/viewed.log"
  branch="$(git -C "$REPO" branch --show-current)"
  work="$(git -C "$REPO" rev-parse HEAD)"
  git -C "$REPO" checkout --quiet -B "$branch" origin/main
  if [ -n "${1:-}" ]; then
    start+=(--ticket "$1")
  else
    start+=(--no-ticket --context "$TMP/ticket.md")
  fi
  hook_sees "$REPO" "${start[@]}"
  env -u CLAUDE_EFFORT CLAUDECODE=1 CLAUDE_CODE_SESSION_ID="$HOOK_SESSION" "${start[@]}" > /dev/null 2>&1
  git -C "$REPO" checkout --quiet -B "$branch" "$work"
  task classify routine --reason "A fix on an established pattern" > /dev/null
  task stage S4 active > /dev/null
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
    fail "$name" "exit $status
$output"
  fi
}

has() {
  grep -qF -- "$1" "$2" 2> /dev/null
}

# The stand-in's pre-push hook refuses a branch push publish didn't make, so publish's pushes below pass it with
# its marker
output="$(git -C "$REPO" push --quiet origin HEAD 2>&1)"
status=$?
expect "A branch push publish didn't make is refused" test "$status" -ne 0 \
  -a -n "$(grep -F "A branch push goes through ./Scripts/publish.sh" <<< "$output")"

# Before S8 passes, nothing is pushed or opened
reset
to_s7 --no-ui
review "[]"
task stage S7 completed > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A candidate S8 hasn't passed isn't published" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Complete S8 first" <<< "$output")" -a -z "$(git -C "$TMP/origin.git" branch --list chore/race-screen)"

# A new PR needs its title and body
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish --title "Publish the review package")"
status=$?
expect "A new PR without its body is refused" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F -- "publish.sh --title <title> --body <file>" <<< "$output")"

# A commit after S8 passed makes it stale
commit "// after the gate"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A commit after the final gate isn't published" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "The worktree changed after review" <<< "$output")"
git -C "$REPO" reset --quiet --hard HEAD~1

# So does a check that fails on the candidate after S8 passed, since publishing passes S8's gate again
echo "false" > "$TMP/checks/test"
task check test > /dev/null
echo "true" > "$TMP/checks/test"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A check failing after the final gate stops the publication" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "test didn't pass" <<< "$output")"

# A review by the session's own family says so in the report, with the config's reason the review's reviewer carries
reset
to_s8 "[]" "[]" --no-ui
jq '.reviews[0].reviewer.reason = "Only Claude is set up here"' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report names a reviewer of the session's own family, with the config's reason" test "$status" -eq 0 \
  -a -n "$(grep -F "**Same-family reviewer**, as the config allows: Only Claude is set up here." "$TMP/fake/body.md")"

# A fix beyond the ticket the developer allowed with no finding's id shows in the report, with their words
reset
to_s8 "[]" "[]" --no-ui
jq '.extended = [{reason: "Deny gh release create too", stage: "S7", at: "2026-11-14T10:00:00Z"}]' \
  "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report shows each fix beyond the ticket the developer allowed, with their words" test "$status" -eq 0 \
  -a -n "$(grep -xF "**Beyond the ticket**, on the developer's word at S7: Deny gh release create too." "$TMP/fake/body.md")"

# A task that started without the agents' hook says so in the report, with the session's reason
reset
to_s8 "[]" "[]" --no-ui
jq '.hook = {none: "The developer started it from their terminal"}' "$REPO/.dev/tasks/chore-race-screen.json" \
  > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report says the task started without the agents' hook, and why" test "$status" -eq 0 -a -n "$(grep -F \
  "**Started without the agents' hook**, which saw no start of the task: The developer started it from their terminal." \
  "$TMP/fake/body.md")"

# The report lists the reasons that passed the candidate's gates, as the run's record words them, and the design
# review's findings after the code's, each after its rounds and with what became of it
reset
to_s8 "[]" "[]" --no-ui
jq '.designFindings = [{id: "F9", severity: "Medium", part: "design", location: "design.md:3", status: "open",
  evidence: "It shares one cache across races", remedy: "Split it",
  decision: {kind: "accept", reason: "The developer accepts the shared cache"}}]
  | .classification.unchanged = ["sync"]' "$REPO/.dev/tasks/chore-race-screen.json" \
  > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report lists the reasons that passed the candidate's gates, the classification's included" test "$status" -eq 0 \
  -a -n "$(grep -F "**Escapes**, the reasons the candidate's gates passed on:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- Classified with --logic-unchanged sync: A fix on an established pattern." "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- S4 completed with --no-tests for RaceScreen.swift: A stand-in's change, with no behavior to test." "$TMP/fake/body.md")"
expect "and the design review's findings after the code's, with what became of each" \
  test -n "$(grep -F "**Design findings**, after 0 rounds of revisions:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- F9 Medium, design, \`design.md:3\`: It shares one cache across races. Risk accepted by the developer: The developer accepts the shared cache." "$TMP/fake/body.md")" \
  -a "$(grep -n -F "**Findings**, after" "$TMP/fake/body.md" | cut -d: -f1)" -lt "$(grep -n -F "**Design findings**" "$TMP/fake/body.md" | cut -d: -f1)"

# A candidate whose review the developer skipped passes S8 and is published, with the report saying so
reset
to_s7 --no-ui
task stage S7 skipped --reason "The developer skipped the review for this PR" > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A candidate whose review the developer skipped is published" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(state '.pr.number')" = "151"
expect "The publish says the developer reviews it next, leaving the checklist to flow.sh" \
  test -n "$(grep -F "Candidate 1 is PR #151: " <<< "$output" | grep -F ". Run flow.sh: the developer reviews it next (S9).")" \
  -a -z "$(grep -F "[x] S8" <<< "$output")"
expect "The report says the review was skipped, and why" \
  has "**Independent review**: skipped by the developer's decision. The developer skipped the review for this PR." "$TMP/fake/body.md"
expect "The report has no review outcomes to give" test -z "$(grep -F -- "- Code:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Findings**, after 0 rounds of fixes:" "$TMP/fake/body.md")"

# A return marks the PR a draft, which GitHub doesn't merge, and the update that follows marks it ready again, once gh
# updated it. A first publish opens a PR that is ready already
stage_of() {
  state ".stages[] | select(.id == \"$1\") | .status"
}
reset
to_s8 "[]" "[]" --no-ui
publish --title "Publish the review package" --body "$TMP/template.md" > /dev/null
expect "A first publish marks nothing ready: the PR it opens is" test -z "$(grep "^pr ready" "$TMP/calls.log")"
task stage S9 active > /dev/null
output="$(task back S4 --reason "The developer's PR review found a gap")"
status=$?
expect "A return from the developer's review marks the PR a draft, and says until when" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready 151 --undo$" "$TMP/calls.log")" = "1" \
  -a -n "$(grep -F "PR #151 is a draft until the next publish.sh, so it can't merge at what the task went back from" <<< "$output")"
output="$(task back S1 --reason "The fix changes the task's scope")"
status=$?
expect "A second return calls GitHub for nothing: the PR is a draft already" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready" "$TMP/calls.log")" = "1"
task classify routine --reason "A fix on an established pattern" > /dev/null
task stage S4 active > /dev/null
to_s8 "[]" "[]" --no-ui
output="$(publish --body "$TMP/template.md")"
status=$?
expect "The update marks the PR ready for review, after gh updated it" test "$status" -eq 0 \
  -a "$(tail -n 2 "$TMP/calls.log" | cut -d' ' -f1-3 | tr '\n' ';')" = "pr edit 151;pr ready 151;" \
  -a "$(stage_of PR)" = "completed" -a "$(state '.publications[-1].complete')" = "true"
# GitHub doesn't mark it ready: the PR is updated and still a draft, so the publication isn't complete
task stage S9 active > /dev/null
task back S4 --reason "Another gap" > /dev/null
to_s8 "[]" "[]" --no-ui
touch "$TMP/fake/ready-fails"
output="$(publish --body "$TMP/template.md")"
status=$?
rm "$TMP/fake/ready-fails"
expect "An update GitHub doesn't mark ready is recorded incomplete, and says the PR is still a draft" test "$status" -eq 1 \
  -a "$(state '.publications[-1].complete')" = "false" -a "$(stage_of PR)" = "active" \
  -a -n "$(grep -F "PR #151 is updated, but GitHub didn't mark it ready for review, so it's still a draft: GraphQL: Could not mark the pull request. Run this again." <<< "$output")"
output="$(publish --body "$TMP/template.md")"
status=$?
expect "and the next run marks it ready and completes the publication" test "$status" -eq 0 \
  -a "$(tail -n 1 "$TMP/calls.log")" = "pr ready 151" -a "$(state '.publications[-1].complete')" = "true"
# A return to the PR stage itself leaves the stage active, as a publish's start does, with the task back all the
# same: the update that follows marks the PR ready, and a return after another one to the PR stage calls GitHub for
# nothing, even while GitHub would refuse, since the PR is a draft already
task stage S9 active > /dev/null
: > "$TMP/calls.log"
task back PR --reason "The PR's body needs its new size" > /dev/null
output="$(publish --body "$TMP/template.md")"
status=$?
expect "An update after a return to the PR stage finds the PR a draft, and marks it ready" test "$status" -eq 0 \
  -a "$(cut -d' ' -f1-4 "$TMP/calls.log" | tr '\n' ';')" = "pr ready 151 --undo;pr edit 151 --body-file;pr ready 151;"
task stage S9 active > /dev/null
: > "$TMP/calls.log"
task back PR --reason "Its screenshots too" > /dev/null
touch "$TMP/fake/ready-fails"
output="$(task back S4 --reason "A gap found before the update")"
status=$?
rm "$TMP/fake/ready-fails"
expect "A return after one to the PR stage calls GitHub for nothing, which would refuse: the PR is a draft already" \
  test "$status" -eq 0 -a "$(cat "$TMP/calls.log")" = "pr ready 151 --undo" -a "$(stage_of S4)" = "active"
to_s8 "[]" "[]" --no-ui
publish --body "$TMP/template.md" > /dev/null

# A return and a publish at once: both hold the task's lock around what they change on GitHub and in the task, so one
# runs wholly before the other. Here the publish is first: a return that starts while gh updates the PR waits for
# the lock, so it has called nothing by the time the update ends, and then marks the PR a draft
task stage S9 active > /dev/null
task back S4 --reason "A third gap" > /dev/null
to_s8 "[]" "[]" --no-ui
: > "$TMP/calls.log"
rm -f "$TMP/back.status"
cat > "$TMP/fake/during-edit" <<EOF
("$REPO/Scripts/task.sh" back S4 --reason "A return while publish.sh runs" > "$TMP/back.out" 2>&1
  echo "\$?" > "$TMP/back.status") > /dev/null 2>&1 < /dev/null &
sleep 1
grep -c -- "--undo" "$TMP/calls.log" > "$TMP/undo-during"
EOF
output="$(publish --body "$TMP/template.md")"
status=$?
rm "$TMP/fake/during-edit"
for _ in $(seq 100); do [ -e "$TMP/back.status" ] && break; sleep 0.1; done
expect "A return started while publish.sh updates the PR waits for it, then marks the PR a draft" test "$status" -eq 0 \
  -a "$(cat "$TMP/undo-during")" = "0" -a "$(cat "$TMP/back.status")" = "0" \
  -a "$(cut -d' ' -f1-4 "$TMP/calls.log" | tr '\n' ';')" = "pr edit 151 --body-file;pr ready 151;pr ready 151 --undo;" \
  -a "$(stage_of S4)" = "active" -a "$(stage_of PR)" = "pending"
# The return is first: one that runs once publish.sh saved the PR stage's start, as during its push, is found by
# publish.sh's check under the lock, which then opens, updates and marks nothing
to_s8 "[]" "[]" --no-ui
: > "$TMP/calls.log"
echo "'$REPO/Scripts/task.sh' back S4 --reason 'A return during the push' > '$TMP/back.out' 2>&1" > "$TMP/fake/during-push"
output="$(publish --body "$TMP/template.md")"
status=$?
rm "$TMP/fake/during-push"
expect "A return during publish.sh's push leaves it publishing nothing, with the PR a draft" test "$status" -eq 1 \
  -a "$(cat "$TMP/calls.log")" = "pr ready 151 --undo" -a "$(stage_of S4)" = "active" \
  -a -n "$(grep -F "The task went back while publish.sh ran, so candidate $(state '.candidates[-1].id') isn't published: go through the flow again." <<< "$output")"
# The save fails after GitHub marked the PR ready, as on a full disk: the task has no record of the publication, and
# a return marks the PR a draft all the same, since the PR stage's start was saved before GitHub changed
to_s8 "[]" "[]" --no-ui
: > "$TMP/calls.log"
echo "chmod a-w '$REPO/.dev/tasks'" > "$TMP/fake/during-ready"
output="$(publish --body "$TMP/template.md")"
status=$?
chmod u+w "$REPO/.dev/tasks"
rm "$TMP/fake/during-ready"
expect "A publication whose save fails after GitHub marked the PR ready fails, recording nothing of it" \
  test "$status" -eq 1 -a -n "$(grep -F "The task's state couldn't be saved" <<< "$output")" \
  -a "$(stage_of PR)" = "active" -a "$(state '.publications[-1].candidate')" != "$(state '.candidates[-1].id')" \
  -a "$(tail -n 1 "$TMP/calls.log")" = "pr ready 151"
output="$(task back S4 --reason "A return after the failed save")"
status=$?
expect "and a return then marks the PR a draft, by the publish's start and the number an earlier publish recorded" \
  test "$status" -eq 0 -a "$(tail -n 1 "$TMP/calls.log")" = "pr ready 151 --undo"
# GitHub doesn't mark the draft. Unreachable, the return is refused, with the task where it was, and so is one on a
# closed PR, naming the developer's reopen, and on a merged one, naming merged.sh, since gh says closed of a merged PR
# too. On an open PR GitHub answers for, as on a plan without drafts, the return goes on, warning that it can merge
to_s8 "[]" "[]" --no-ui
publish --body "$TMP/template.md" > /dev/null
task stage S9 active > /dev/null
before="$(cat "$REPO/.dev/tasks/chore-race-screen.json")"
touch "$TMP/fake/ready-fails" "$TMP/fake/view-fails"
output="$(task back S4 --reason "A gap")"
status=$?
rm "$TMP/fake/view-fails"
expect "A return GitHub can't be reached for is refused, with gh's answer, and changes nothing of the task" \
  test "$status" -eq 1 -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" \
  -a -n "$(grep -F "GitHub couldn't be reached to mark PR #151 a draft, so it still shows ready at the candidate this return would invalidate, and the task stays where it is: GraphQL: Could not mark the pull request. Run this again once GitHub answers." <<< "$output")"
echo CLOSED > "$TMP/fake/pr-state"
output="$(task back S4 --reason "A gap")"
status=$?
expect "A return on a closed PR is refused, asking the developer about its reopening" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" \
  -a -n "$(grep -F "PR #151 is closed, so publish.sh has no PR to show the next candidate on, and the task stays where it is: ask the developer whether to reopen it, then run this again" <<< "$output")"
echo MERGED > "$TMP/fake/pr-state"
output="$(task back S4 --reason "A gap")"
status=$?
rm "$TMP/fake/pr-state"
expect "A return on a merged PR is refused, naming merged.sh" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-race-screen.json")" \
  -a -n "$(grep -F "PR #151 is merged, so the task has nothing to go back to: review the run, then record the merge with ./Scripts/merged.sh" <<< "$output")"
output="$(task back S4 --reason "A gap")"
status=$?
rm "$TMP/fake/ready-fails"
expect "A return on an open PR GitHub doesn't mark goes on, warning that the PR stays ready until the next publish" \
  test "$status" -eq 0 -a "$(stage_of S4)" = "active" \
  -a -n "$(grep -F "GitHub didn't mark PR #151 a draft: GraphQL: Could not mark the pull request. It takes none here, so the PR stays ready, and can merge at what the task went back from until the next publish.sh: tell the developer not to merge it before then" <<< "$output")" \
  -a -z "$(grep -F "Run this again" <<< "$output")"
# A task that recorded no PR returns without GitHub, a first publish that opened none included
reset
to_s8 "[]" "[]" --no-ui
touch "$TMP/fake/create-fails"
publish --title "Publish the review package" --body "$TMP/template.md" > /dev/null
rm "$TMP/fake/create-fails"
output="$(task back S4 --reason "A gap found before the PR opened")"
status=$?
expect "A return from a first publish that opened no PR calls GitHub for nothing" test "$status" -eq 0 \
  -a "$(stage_of PR)" = "pending" -a "$(state '.pr')" = "null" -a ! -e "$TMP/calls.log"

# A PR opened by hand for the branch, which the task hasn't recorded, is updated rather than duplicated
reset
to_s8 "[]" "[]" --no-ui
echo 151 > "$TMP/fake/open-pr"
output="$(publish --body "$TMP/template.md")"
status=$?
expect "The branch's open PR is adopted and updated" test "$status" -eq 0 \
  -a -z "$(grep "^pr create" "$TMP/calls.log")" -a "$(grep -c "^pr edit 151 --body-file body.md" "$TMP/calls.log")" = "1" \
  -a "$(state '.pr.number')" = "151" \
  -a -n "$(grep -F "PR #151 is open for chore/race-screen, though the task hadn't recorded it" <<< "$output")"

# A fork's open PR from a branch of the same name isn't the repository's, so publish opens the branch's own
reset
to_s8 "[]" "[]" --no-ui
echo '[{"number": 152, "isCrossRepository": true}]' > "$TMP/fake/open-prs"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
rm "$TMP/fake/open-prs"
expect "A fork's open PR of the same branch name isn't adopted" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a -z "$(grep "^pr edit 152" "$TMP/calls.log")" \
  -a -z "$(grep -F "PR #152 is open" <<< "$output")"

# A current candidate opens a PR, with the template's sections and the report, and is pushed and saved
reset "$TMP/race-screen-01.md"
to_s8 "[$(finding Low)]" "[]" --no-ui
COMMIT="$(git -C "$REPO" rev-parse HEAD)"
output="$(TICKET="[[race-screen-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A current candidate opens its PR" test "$status" -eq 0 \
  -a "$(grep -c "^pr create --base main --head chore/race-screen --title Publish the review package" "$TMP/calls.log")" = "1"
expect "The candidate is pushed" test "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$COMMIT"
expect "The PR is saved and its stage completed" test "$(state '"\(.pr.number) \(.pr.url)"')" = "151 https://github.com/example/summit-ios/pull/151" \
  -a "$(state '(.stages[] | select(.id == "PR")) | "\(.status) \(.candidate)"')" = "completed $COMMIT"
expect "The body keeps the template's sections" has "The developer reviews a finished candidate." "$TMP/fake/body.md"
expect "The report names the candidate's commit" has "Candidate 1, \`${COMMIT:0:7}\`" "$TMP/fake/body.md"
expect "The report says where the time went" has "**Timings**: S" "$TMP/fake/body.md"
expect "The report says the checks ran locally, not on GitHub CI" \
  has "on the developer's computer, not GitHub CI: build passed, check passed, test passed." "$TMP/fake/body.md"
expect "The report gives the code and UI/UX outcomes apart" has "- Code: accepted. The splits are sound." "$TMP/fake/body.md"
expect "UI/UX that doesn't apply says why" has "- UI/UX: not applicable. Only the store changed" "$TMP/fake/body.md"
expect "A deferred Low finding is reported, its evidence ended with a period" \
  has "- F1 Low, code, \`RaceScreen.swift:1\`: The splits re-sort on every render. Deferred: Sort them on load." "$TMP/fake/body.md"
expect "The uncounted files are ticked as viewed" test "$(cat "$TMP/viewed.log")" = "151"
expect "The ticket is left for the reviewer, and a candidate with no UI gets no captures' page" \
  test -f "$REPO/.dev/review/151/ticket.md" -a ! -e "$REPO/.dev/review/151/index.html" \
  -a -z "$(grep -F "captures' page" <<< "$output")"
expect "Nothing is attached for a candidate with no UI" test ! -e "$TMP/attached.log"

expect "A body without an attribution ends with the report" test "$(tail -n 1 "$TMP/fake/body.md")" = "<!-- local-review:end -->"

# A fix goes through S8 again, and updates the same PR, keeping its body and replacing the report, which goes
# before the body's closing attribution
printf '\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n' >> "$TMP/fake/body.md"
task stage S9 active > /dev/null
task back S4 --reason "The developer asked for the splits sorted" --fix F1 > /dev/null
to_s8 "[]" "[{\"id\": \"F1\", \"status\": \"fixed\", \"note\": \"They sort on load.\"}]" --no-ui
NEXT="$(git -C "$REPO" rev-parse HEAD)"
# The developer edited the body on GitHub, whose Size still gives candidate 1's count
perl -pi -e "s/^The suites\.\$/The suites, and the developer's own check./" "$TMP/fake/body.md"
KEPT_SIZE="$(grep -oE '^[0-9]+ / [0-9]+ added lines' "$TMP/fake/body.md")"
output="$(publish)"
status=$?
expect "An update without --body keeps the developer's edit on GitHub, and writes pr-size's count in its Size" \
  test "$status" -eq 0 -a -n "$(grep -F "The suites, and the developer's own check." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "$(size) added lines of logic and infrastructure" "$TMP/fake/body.md")" \
  -a "$KEPT_SIZE" != "$(size) added lines" \
  -a -n "$(grep -F "PR #151 keeps its body, with its Size at pr-size's count" <<< "$output")"
expect "A later candidate updates the saved PR instead of opening another" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(grep -c "^pr edit 151 --body-file body.md" "$TMP/calls.log")" = "1" \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$NEXT"
expect "The checklist counts the PR's result for the earlier candidate, and not the developer's review it found active" \
  test -n "$(task status | grep -E '\] PR .*earlier results invalidated: 1')" \
  -a -z "$(task status | grep -E '\] S9 .*earlier results invalidated')" \
  -a "$(state '.stages[] | select(.id == "S9") | .history | length')" = "1"
expect "The updated body keeps the template's sections" has "The developer reviews a finished candidate." "$TMP/fake/body.md"
expect "The report is replaced, not added to" test "$(grep -c "## Local review" "$TMP/fake/body.md")" = "1" \
  -a -z "$(grep -F "${COMMIT:0:7}" "$TMP/fake/body.md")"
expect "The attribution stays the body's last line, after the report" \
  test "$(tail -n 1 "$TMP/fake/body.md")" = "🤖 Generated with [Claude Code](https://claude.com/claude-code)" \
  -a "$(tail -n 3 "$TMP/fake/body.md" | head -n 1)" = "<!-- local-review:end -->"
expect "The report names the new candidate" has "Candidate 2, \`${NEXT:0:7}\`" "$TMP/fake/body.md"
expect "A fixed finding is reported with its fix, ending in one period" has "Fixed: They sort on load." "$TMP/fake/body.md"
expect "A note's own period isn't doubled" test -z "$(grep -F "on load.." "$TMP/fake/body.md")"
expect "The rounds of fixes are reported" has "after 1 round of fixes" "$TMP/fake/body.md"
expect "mark-viewed runs after every push" test "$(tr '\n' ' ' < "$TMP/viewed.log")" = "151 151 "

# A change the developer asks for at S9, exactly as asked, updates the PR without a new review, and the report says so
task stage S9 active > /dev/null
task back S4 --by developer --reason "Rename the Splits section" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
LAST="$(git -C "$REPO" rev-parse HEAD)"
sized
# The developer edited the body on GitHub, whose editor saves it with "\r\n" line endings, and its attribution is
# Claude Code's whole one, with the session's link on a line of its own after a blank line
printf '\nhttps://claude.ai/code/session_x\n' >> "$TMP/fake/body.md"
perl -pi -e 's/\n/\r\n/' "$TMP/fake/body.md"
output="$(publish)"
status=$?
expect "The change the developer asked for updates the PR" test "$status" -eq 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$LAST"
expect "A body GitHub saved with \r\n line endings is kept, with one report and none of them" \
  test "$(grep -c "## Local review" "$TMP/fake/body.md")" = "1" -a -z "$(grep $'\r' "$TMP/fake/body.md")" \
  -a -n "$(grep -F "The developer reviews a finished candidate." "$TMP/fake/body.md")"
expect "Claude Code's whole attribution, the session's link included, stays the body's end, after the report" \
  test "$(tail -n 3 "$TMP/fake/body.md" | tr '\n' '|')" \
  = "🤖 Generated with [Claude Code](https://claude.com/claude-code)||https://claude.ai/code/session_x|" \
  -a "$(tail -n 5 "$TMP/fake/body.md" | head -n 1)" = "<!-- local-review:end -->"
expect "The report says the candidate is the developer's change, not independently reviewed" \
  has "**Change requested by the developer** at S9, not independently reviewed, since it is exactly what they asked: Rename the Splits section." "$TMP/fake/body.md"
expect "The report names the last independent review and its candidate" \
  has "**Last independent review**, of candidate 2 (\`${NEXT:0:7}\`) by gpt-6.1-sol at high, review 1 run 2:" "$TMP/fake/body.md"

expect "Its outcomes are reported for that candidate" has "- Code: accepted. The splits are sound." "$TMP/fake/body.md"
expect "No round of fixes is added" has "after 1 round of fixes" "$TMP/fake/body.md"
expect "The reasons that passed the gates of the candidate the developer directed, which no reviewer read, are reported" \
  has "- S4 completed with --no-tests for RaceScreen.swift: A stand-in's change, with no behavior to test." "$TMP/fake/body.md"
expect "and a task with no design finding lists none" test -z "$(grep -F "**Design findings**" "$TMP/fake/body.md")"

# main moved, and the candidate is rebased on it, as opening-pr does for a branch that conflicts: the push
# replaces the PR's branch, since the branch is where this worktree last saw it
MOVED="$(git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit-tree -p origin/main -m "Main moved" "origin/main^{tree}")"
git -C "$REPO" push --quiet --no-verify origin "$MOVED:refs/heads/main"
git -C "$REPO" fetch --quiet origin main
git -C "$REPO" -c user.name=Test -c user.email=test@example.com rebase --quiet origin/main
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: rebase on main" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
REBASED="$(git -C "$REPO" rev-parse HEAD)"
sized
output="$(publish)"
status=$?
expect "A candidate rebased on main replaces the PR's branch" test "$status" -eq 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$REBASED" \
  -a "$(git -C "$TMP/origin.git" merge-base --is-ancestor "$MOVED" "$REBASED" && echo yes)" = "yes"

# The PR's branch moved behind this worktree's back: the push is refused, and nothing is published
OTHER="$(git -C "$TMP/origin.git" -c user.name=Other -c user.email=other@example.com commit-tree -p "$REBASED" -m "Someone else's" "$REBASED^{tree}")"
git -C "$TMP/origin.git" update-ref refs/heads/chore/race-screen "$OTHER"
EDITS="$(grep -c "^pr edit" "$TMP/calls.log")"
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
output="$(publish)"
status=$?
expect "A branch pushed to since this worktree saw it is refused, with nothing published" test "$status" -ne 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$OTHER" \
  -a "$(grep -c "^pr edit" "$TMP/calls.log")" = "$EDITS" \
  -a -n "$(grep -F "stale info" <<< "$output")"
# The branch where this worktree saw it, for what follows
git -C "$TMP/origin.git" update-ref refs/heads/chore/race-screen "$REBASED"

# A commit the developer added on GitHub, fetched here: the lease alone passes once a fetch moved origin's branch
# here, but this worktree never took the commit in, so the push is refused, and nothing is published
DEVELOPERS="$(git -C "$TMP/origin.git" -c user.name=Developer -c user.email=developer@example.com commit-tree \
  -p "$REBASED" -m "The developer's" "$REBASED^{tree}")"
git -C "$TMP/origin.git" update-ref refs/heads/chore/race-screen "$DEVELOPERS"
git -C "$REPO" fetch --quiet origin
EDITS="$(grep -c "^pr edit" "$TMP/calls.log")"
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
output="$(publish)"
status=$?
expect "A commit the developer added on GitHub, fetched here, isn't overwritten" test "$status" -ne 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$DEVELOPERS" \
  -a "$(grep -c "^pr edit" "$TMP/calls.log")" = "$EDITS" \
  -a -n "$(grep -F "nothing was published" <<< "$output")"
output="$(env -u CLAUDE_EFFORT "$REPO/Scripts/flow.sh" 2>&1)"
status=$?
expect "flow.sh's next stop says git refused the push, and names its remedy rather than another publish" \
  test "$status" -eq 0 -a -n "$(grep -F "git refused publish.sh's push of candidate" <<< "$output")" \
  -a -n "$(grep -F "git pull --rebase origin chore/race-screen" <<< "$output")" \
  -a -z "$(grep -F "published, but not all of it" <<< "$output")"
# The branch, on origin and here, where this worktree last pushed it, for what follows
git -C "$TMP/origin.git" update-ref refs/heads/chore/race-screen "$REBASED"
git -C "$REPO" update-ref refs/remotes/origin/chore/race-screen "$REBASED"

# A UI candidate needs its screenshots chosen from its own captures
reset
to_s8 "[]"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A UI candidate without screenshots is refused" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Choose its screenshots: publish.sh --screenshot <capture id>" <<< "$output")"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot 7)"
status=$?
expect "A capture that isn't of the candidate is refused, listing the candidate's own" test "$status" -eq 1 \
  -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Capture 7 isn't one of candidate 1's captures: 1 The race screen [after], in dark mode" <<< "$output")"
touch "$TMP/fake/no-attach"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "A gh that can't attach images is refused before anything is pushed" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "gh version 2.86.0 (2026-01-21) can't attach images" <<< "$output")" \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" != "$(git -C "$REPO" rev-parse HEAD)"
rm "$TMP/fake/no-attach"

# Screenshots are uploaded with their captions as alt text, and the body refers to them by the same names
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "A screenshot is attached with its caption as alt text" test "$status" -eq 0 \
  -a "$(cat "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The race screen after, in dark mode"
expect "The body refers to the screenshot gh uploads" has "![The race screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "The UI/UX outcome is reported" has "- UI/UX: accepted. The race screen reads well." "$TMP/fake/body.md"
PAGE="$REPO/.dev/review/151/index.html"
expect "The captures' page shows each capture of the candidate, with its caption as label and alt text" \
  has "<img src=\"captures/$CAPTURE.png\" alt=\"The race screen [after], in dark mode\"><figcaption>The race screen [after], in dark mode <span>" "$PAGE"
expect "Its images are the candidate's captures, files of their own beside it" \
  test "$(cat "$REPO/.dev/review/151/captures/$CAPTURE.png")" = "not a screenshot"
expect "Publish prints the page's path, for the developer" test -n "$(grep -F "Its captures' page: $PAGE." <<< "$output")"

# An update of the same candidate keeps the screenshots the PR shows, and once the developer's review started it
# returns to the PR stage itself
task stage S9 active > /dev/null
output="$(publish --body "$TMP/rewritten.md")"
status=$?
expect "An update without --screenshot keeps the PR's screenshots of the candidate" test "$status" -eq 0 \
  -a "$(wc -l < "$TMP/attached.log" | tr -d ' ')" = "1" -a -n "$(grep -F "keeps the screenshots it shows of candidate 1" <<< "$output")"
expect "The new body shows them still" has "![The race screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "And the rewritten sections" has "The body, rewritten." "$TMP/fake/body.md"
expect "The developer's review is returned to the PR stage, which completes again" \
  test "$(state '[.stages[] | select(.id == "PR" or .id == "S9") | .status] | join(" ")')" = "completed pending" \
  -a "$(state '.stages[] | select(.id == "S9") | .history | length')" = "1"
expect "The checklist says nothing was invalidated, since nothing was, and both stages' history keeps its entry" \
  test -z "$(task status | grep -E '\] (PR|S9) ' | grep -F "earlier results invalidated")" \
  -a "$(state '.stages[] | select(.id == "PR") | .history | length')" = "1"
output="$(publish --screenshot "$CAPTURE#The race screen, again")"
status=$?
expect "A new --screenshot replaces them" test "$status" -eq 0 \
  -a "$(tail -1 "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The race screen, again" \
  -a "$(grep -c '^!\[' "$TMP/fake/body.md")" = "1"

# A later candidate's page replaces the earlier one's, and a candidate that changes no screen leaves none
task stage S9 active > /dev/null
task back S4 --reason "The developer asked for the splits on the race screen" > /dev/null
to_s8 "[]"
FIXED="$(state '.candidates[-1].ui.captures[0].id')"
sized
output="$(publish --screenshot "$FIXED")"
status=$?
expect "A new candidate's page shows its captures, and none of the earlier one's" test "$status" -eq 0 \
  -a "$FIXED" != "$CAPTURE" -a -f "$REPO/.dev/review/151/captures/$FIXED.png" \
  -a ! -e "$REPO/.dev/review/151/captures/$CAPTURE.png" -a -z "$(grep -F "captures/$CAPTURE.png" "$PAGE")"
task stage S9 active > /dev/null
task back S4 --reason "The developer asked for the store's sort only" > /dev/null
to_s8 "[]" "[]" --no-ui
sized
output="$(publish)"
status=$?
expect "A candidate that changes no screen leaves no captures' page" test "$status" -eq 0 \
  -a ! -e "$PAGE" -a ! -e "$REPO/.dev/review/151/captures"

# A capture of the candidate's source kept after the candidate was recorded isn't one of its screenshots, since the
# reviewer hasn't judged it: the refusal and evidence.sh list name the return to S6, whose new candidate has it
reset
to_s8 "[]"
(cd "$REPO" && ./Scripts/evidence.sh add simulator "$TMP/after.png" --caption "The race screen, in light mode") > /dev/null
LATER="$(jq -r '.[-1].id' "$REPO/.dev/tasks/chore-race-screen/evidence/evidence.json")"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$LATER")"
status=$?
expect "A capture kept after its candidate was recorded is refused, naming the return to S6" test "$status" -eq 1 \
  -a ! -e "$TMP/calls.log" -a "$LATER" = "2" \
  -a -n "$(grep -F "Capture 2 shows candidate 1's source, but was kept after the candidate was recorded" <<< "$output")" \
  -a -n "$(grep -F "task.sh back S6 --reason <why>. Candidate 1's captures: 1 The race screen [after], in dark mode" <<< "$output")"
output="$(cd "$REPO" && ./Scripts/evidence.sh list --candidate HEAD 2>&1)"
expect "evidence.sh list marks it as kept after the candidate, and the candidate's own capture as before" \
  test -n "$(grep -F "The race screen, in light mode  (kept after candidate 1 was recorded, so not on it: task.sh back S6 --reason <why>" <<< "$output")" \
  -a -n "$(grep -E "^current +simulator +1-after.png +The race screen \[after\], in dark mode$" <<< "$output")"
task back S6 --reason "The light mode capture, for the PR" > /dev/null
output="$(cd "$REPO" && ./Scripts/evidence.sh list --candidate HEAD 2>&1)"
expect "With S6 active again, evidence.sh list names the candidate, which records one with it" \
  test -n "$(grep -F "in light mode  (kept after candidate 1 was recorded, so not on it: task.sh candidate records one with it)" <<< "$output")"
task candidate > /dev/null
# Kept once the candidate is recorded and before S7 begins, when the engine refuses a return to S6, which no later
# stage's result needs: the list names S6 made active again, and the candidate after it
(cd "$REPO" && ./Scripts/evidence.sh add simulator "$TMP/after.png" --caption "The race screen, in large text") > /dev/null
output="$(cd "$REPO" && ./Scripts/evidence.sh list --candidate HEAD 2>&1)"
refused="$(task back S6 --reason "The large text capture")"
expect "Before S7 begins, evidence.sh list names S6 made active again, then the candidate, where a return is refused" \
  test -n "$(grep -F "in large text  (kept after candidate 2 was recorded, so not on it: task.sh stage S6 active, then task.sh candidate, records one with it)" <<< "$output")" \
  -a -n "$(grep -F "No later stage has a result" <<< "$refused")"
task stage S6 active > /dev/null && task candidate > /dev/null
status=$?
expect "and the engine takes what it names: candidate 3 records the capture" test "$status" -eq 0 \
  -a "$(state '.candidates[-1].ui.captures | map(.id) | join(" ")')" = "1 2 3"
task stage S7 active > /dev/null
review "[]"
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$LATER")"
status=$?
expect "The new candidate of the same commit has it, and publish takes it" test "$status" -eq 0 \
  -a "$(state '.candidates[-1].ui.captures | map(.id) | join(" ")')" = "1 2 3" \
  -a "$(cat "$TMP/attached.log")" = "screenshot-2.png#The race screen, in light mode"

# An upload that fails still saves the PR, without completing its stage, and the next run updates it
reset "$TMP/race-screen-01.md"
to_s8 "[]"
touch "$TMP/fake/attach-fails"
output="$(TICKET="[[race-screen-01]]" publish --title "Publish the review package" --body "$TMP/template.md" \
  --screenshot "$CAPTURE#The race screen")"
status=$?
expect "A failed upload saves the PR and leaves its stage active, naming the same screenshots for the next run" \
  test "$status" -eq 1 \
  -a "$(state '"\(.pr.number) \(.stages[] | select(.id == "PR") | .status)"')" = "151 active" \
  -a -n "$(grep -F "some screenshots didn't upload. Run this again to update it, with the same --screenshot options: --screenshot '$CAPTURE#The race screen'." <<< "$output")"
expect "A failed upload still ticks the viewed files and leaves the review material" \
  test "$(cat "$TMP/viewed.log")" = "151" -a -f "$REPO/.dev/review/151/ticket.md"
rm "$TMP/fake/attach-fails"
output="$(publish --screenshot "$CAPTURE#The race screen")"
status=$?
expect "Running it again updates that PR" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(grep -c "^pr edit 151" "$TMP/calls.log")" = "1" \
  -a "$(tail -1 "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The race screen" \
  -a "$(state '(.stages[] | select(.id == "PR")) | .status')" = "completed"

# A mark-viewed that fails inside publish, as when GitHub is slow to show the push, leaves the PR published and the
# review material written, and names the command to run once GitHub shows it
reset "$TMP/race-screen-01.md"
to_s8 "[]" "[]" --no-ui
touch "$TMP/fake/behind"
output="$(TICKET="[[race-screen-01]]" DEV_FLOW_POLL_INTERVAL=0 publish --title "Publish the review package" \
  --body "$TMP/template.md")"
status=$?
rm "$TMP/fake/behind"
expect "A mark-viewed that fails leaves the PR published and the review material written, naming the command to run" \
  test "$status" -eq 1 -a "$(state '.pr.number')" = "151" -a -f "$REPO/.dev/review/151/ticket.md" \
  -a -n "$(grep -F "./Scripts/mark-viewed.sh 151" <<< "$output")" -a -z "$(grep -F "Push first" <<< "$output")"

# The report credits the reviewer that ran the review, even after the developer switches the session's family
reset
to_s8 "[]" "[]" --no-ui
env -u CLAUDECODE CODEX_THREAD_ID=thread-test PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" switch --model gpt-6.1-sol \
  --effort high --reason "The developer moved the task to Codex" > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A switch after the review keeps its reviewer in the report" test "$status" -eq 0 \
  -a "$(state '.reviewer.model')" = "claude-opus-5-5"
expect "The report names the reviewer that ran" has "by gpt-6.1-sol at high, review 1 run 1" "$TMP/fake/body.md"

# The PR stage completes only by publishing
reset
output="$(task stage PR completed)"
status=$?
expect "The PR stage completes only by publishing" test "$status" -eq 1 -a -n "$(grep -F "publish.sh" <<< "$output")"

# refused <name> [publish's arguments]...: publish refuses, says why, and pushes and opens nothing
refused() {
  local name="$1" says="$2"
  shift 2
  rm -f "$TMP/calls.log"
  PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)"
  output="$(publish "$@")"
  status=$?
  expect "$name" test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F -- "$says" <<< "$output")" \
    -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)" = "$PUSHED"
}

# The title is a plain sentence: no type prefix, no trailing period, the PR's own on an update without one
reset
to_s8 "[]" "[]" --no-ui
refused "A title with a type prefix is refused" "type prefix" --title "feat: Publish the review package" --body "$TMP/template.md"
refused "A title with a trailing period is refused" "ends with a period" --title "Publish the review package." --body "$TMP/template.md"
echo 151 > "$TMP/fake/open-pr"
echo "fix: Publish the review package." > "$TMP/fake/title"
refused "An adopted PR's own title is checked, for both its problems" "ends with a period" --body "$TMP/template.md"
expect "Both are named at once" has "type prefix" <(echo "$output")
rm "$TMP/fake/open-pr" "$TMP/fake/title"

# The body follows the template, with nothing left of its comments, no artifact and no mention of an agent
body "$TMP/bad.md" "The developer reviews a finished candidate."
grep -v "^## How to verify" "$TMP/bad.md" > "$TMP/missing.md"
refused "A body missing a heading of the template is refused, naming it" "misses the PR template's ## How to verify" \
  --title "Publish the review package" --body "$TMP/missing.md"
body "$TMP/empty.md" ""
grep -v "^The suites.$" "$TMP/empty.md" > "$TMP/empty-verify.md"
refused "A body that leaves sections of the template empty is refused, naming them" \
  "leaves the PR template's ## Why, ## How to verify empty: fill in each as the template's comment asks" \
  --title "Publish the review package" --body "$TMP/empty-verify.md"
# One of the template's own comments, as the template has it, with a comment of the author's that isn't one
{ echo '<!-- A note of the author'"'"'s -->'; grep -m 1 -F '<!--' "$SCRIPTS/../Templates/pull_request_template.md"; } >> "$TMP/bad.md"
refused "A body keeping a comment of the template is refused" "keeps a comment of the PR template" --title "Publish the review package" --body "$TMP/bad.md"
body "$TMP/bad.md" "The developer shows it in https://claude.ai/code/artifact/abc to @Codex."
refused "A body linking an Artifact is refused" "links an Artifact" --title "Publish the review package" --body "$TMP/bad.md"
expect "And one mentioning an agent, in any case" has "mentions @codex" <(echo "$output")
SCHEMA="Yes: the splits" body "$TMP/bad.md" "The developer reviews a finished candidate."
refused "A schema change the classification doesn't have is refused" "Schema change says Yes" \
  --title "Publish the review package" --body "$TMP/bad.md"
FLAGS="Gates the splits behind \`raceSplits\`" body "$TMP/bad.md" "The developer reviews a finished candidate."
refused "A flag named while the diff neither changes nor reads one is refused" "Flags names a flag" \
  --title "Publish the review package" --body "$TMP/bad.md"
body "$TMP/bad.md" "The developer reviews a finished candidate."
sed -E 's|^[0-9]+ / ([0-9]+) added|999 / \1 added|' "$TMP/bad.md" > "$TMP/oversized.md"
refused "A Size other than pr-size's count is refused, naming the count" "Size says 999, but pr-size counts $(size | cut -d' ' -f1)" \
  --title "Publish the review package" --body "$TMP/oversized.md"

# An update that keeps the PR's body after the count changed says the new Size
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
task stage S9 active > /dev/null
# An update whose body is refused during the developer's review changes nothing in the task: their review stays
# active, with no return to the PR stage
body "$TMP/bad.md" "The developer reviews a finished candidate."
# One of the template's own comments, as the template has it, with a comment of the author's that isn't one
{ echo '<!-- A note of the author'"'"'s -->'; grep -m 1 -F '<!--' "$SCRIPTS/../Templates/pull_request_template.md"; } >> "$TMP/bad.md"
refused "An update whose body is refused during the developer's review is refused" "keeps a comment of the PR template" \
  --body "$TMP/bad.md"
expect "and changes nothing in the task" \
  test "$(state '[.stages[] | select(.id == "PR" or .id == "S9") | .status] | join(" ")')" = "completed active" \
  -a "$(state '.stages[] | select(.id == "S9") | .history | length')" = "0"
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish)"
expect "An update keeping a body whose Size is stale writes pr-size's count in it, and goes on" test $? -eq 0 \
  -a "$(grep -c "^pr edit 151" "$TMP/calls.log")" = "1" -a -n "$(grep -F "$(size) added lines" "$TMP/fake/body.md")"

# The report quotes the review's words, neutralized, so they can't break the body's rules
reset
to_s7 --no-ui
jq -nc '{id: "", severity: "Low", location: "RaceScreen.swift:1", evidence: "Ask @Claude, as <!-- this --> says.",
  expected: "None", remedy: "Leave it.", route: "implementation", inScope: true}' > "$TMP/quoted.json"
review "[$(cat "$TMP/quoted.json")]"
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A report quoting a mention and a comment is published" test "$status" -eq 0 \
  -a -n "$(grep -F "Ask Claude, as &lt;!-- this --> says." "$TMP/fake/body.md")"
expect "With neither left in the body" test -z "$(grep -iF "@claude" "$TMP/fake/body.md")" \
  -a "$(grep -c "<!--" "$TMP/fake/body.md")" = "2"

# publish's ticket is the one the task started with, and it takes no other
reset
to_s8 "[]" "[]" --no-ui
printf -- '---\nstatus: ready-for-agent\n---\n\n# Race splits\n' > "$TMP/race-splits-01.md"
jq --arg ticket "$TMP/race-splits-01.md" '.ticket = $ticket' "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
refused "A Ticket that doesn't name the task's note is refused" "doesn't name the task's ticket note, race-splits-01" \
  --title "Publish the review package" --body "$TMP/template.md"
refused "publish takes no --ticket" "Unknown option: --ticket" \
  --title "Publish the review package" --body "$TMP/template.md" --ticket "$TMP/race-splits-01.md"
output="$(TICKET="[[race-splits-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The task's ticket is the one copied for the reviewer" test "$status" -eq 0 \
  -a "$(cat "$REPO/.dev/review/151/ticket.md" 2> /dev/null)" = "$(cat "$TMP/race-splits-01.md")"
reset
to_s8 "[]" "[]" --no-ui
TICKET="[[race-splits-01]]" refused "A task with no ticket names none" "write None" --title "Publish the review package" \
  --body "$TMP/template.md"

# publish compares the ticket's note as flow.sh does: a change since the task took it stops it before the push, and
# a note gone from its path is warned of before the push, which publishes with no copy of the note for the reviewer
printf -- '---\nstatus: ready-for-agent\nestimate: 200\n---\n\n# Race splits\n\n- [ ] The splits\n' > "$TMP/race-splits-01.md"
reset "$TMP/race-splits-01.md"
to_s8 "[]" "[]" --no-ui
{ cat "$TMP/race-splits-01.md" && echo "- [ ] The gap too"; } > "$TMP/race-splits-01-edited.md"
echo "cp '$TMP/race-splits-01-edited.md' '$TMP/race-splits-01.md'" > "$TMP/fake/during"
TICKET="[[race-splits-01]]" refused "A note edited while publish prepares the PR, as during its gh calls, stops it before the push" \
  "The ticket's note changed since the task recorded it: $TMP/race-splits-01.md" \
  --title "Publish the review package" --body "$TMP/template.md"
rm "$TMP/fake/during"
TICKET="[[race-splits-01]]" refused "A ticket's note changed since the task took it stops publish before the push" \
  "The ticket's note changed since the task recorded it: $TMP/race-splits-01.md" \
  --title "Publish the review package" --body "$TMP/template.md"
mv "$TMP/race-splits-01.md" "$TMP/race-splits-01-moved.md"
output="$(TICKET="[[race-splits-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A note gone from its path is warned of before the push, naming task.sh ticket --path, with no copy for the reviewer" \
  test "$status" -eq 0 -a ! -e "$REPO/.dev/review/151/ticket.md" \
  -a "$(grep -nF "The ticket's note isn't at $TMP/race-splits-01.md any more" <<< "$output" | cut -d: -f1)" \
    -lt "$(grep -nF "Pushing candidate" <<< "$output" | cut -d: -f1)" \
  -a -n "$(grep -F "pointed at with task.sh ticket --path <note> --reason <why>" <<< "$output")"

# The captures' page is the flow's, so no agent gives its own
reset
to_s8 "[]"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
refused "An agent's own page is refused" "Unknown option: --artifact" --title "Publish the review package" \
  --body "$TMP/template.md" --screenshot "$CAPTURE" --artifact "$TMP"

# Flags names a DevelopmentFlag case the diff adds or removes
reset
BEFORE="$(git -C "$REPO" rev-parse HEAD)"
mkdir -p "$REPO/FeatureFlagKit/Sources/FeatureFlagKit"
printf 'public enum DevelopmentFlag: String, CaseIterable {\n  case raceSplits\n}\n' \
  > "$REPO/FeatureFlagKit/Sources/FeatureFlagKit/DevelopmentFlag.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Flag the splits"
to_s8 "[]" "[]" --no-ui
refused "Flags saying None while the diff adds a DevelopmentFlag case is refused" "Flags says None" \
  --title "Publish the review package" --body "$TMP/template.md"
output="$(FLAGS="Adds \`raceSplits\`, on in developer tools" publish --title "Publish the review package" --body "$TMP/template.md")"
expect "Flags naming it is published" test $? -eq 0
git -C "$REPO" reset --quiet --hard "$BEFORE"

# A size past the limit passes only on the developer's approval, which a size check they run records once on the
# task with its count: the agent's publish and its push's pre-push hook pass up to it, and a count past it doesn't
reset
BEFORE="$(git -C "$REPO" rev-parse HEAD)"
for i in $(seq 1 600); do echo "let split$i = $i"; done > "$REPO/Splits.swift"
to_s8 "[]" "[]" --no-ui
refused "A candidate past the limit isn't published without the developer's approval" \
  './Scripts/approved.sh --reason "<their words>" -- PR_SIZE_OVERRIDE="<their words>" ./Scripts/pr-size.sh' \
  --title "Publish the review package" --body "$TMP/template.md"
expect "and nothing changes in the task" test "$(state '(.stages[] | select(.id == "PR")) | .status')" = "pending" \
  -a "$(state '.sizeApprovals // [] | length')" = "0"
output="$(cd "$REPO" && env PR_SIZE_OVERRIDE="One PR, by the developer's choice" ./Scripts/pr-size.sh --up-to "$(size | cut -d' ' -f1)" 2>&1)"
status=$?
APPROVED="$(state '.sizeApprovals[-1].count')"
expect "The developer's run with PR_SIZE_OVERRIDE records the approval" test "$status" -eq 0 \
  -a "$APPROVED" = "$(size | cut -d' ' -f1)" -a "$APPROVED" -gt 500 \
  -a "$(state '.sizeApprovals[-1] | "\(.limit) \(.reason) \(.commit)"')" = "500 One PR, by the developer's choice $(git -C "$REPO" rev-parse HEAD)"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "Later size checks pass up to that count" test "$status" -eq 0 \
  -a -n "$(grep -F "within the $APPROVED lines the developer approved: One PR, by the developer's choice" <<< "$output")"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The agent's publish passes the size and its push the pre-push hook, and the report and the checklist show the approval" \
  test "$status" -eq 0 -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a -n "$(grep -F "counted lines, past the 500-line limit, which the developer approved up to $APPROVED lines on" "$TMP/fake/body.md")" \
  -a -n "$(task status | grep -F "Size: past the 500-line limit, approved by the developer up to $APPROVED counted lines")"
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
refused "A count past the approval needs the developer's approval again" "past the $APPROVED lines the developer approved"

# The size rules are the config's the task started with, as every gate's: a branch's own raise of its limit, or a
# rule that leaves its sources out, passes no size check of its task, and mark-viewed ticks none of them
reset
for i in $(seq 1 600); do echo "let split$i = $i"; done > "$REPO/Splits.swift"
cp "$REPO/.dev/config.json" "$TMP/config.saved"
jq '.size.limit = 2000 | .size.uncounted = ["Splits.swift"]' "$TMP/config.saved" > "$REPO/.dev/config.json"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "A branch's own raise of its size limit doesn't pass its task's size check" test "$status" -eq 1 \
  -a -n "$(grep -F "over the 500-line limit" <<< "$output")"
# The checkout's rules leave Splits.swift out, so they count fewer lines than the task's
by_checkout="$(sed -n "s/.*The checkout's .dev\/config.json has others, which apply from its next task on: by them, \([0-9]*\) \/ 300 .*/\1/p" <<< "$output")"
expect "and says so, with the fewer lines the checkout's own rules count" \
  test -n "$(grep -F "Counted by the size rules this task started with." <<< "$output")" -a -n "$by_checkout" \
  -a "${by_checkout:-600}" -lt 600
for broken in malformed missing; do
  if [ "$broken" = malformed ]; then echo "{" > "$REPO/.dev/config.json"; else rm "$REPO/.dev/config.json"; fi
  output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
  status=$?
  expect "A checkout config that's $broken shows no count of its own, and the task's still decides" \
    test "$status" -eq 1 -a -n "$(grep -F "over the 500-line limit" <<< "$output")" \
    -a -n "$(grep -F "The checkout's .dev/config.json can't be read" <<< "$output")" \
    -a -z "$(grep -F "by them," <<< "$output")"
done
jq '.size.limit = 2000 | .size.uncounted = ["Splits.swift"]' "$TMP/config.saved" > "$REPO/.dev/config.json"
cp "$REPO/.dev/tasks/chore-race-screen.json" "$TMP/state.saved"
echo "{" > "$REPO/.dev/tasks/chore-race-screen.json"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "A task whose state can't be read refuses the size check, rather than count by the branch's rules" \
  test "$status" -eq 1 -a -z "$(grep -F "PR size:" <<< "$output")"
cp "$TMP/state.saved" "$REPO/.dev/tasks/chore-race-screen.json"
cp "$TMP/config.saved" "$REPO/.dev/config.json"

# An approval a check records, as an app's check.sh runs pr-size.sh under task.sh check or flow.sh, outlives the
# check's own record
reset
echo "./Scripts/pr-size.sh --up-to 700" > "$TMP/checks/check"
commit "// change $RANDOM"
task stage S4 completed --no-tests --reason "A stand-in's change, with no behavior to test" > /dev/null
task stage S5 active > /dev/null
output="$(env PR_SIZE_OVERRIDE="One PR, by the developer's choice" "$REPO/Scripts/task.sh" check 2>&1)"
status=$?
echo "true" > "$TMP/checks/check"
expect "An approval a check records under task.sh check survives the check's own record" test "$status" -eq 0 \
  -a "$(state '.sizeApprovals // [] | length')" = "1" \
  -a "$(state '[.checks[] | select(.name == "check") | .status] | last')" = "passed"
git -C "$REPO" reset --quiet --hard "$BEFORE"

# In a clone with another remote beside origin, as a fork's has its upstream, gh would take that remote's
# repository, so every gh call is told origin's. The stand-in's origin takes an ssh URL whose host, summit, is an
# alias of github.com in the config of a stand-in ssh, which serves it from the bare repository. Until then, with
# only origin, no call was told a repository
expect "A clone with only origin leaves gh to find its repository" test -z "$(grep -v "^none " "$TMP/repos.log")"
mkdir -p "$TMP/github/example" && ln -s "$TMP/origin.git" "$TMP/github/example/summit-ios.git"
printf '#!/bin/bash\n[ "$1" = "-G" ] && { echo "hostname github.com"; exit; }\ncommand="${@: -1}"\ncd "%s" && eval "git ${command#git-}"\n' "$TMP/github" > "$TMP/bin/ssh"
chmod +x "$TMP/bin/ssh"
git -C "$REPO" config core.sshCommand "$TMP/bin/ssh"
reset
to_s8 "[]" "[]" --no-ui
git -C "$REPO" remote set-url origin git@summit:example/summit-ios.git
git -C "$REPO" remote add upstream git@github.com:example/upstream-ios.git
rm "$TMP/repos.log"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "With an upstream remote, the PR opens in origin's repository, where the branch was pushed" test "$status" -eq 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/race-screen)" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a "$(grep -c "^github.com/example/summit-ios pr create$" "$TMP/repos.log")" = "1" \
  -a -z "$(grep -v "^github.com/example/summit-ios " "$TMP/repos.log")"
output="$(publish)"
status=$?
expect "And a second run updates that PR there, as its files are ticked there" test "$status" -eq 0 \
  -a "$(grep -c "^github.com/example/summit-ios pr edit$" "$TMP/repos.log")" = "1" \
  -a "$(grep -c "^github.com/example/summit-ios api graphql$" "$TMP/repos.log")" = "2" \
  -a -z "$(grep -v "^github.com/example/summit-ios " "$TMP/repos.log")"
git -C "$REPO" remote remove upstream
git -C "$REPO" remote set-url origin "$TMP/origin.git"

# A gh that publishes nothing is refused with gh's own words as the cause
reset
to_s8 "[]" "[]" --no-ui
touch "$TMP/fake/create-fails"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A gh that opens no PR is refused, with gh's own error as the cause" test "$status" -eq 1 \
  -a -n "$(grep -F "gh didn't publish the candidate: pull request create failed: Head ref must be a branch" <<< "$output")" \
  -a "$(state '(.stages[] | select(.id == "PR")) | .status')" != "completed"

# The PR options, from the config a task starts with (Docs/options.md): every case above runs without
# them. A PR as a team that doesn't use the flow sees it: a draft, in the team's title format, with
# no viewed ticks, no report, and no attribution
cp "$REPO/.dev/config.json" "$TMP/config.plain"
jq '.pr = {draft: true, title: "^(feat|fix)\\([a-z-]+\\): .+ \\([A-Z]+-[0-9]+\\)$", viewed: false, report: "local",
  attribution: ["co-authored-by:", "generated with"]}' "$TMP/config.plain" > "$REPO/.dev/config.json"
OPTIONS="$(git -C "$REPO" rev-parse HEAD)"
TITLE="feat(race): Show the splits (ABC-12)"
reset
to_s8 "[$(finding Low)]"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "With pr.title, a title outside the project's format is refused before anything is pushed" test "$status" -eq 1 \
  -a ! -e "$TMP/calls.log" -a -n "$(grep -F "The title doesn't match the project's pr.title, ^(feat|fix)" <<< "$output")"
output="$(publish --title "$TITLE" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "and one in the format passes, type prefix and all" test "$status" -eq 0 \
  -a "$(grep -c "^pr create --base main --head chore/race-screen --title $TITLE" "$TMP/calls.log")" = "1"
expect "With pr.draft, the PR opens as a draft" test "$(grep -c "^pr create .* --draft" "$TMP/calls.log")" = "1"
expect "With pr.viewed false, no file is ticked as viewed" test ! -e "$TMP/viewed.log"
expect "With a local report, the body carries no report and neither of its markers" \
  test -z "$(grep -F -e "local-review" -e "## Local review" -e "Independent review" -e "Local checks" "$TMP/fake/body.md")"
expect "The screenshots go under a heading of publish's own" has "## Screenshots" "$TMP/fake/body.md" \
  && has "![The race screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "A finding left open is a follow-up in plain words" has "## Follow-ups" "$TMP/fake/body.md" \
  && has "- \`RaceScreen.swift:1\`: The splits re-sort on every render. Sort them on load." "$TMP/fake/body.md"
expect "which names no finding number, severity, reviewer or model" \
  test -z "$(grep -E "F1|Low|gpt-|claude-|Deferred" "$TMP/fake/body.md")"
REPORT="$REPO/.dev/review/151/report.md"
expect "The full report is kept for the developer's review, without image lines" has "## Local review" "$REPORT" \
  && has "- F1 Low, code, \`RaceScreen.swift:1\`: The splits re-sort on every render. Deferred: Sort them on load." "$REPORT" \
  && has "**Independent review** by" "$REPORT" && test -z "$(grep '^!\[' "$REPORT")"
expect "The publication is complete" \
  test "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "true completed"
# An update checks the PR's own title against the format, as GitHub has it
output="$(publish --body "$TMP/rewritten.md")"
status=$?
expect "An update of a PR whose own title is outside the format is refused" test "$status" -eq 1 \
  -a -n "$(grep -F "The title doesn't match the project's pr.title" <<< "$output")"
echo "$TITLE" > "$TMP/fake/title"
# An update keeps the screenshots the PR shows, read from publish's heading, and writes its sections once
output="$(publish --body "$TMP/rewritten.md")"
status=$?
expect "An update without --screenshot keeps the screenshots under publish's heading" test "$status" -eq 0 \
  -a "$(wc -l < "$TMP/attached.log" | tr -d ' ')" = "1" -a -n "$(grep -F "keeps the screenshots it shows of candidate 1" <<< "$output")" \
  && has "![The race screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md" \
  && has "The body, rewritten." "$TMP/fake/body.md"
output="$(publish)"
status=$?
expect "An update that keeps the PR's body writes publish's sections once, not again under the old ones" \
  test "$status" -eq 0 -a "$(grep -c '^## Screenshots$' "$TMP/fake/body.md")" = "1" \
  -a "$(grep -c '^## Follow-ups$' "$TMP/fake/body.md")" = "1" -a "$(grep -c '^!\[' "$TMP/fake/body.md")" = "1" \
  -a "$(grep -c '^- `RaceScreen.swift:1`' "$TMP/fake/body.md")" = "1"
# A report file that can't be written leaves the publication incomplete, with the PR recorded, as a failed upload does
rm "$REPORT" && mkdir "$REPORT"
output="$(publish)"
status=$?
expect "An update whose report can't be written says so, and its publication stays incomplete" test "$status" -eq 1 \
  -a -n "$(grep -F "PR #151 is published, but its report couldn't be written to $REPORT" <<< "$output")" \
  -a "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "false active"
rmdir "$REPORT"
output="$(publish --screenshot "$CAPTURE")"
status=$?
expect "The next run, with its screenshots as after a failed upload, writes the report and completes it" test "$status" -eq 0 \
  -a "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "true completed" \
  && has "## Local review" "$REPORT"
reset
to_s8 "[]" "[]" --no-ui
mkdir -p "$REPORT"
output="$(publish --title "$TITLE" --body "$TMP/template.md")"
status=$?
expect "A first publication whose report can't be written still records its PR, incomplete" test "$status" -eq 1 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(state '.pr.number')" = "151" \
  -a "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "false active"
expect "With no finding left open and no screenshot, the body gets no section of publish's" \
  test -z "$(grep -E '^## (Screenshots|Follow-ups)$' "$TMP/fake/body.md")"
rmdir "$REPORT"
echo "$TITLE" > "$TMP/fake/title"
output="$(publish)"
status=$?
expect "and the next run updates that PR rather than opening another, and completes it" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(grep -c "^pr edit 151" "$TMP/calls.log")" = "1" \
  -a "$(state '.publications | last | .complete')" = "true" && has "## Local review" "$REPORT"
# With pr.draft, only the developer marks the PR ready: an update leaves it as it is, a return marks it a draft, as
# without the option, and the update that follows leaves it one
expect "With pr.draft, an update marks nothing ready" test -z "$(grep "^pr ready" "$TMP/calls.log")"
task stage S9 active > /dev/null
output="$(task back S4 --reason "The developer's PR review found a gap")"
status=$?
expect "a return still marks the PR a draft" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready 151 --undo$" "$TMP/calls.log")" = "1"
to_s8 "[]" "[]" --no-ui
# A design finding left open is a follow-up too, as a code finding is, and one the developer decided isn't
jq '.designFindings = [
  {id: "F8", severity: "Low", part: "design", location: "design.md:9", status: "open",
    evidence: "The cache has no size limit.", remedy: "Cap it."},
  {id: "F9", severity: "Medium", part: "design", location: "design.md:3", status: "open",
    evidence: "It shares one cache across races.", remedy: "Split it.",
    decision: {kind: "accept", reason: "The developer accepts the shared cache"}}]' \
  "$REPO/.dev/tasks/chore-race-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-race-screen.json"
output="$(publish)"
status=$?
expect "and the update that follows leaves it a draft, for the developer to mark ready" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready" "$TMP/calls.log")" = "1" -a "$(state '.publications | last | .complete')" = "true"
expect "With a local report, a design finding left open is a follow-up" \
  has "- \`design.md:9\`: The cache has no size limit. Cap it." "$TMP/fake/body.md"
expect "and one the developer decided isn't" test -z "$(grep -F "design.md:3" "$TMP/fake/body.md")"
# pr.attribution: a pattern that matches a commit's message or the body refuses the publication, naming what matched
reset
echo "// attributed" >> "$REPO/RaceScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change" \
  -m "Co-Authored-By: An Agent <agent@example.com>"
ATTRIBUTED="$(git -C "$REPO" rev-parse --short=7 HEAD)"
to_s8 "[]" "[]" --no-ui
PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)"
output="$(publish --title "$TITLE" --body "$TMP/template.md")"
status=$?
expect "A commit whose message matches an attribution pattern is neither pushed nor published, naming it" \
  test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)" = "$PUSHED" \
  -a -n "$(grep -F "Commit $ATTRIBUTED's message matches the attribution pattern \"co-authored-by:\": \"Co-Authored-By:\"" <<< "$output")"
git -C "$REPO" reset --quiet --hard "$OPTIONS"
reset
to_s8 "[]" "[]" --no-ui
body "$TMP/attributed.md" "The developer reviews a finished candidate."
printf '\n🤖 Generated with a tool\n' >> "$TMP/attributed.md"
output="$(publish --title "$TITLE" --body "$TMP/attributed.md")"
status=$?
expect "A body that matches an attribution pattern is refused too" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "The body matches the attribution pattern \"generated with\": \"Generated with\"" <<< "$output")"
# size.command: the count publish checks the body's Size against, and the limit it refuses past
jq '.size.command = "echo 7"' "$TMP/config.plain" > "$REPO/.dev/config.json"
reset
to_s8 "[]" "[]" --no-ui
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "With size.command, the body's Size is the command's count" test "$status" -eq 0 \
  -a -n "$(grep -F "PR size: 7 / 300 lines counted by size.command" <<< "$output")" && has "7 / 300" "$TMP/fake/body.md"
jq '.size.command = "echo 501"' "$TMP/config.plain" > "$REPO/.dev/config.json"
reset
to_s8 "[]" "[]" --no-ui
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "and a count of its past the limit is neither pushed nor published" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "PR size: 501 / 300 lines counted by size.command, over the 500-line limit" <<< "$output")"
cp "$TMP/config.plain" "$REPO/.dev/config.json"
git -C "$REPO" reset --quiet --hard "$OPTIONS"

# A branch that conflicts with origin/main, as publish fetches it, is neither pushed nor published
reset
to_s8 "[]" "[]" --no-ui
git -C "$REPO" checkout --quiet -b on-main origin/main
echo "struct RaceScreen { let title = \"Main's\" }" > "$REPO/RaceScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Main's race screen"
git -C "$REPO" push --quiet --no-verify origin HEAD:main
git -C "$REPO" checkout --quiet chore/race-screen
PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A branch that conflicts with origin/main is neither pushed nor published" test "$status" -eq 1 \
  -a -n "$(grep -F "This branch conflicts with origin/main in RaceScreen.swift" <<< "$output")" \
  -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/race-screen || echo none)" = "$PUSHED" \
  -a "$(state '(.stages[] | select(.id == "PR")) | .status')" = "pending"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All publish.sh tests passed"
