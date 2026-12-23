#!/bin/bash
# Regression tests for publish.sh: when a candidate may be published, opening its PR or updating the saved
# one, the report and screenshots it carries, and what it refuses
#
# Usage: ./Scripts/tests/test-publish.sh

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
# codex is the reviewer review.sh runs, answering as codex does: its thread on stdout, and $TMP/answer.json in its -o
# file
mkdir -p "$TMP/agents"
cat > "$TMP/agents/codex" <<EOF
#!/bin/bash
# The one word a start asks the reviewer for, which is no review
if [[ " \$* " == *" Answer with the one word OK. "* ]]; then
  while [ "\$#" -gt 0 ]; do [ "\$1" != "-o" ] || echo '{"answer": "OK"}' > "\$2"; shift; done
  exit 0
fi
if [[ " \$* " == *" mcp list "* ]]; then echo '[]'; exit 0; fi
while [ "\$#" -gt 0 ]; do [ "\$1" = "-o" ] && answer_file="\$2"; shift; done
echo '{"type":"thread.started","thread_id":"thread-7"}'
cat "$TMP/answer.json" > "\$answer_file"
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

# A stand-in for a ticket's worktree, linked to its main checkout as wt.sh new makes one, with its own copy of the
# scripts and the configuration, since the tool runs every script from the root of its own checkout, and a bare
# repository as its origin. The git hooks run the main checkout's tool
MAIN="$TMP/main"
git init --quiet -b main "$MAIN"
MAIN="$(cd "$MAIN" && pwd -P)" || exit 1
mkdir -p "$MAIN/Scripts" && cp "$SCRIPTS/dev" "$MAIN/Scripts/"
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
git init --quiet --bare "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin HEAD:main
git -C "$MAIN" fetch --quiet origin main
git -C "$MAIN" worktree add --quiet -b chore/hike-screen "$TMP/worktree" origin/main || exit 1
REPO="$(cd "$TMP/worktree" && pwd -P)" || exit 1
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
# body and whether each attachment is there for it to upload. $TMP/fake holds its switches: no-attach for a gh too
# old to attach images, attach-fails for an upload that fails, create-fails for a gh that publishes nothing,
# open-pr, the number of the branch's open PR, or open-prs, the branch's open PRs as gh lists them in JSON, which the
# call's --jq filters, and title, the PR's title.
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
  "pr list"*)
    # What a case does while publish prepares the PR, such as an edit of the ticket's note
    [ ! -s "$TMP/fake/during" ] || bash "$TMP/fake/during"
    prs="\$(cat "$TMP/fake/open-prs" 2> /dev/null || echo "[]")"
    [ ! -e "$TMP/fake/open-pr" ] || prs="[{\"number\": \$(cat "$TMP/fake/open-pr"), \"isCrossRepository\": false}]"
    while [ "\$#" -gt 1 ] && [ "\$1" != "--jq" ]; do shift; done
    jq -r "\$2" <<< "\$prs"
    ;;
  # state-fails is a lookup that fails after it printed a state
  "pr view"*"--json state"*) cat "$TMP/fake/pr-state" 2> /dev/null || echo OPEN; [ ! -e "$TMP/fake/state-fails" ] ;;
  "pr view"*) cat "$TMP/fake/body.md" ;;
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
printf '# Ticket\n\nThe hike screen shows the splits.\n' > "$TMP/ticket.md"
printf -- '---\nstatus: ready-for-agent\nestimate: 200\n---\n\n# Hike screen\n' > "$TMP/hike-screen-01.md"

# task <args...>: the stand-in's task.sh, with the stand-in gh, which a return asks to mark the PR a draft
task() {
  env PATH="$TMP/bin:$PATH" "$REPO/Scripts/task.sh" "$@" 2>&1
}

# size: pr-size's count of the worktree, as a body's Size gives it
size() {
  (cd "$REPO" && ./Scripts/pr-size.sh 2>&1) | grep -oE '[0-9]+ / [0-9]+' | head -n 1
}

# body <file> <why>: the PR template filled in, with the count as it is now. TICKET, FLAGS and SCHEMA give their
# sections.
body() {
  printf '## Ticket\n\n%s\n\n## Why\n\n%s\n\n## What changed\n\nThe hike screen shows the splits.\n\n## Flags\n\n%s\n\n## Schema change\n\n%s\n\n## Size\n\n%s added lines\n\n## How to verify\n\nThe suites.\n' \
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
  jq -r "$1" "$REPO/.dev/tasks/chore-hike-screen.json"
}

# commit <line>: commits a change on the ticket's branch
commit() {
  echo "$1" >> "$REPO/HikeScreen.swift"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change"
}

# finding <severity> [id]: one finding of a code review's answer, new unless it has an id
finding() {
  jq -nc --arg severity "$1" --arg id "${2:-}" '{id: $id, severity: $severity, location: "HikeScreen.swift:1",
    evidence: "The splits re-sort on every render", expected: "They sort once", remedy: "Sort them on load.",
    route: "implementation"}'
}

# review <code findings> [earlier] [questions]: a code review of the last candidate through review.sh, whose stand-in
# reviewer answers this: the task's first review, or a recheck that resumes it
review() {
  echo "{\"summary\": \"The candidate\", \"code\": {\"summary\": \"The splits are sound.\", \"findings\": $1},
    \"ui\": {\"summary\": \"The hike screen reads well.\", \"findings\": []}, \"earlier\": ${2:-[]},
    \"questions\": ${3:-[]}}" > "$TMP/answer.json"
  local review=(code)
  [ "$(state '.reviews // [] | length')" = "0" ] || review=(resume 1)
  (cd "$REPO" && env -u CODEX_THREAD_ID CLAUDECODE=1 ./Scripts/review.sh "${review[@]}" --context "$TMP/ticket.md" \
    --coverage full --reason "The suite rechecks the whole candidate") > /dev/null 2>&1
}

# to_s7 [--no-ui|--before-captures]: the next change committed, checked, and recorded as a candidate, with S7
# active. A UI candidate gets a capture of its commit, recorded on it at S7, so its first review judges both, or with
# --before-captures none yet, for its code's review on the diff before them (captures)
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
    task candidate > /dev/null
  fi
  task stage S7 active > /dev/null
  [ "${1:-}" = "--no-ui" ] || [ "${1:-}" = "--before-captures" ] || captures
}

# captures: a capture of the last candidate's commit, kept and recorded on it at S7
captures() {
  (cd "$REPO" && ./Scripts/evidence.sh add simulator "$TMP/after.png" --caption "The hike screen [after], in dark mode") > /dev/null
  task captures > /dev/null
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
# Claude Code, on the branch as wt new left it, at origin/main's head, with the branch's work back on it afterwards
reset() {
  local branch work start=("$REPO/Scripts/flow.sh" start --model claude-opus-5-5 --effort high)
  rm -rf "$REPO/.dev/tasks" "$REPO/.dev/review" "$TMP/fake/"* "$TMP/calls.log" "$TMP/attached.log"
  branch="$(git -C "$REPO" branch --show-current)"
  work="$(git -C "$REPO" rev-parse HEAD)"
  git -C "$REPO" checkout --quiet -B "$branch" origin/main
  if [ -n "${1:-}" ]; then
    start+=(--ticket "$1")
  else
    start+=(--no-ticket --context "$TMP/ticket.md")
  fi
  env -u CLAUDE_EFFORT CLAUDECODE=1 "${start[@]}" > /dev/null 2>&1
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

# The stand-in's pre-push hook refuses a push publish didn't make of a branch whose task is started, so publish's
# pushes below pass it with its marker
reset
output="$(git -C "$REPO" push --quiet origin HEAD 2>&1)"
status=$?
expect "A branch push publish didn't make is refused" test "$status" -ne 0 \
  -a -n "$(grep -F "A branch push goes through ./Scripts/publish.sh" <<< "$output")"

# Before S8 passes, nothing is pushed or opened
to_s7 --no-ui
review "[]"
task stage S7 completed > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A candidate S8 hasn't passed isn't published" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Complete S8 first" <<< "$output")" -a -z "$(git -C "$TMP/origin.git" branch --list chore/hike-screen)"
expect "and the stage's refusal comes before the size's line, which counts the last candidate" \
  test -z "$(grep -F "PR size" <<< "$output")"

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
jq '.reviews[0].reviewer.reason = "Only Claude is set up here"' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report names a reviewer of the session's own family, with the config's reason" test "$status" -eq 0 \
  -a -n "$(grep -F "**Same-family reviewer**, as the config allows: Only Claude is set up here." "$TMP/fake/body.md")"

# The report lists the reasons that passed the candidate's gates, as the run's record words them, and the design
# review's findings after the code's, which block nothing, with the version the review read and the revision since,
# and what became of each
reset
to_s8 "[]" "[]" --no-ui
jq '.designFindings = [{id: "F9", severity: "Medium", part: "design", location: "design.md:3", status: "open",
  evidence: "It shares one cache across hikes", remedy: "Split it",
  decision: {kind: "accept", reason: "The developer accepts the shared cache"}},
  {id: "F10", severity: "High", part: "design", location: "design.md:5", status: "fixed",
  evidence: "The cache is never emptied", remedy: "Empty it at the finish",
  decision: {kind: "reject", reason: "A hike ends the process"}, notes: [{status: "fixed", note: "No longer applicable"}]},
  {id: "F11", severity: "Medium", part: "design", location: "design.md:7", status: "fixed",
  evidence: "The cache has no size", remedy: "Cap it",
  decision: {kind: "accept", reason: "A hike has 60 splits at most"}, notes: [{status: "fixed", note: "Capped in v2"}]},
  {id: "F12", severity: "Medium", part: "design", location: "design.md:9", status: "open",
  evidence: "The cache is read off the main actor", remedy: "Isolate it"},
  {id: "F14", severity: "High", part: "design", location: "design.md:13", status: "open",
  evidence: "The cache has no owner", remedy: "Give it one",
  decision: {kind: "accept", reason: "The cache'"'"'s own ticket"}}]
  | .findings = [{id: "F15", severity: "High", part: "code", location: "Store.swift:2", status: "fixed", route: "design",
  evidence: "The splits re-sort", remedy: "Sort them once", notes: [{status: "fixed", note: "They sort on load"}]}]
  | .classification.unchanged = ["sync"]
  | .designs = [{version: 1, file: "/tmp/design.md", sha: "d1"}, {version: 2, file: "/tmp/design.md", sha: "d2"}]
  | (.stages[] | select(.id == "S3")).review = {id: 1, run: 1, design: 1, sha: "d1", outcome: "changes-required"}' \
  "$REPO/.dev/tasks/chore-hike-screen.json" \
  > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report lists the reasons that passed the candidate's gates, the classification's included" test "$status" -eq 0 \
  -a -n "$(grep -F "**Escapes**, the reasons the candidate's gates passed on:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- Classified with --logic-unchanged sync: A fix on an established pattern." "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- S4 completed with --no-tests for HikeScreen.swift: A stand-in's change, with no behavior to test." "$TMP/fake/body.md")"
expect "and the design review's findings after the code's, with what became of each" \
  test -n "$(grep -F "**Design findings**, which block nothing: review 1 read design v1, and the session revised it since as v2:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- F9 Medium, design, \`design.md:3\`: It shares one cache across hikes. Accepted by the developer: The developer accepts the shared cache." "$TMP/fake/body.md")" \
  -a "$(grep -n -F "**Findings**, after" "$TMP/fake/body.md" | cut -d: -f1)" -lt "$(grep -n -F "**Design findings**" "$TMP/fake/body.md" | cut -d: -f1)"
expect "A finding the developer decided keeps what they said when a later review answers it fixed, followed by its note" \
  test -n "$(grep -F -- "- F10 High, design, \`design.md:5\`: The cache is never emptied. Rejected by the developer: A hike ends the process. A later review answered it fixed: No longer applicable." "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- F11 Medium, design, \`design.md:7\`: The cache has no size. Accepted by the developer: A hike has 60 splits at most. A later review answered it fixed: Capped in v2." "$TMP/fake/body.md")"
expect "and only a Low finding is unfixed: any other left as found is open" \
  has "- F12 Medium, design, \`design.md:9\`: The cache is read off the main actor. Open: Isolate it" "$TMP/fake/body.md"
expect "A High finding the developer accepted, as right but not fixed here, gives what they said" \
  has "- F14 High, design, \`design.md:13\`: The cache has no owner. Accepted by the developer: The cache's own ticket." "$TMP/fake/body.md"
expect "and a code finding a review answered fixed gives its fix" \
  has "- F15 High, code, \`Store.swift:2\`: The splits re-sort. Fixed: They sort on load." "$TMP/fake/body.md"
expect "and a task with none of the developer's approvals, answers or granted rounds says nothing of them" \
  test -z "$(grep -F "**The developer's decisions**" "$TMP/fake/body.md")"

# What the developer decided besides the findings and the size is the session's account of what they said, which the
# report gives after the escapes, for their check at the merge: a design they approved, their answer to a review's
# questions, and a round of fixes they granted past those allowed. The approval is written as task.sh approve records
# one, a design task's
reset
to_s7 --no-ui
review "[$(finding High)]" "[]" '["Should the splits show in miles?"]'
task answer 1 --reason "Yes, in miles" > /dev/null
for round in first second; do
  task back S4 --reason "Sort the splits once, the $round fix" > /dev/null
  to_s7 --no-ui
  review "[$(finding High F1)]" '[{"id": "F1", "status": "remains", "note": "They still re-sort"}]'
done
task decide round --reason "One more round, for the sort" > /dev/null
task back S4 --reason "Sort the splits on load" > /dev/null
to_s8 "[]" '[{"id": "F1", "status": "fixed", "note": "They sort on load"}]' --no-ui
jq '.approvals = [{risk: "schema", design: 1, reason: "The developer approved the HikeGoal model in the chat",
  at: "2026-11-22T10:00:00Z"}]' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The report gives the developer's answer to a review's questions, with the review, its stage and what it asked" \
  test "$status" -eq 0 -a "$(state '.answers | length')" = "1" \
  -a -n "$(grep -F -- "- Review 1 asked the developer at S7: Should the splits show in miles? The developer answered on $(state '.answers[0].at' | cut -c 1-10): Yes, in miles." "$TMP/fake/body.md")"
expect "and a round of fixes they granted past those allowed, with what they said" test "$(state '.grants | length')" = "1" \
  -a -n "$(grep -F -- "- The developer granted a round of fixes past those allowed on $(state '.grants[0].at' | cut -c 1-10): One more round, for the sort." "$TMP/fake/body.md")"
expect "and a design they approved, with its version, its risk and what they approved" \
  has "- The developer approved design v1 for a SwiftData schema or migration change on 2026-11-22: The developer approved the HikeGoal model in the chat." "$TMP/fake/body.md"
expect "under a heading of their own, after the escapes and before the review" \
  test "$(grep -n -F "**Escapes**" "$TMP/fake/body.md" | cut -d: -f1)" \
  -lt "$(grep -n -F "**The developer's decisions**, in the session's account of what they said:" "$TMP/fake/body.md" | cut -d: -f1)" \
  -a "$(grep -n -F "**The developer's decisions**" "$TMP/fake/body.md" | cut -d: -f1)" \
  -lt "$(grep -n -F "**Independent review**" "$TMP/fake/body.md" | cut -d: -f1)"

# A candidate whose review the developer skipped passes S8 and is published, with the report saying so
reset
to_s7 --no-ui
task stage S7 skipped --reason "The developer skipped the review for this PR" > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
# A first publish on a name origin already has a branch of, as an earlier PR left it, which this worktree never
# fetched: refused, and neither the refusal nor the flow's stop names a pull, which would take those commits in
TRACKED="$(git -C "$REPO" rev-parse refs/remotes/origin/chore/hike-screen)"
git -C "$REPO" update-ref -d refs/remotes/origin/chore/hike-screen
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
output+="$(env -u CLAUDE_EFFORT "$REPO/Scripts/flow.sh" 2>&1)"
expect "A first push origin's branch of that name refuses says never to pull it in, in the refusal and the flow's stop" \
  test "$status" -eq 1 -a "$(state '.pr')" = "null" \
  -a "$(grep -c -F "origin already has a branch named chore/hike-screen, with commits this worktree never had, as an earlier PR's branch left there. Never pull them in: ask the developer, whose step removing origin's branch is" <<< "$output")" = "2" \
  -a -z "$(grep -F "git pull --rebase" <<< "$output")"
git -C "$REPO" update-ref refs/remotes/origin/chore/hike-screen "$TRACKED"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A candidate whose review the developer skipped is published" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(state '.pr.number')" = "151"
expect "The publish says the developer reviews it next, leaving the checklist to flow.sh" \
  test -n "$(grep -F "Candidate 1 is PR #151: " <<< "$output" | grep -F ". Run flow.sh: the developer reviews it next (S9).")" \
  -a -z "$(grep -F "[x] S8" <<< "$output")"
expect "The report says the review was skipped, and why" \
  has "**Independent review**: skipped by the developer's decision. The developer skipped the review for this PR. No reviewer read \`$(state '.candidates[-1].base' | cut -c 1-7)..$(git -C "$REPO" rev-parse --short=7 HEAD)\`, all of the branch." "$TMP/fake/body.md"
expect "The report has no review outcomes to give" test -z "$(grep -F -- "- Code:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Findings**, after 0 rounds of fixes:" "$TMP/fake/body.md")"
expect "A chore's PR leaves the task's copy of its context note, which stands for its ticket, for the PR's reviewer" \
  test "$(cat "$REPO/.dev/review/151/context/"*-ticket.md)" = "$(cat "$TMP/ticket.md")" -a ! -e "$REPO/.dev/review/151/ticket.md"
# A change the developer asks for on that PR: no reviewer read any of the branch, and the report says so
task stage S9 active > /dev/null
task back S4 --by developer --reason "Rename the Splits section" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
publish > /dev/null
BASE="$(state '.candidates[-1].base')"
expect "A directed update with no review on the task names the whole branch as unread" \
  has "**Change requested by the developer** at S9, not independently reviewed: Rename the Splits section. No reviewer read \`${BASE:0:7}..$(git -C "$REPO" rev-parse --short=7 HEAD)\`, all of the branch." "$TMP/fake/body.md"

# A skip after a review accepted this very candidate keeps the review's outcomes, and calls nothing of it unread
reset
to_s7 --no-ui
review "[]"
for step in "S7 skipped --reason Skipped-after-its-review" "S8 active" "S8 completed"; do
  task stage $step > /dev/null
done
publish --title "Publish the review package" --body "$TMP/template.md" > /dev/null
expect "A skip after the candidate's own review reports the skip and the review, and nothing as unread" \
  test -n "$(grep -F "**Independent review**: skipped by the developer's decision. Skipped-after-its-review." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Last independent review**, of candidate 1" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- Code: accepted. The splits are sound." "$TMP/fake/body.md")" \
  -a -z "$(grep -F "No reviewer read" "$TMP/fake/body.md")"

# After an earlier candidate's review, a candidate whose review the developer skipped says whose outcomes follow
reset
to_s8 "[]" "[]" --no-ui
publish --title "Publish the review package" --body "$TMP/template.md" > /dev/null
REVIEWED="$(git -C "$REPO" rev-parse --short=7 HEAD)"
# The developer has the candidate recorded again, on the commit the review read: their request is reported, and only
# the candidate as recorded is unread, where the report read as an independent review of it
task stage S9 active > /dev/null
task back S6 --by developer --reason "Record it again" > /dev/null
task candidate --no-ui --reason "Only the store changed" > /dev/null
for step in "S7 active" "S7 completed" "S8 active" "S8 completed"; do
  task stage $step > /dev/null
done
sized
publish > /dev/null
expect "A directed candidate recorded again on the commit reviewed says their request, and what of it no reviewer read" \
  test -n "$(grep -F "**Change requested by the developer** at S9, not independently reviewed: Record it again. No reviewer read candidate 2 as recorded, its captures included: its commit, \`$REVIEWED\`, is the one read as candidate 1." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Last independent review**, of candidate 1 (\`$REVIEWED\`) by gpt-6.1-sol at high, through \`codex\`, review 1 run 1:" "$TMP/fake/body.md")" \
  -a -z "$(grep -F "**Independent review** by" "$TMP/fake/body.md")"
# A second request, which the session finds goes further and takes over at the stage it is at, then a skip of S7
task stage S9 active > /dev/null
task back S4 --by developer --reason "Mind the gap" > /dev/null
output="$(task back S4 --reason "The gap needs the store changed too")"
expect "The session's own return at the stage a directed return went to is taken, and clears the direction" \
  test "$?" -eq 0 -a "$(state '.directed')" = "null" -a "$(state '.events[-1] | "\(.event) \(.by)"')" = "back null"
to_s7 --no-ui
task stage S7 skipped --reason "The developer skipped the recheck" > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish --body "$TMP/template.md")"
status=$?
expect "A skipped candidate's report labels the earlier candidate's review, whose outcomes follow" test "$status" -eq 0 \
  -a -n "$(grep -F "**Independent review**: skipped by the developer's decision. The developer skipped the recheck." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Last independent review**, of candidate 1 (\`$REVIEWED\`) by gpt-6.1-sol at high, through \`codex\`, review 1 run 1:" "$TMP/fake/body.md")" \
  -a "$(grep -n -F "**Last independent review**" "$TMP/fake/body.md" | cut -d: -f1)" -lt "$(grep -n -F -- "- Code: accepted." "$TMP/fake/body.md" | cut -d: -f1)"
expect "and keeps each request since the reviewed candidate, one the session took over too, with what no reviewer read" \
  has "**Change requested by the developer** at S9, not independently reviewed: Record it again; Mind the gap. No reviewer read \`$REVIEWED..$(git -C "$REPO" rev-parse --short=7 HEAD)\`, what the branch gained since candidate 1." "$TMP/fake/body.md"
# A directed candidate after that skip still names the review, and every request since the candidate it read
task stage S9 active > /dev/null
task back S4 --by developer --reason "Rename the Splits section" > /dev/null
to_s7 --no-ui
for step in "S7 completed" "S8 active" "S8 completed"; do
  task stage $step > /dev/null
done
sized
publish > /dev/null
expect "A directed candidate after a skipped S7 names the last independent review, and each request since it" \
  test -n "$(grep -F "not independently reviewed: Record it again; Mind the gap; Rename the Splits section. No reviewer read \`$REVIEWED..$(git -C "$REPO" rev-parse --short=7 HEAD)\`, what the branch gained since candidate 1." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Last independent review**, of candidate 1 (\`$REVIEWED\`)" "$TMP/fake/body.md")" \
  -a -z "$(grep -F "none on this task" "$TMP/fake/body.md")"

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
# GitHub doesn't mark the draft: the return is refused, with the task where it was. A merged PR's refusal names
# merged.sh, since gh says closed of a merged PR too
to_s8 "[]" "[]" --no-ui
publish --body "$TMP/template.md" > /dev/null
task stage S9 active > /dev/null
before="$(cat "$REPO/.dev/tasks/chore-hike-screen.json")"
touch "$TMP/fake/ready-fails"
output="$(task back S4 --reason "A gap")"
status=$?
expect "A return whose draft GitHub refuses is refused, with gh's answer, and changes nothing of the task" \
  test "$status" -eq 1 -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a -n "$(grep -F "GitHub didn't mark PR #151 a draft, so it still shows ready at the candidate this return would invalidate, and the task stays where it is: GraphQL: Could not mark the pull request. Run this again once GitHub takes it." <<< "$output")"
echo CLOSED > "$TMP/fake/pr-state"
output="$(task back S4 --reason "A gap")"
status=$?
expect "A return on a closed PR is refused, saying to ask the developer to reopen it" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a -n "$(grep -F "PR #151 is closed, and GitHub marks no closed PR a draft, so the task stays where it is. Ask the developer to reopen it, then run this again." <<< "$output")"
echo MERGED > "$TMP/fake/pr-state"
output="$(task back S4 --reason "A gap")"
status=$?
PUSHES="$(git -C "$TMP/origin.git" reflog show chore/hike-screen 2> /dev/null | wc -l)$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)"
published="$(publish)"
expect "publish.sh refuses a merged PR before it pushes or changes anything, naming merged.sh" test "$?" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a "$PUSHES" = "$(git -C "$TMP/origin.git" reflog show chore/hike-screen 2> /dev/null | wc -l)$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" \
  -a -n "$(grep -F "PR #151 is merged, so nothing is left to publish, and nothing was pushed: review the run, then record the merge with ./Scripts/merged.sh" <<< "$published")"
echo OPEN > "$TMP/fake/pr-state"
touch "$TMP/fake/state-fails"
published="$(publish --title "Publish the review package" --body "$TMP/template.md")"
expect "nor does it push when the lookup of the PR's state fails, whatever gh printed, with its title and body given" test "$?" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a "$PUSHES" = "$(git -C "$TMP/origin.git" reflog show chore/hike-screen 2> /dev/null | wc -l)$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" \
  -a -n "$(grep -F "Couldn't read PR #151's state from GitHub, so nothing was pushed or changed. Run this again." <<< "$published")"
rm "$TMP/fake/ready-fails" "$TMP/fake/pr-state" "$TMP/fake/state-fails"
expect "A return on a merged PR is refused, naming merged.sh" test "$status" -eq 1 \
  -a "$before" = "$(cat "$REPO/.dev/tasks/chore-hike-screen.json")" \
  -a -n "$(grep -F "PR #151 is merged, so the task has nothing to go back to: review the run, then record the merge with ./Scripts/merged.sh" <<< "$output")"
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
  -a -n "$(grep -F "PR #151 is open for chore/hike-screen, though the task hadn't recorded it" <<< "$output")"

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
reset "$TMP/hike-screen-01.md"
CACHE="$(finding Low | jq -c '.location = "Store.swift:2" | .remedy = "Cache the order"')"
to_s8 "[$(finding Low), $CACHE]" "[]" --no-ui
COMMIT="$(git -C "$REPO" rev-parse HEAD)"
for note in "$TMP/hike-screen-01.md" "$TMP/./hike-screen-01.md"; do
  output="$(task run-review --logged "$note")"
  expect "run-review refuses the task's own ticket as a logged note, however its path is spelled" test "$?" -eq 1 \
    -a -n "$(grep -F "$TMP/hike-screen-01.md is the task's own ticket, which merged.sh marks done" <<< "$output")"
done
output="$(TICKET="[[hike-screen-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A current candidate opens its PR" test "$status" -eq 0 \
  -a "$(grep -c "^pr create --base main --head chore/hike-screen --title Publish the review package" "$TMP/calls.log")" = "1"
expect "The candidate is pushed" test "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$COMMIT"
expect "The PR is saved and its stage completed" test "$(state '"\(.pr.number) \(.pr.url)"')" = "151 https://github.com/example/summit-ios/pull/151" \
  -a "$(state '(.stages[] | select(.id == "PR")) | "\(.status) \(.candidate)"')" = "completed $COMMIT"
expect "The body keeps the template's sections" has "The developer reviews a finished candidate." "$TMP/fake/body.md"
expect "The report names the candidate's commit" has "Candidate 1, \`${COMMIT:0:7}\`" "$TMP/fake/body.md"
expect "The report says where the time went" has "**Timings**: S" "$TMP/fake/body.md"
expect "The report says the checks ran locally, not on GitHub CI" \
  has "on the developer's computer, not GitHub CI: build passed, check passed, test passed." "$TMP/fake/body.md"
expect "The report gives the code and UI/UX outcomes apart" has "- Code: accepted. The splits are sound." "$TMP/fake/body.md"
expect "UI/UX that doesn't apply says why" has "- UI/UX: not applicable. Only the store changed" "$TMP/fake/body.md"
expect "An unfixed Low finding is reported, its evidence ended with a period" \
  has "- F1 Low, code, \`HikeScreen.swift:1\`: The splits re-sort on every render. Unfixed: Sort them on load." "$TMP/fake/body.md"
expect "and its remedy too, when the reviewer wrote it without one" \
  has "- F2 Low, code, \`Store.swift:2\`: The splits re-sort on every render. Unfixed: Cache the order." "$TMP/fake/body.md"
expect "The report names the command that reviewed, after the reviewer" \
  has "**Independent review** by gpt-6.1-sol at high, through \`codex\`, review 1 run 1:" "$TMP/fake/body.md"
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
to_s8 "[$(jq -c '.id = "F2"' <<< "$CACHE")]" "[{\"id\": \"F1\", \"status\": \"fixed\", \"note\": \"They sort on load.\"}, {\"id\": \"F2\", \"status\": \"remains\", \"note\": \"The order isn't cached\"}]" --no-ui
NEXT="$(git -C "$REPO" rev-parse HEAD)"
# The developer edited the body on GitHub, whose Size still gives candidate 1's count
perl -pi -e "s/^The suites\.\$/The suites, and the developer's own check./" "$TMP/fake/body.md"
KEPT_SIZE="$(grep -oE '^[0-9]+ / [0-9]+ added lines' "$TMP/fake/body.md")"
output="$(publish)"
status=$?
expect "An update without --body keeps the developer's edit on GitHub, and writes pr-size's count in its Size" \
  test "$status" -eq 0 -a -n "$(grep -F "The suites, and the developer's own check." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "$(size) added lines" "$TMP/fake/body.md")" \
  -a "$KEPT_SIZE" != "$(size) added lines" \
  -a -n "$(grep -F "PR #151 keeps its body, with its Size at pr-size's count" <<< "$output")"
expect "A later candidate updates the saved PR instead of opening another" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(grep -c "^pr edit 151 --body-file body.md" "$TMP/calls.log")" = "1" \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$NEXT"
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
expect "A Low finding no fix named, which a review still finds, is still unfixed, with its remedy" \
  has "- F2 Low, code, \`Store.swift:2\`: The splits re-sort on every render. Unfixed: Cache the order." "$TMP/fake/body.md"
expect "A note's own period isn't doubled" test -z "$(grep -F "on load.." "$TMP/fake/body.md")"
expect "The rounds of fixes are reported" has "after 1 round of fixes" "$TMP/fake/body.md"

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
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$LAST"
expect "A body GitHub saved with \r\n line endings is kept, with one report and none of them" \
  test "$(grep -c "## Local review" "$TMP/fake/body.md")" = "1" -a -z "$(grep $'\r' "$TMP/fake/body.md")" \
  -a -n "$(grep -F "The developer reviews a finished candidate." "$TMP/fake/body.md")"
expect "Claude Code's whole attribution, the session's link included, stays the body's end, after the report" \
  test "$(tail -n 3 "$TMP/fake/body.md" | tr '\n' '|')" \
  = "🤖 Generated with [Claude Code](https://claude.com/claude-code)||https://claude.ai/code/session_x|" \
  -a "$(tail -n 5 "$TMP/fake/body.md" | head -n 1)" = "<!-- local-review:end -->"
expect "The report says the candidate is the developer's change, not independently reviewed" \
  has "**Change requested by the developer** at S9, not independently reviewed: Rename the Splits section. No reviewer read \`${NEXT:0:7}..${LAST:0:7}\`, what the branch gained since candidate 2." "$TMP/fake/body.md"
expect "The report names the last independent review and its candidate" \
  has "**Last independent review**, of candidate 2 (\`${NEXT:0:7}\`) by gpt-6.1-sol at high, through \`codex\`, review 1 run 2:" "$TMP/fake/body.md"

expect "Its outcomes are reported for that candidate" has "- Code: accepted. The splits are sound." "$TMP/fake/body.md"
expect "No round of fixes is added" has "after 1 round of fixes" "$TMP/fake/body.md"
expect "The reasons that passed the gates of the candidate the developer directed, which no reviewer read, are reported" \
  has "- S4 completed with --no-tests for HikeScreen.swift: A stand-in's change, with no behavior to test." "$TMP/fake/body.md"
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
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$REBASED" \
  -a "$(git -C "$TMP/origin.git" merge-base --is-ancestor "$MOVED" "$REBASED" && echo yes)" = "yes"
# It is the second candidate in a row the developer directed: the report still names the review before both, with
# its outcomes, the words of each request since it, and the range no reviewer read from that review's commit
expect "A second directed candidate's report gives every request since the reviewed candidate, and what no reviewer read" \
  has "**Change requested by the developer** at S9, not independently reviewed: Rename the Splits section; The developer: rebase on main. No reviewer read \`${NEXT:0:7}..${REBASED:0:7}\`, what the branch gained since candidate 2." "$TMP/fake/body.md"
expect "and names the last independent review with its outcomes, never that none ran" \
  test -n "$(grep -F "**Last independent review**, of candidate 2 (\`${NEXT:0:7}\`) by gpt-6.1-sol at high, through \`codex\`, review 1 run 2:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F -- "- Code: accepted. The splits are sound." "$TMP/fake/body.md")" \
  -a -z "$(grep -F "none on this task" "$TMP/fake/body.md")"

# The PR's branch moved behind this worktree's back: the push is refused, and nothing is published
OTHER="$(git -C "$TMP/origin.git" -c user.name=Other -c user.email=other@example.com commit-tree -p "$REBASED" -m "Someone else's" "$REBASED^{tree}")"
git -C "$TMP/origin.git" update-ref refs/heads/chore/hike-screen "$OTHER"
EDITS="$(grep -c "^pr edit" "$TMP/calls.log")"
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: one more line" > /dev/null
# On the way to its candidate, a late commit meets a change of the main checkout's own, which refuses nothing:
# flow.sh's own return keeps the developer's direction and S4's reason
commit "// one more line"
task stage S4 completed --no-tests --reason "A stand-in's change, with no behavior to test" > /dev/null
for step in "stage S5 active" check "stage S5 completed" "stage S6 active"; do
  task $step > /dev/null
done
commit "// a late line"
echo "// meant for the worktree" > "$MAIN/Stray.swift"
kept() {
  state '"\(.directed.reason) | \(.stages[3].status) \(.stages[3].tests.none)"'
}
env -u CLAUDE_EFFORT "$REPO/Scripts/flow.sh" > /dev/null 2>&1
expect "flow.sh's own return keeps the developer's direction and S4's reason, whatever the main checkout holds" \
  test "$(kept) $(state '.stages[5].status')" = "The developer: one more line | completed A stand-in's change, with no behavior to test active"
rm "$MAIN/Stray.swift"
task candidate --no-ui --reason "Only the store changed" > /dev/null
task stage S7 active > /dev/null
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
output="$(publish)"
status=$?
expect "A branch pushed to since this worktree saw it is refused, with nothing published" test "$status" -ne 0 \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$OTHER" \
  -a "$(grep -c "^pr edit" "$TMP/calls.log")" = "$EDITS" \
  -a -n "$(grep -F "stale info" <<< "$output")"
# The branch where this worktree saw it, for what follows
git -C "$TMP/origin.git" update-ref refs/heads/chore/hike-screen "$REBASED"

# A commit the developer added on GitHub, fetched here: the lease alone passes once a fetch moved origin's branch
# here, but this worktree never took the commit in, so the push is refused, and nothing is published
DEVELOPERS="$(git -C "$TMP/origin.git" -c user.name=Developer -c user.email=developer@example.com commit-tree \
  -p "$REBASED" -m "The developer's" "$REBASED^{tree}")"
git -C "$TMP/origin.git" update-ref refs/heads/chore/hike-screen "$DEVELOPERS"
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
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$DEVELOPERS" \
  -a "$(grep -c "^pr edit" "$TMP/calls.log")" = "$EDITS" \
  -a -n "$(grep -F "nothing was published" <<< "$output")"
output="$(env -u CLAUDE_EFFORT "$REPO/Scripts/flow.sh" 2>&1)"
status=$?
expect "flow.sh's next stop says git refused the push, and names its remedy rather than another publish" \
  test "$status" -eq 0 -a -n "$(grep -F "git refused publish.sh's push of candidate" <<< "$output")" \
  -a -n "$(grep -F "git pull --rebase origin chore/hike-screen" <<< "$output")" \
  -a -z "$(grep -F "published, but not all of it" <<< "$output")"
# A branch gone from origin, as GitHub deletes a merged PR's and the developer may an open one's, leaves its tracking
# ref here, where the lease would expect the branch: publish prunes origin's refs first, so it's pushed as the new
# branch it is. A ticket on a branch with the name a merged PR's had publishes the same way
git -C "$REPO" update-ref refs/remotes/origin/chore/hike-screen "$REBASED"
git -C "$TMP/origin.git" update-ref -d refs/heads/chore/hike-screen
# A prune that fails, as on a ref another git process locks, leaves the ref for the lease to refuse: the refusal
# names the prune, and another run as its remedy, in place of commits origin doesn't have
LOCKED="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/refs/remotes/origin/chore/hike-screen.lock"
touch "$LOCKED"
output="$(publish)"
status=$?
expect "A push refused after a prune that failed names the prune and another run, not commits to take in" \
  test "$status" -ne 0 -a -n "$(grep -F "Before it, git remote prune origin failed" <<< "$output")" \
  -a -n "$(grep -F "Once git remote prune origin passes, run ./Scripts/publish.sh again" <<< "$output")" \
  -a -z "$(grep -F "git pull --rebase" <<< "$output")"
output="$(env -u CLAUDE_EFFORT "$REPO/Scripts/flow.sh" 2>&1)"
expect "flow.sh's next stop names the prune too, over the lease's refusal before it, and no pull of a branch that's gone" \
  test -n "$(grep -F "after git remote prune origin failed, so nothing was published" <<< "$output")" \
  -a -n "$(grep -F "Once git remote prune origin passes, run publish.sh again" <<< "$output")" \
  -a -z "$(grep -F "git pull --rebase" <<< "$output")"
rm "$LOCKED"
output="$(publish)"
status=$?
expect "A branch gone from origin, whose tracking ref the clone still holds, is pushed as the new branch it is" \
  test "$status" -eq 0 -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a -z "$(grep -F "stale info" <<< "$output")"
# The branch, on origin and here, where this worktree last pushed it, for what follows
git -C "$TMP/origin.git" update-ref refs/heads/chore/hike-screen "$REBASED"
git -C "$REPO" update-ref refs/remotes/origin/chore/hike-screen "$REBASED"

# A UI candidate needs its screenshots chosen from its own captures
reset
to_s8 "[]"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A UI candidate without screenshots is refused" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Choose its screenshots: publish.sh --screenshot <capture id>" <<< "$output")"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot 7)"
status=$?
expect "A capture that isn't of the candidate is refused" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "Capture 7 doesn't show candidate 1" <<< "$output")"
touch "$TMP/fake/no-attach"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "A gh that can't attach images is refused before anything is pushed" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "gh version 2.86.0 (2026-01-21) can't attach images" <<< "$output")" \
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" != "$(git -C "$REPO" rev-parse HEAD)"
rm "$TMP/fake/no-attach"

# Screenshots are uploaded with their captions as alt text, and the body refers to them by the same names
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "A screenshot is attached with its caption as alt text" test "$status" -eq 0 \
  -a "$(cat "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The hike screen after, in dark mode"
expect "The body refers to the screenshot gh uploads" has "![The hike screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "The UI/UX outcome is reported" has "- UI/UX: accepted. The hike screen reads well." "$TMP/fake/body.md"
PAGE="$REPO/.dev/review/151/index.html"
expect "The captures' page shows each capture of the candidate, with its caption as label and alt text" \
  has "<img src=\"captures/$CAPTURE.png\" alt=\"The hike screen [after], in dark mode\"><figcaption>The hike screen [after], in dark mode <span>" "$PAGE"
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
expect "The new body shows them still" has "![The hike screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "And the rewritten sections" has "The body, rewritten." "$TMP/fake/body.md"
expect "The developer's review is returned to the PR stage, which completes again" \
  test "$(state '[.stages[] | select(.id == "PR" or .id == "S9") | .status] | join(" ")')" = "completed pending" \
  -a "$(state '.stages[] | select(.id == "S9") | .history | length')" = "1"
expect "The checklist says nothing was invalidated, since nothing was, and both stages' history keeps its entry" \
  test -z "$(task status | grep -E '\] (PR|S9) ' | grep -F "earlier results invalidated")" \
  -a "$(state '.stages[] | select(.id == "PR") | .history | length')" = "1"
output="$(publish --screenshot "$CAPTURE#The hike screen, again")"
status=$?
expect "A new --screenshot replaces them" test "$status" -eq 0 \
  -a "$(tail -1 "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The hike screen, again" \
  -a "$(grep -c '^!\[' "$TMP/fake/body.md")" = "1"
# An update GitHub doesn't mark ready has uploaded its screenshots all the same, so the run its message asks for
# keeps them rather than ask for them again
task stage S9 active > /dev/null
task back PR --reason "The PR's body needs its new size" > /dev/null
touch "$TMP/fake/ready-fails"
output="$(publish --screenshot "$CAPTURE")"
status=$?
rm "$TMP/fake/ready-fails"
expect "A visual candidate's update GitHub doesn't mark ready records its screenshots uploaded" test "$status" -eq 1 \
  -a "$(state '.publications[-1] | "\(.complete) \(.uploaded)"')" = "false true" \
  -a -n "$(grep -F "GitHub didn't mark it ready for review" <<< "$output")"
output="$(publish)"
status=$?
expect "and the run it asks for keeps them, and completes the publication" test "$status" -eq 0 \
  -a "$(state '.publications[-1].complete')" = "true" \
  -a -n "$(grep -F "keeps the screenshots it shows of candidate 1" <<< "$output")"

# A later candidate's page replaces the earlier one's, and a candidate that changes no screen leaves none
task stage S9 active > /dev/null
task back S4 --reason "The developer asked for the splits on the hike screen" > /dev/null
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

# A visual candidate's code is reviewed on its diff before its captures, and the report gives each run's outcome in
# its own words: the code's with its run and its coverage, and the UI/UX's on the captures, the run the review's line
# names. The timings count the code review's runs and the UI review's apart
reset
to_s7 --before-captures
review "[$(finding Medium)]"
task back S4 --reason "Review 1 found the splits re-sort" > /dev/null
to_s7 --before-captures
review "[]" '[{"id": "F1", "status": "fixed", "note": "They sort on load."}]'
captures
echo '{"summary": "The captures", "code": {"summary": "Nothing more of the code.", "findings": []},
  "ui": {"summary": "The splits read well in dark mode.", "findings": []}, "earlier": [], "questions": []}' \
  > "$TMP/answer.json"
(cd "$REPO" && env -u CODEX_THREAD_ID CLAUDECODE=1 ./Scripts/review.sh resume 1 --context "$TMP/ticket.md") > /dev/null 2>&1
for step in "S7 completed" "S8 active" "S8 completed"; do
  task stage $step > /dev/null
done
CAPTURE="$(state '.candidates[-1].ui.captures[0].id')"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "A visual candidate's report gives its code review's run, on the diff before the captures, with its coverage" \
  test "$status" -eq 0 -a "$(state '.reviews[0].runs | map(.captures) | map(tostring) | join(" ")')" = "false false true" \
  -a -n "$(grep -F -- "- Code, review 1 run 2, on the diff before the captures, full: The suite rechecks the whole candidate: accepted. The splits are sound." "$TMP/fake/body.md")"
expect "and its UI review's, the run on the captures the review's line names, in that run's words" \
  test -n "$(grep -F -- "- UI/UX, on the captures: accepted. The splits read well in dark mode." "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Independent review** by gpt-6.1-sol at high, through \`codex\`, review 1 run 3:" "$TMP/fake/body.md")" \
  -a -n "$(grep -F "**Findings**, after 1 round of fixes:" "$TMP/fake/body.md")"
expect "The report's timings count the code review's runs and the UI review's apart" \
  test -n "$(grep -E "; 3 review runs, [0-9]+s \(code 2, [0-9]+s; UI 1, [0-9]+s\); " "$TMP/fake/body.md")"

# An upload that fails still saves the PR, without completing its stage, and the next run updates it
reset "$TMP/hike-screen-01.md"
to_s8 "[]"
touch "$TMP/fake/attach-fails"
output="$(TICKET="[[hike-screen-01]]" publish --title "Publish the review package" --body "$TMP/template.md" \
  --screenshot "$CAPTURE#The hike screen")"
status=$?
expect "A failed upload saves the PR and leaves its stage active, naming the same screenshots for the next run" \
  test "$status" -eq 1 \
  -a "$(state '"\(.pr.number) \(.stages[] | select(.id == "PR") | .status)"')" = "151 active" \
  -a -n "$(grep -F "some screenshots didn't upload. Run this again to update it, with the same --screenshot options: --screenshot '$CAPTURE#The hike screen'." <<< "$output")"
expect "A failed upload still leaves the review material" test -f "$REPO/.dev/review/151/ticket.md"
rm "$TMP/fake/attach-fails"
output="$(publish --screenshot "$CAPTURE#The hike screen")"
status=$?
expect "Running it again updates that PR" test "$status" -eq 0 \
  -a "$(grep -c "^pr create" "$TMP/calls.log")" = "1" -a "$(grep -c "^pr edit 151" "$TMP/calls.log")" = "1" \
  -a "$(tail -1 "$TMP/attached.log")" = "screenshot-$CAPTURE.png#The hike screen" \
  -a "$(state '(.stages[] | select(.id == "PR")) | .status')" = "completed"

# The report credits the reviewer that ran the review, even after the developer switches the session's family
reset
to_s8 "[]" "[]" --no-ui
task switch --model gpt-6.1-sol --effort high --reason "The developer moved the task to Codex" > /dev/null
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A switch after the review keeps its reviewer in the report" test "$status" -eq 0 \
  -a "$(state '.reviewer.model')" = "claude-opus-5-5"
expect "The report names the reviewer that ran" has "by gpt-6.1-sol at high, through \`codex\`, review 1 run 1" "$TMP/fake/body.md"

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
  PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)"
  output="$(publish "$@")"
  status=$?
  expect "$name" test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F -- "$says" <<< "$output")" \
    -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)" = "$PUSHED"
}

# The PR's title and body are the agent's, as the opening-pr skill says: publish takes them as they are, a type
# prefix, a template's comment or another Size included, and checks neither
reset
to_s8 "[]" "[]" --no-ui
body "$TMP/bad.md" "The developer reviews a finished candidate."
printf '<!-- The problem or goal -->\n' >> "$TMP/bad.md"
grep -v "^## How to verify" "$TMP/bad.md" > "$TMP/loose.md"
output="$(publish --title "feat: Publish the review package." --body "$TMP/loose.md")"
status=$?
expect "A title and a body the flow's text rules would word otherwise are published as given" test "$status" -eq 0 \
  -a -n "$(grep -F "pr create" "$TMP/calls.log")" -a -n "$(grep -F "feat: Publish the review package." "$TMP/calls.log")" \
  -a -n "$(grep -F "<!-- The problem or goal -->" "$TMP/fake/body.md")"

# An update that keeps the PR's body after the count changed says the new Size
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
output="$(publish)"
expect "An update keeping a body whose Size is stale writes pr-size's count in it, and goes on" test $? -eq 0 \
  -a "$(grep -c "^pr edit 151" "$TMP/calls.log")" = "1" -a -n "$(grep -F "$(size) added lines" "$TMP/fake/body.md")"

# The report quotes the review's words, neutralized, so they put on the PR no agent's mention and no HTML comment
reset
to_s7 --no-ui
jq -nc '{id: "", severity: "Low", location: "HikeScreen.swift:1", evidence: "Ask @Claude, as <!-- this --> says.",
  expected: "None", remedy: "Leave it.", route: "implementation"}' > "$TMP/quoted.json"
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
printf -- '---\nstatus: ready-for-agent\n---\n\n# Hike splits\n' > "$TMP/hike-splits-01.md"
jq --arg ticket "$TMP/hike-splits-01.md" '.ticket = $ticket' "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" \
  && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
refused "publish takes no --ticket" "Unknown option: --ticket" \
  --title "Publish the review package" --body "$TMP/template.md" --ticket "$TMP/hike-splits-01.md"
output="$(TICKET="[[hike-splits-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The task's ticket is the one copied for the reviewer" test "$status" -eq 0 \
  -a "$(cat "$REPO/.dev/review/151/ticket.md" 2> /dev/null)" = "$(cat "$TMP/hike-splits-01.md")"

# publish reads the ticket's note at its path, whatever changed in it since the task took it, and leaves the PR's
# reviewer a copy of it when it's there
printf -- '---\nstatus: ready-for-agent\nestimate: 200\n---\n\n# Hike splits\n\n- [ ] The splits\n' > "$TMP/hike-splits-01.md"
reset "$TMP/hike-splits-01.md"
to_s8 "[]" "[]" --no-ui
echo "- [ ] The gap too" >> "$TMP/hike-splits-01.md"
output="$(TICKET="[[hike-splits-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A ticket's note changed since the task took it stops no publish, and the PR's reviewer gets it as it is" \
  test "$status" -eq 0 -a "$(cat "$REPO/.dev/review/151/ticket.md" 2> /dev/null)" = "$(cat "$TMP/hike-splits-01.md")"
reset "$TMP/hike-splits-01.md"
to_s8 "[]" "[]" --no-ui
mv "$TMP/hike-splits-01.md" "$TMP/hike-splits-01-moved.md"
output="$(TICKET="[[hike-splits-01]]" publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A note gone from its path publishes, with no copy of it for the PR's reviewer" \
  test "$status" -eq 0 -a ! -e "$REPO/.dev/review/151/ticket.md"

# The captures' page is the flow's, so no agent gives its own
reset
to_s8 "[]"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
refused "An agent's own page is refused" "Unknown option: --artifact" --title "Publish the review package" \
  --body "$TMP/template.md" --screenshot "$CAPTURE" --artifact "$TMP"

# A size past the limit passes only on the developer's approval, which the size check run on their yes records once on
# the task, with its count and what they said: the agent's publish and its push's pre-push hook pass up to it, and a
# count past it doesn't
reset
BEFORE="$(git -C "$REPO" rev-parse HEAD)"
for i in $(seq 1 600); do echo "let split$i = $i"; done > "$REPO/Splits.swift"
to_s8 "[]" "[]" --no-ui
refused "A candidate past the limit isn't published without the developer's approval" \
  './Scripts/pr-size.sh --up-to <count> --reason "<what they said>"' \
  --title "Publish the review package" --body "$TMP/template.md"
expect "and nothing changes in the task" test "$(state '(.stages[] | select(.id == "PR")) | .status')" = "pending" \
  -a "$(state '.sizeApprovals // [] | length')" = "0"
COUNT="$(size | cut -d' ' -f1)"
output="$(cd "$REPO" && ./Scripts/pr-size.sh --up-to "$COUNT" --reason "One PR, by the developer's choice" 2>&1)"
status=$?
APPROVED="$(state '.sizeApprovals[-1].count')"
expect "The size check with the count the developer approves and what they said records the approval" test "$status" -eq 0 \
  -a "$APPROVED" = "$COUNT" -a "$APPROVED" -gt 500 \
  -a "$(state '.sizeApprovals[-1] | "\(.limit) \(.reason) \(.commit)"')" = "500 One PR, by the developer's choice $(git -C "$REPO" rev-parse HEAD)"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "Later size checks pass up to that count" test "$status" -eq 0 \
  -a -n "$(grep -F "within the $APPROVED lines the developer approved: One PR, by the developer's choice" <<< "$output")"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "The agent's publish passes the size and its push the pre-push hook, and the report and the checklist show the approval" \
  test "$status" -eq 0 -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a -n "$(grep -F "counted lines, past the 500-line limit, which the developer approved up to $APPROVED lines on" "$TMP/fake/body.md")" \
  -a -n "$(task status | grep -F "Size: a size up to $APPROVED counted lines, approved by the developer")"
task stage S9 active > /dev/null
task back S4 --by developer --reason "The developer: one more line" > /dev/null
to_s7 --no-ui
task stage S7 completed > /dev/null
task stage S8 active > /dev/null
task stage S8 completed > /dev/null
sized
refused "A count past the approval needs the developer's approval again" "past the $APPROVED lines the developer approved"

# The size target and limit are the config's the task started with, as every gate's: a branch's own raise of its
# limit passes no size check of its task
reset
for i in $(seq 1 600); do echo "let split$i = $i"; done > "$REPO/Splits.swift"
cp "$REPO/.dev/config.json" "$TMP/config.saved"
jq '.size.limit = 2000' "$TMP/config.saved" > "$REPO/.dev/config.json"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "A branch's own raise of its size limit doesn't pass its task's size check" test "$status" -eq 1 \
  -a -n "$(grep -F "over the 500-line limit" <<< "$output")"
expect "and says so, with the checkout's own numbers, which apply from its next task on" \
  test -n "$(grep -F "Counted against the size target and limit this task started with. The checkout's .dev/config.json gives 300 / 2000, which apply from its next task on" <<< "$output")"
for broken in malformed missing; do
  if [ "$broken" = malformed ]; then echo "{" > "$REPO/.dev/config.json"; else rm "$REPO/.dev/config.json"; fi
  output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
  status=$?
  expect "A checkout config that's $broken shows no numbers of its own, and the task's still decide" \
    test "$status" -eq 1 -a -n "$(grep -F "over the 500-line limit" <<< "$output")" \
    -a -n "$(grep -F "The checkout's .dev/config.json can't be read" <<< "$output")" \
    -a -z "$(grep -F "which apply from its next task on" <<< "$output")"
done
jq '.size.limit = 2000' "$TMP/config.saved" > "$REPO/.dev/config.json"
cp "$REPO/.dev/tasks/chore-hike-screen.json" "$TMP/state.saved"
echo "{" > "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(cd "$REPO" && ./Scripts/pr-size.sh 2>&1)"
status=$?
expect "A task whose state can't be read refuses the size check, rather than count against the branch's numbers" \
  test "$status" -eq 1 -a -z "$(grep -F "PR size:" <<< "$output")"
cp "$TMP/state.saved" "$REPO/.dev/tasks/chore-hike-screen.json"
cp "$TMP/config.saved" "$REPO/.dev/config.json"

# An approval a check records, as an app's check.sh runs pr-size.sh under task.sh check or flow.sh, outlives the
# check's own record
reset
echo "./Scripts/pr-size.sh --up-to 900 --reason \"One PR, by the developer's choice\"" > "$TMP/checks/check"
commit "// change $RANDOM"
task stage S4 completed --no-tests --reason "A stand-in's change, with no behavior to test" > /dev/null
task stage S5 active > /dev/null
output="$("$REPO/Scripts/task.sh" check 2>&1)"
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
  -a "$(git -C "$TMP/origin.git" rev-parse chore/hike-screen)" = "$(git -C "$REPO" rev-parse HEAD)" \
  -a "$(grep -c "^github.com/example/summit-ios pr create$" "$TMP/repos.log")" = "1" \
  -a -z "$(grep -v "^github.com/example/summit-ios " "$TMP/repos.log")"
output="$(publish)"
status=$?
expect "And a second run updates that PR there" test "$status" -eq 0 \
  -a "$(grep -c "^github.com/example/summit-ios pr edit$" "$TMP/repos.log")" = "1" \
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

# The PR options, from the config a task starts with (Docs/options.md): every case above runs without them. A PR as a
# team that doesn't use the flow sees it: a draft, with no report and no attribution
cp "$REPO/.dev/config.json" "$TMP/config.plain"
jq '.pr = {draft: true, report: "local", attribution: ["co-authored-by:", "generated with"]}' "$TMP/config.plain" \
  > "$REPO/.dev/config.json"
OPTIONS="$(git -C "$REPO" rev-parse HEAD)"
reset
to_s8 "[$(finding Low)]"
CAPTURE="$(state '.candidates[0].ui.captures[0].id')"
output="$(publish --title "Publish the review package" --body "$TMP/template.md" --screenshot "$CAPTURE")"
status=$?
expect "With pr.draft, the PR opens as a draft" test "$status" -eq 0 \
  -a "$(grep -c "^pr create .* --draft" "$TMP/calls.log")" = "1"
expect "With a local report, the body carries no report and neither of its markers" \
  test -z "$(grep -F -e "local-review" -e "## Local review" -e "Independent review" -e "Local checks" "$TMP/fake/body.md")"
expect "The screenshots go under a heading of publish's own" has "## Screenshots" "$TMP/fake/body.md" \
  && has "![The hike screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md"
expect "A finding left unfixed is a follow-up in plain words" has "## Follow-ups" "$TMP/fake/body.md" \
  && has "- \`HikeScreen.swift:1\`: The splits re-sort on every render. Sort them on load." "$TMP/fake/body.md"
expect "which names no finding's id, severity, reviewer or model" \
  test -z "$(grep -E "F1|Low|gpt-|claude-|Unfixed|codex" "$TMP/fake/body.md")"
REPORT="$REPO/.dev/review/151/report.md"
expect "The full report is kept for the developer's review, without image lines" has "## Local review" "$REPORT" \
  && has "- F1 Low, code, \`HikeScreen.swift:1\`: The splits re-sort on every render. Unfixed: Sort them on load." "$REPORT" \
  && has "**Independent review** by" "$REPORT" && test -z "$(grep '^!\[' "$REPORT")"
expect "The publication is complete" \
  test "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "true completed"
# An update keeps the screenshots the PR shows, read from publish's heading, and writes its sections once
output="$(publish --body "$TMP/rewritten.md")"
status=$?
expect "An update without --screenshot keeps the screenshots under publish's heading" test "$status" -eq 0 \
  -a "$(wc -l < "$TMP/attached.log" | tr -d ' ')" = "1" -a -n "$(grep -F "keeps the screenshots it shows of candidate 1" <<< "$output")" \
  && has "![The hike screen after, in dark mode](screenshot-$CAPTURE.png)" "$TMP/fake/body.md" \
  && has "The body, rewritten." "$TMP/fake/body.md"
output="$(publish)"
status=$?
expect "An update that keeps the PR's body writes publish's sections once, not again under the old ones" \
  test "$status" -eq 0 -a "$(grep -c '^## Screenshots$' "$TMP/fake/body.md")" = "1" \
  -a "$(grep -c '^## Follow-ups$' "$TMP/fake/body.md")" = "1" -a "$(grep -c '^!\[' "$TMP/fake/body.md")" = "1" \
  -a "$(grep -c '^- `HikeScreen.swift:1`' "$TMP/fake/body.md")" = "1"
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
expect "and the next run writes the report and completes it" test "$status" -eq 0 \
  -a "$(state '"\(.publications | last | .complete) \(.stages[] | select(.id == "PR") | .status)"')" = "true completed" \
  && has "## Local review" "$REPORT"
# With pr.draft, only the developer marks the PR ready: an update leaves it as it is, a return marks it a draft, as
# without the option, and the update that follows leaves it one
expect "With pr.draft, an update marks nothing ready" test -z "$(grep "^pr ready" "$TMP/calls.log")"
reset
to_s8 "[]" "[]" --no-ui
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "With no finding left and no screenshot, the body gets no section of publish's" test "$status" -eq 0 \
  -a -z "$(grep -E '^## (Screenshots|Follow-ups)$' "$TMP/fake/body.md")"
task stage S9 active > /dev/null
output="$(task back S4 --reason "The developer's PR review found a gap")"
status=$?
expect "a return still marks the PR a draft" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready 151 --undo$" "$TMP/calls.log")" = "1"
to_s8 "[]" "[]" --no-ui
# A design finding left as it was found is a follow-up too, as a code finding is, and one the developer decided isn't
jq '.designFindings = [
  {id: "F8", severity: "Low", part: "design", location: "design.md:9", status: "open",
    evidence: "The cache has no size limit.", remedy: "Cap it."},
  {id: "F9", severity: "Medium", part: "design", location: "design.md:3", status: "open",
    evidence: "It shares one cache across hikes.", remedy: "Split it.",
    decision: {kind: "accept", reason: "The developer accepts the shared cache"}}]' \
  "$REPO/.dev/tasks/chore-hike-screen.json" > "$TMP/next.json" && mv "$TMP/next.json" "$REPO/.dev/tasks/chore-hike-screen.json"
output="$(publish)"
status=$?
expect "and the update that follows leaves it a draft, for the developer to mark ready" test "$status" -eq 0 \
  -a "$(grep -c "^pr ready" "$TMP/calls.log")" = "1" -a "$(state '.publications | last | .complete')" = "true"
expect "With a local report, a design finding left as it was found is a follow-up" \
  has "- \`design.md:9\`: The cache has no size limit. Cap it." "$TMP/fake/body.md"
expect "and one the developer decided isn't" test -z "$(grep -F "design.md:3" "$TMP/fake/body.md")"
# pr.attribution: a pattern that matches a commit's message or the body refuses the publication, naming what matched
reset
echo "// attributed" >> "$REPO/HikeScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Change" \
  -m "Co-Authored-By: An Agent <agent@example.com>"
ATTRIBUTED="$(git -C "$REPO" rev-parse --short=7 HEAD)"
to_s8 "[]" "[]" --no-ui
PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A commit whose message matches an attribution pattern is neither pushed nor published, naming it" \
  test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)" = "$PUSHED" \
  -a -n "$(grep -F "Commit $ATTRIBUTED's message matches the attribution pattern \"co-authored-by:\": \"Co-Authored-By:\"" <<< "$output")"
git -C "$REPO" reset --quiet --hard "$OPTIONS"
reset
to_s8 "[]" "[]" --no-ui
body "$TMP/attributed.md" "The developer reviews a finished candidate."
printf '\n🤖 Generated with a tool\n' >> "$TMP/attributed.md"
output="$(publish --title "Publish the review package" --body "$TMP/attributed.md")"
status=$?
expect "A body that matches an attribution pattern is refused too" test "$status" -eq 1 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "The body matches the attribution pattern \"generated with\": \"Generated with\"" <<< "$output")"
# size.command: the count publish writes in the Size of a body it keeps, and the limit it refuses past
jq '.size.command = "echo 7"' "$TMP/config.plain" > "$REPO/.dev/config.json"
reset
to_s8 "[]" "[]" --no-ui
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "With size.command, the size publish checks is the command's count" test "$status" -eq 0 \
  -a -n "$(grep -F "PR size: 7 / 300 lines counted by size.command" <<< "$output")"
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
echo "struct HikeScreen { let title = \"Main's\" }" > "$REPO/HikeScreen.swift"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Main's hike screen"
git -C "$REPO" push --quiet --no-verify origin HEAD:main
git -C "$REPO" checkout --quiet chore/hike-screen
PUSHED="$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)"
output="$(publish --title "Publish the review package" --body "$TMP/template.md")"
status=$?
expect "A branch that conflicts with origin/main is neither pushed nor published" test "$status" -eq 1 \
  -a -n "$(grep -F "This branch conflicts with origin/main in HikeScreen.swift" <<< "$output")" \
  -a "$(git -C "$TMP/origin.git" rev-parse --verify --quiet chore/hike-screen || echo none)" = "$PUSHED" \
  -a "$(state '(.stages[] | select(.id == "PR")) | .status')" = "pending"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All publish.sh tests passed"
