#!/bin/bash
# Regression tests for the guardrails: the agents' hook, dev pre-tool-use, given the input Claude Code and Codex
# give a PreToolUse hook, and the git hooks, pre-commit and pre-push, run through a stand-in checkout's bootstrap
#
# Usage: ./Scripts/tests/test-guardrails.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in checkout: the bootstrap and the sample app's config
REPO="$TMP/app"
git init --quiet -b main "$REPO"
mkdir -p "$REPO/Scripts" "$REPO/.dev"
cp "$SCRIPTS/dev" "$REPO/Scripts/"
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"

# check <name> <expected exit> <expected text, or - for no output at all> <command...>
check() {
  local name="$1" expected_exit="$2" expected_text="$3"
  shift 3
  local output status
  output="$("$@" 2>&1)"
  status=$?
  if [ "$status" -ne "$expected_exit" ] || { [ "$expected_text" = "-" ] && [ -n "$output" ]; } \
    || { [ "$expected_text" != "-" ] && ! grep -qF -- "$expected_text" <<< "$output"; }; then
    echo "FAIL: $name (exit $status; expected exit $expected_exit and \"$expected_text\")"
    echo "$output" | sed 's/^/    /'
    failures=$((failures + 1))
  else
    echo "ok:   $name"
  fi
}

# The hook, given what's on stdin, run from the stand-in, the folder an input without its cwd reads as the call's: a
# denial in a ticket's worktree goes on its run's log, which the checkout running this suite never takes from a case
hook() {
  (cd "$REPO" && ./Scripts/dev pre-tool-use)
}
# The run logs of the checkout running the suite, and of the folder it runs from, as they are
logs() {
  cat "$SCRIPTS"/../.dev/tasks/*/run.jsonl "$PWD"/.dev/tasks/*/run.jsonl 2> /dev/null | cksum
}
LOGS="$(logs)"

# A shell command as each family's PreToolUse hook gets it, run from the folder given or the stand-in's: Claude
# Code's input, and Codex's, with its own fields, and the session's transcript when a third argument names one, where
# Codex gives none for an ephemeral run
claude() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s1", "transcript_path": sys.argv[3],
    "cwd": sys.argv[2], "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": "Bash",
    "tool_input": {"command": sys.argv[1], "description": "Run the command"}}))' \
    "$1" "${2:-$REPO}" "${3:-/tmp/s1.jsonl}" | hook
}
codex() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s2", "transcript_path": sys.argv[3] or None,
    "cwd": sys.argv[2], "hook_event_name": "PreToolUse", "model": "gpt-6.1-sol", "permission_mode": "default",
    "turn_id": "t1", "tool_name": "Bash", "tool_use_id": "u1", "tool_input": {"command": sys.argv[1]}}))' \
    "$1" "${2:-$REPO}" "${3:-}" | hook
}
# codex_patch <line>...: a patch of Codex's apply_patch tool, its lines between the patch's markers, as Codex's
# source builds the hook's input for it: the patch in tool_input.command, from the stand-in's folder
codex_patch() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s2", "transcript_path": None, "cwd": sys.argv[1],
    "hook_event_name": "PreToolUse", "model": "gpt-6.1-sol", "permission_mode": "default", "turn_id": "t1",
    "tool_name": "apply_patch", "tool_use_id": "u2",
    "tool_input": {"command": "\n".join(["*** Begin Patch"] + sys.argv[2:] + ["*** End Patch"])}}))' "$REPO" "$@" | hook
}
# Input given as is
given() {
  printf '%s' "$1" | hook
}

check "Claude's gh pr merge is denied, with the guard's name" 2 \
  "Denied by the flow's guardrails (dev pre-tool-use): Only the developer merges a PR" claude "gh pr merge 13 --squash"
check "Codex's gh pr merge is denied" 2 "Only the developer merges a PR" codex "gh pr merge 13"
check "an approval is denied" 2 "Only the developer approves a PR" codex "gh pr review 13 --approve"
check "a PR outside publish is denied" 2 "A PR opens through ./Scripts/dev publish" claude "gh pr create --fill"
check "the size override is denied" 2 "A size past the limit is the developer's to approve" \
  claude 'PR_SIZE_OVERRIDE="approved" ./Scripts/publish.sh --title T'
check "--no-verify is denied" 2 "--no-verify is the developer's way around the git hooks" codex "git commit --no-verify -m x"
check "and on a merge, which skips pre-merge-commit" 2 "--no-verify is the developer's" claude "git merge --no-verify feat/x"
check "every agent's push is denied, naming the tool's two" 2 \
  "An agent runs no git push: ./Scripts/dev publish pushes a PR's branch, and dev merged dev-flow-work's version tags" codex "git push origin v1"
check "sqlite3 on a simulator's store is denied" 2 "never from sqlite3 on its store" \
  claude 'sqlite3 "$(xcrun simctl get_app_container booted com.example.app data)/Library/default.store" "select 1"'
check "and through a variable the call sets" 2 "never from sqlite3 on its store" \
  codex 'DB=$(xcrun simctl get_app_container booted com.example.app data) && sqlite3 "$DB/Library/default.store" .tables'
check "a reader that names sqlite3 passes" 0 - claude "rg -n sqlite3 Skills; xcrun simctl list devices booted"
check "simctl boot is denied, naming the scripts that boot the checkout's simulator" 2 \
  "A simulator boots through ./Scripts/dev run, which installs the app, or ./Scripts/dev simulators boot" \
  claude "xcrun simctl boot 5C0F7E4A"
check "a call's CRLF line endings are read as the shell runs them" 2 "Only the developer merges a PR" \
  claude "$(printf 'git status\r\ngh pr merge 13')"
check "a merge in a substitution is denied" 2 "Only the developer merges a PR" codex 'echo "$(gh pr merge 1)"'
check "a commit message that names the moves passes" 0 - \
  claude 'git commit -m "Deny gh pr merge, gh pr create and --no-verify"'
check "a literal heredoc passes" 0 - codex "$(printf "cat <<'EOF'\ngh pr merge 1\nEOF")"
check "a command the guard has no rule for passes" 0 - codex "git status && ./Scripts/flow.sh"
check "a call to another tool passes" 0 - given '{"tool_name": "Edit", "tool_input": {"file_path": "a.swift"}}'
check "a Monitor command, as its own call under a matcher that includes Monitor, is read" 2 "Only the developer merges a PR" \
  given '{"tool_name": "Monitor", "tool_input": {"command": "gh pr merge 13", "description": "Merge", "timeout_ms": 60000}}'
check "and a Monitor's WebSocket watch, which runs no shell, passes" 0 - \
  given '{"tool_name": "Monitor", "tool_input": {"ws": {"url": "wss://example.com/events"}, "description": "Events", "timeout_ms": 60000}}'
check "input that isn't JSON is denied" 2 "couldn't read the shell command" given "not json"
check "a shell call without its command is denied" 2 "couldn't read the shell command" \
  given '{"tool_name": "Bash", "tool_input": {}}'
check "no input is denied" 2 "couldn't read the shell command" given ""
check "publish's marker is denied" 2 "DEV_FLOW_PUBLISH is dev publish's own" claude "DEV_FLOW_PUBLISH=1 git push origin HEAD"
check "a guarded word in another shell's program is denied" 2 "The hook doesn't read a program for bash" \
  codex "bash -lc 'gh pr view 13'"

# A task's records change only through the flow's scripts: Claude Code's file tools, Codex's patches and a shell's
# writes into .dev/tasks/ are denied, and a patch the hook can't read is too
records="change only through the flow's scripts"
check "Claude's Write into a task's records is denied" 2 "$records" given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "Write", cwd: $repo, tool_input: {file_path: "\($repo)/.dev/tasks/chore-x.json", content: "{}"}}')"
check "Codex's cp into them is denied" 2 "$records" codex "cp /tmp/forged.json .dev/tasks/chore-x.json"
check "Codex's patch that updates a task's record is denied" 2 "$records" \
  codex_patch "*** Update File: .dev/tasks/chore-x.json" "@@" '-{}' '+{"reviews": []}'
check "one that adds a file elsewhere passes" 0 - codex_patch "*** Add File: Sources/A.swift" "+struct A {}"
check "one that moves a file into them is denied" 2 "$records" \
  codex_patch "*** Update File: notes/x.json" "*** Move to: .dev/tasks/chore-x.json" "@@" "-a" "+b"
check "a patch the hook can't read is denied" 2 "couldn't read the patch" given '{"tool_name": "apply_patch", "tool_input": {}}'
check "a patch given as the input itself is read" 2 "$records" given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "apply_patch", cwd: $repo, tool_input: "*** Begin Patch\n*** Add File: .dev/tasks/x.json\n+{}\n*** End Patch"}')"
check "and so is a CRLF one's padded, lowercase header" 2 "$records" given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "apply_patch", cwd: $repo, tool_input: {command: "*** Begin Patch\r\n  *** add file: .dev/tasks/x.json\r\n+{}\r\n*** End Patch"}}')"
check "a string patch elsewhere passes" 0 - given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "apply_patch", cwd: $repo, tool_input: "*** Begin Patch\n*** Add File: Sources/A.swift\n+struct A {}\n*** End Patch"}')"
check "an rm in a task's records is denied as the developer's" 2 "Removing a task's records in .dev/tasks/" \
  codex "rm -rf .dev/tasks/chore-x"
check "and so is git clean -x, which removes ignored files" 2 "Removing a task's records" claude "git clean -fdx"
check "a reader that names rm or tee there passes" 0 - claude "grep -c tee .dev/tasks/chore-x/run.jsonl; rg -n rm .dev/tasks"
# Codex's input gives its session's folder, not the workdir its call runs in, so its relative record counts anywhere
mkdir -p "$TMP/session"
check "Claude's relative write from a folder with no checkout passes" 0 - claude "echo x > .dev/tasks/chore-x.json" "$TMP/session"
check "Codex's is denied, since its workdir may be a checkout" 2 "or the workdir a Codex call runs in" \
  codex "echo x > .dev/tasks/chore-x.json" "$TMP/session"

# A start the hook lets through is stamped in the worktree its script's path names, from the folder the command
# starts in and a cd before it, with its call as the start gets it and the session whose CLI ran the hook. A denied
# command leaves none, and neither does a folder that isn't a checkout of the flow's
STAMP="$REPO/.dev/tasks/hook-stamp.json"
mkdir -p "$TMP/elsewhere"
check "a start passes the hook" 0 - claude "./Scripts/flow.sh start --model claude-opus-5-5 --no-ticket --context 'a b.md'"
check "which stamps its call and its session in its worktree" 0 true jq -e '. == {call: ["flow", "start", "--model",
  "claude-opus-5-5", "--no-ticket", "--context", "a b.md"], session: "s1"}' "$STAMP"
rm -f "$STAMP"
claude "$REPO/Scripts/task.sh start --model claude-opus-5-5" "$TMP/elsewhere" > /dev/null
check "a start by its script's path, from another folder, is stamped in the script's worktree" 0 true \
  jq -e '.call == ["task", "start", "--model", "claude-opus-5-5"]' "$STAMP"
rm -f "$STAMP"
codex "cd $REPO && ./Scripts/flow.sh start --model gpt-6.1-sol" "$TMP/elsewhere" > /dev/null
check "and one after a cd, from Codex, with its session" 0 true \
  jq -e '. == {call: ["flow", "start", "--model", "gpt-6.1-sol"], session: "s2"}' "$STAMP"
rm -f "$STAMP"
# Codex gives its session's folder, not the call's, so a start by a relative path is denied, naming the absolute one
check "a Codex start by a relative path is denied, naming the absolute path" 2 "its absolute path in Codex" \
  codex "./Scripts/flow.sh start --model gpt-6.1-sol" "$REPO"
check "and leaves no stamp" 0 - find "$REPO/.dev" -name hook-stamp.json
check "and so is one behind a wrapper the hook doesn't read past, from another folder" 2 "its absolute path in Codex" \
  codex "arch -arm64 ./Scripts/dev flow start --model gpt-6.1-sol" "$REPO"
check "which leaves no stamp either" 0 - find "$REPO/.dev" -name hook-stamp.json
codex "$REPO/Scripts/flow.sh start --model gpt-6.1-sol" "$TMP/elsewhere" > /dev/null
check "one by its absolute path is stamped in its worktree" 0 true \
  jq -e '. == {call: ["flow", "start", "--model", "gpt-6.1-sol"], session: "s2"}' "$STAMP"
rm -f "$STAMP"
claude "./Scripts/dev flow start --model claude-opus-5-5" > /dev/null
check "dev flow start is stamped as flow.sh start is" 0 true \
  jq -e '.call == ["flow", "start", "--model", "claude-opus-5-5"]' "$STAMP"
rm -f "$STAMP"
check "a start in a denied command" 2 "Only the developer merges a PR" \
  claude "./Scripts/flow.sh start --model claude-opus-5-5 && gh pr merge 13"
claude "./Scripts/flow.sh start --model claude-opus-5-5" "$TMP/elsewhere" > /dev/null
check "leaves no stamp, nor does a folder with no .dev" 0 - find "$REPO/.dev" "$TMP/elsewhere" -name hook-stamp.json

# A variable or a substitution that holds the start's script's path, set earlier in the same command, leaves the hook
# unable to tell which worktree to stamp, so it denies the start with the fix; one that holds an option is the
# stamp's to take
check "a start whose script's path a variable holds is denied" 2 "The hook can't tell which worktree this start runs in" \
  claude "W=$REPO && \"\$W/Scripts/flow.sh\" start --model claude-opus-5-5 2>&1 | tail -50"
check "and leaves no stamp" 0 - find "$REPO/.dev" -name hook-stamp.json
claude "./Scripts/flow.sh start --model claude-opus-5-5 --ticket \"\$NOTE\"" > /dev/null
check "a start whose option a variable holds is stamped, the option as the hook read it" 0 true \
  jq -e '.call == ["flow", "start", "--model", "claude-opus-5-5", "--ticket", "$NOTE"]' "$STAMP"
rm -f "$STAMP"

# The git hooks, installed in the stand-in as install sets them, with a bare repository as its origin
mkdir -p "$REPO/Scripts/hooks"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$SCRIPTS/hooks/pre-merge-commit" "$REPO/Scripts/hooks/"
printf 'Scripts/\n.dev/\n' >> "$REPO/.git/info/exclude"
git -C "$REPO" config core.hooksPath Scripts/hooks
git init --quiet --bare "$TMP/origin.git"
git -C "$REPO" remote add origin "$TMP/origin.git"

# commit [option]...: an empty commit in the stand-in, through its hooks
commit() {
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Change" "$@"
}
# push [option]...: a push from the stand-in, through its hooks; publish: one with publish's marker
push() {
  git -C "$REPO" push --quiet "$@"
}
publish() {
  DEV_FLOW_PUBLISH=1 git -C "$REPO" push --quiet "$@"
}

check "pre-commit refuses a commit on main" 1 \
  "A commit or merge on 'main' is blocked by the git hooks: main changes only through a merged PR, which the developer merges on GitHub." commit
check "pre-commit's refusal leaves --no-verify to the developer" 1 \
  "for a commit or merge of their own: an agent stops here and tells them." commit
check "--no-verify is the developer's way around pre-commit" 0 - commit --no-verify
git -C "$REPO" branch --quiet -m main master
check "pre-commit refuses a commit on master" 1 "A commit or merge on 'master' is blocked by the git hooks" commit
git -C "$REPO" branch --quiet -m master main
git -C "$REPO" checkout --quiet -b feat/race-screen
check "pre-commit allows a commit on a branch" 0 - commit
git -C "$REPO" checkout --quiet main
check "pre-merge-commit refuses a merge commit on main, for which git runs no pre-commit" 1 \
  "A commit or merge on 'main' is blocked by the git hooks: main changes only through a merged PR, which the developer merges on GitHub." \
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff -m "Merge" feat/race-screen
git -C "$REPO" merge --abort 2> /dev/null
git -C "$REPO" checkout --quiet feat/race-screen
git -C "$REPO" checkout --quiet --detach
check "pre-commit allows a commit on a detached HEAD, as in a rebase" 0 - commit
git -C "$REPO" checkout --quiet feat/race-screen

check "pre-push refuses creating main" 1 \
  "A push to 'main' is blocked by the pre-push hook: main changes only through a merged PR." push origin main
check "pre-push's refusal of main leaves --no-verify to the developer" 1 \
  "for a push of their own: an agent stops here and tells them." push origin main
check "--no-verify is the developer's way around pre-push" 0 - push --no-verify origin main
git -C "$REPO" fetch --quiet origin
check "pre-push refuses a fast-forward of main" 1 "A push to 'main' is blocked" push origin HEAD:main
check "even with publish's marker" 1 "A push to 'main' is blocked" publish origin HEAD:main
check "pre-push refuses deleting main" 1 "A push to 'main' is blocked" push origin --delete main
check "pre-push refuses a branch push publish didn't make" 1 \
  "A branch push goes through ./Scripts/dev publish, which pushes the candidate S8 passed" push origin HEAD
check "and its refusal leaves --no-verify to the developer" 1 \
  "for a push of their own: an agent stops here and tells them." push origin HEAD
check "and passes publish's, after its size check" 0 "PR size: 0 / 300" publish origin HEAD
check "pre-push lets a branch's deletion through" 0 - push origin --delete feat/race-screen
git -C "$REPO" tag v1
check "pre-push lets a tag through" 0 - push origin v1

# dev-flow-work's own checkout, the one with its tool's sources, runs no git hook's check: only the projects on the
# flow are held to them
mkdir -p "$REPO/Sources/DevFlow" && touch "$REPO/Sources/DevFlow/Tool.swift"
git -C "$REPO" checkout --quiet main
check "In dev-flow-work's own checkout, pre-commit passes a commit on main" 0 - commit
git -C "$REPO" checkout --quiet feat/race-screen
check "and pre-push a branch push publish didn't make" 0 - push origin HEAD:refs/heads/feat/own
rm -r "$REPO/Sources"
check "A project's checkout still has that push refused" 1 "A branch push goes through ./Scripts/dev publish" \
  push origin HEAD:refs/heads/feat/project

# In every checkout, a worktree's hooks run the main checkout's tool on the worktree, with DEV_FLOW_ROOT at its top,
# and never the worktree's own: dev-flow-work's, as the stand-in is, with no Scripts/Tool/Package.swift, and a project's,
# with its own. Each tool says here which ran, and where
mv "$REPO/Scripts/dev" "$REPO/Scripts/dev.bootstrap"
printf '#!/bin/bash\necho "main checkout: $DEV_FLOW_ROOT $1" >> "%s/tools.log"\nexec "$(dirname "$0")/dev.bootstrap" "$@"\n' \
  "$TMP" > "$REPO/Scripts/dev"
git -C "$REPO" worktree add --quiet -b master "$TMP/wt"
mkdir -p "$TMP/wt/Scripts/hooks"
cp "$REPO/Scripts/hooks/"* "$TMP/wt/Scripts/hooks/"
printf '#!/bin/bash\necho "worktree: $1" >> "%s/tools.log"\n' "$TMP" > "$TMP/wt/Scripts/dev"
chmod +x "$REPO/Scripts/dev" "$TMP/wt/Scripts/dev"
check "a worktree's commit on master is refused by the main checkout's tool" 1 \
  "A commit or merge on 'master' is blocked by the git hooks" \
  git -C "$TMP/wt" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m x
check "and its push by the same tool's pre-push" 1 "A branch push goes through ./Scripts/dev publish" \
  git -C "$TMP/wt" push --quiet origin HEAD:refs/heads/feat/wt
WT="$(cd "$TMP/wt" && pwd -P)"
check "both ran on the worktree, and the worktree's own tool didn't" 0 - test "$(cat "$TMP/tools.log")" \
  = "$(printf 'main checkout: %s pre-commit\nmain checkout: %s pre-push' "$WT" "$WT")"
mkdir -p "$TMP/wt/Scripts/Tool" && touch "$TMP/wt/Scripts/Tool/Package.swift" && rm "$TMP/tools.log"
check "a project's worktree, with a Scripts/Tool of its own, has its commit refused by the main checkout's tool too" 1 \
  "A commit or merge on 'master' is blocked by the git hooks" \
  git -C "$TMP/wt" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m x
check "and never by its own" 0 - test "$(cat "$TMP/tools.log")" = "main checkout: $WT pre-commit"
git -C "$REPO" worktree remove --force "$TMP/wt"
git -C "$REPO" branch --quiet -D master
mv "$REPO/Scripts/dev.bootstrap" "$REPO/Scripts/dev"

# The audit of 3.0.0: a guarded variable behind any wrapper, a cd after a reserved word, a task folder only beside a
# config, arithmetic's <<, and gh api's write forms only
for wrapped in "nohup env DEV_FLOW_PUBLISH=1 git push origin HEAD" "exec env DEV_FLOW_PUBLISH=1 git push origin HEAD" \
  "xargs env PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh" "mise exec -- env PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh" \
  "caffeinate -i env PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh" "sudo -E PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh" \
  "sudo -u root PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh" "sudo --user root DEV_FLOW_PUBLISH=1 git push origin HEAD" \
  "sudo --user root PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh"; do
  check "a guarded variable behind a wrapper is denied: $wrapped" 2 "Denied by the flow's guardrails" claude "$wrapped"
done
check "a cd after { is followed into the task's records" 2 "$records" claude '{ cd .dev/tasks; echo x > t.json; }'
check "a cd after if is followed too" 2 "$records" claude 'if cd .dev/tasks; then echo x > t.json; fi'
check "a cd after do is followed too" 2 "$records" claude 'for t in 1; do cd .dev/tasks; cp /tmp/f.json x.json; done'
mkdir -p "$TMP/fixture/.dev/tasks"
check "a .dev/tasks with no config beside it is no task's, such as a fixture's" 0 - \
  claude "echo '{}' > $TMP/fixture/.dev/tasks/state.json"
check "one whose folder doesn't exist yet counts, saying how a fixture's is made" 2 \
  "for a fixture's, make the folder first in a call of its own, then name it by its path written out" \
  claude "mkdir -p $TMP/new-fixture/.dev/tasks && echo '{}' > $TMP/new-fixture/.dev/tasks/state.json"
check "time -p before a guarded assignment is read as the shell does" 2 "A size past the limit is the developer's to approve" \
  codex "time -p PR_SIZE_OVERRIDE=approved ./Scripts/pr-size.sh"
check "and an assignment before a cd" 2 "$records" claude "CDPATH= cd .dev/tasks && echo '{}' > chore-x.json"
check "arithmetic's << is a shift, not a heredoc" 0 - claude '(( n = 1 << 3 )); git status'
check "arithmetic holding a substitution is read as any command" 2 "Only the developer merges a PR" \
  claude '(( $(gh pr merge 42) ))'
check "nested subshells written ((…); (…)) aren't arithmetic, and are read as commands" 2 "Only the developer merges a PR" \
  claude '((gh pr merge 1); (true))'
check "nor is one that writes a task's records" 2 "$records" claude '((true); (echo x > .dev/tasks/t.json))'
# gh api naming a merge or an approval passes only as a plain read: no method, field or input option in any
# spelling, and not GraphQL, whose reads and writes share one form, as the developer chose ("Fail closed, simpler")
for read in "gh api repos/o/r/pulls/1 --jq .merged" "gh api repos/o/r/pulls/1/reviews --jq '.[] | select(.state == \"APPROVED\")'" \
  "gh api repos/o/r/pulls/1 --jq '{mergePullRequest: .merged}'" "gh api -i repos/o/r/pulls/1/merge"; do
  check "gh api reading a PR's merge or reviews over REST passes: $read" 0 - claude "$read"
done
for write in "gh api -X PUT repos/o/r/pulls/1/merge" "gh api repos/o/r/pulls/1/merge -f merge_method=squash" \
  "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'" \
  "gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"x\"}) { clientMutationId } }'" \
  "gh api repos/o/r/pulls/1/reviews -f event=APPROVE" "gh api -XPUT repos/o/r/pulls/1/merge" \
  "gh api --method=PUT repos/o/r/pulls/1/merge" "gh api repos/o/r/pulls/1/merge -fmerge_method=squash" \
  "gh api repos/o/r/pulls/1/reviews -fevent=APPROVE" "gh api repos/o/r/pulls/1/reviews --field=event=APPROVE" \
  "gh api -iXPUT repos/o/r/pulls/1/merge" "gh api -if event=APPROVE repos/o/r/pulls/1/reviews" \
  "gh api -X=PUT repos/o/r/pulls/1/merge" "gh api graphql -F query=@merge.graphql" \
  "gh api graphql -f=query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'" \
  "gh api graphql -f query='# \"\"\"
mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }
# \"\"\"'" \
  "gh api graphql -f query='query { repository(owner: \"o\", name: \"r\") { pullRequest(number: 1) { mergeable } } }'"; do
  check "gh api that could merge or approve is denied: $write" 2 "only the developer merges, approves or queues a PR" \
    claude "$write"
done
# Beside them, the writes that open a PR, write a branch or a tag, or queue a merge, as the developer chose on
# 2026-11-13, while a comment or a reply passes whatever it names, and so does a review's body
for write in "gh api repos/{owner}/{repo}/pulls -f title=T -f head=fix/x -f base=main" \
  "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA==" \
  "gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc" "gh api repos/o/r/git/refs -f ref=refs/tags/v2 -f sha=abc" \
  "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'" \
  "gh api -X POST repos/o/r/git/refs --input /tmp/payload.json" "gh api repos/o/r/releases -f tag_name=v2"; do
  check "gh api that could open a PR, write a branch or a tag, or queue a merge is denied: $write" 2 \
    "only dev publish opens one, and no agent writes a branch, main or master included, or a tag" codex "$write"
done
check "a release, which creates its tag, is denied" 2 "dev merged tags dev-flow-work's versions" claude "gh release create v2"
for comment in "gh api repos/o/r/issues/70/comments -f body='Rebased; it merges cleanly now'" \
  "gh api repos/o/r/pulls/70/comments/99/replies -f body='Fixed: merged.sh now tags the merge'" \
  "gh api repos/o/r/pulls/1/reviews -f event=COMMENT -f body='Please approve after CI passes'" \
  "gh api repos/o/r/pulls/1/reviews -f event=COMMENT -fbody=approve" \
  "gh api repos/o/r/pulls/1/reviews -f event=COMMENT --raw-field=body=approve"; do
  check "a comment, a reply or a review's body passes whatever it names: $comment" 0 - claude "$comment"
done
# An endpoint is read by its path, so a query, a fragment or a host hides no move, and only gh api's endpoint makes a
# call a comment's: an option's value shaped like one, such as a --jq's, doesn't
for write in "gh api -X POST 'repos/o/r/pulls?x=1' -f title=t -f head=h -f base=main" \
  "gh api -X POST 'repos/o/r/releases?x=1' -f tag_name=v9" \
  "gh api -X POST 'https://api.github.com/repos/o/r/pulls?x=1' -f title=t -f head=h -f base=main" \
  "gh api -X PUT repos/o/r/pulls/1/merge -q repos/o/r/issues/1/comments"; do
  check "gh api whose endpoint has a query or a host, or a comment's shape elsewhere, is denied: $write" 2 \
    "Through gh api too, only the developer merges" claude "$write"
done
check "a comment at its full URL passes whatever it names" 0 - claude \
  "gh api https://api.github.com/repos/o/r/pulls/70/comments -f body=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4"

# A reason that records the developer's words is checked against the session's transcript, each CLI's as it writes
# its own: found in what they typed or answered in the turn, it passes, and found in none, or unread, it's denied
SAID="$TMP/claude.jsonl"
python3 -I -c 'import json
question = "F2 is a Medium finding. Fix it, or accept its risk?"
entries = [
  {"type": "user", "origin": {"kind": "human"}, "message": {"role": "user", "content": "Yes, delete the branch"}},
  {"type": "user", "origin": {"kind": "human"}, "message": {"role": "user", "content": "Address my PR comments"}},
  {"type": "assistant", "message": {"role": "assistant", "content": [
    {"type": "tool_use", "id": "toolu_1", "name": "AskUserQuestion", "input": {"questions": [{"question": question}]}}]}},
  {"type": "user", "toolUseResult": {"questions": [{"question": question}],
    "answers": {question: "Accept the risk (Recommended)"}}, "message": {"role": "user", "content": [
    {"type": "tool_result", "tool_use_id": "toolu_1", "content": "Your questions have been answered: " + question}]}},
  {"type": "user", "origin": {"kind": "task-notification"}, "message": {"role": "user", "content": "A check ended"}},
]
print("\n".join(json.dumps(entry) for entry in entries))' > "$SAID"
decide="./Scripts/task.sh decide F2 accept --reason"
check "Claude's record of a decision with the option the developer picked passes" 0 - \
  claude "$decide \"Accept the risk (Recommended)\"" "$REPO" "$SAID"
check "and of an answer, in the words they typed, whatever their case" 0 - \
  claude "./Scripts/dev task answer 1 --reason \"address my PR comments\"" "$REPO" "$SAID"
check "a paraphrase of their answer is denied, naming the words and what to do" 2 \
  "dev task decide records the developer's words, and \"The developer accepts the risk\" is in none of their messages or answers of this turn. Ask the developer, or quote their words exactly" \
  claude "$decide \"The developer accepts the risk\"" "$REPO" "$SAID"
check "and so is one behind a wrapper the hook doesn't read past" 2 \
  "dev task decide records the developer's words, and \"The developer accepts the risk\" is in none" \
  claude "stdbuf -oL $decide \"The developer accepts the risk\"" "$REPO" "$SAID"
check "their words of an earlier message are denied" 2 "dev approved records the developer's words, and \"Yes, delete the branch\" is in none" \
  claude "./Scripts/approved.sh --reason \"Yes, delete the branch\" -- git push origin --delete feat/old" "$REPO" "$SAID"
check "the question's own text is denied" 2 "dev task answer records the developer's words" \
  claude "./Scripts/task.sh answer 1 --reason \"Fix it, or accept its risk?\"" "$REPO" "$SAID"
check "a stage's skip in words they didn't say is denied" 2 "dev task stage records the developer's words" \
  claude "git status && ./Scripts/task.sh stage S7 skipped --reason \"Skip the review\"" "$REPO" "$SAID"
check "a reason a variable holds is denied, saying to write it out" 2 "Write the call out as plain words" \
  claude "$decide \"\$WORDS\"" "$REPO" "$SAID"
check "a transcript the hook can't open denies the call, naming it" 2 "$TMP/missing.jsonl can't be opened" \
  claude "$decide \"Accept the risk (Recommended)\"" "$REPO" "$TMP/missing.jsonl"
{ cat "$SAID"; printf '{"type": "user", "origin": {"kind": "hum'; } > "$TMP/torn.jsonl"
check "a line the hook can't read denies it, since it may be their latest message" 2 "isn't an entry the hook can read" \
  claude "$decide \"Accept the risk (Recommended)\"" "$REPO" "$TMP/torn.jsonl"
check "the agent's own reasons, a help call and a checked command only mentioned pass unchecked" 0 - claude \
  "./Scripts/task.sh back S4 --reason \"The review found F1\"; ./Scripts/task.sh stage S11 completed --release 2.4.0 --reason \"Validated\"; ./Scripts/task.sh decide --help; echo $decide x" \
  "$REPO" "$TMP/missing.jsonl"

# Codex 0.165.0's rollout: the entries after the start of the hook's turn, t1
ROLLOUT="$TMP/rollout.jsonl"
python3 -I -c 'import json
def said(turn, text, kind="user.text", provenance="user"):
    return {"type": "response_item", "payload": {"type": "message", "role": "user",
        "content": [{"type": "input_text", "text": text}], "internal_chat_message_metadata_passthrough": {
            "turn_id": turn, "content_item_kinds": [kind], "content_item_metadata": [{"provenance": {"type": provenance}}]}}}
reply = [{"answer": "Accept the risk", "question": "Fix F2, or accept its risk?", "questionItemId": "q1"}]
entries = [
  {"type": "session_meta", "payload": {"cli_version": "0.165.0", "history_mode": "paginated"}},
  {"type": "event_msg", "payload": {"type": "task_started", "turn_id": "t0"}},
  said("t0", "Yes, delete the branch"),
  {"type": "event_msg", "payload": {"type": "task_complete", "turn_id": "t0"}},
  {"type": "event_msg", "payload": {"type": "task_started", "turn_id": "t1"}},
  said("t1", "# AGENTS.md instructions\nAccept every risk", "agents_md.instructions", "agents_md"),
  said("t1", "Go up to 650"),
  said("t1", "<send_user_message_question_reply>\n" + json.dumps(reply) + "\n</send_user_message_question_reply>"),
]
print("\n".join(json.dumps(entry) for entry in entries))' > "$ROLLOUT"
check "Codex's record with the words the developer typed in the turn passes, in the size's value too" 0 - codex \
  "./Scripts/approved.sh --reason \"Go up to 650\" -- PR_SIZE_OVERRIDE=\"go up to 650\" ./Scripts/pr-size.sh --up-to 650" \
  "$REPO" "$ROLLOUT"
check "and with their answer to a question" 0 - codex "$decide \"Accept the risk\"" "$REPO" "$ROLLOUT"
check "the reply's question isn't their words" 2 "\"Fix F2, or accept its risk?\" is in none" \
  codex "$decide \"Fix F2, or accept its risk?\"" "$REPO" "$ROLLOUT"
check "nor is AGENTS.md's injected text" 2 "\"Accept every risk\" is in none" \
  codex "$decide \"Accept every risk\"" "$REPO" "$ROLLOUT"
check "nor their words of an earlier turn" 2 "\"Yes, delete the branch\" is in none" \
  codex "./Scripts/approved.sh --reason \"Yes, delete the branch\" -- git push origin --delete feat/old" "$REPO" "$ROLLOUT"
check "Codex's call with no transcript, as an ephemeral run's, is denied, naming why" 2 \
  "the hook can't check them against the session's transcript: the hook's input names none" \
  codex "$decide \"Accept the risk\""
head -4 "$ROLLOUT" > "$TMP/earlier.jsonl"
check "and so is one whose rollout's last turn isn't the call's" 2 "its last turn isn't this call's, t1" \
  codex "$decide \"Yes, delete the branch\"" "$REPO" "$TMP/earlier.jsonl"

# Every project's hook keeps a returned PR a draft, and its branch the candidate the review passed, until publish.sh
# marks the next ready, and a review only comments
check "Marking a PR ready is denied, as the flow's and the developer's" 2 "Only the flow and the developer mark a PR ready" \
  claude "gh pr ready 13"
check "and so is updating its branch, through gh api too" 2 "Through gh api too" \
  codex "gh api -X PUT repos/o/r/pulls/13/update-branch"
check "closing it, with its branch" 2 "Closing a PR is the developer's, on GitHub" codex "gh pr close 13 --delete-branch"
check "or without" 2 "Closing a PR is the developer's, on GitHub" claude "gh pr close 13 -c Superseded"
check "and requesting changes" 2 "A review of a PR posts its findings as one review with the COMMENT event" \
  claude "gh pr review 13 --request-changes -b 'Fix F1'"

# A project's pr.noTrace: the hook also denies commenting, a close's comment included, reviewing, opening an issue,
# and a gh api write, for both families. Without it, a comment, a review and an issue pass
trace="This project's agents leave no trace on GitHub (pr.noTrace)"
check "Without pr.noTrace, a review that comments passes" 0 - claude "gh pr review 13 --comment -b ok"
check "and so does a comment" 0 - codex "gh pr comment 13 --body ok"
check "and an issue opened" 0 - claude "gh issue create --title x --body ok"
jq '.pr.noTrace = true' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
check "With pr.noTrace, Claude's issue opened is denied" 2 "$trace" claude "gh issue create --title x --body ok"
check "and Codex's" 2 "$trace" codex "gh issue create -t x -b ok"
check "So is a close's comment" 2 "$trace" codex "gh issue close 13 --comment Done"
check "while a close without one passes" 0 - claude "gh issue close 13 -r completed"
check "A comment on a PR is denied" 2 "$trace" codex "gh pr comment 13 --body ok"
check "as an issue's too, which a PR takes" 2 "$trace" claude "gh issue comment 13 --body ok"
check "A review is denied, whatever its kind" 2 "$trace" claude "gh pr review 13 --comment -b ok"
check "A comment through gh api is denied" 2 "$trace" codex "gh api repos/o/r/issues/13/comments -f body=ok"
check "and a review through it" 2 "$trace" claude "gh api -X POST repos/o/r/pulls/13/reviews"
check "GraphQL is denied whole, where marking a PR ready lives" 2 "$trace" \
  codex "gh api graphql -f query='query { viewer { login } }'"
check "A merge keeps its own denial" 2 "Only the developer merges a PR" claude "gh pr merge 13"
check "Reading a PR still passes" 0 - codex "gh pr view 13 --json state,title"
check "and so does a plain read through gh api" 0 - claude "gh api repos/o/r/pulls/13/comments"
# Every checkout's hook runs the main checkout's tool. A worktree's own, as an earlier version's entry ran it, reads
# the option from the main checkout too, which a worktree whose own config leaves it out, or turns it off, doesn't
# loosen
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit --quiet --allow-empty -m base
git -C "$REPO" worktree add --quiet -b feat/trace "$TMP/worktree"
mkdir -p "$TMP/worktree/Scripts" "$TMP/worktree/.dev"
cp "$SCRIPTS/dev" "$TMP/worktree/Scripts/"
# from_worktree <command>: Claude Code's call as the worktree's own hook gets it
from_worktree() {
  jq -nc --arg command "$1" --arg cwd "$TMP/worktree" \
    '{session_id: "s1", cwd: $cwd, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $command}}' \
    | (cd "$TMP/worktree" && ./Scripts/dev pre-tool-use)
}
check "A worktree with no config of its own follows the main checkout's pr.noTrace" 2 "$trace" \
  from_worktree "gh issue comment 13 -b ok"
cp "$SCRIPTS/tests/config.json" "$TMP/worktree/.dev/config.json"
check "and so does one whose config leaves it out" 2 "$trace" from_worktree "gh pr comment 13 -b ok"
jq '.pr.noTrace = false' "$SCRIPTS/tests/config.json" > "$TMP/worktree/.dev/config.json"
check "or turns it off" 2 "$trace" from_worktree "gh pr review 13 --comment -b ok"
jq '.pr.noTrace = true' "$SCRIPTS/tests/config.json" > "$TMP/worktree/.dev/config.json"
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"
check "A worktree's own pr.noTrace doesn't turn it on either: the main checkout's is the project's" 0 - \
  from_worktree "gh pr comment 13 -b ok"

# The main checkout's deploy step: the hook denies each program it runs, past its setup, from the main checkout and
# from a worktree, whose own config doesn't loosen it
deploy="The project's deploy step ships a release, which is the developer's"
jq '.steps.deploy = "export DEPLOY_ENV=production && ./Scripts/deploy.sh"' "$SCRIPTS/tests/config.json" \
  > "$REPO/.dev/config.json"
check "The deploy step's program is denied to Claude" 2 "$deploy" claude "./Scripts/deploy.sh"
check "and to Codex, run by bash with more words" 2 "$deploy" codex "bash Scripts/deploy.sh --verbose"
check "and from a worktree, whose own config skips it" 2 "$deploy" from_worktree "./Scripts/deploy.sh"
check "The step's setup passes" 0 - claude "export DEPLOY_ENV=production"
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"
check "A project that skips its deploy has none denied" 0 - claude "./Scripts/deploy.sh"

# dev-flow-work's own checkout, its config and its tool's sources, runs no guard: only the projects on the flow are
# held to it. A call there that names a project's checkout is read as any other
FRAMEWORK="$TMP/dev-flow-work"
mkdir -p "$FRAMEWORK/.dev" "$FRAMEWORK/Sources/DevFlow" && echo "{}" > "$FRAMEWORK/.dev/config.json"
touch "$FRAMEWORK/Sources/DevFlow/Tool.swift"
check "In dev-flow-work's own checkout, a merge passes" 0 - claude "gh pr merge 13 --squash" "$FRAMEWORK"
check "and so do an agent's push, a PR outside publish, a ready mark, and a task's records' and a worktree's removal" \
  0 - codex "git push -u origin feat/x && gh pr create --fill && gh pr ready 13 && rm -rf .dev/tasks \
    && git worktree remove .worktrees/x" "$FRAMEWORK"
check "and a file tool's write of a task's record" 0 - given "$(jq -nc --arg root "$FRAMEWORK" \
  '{tool_name: "Write", cwd: $root, tool_input: {file_path: "\($root)/.dev/tasks/chore-x.json", content: "{}"}}')"
check "but not a push it makes in a project's checkout" 2 "An agent runs no git push" \
  claude "git -C $REPO push origin feat/x" "$FRAMEWORK"
check "nor a merge in a project's checkout, made from dev-flow-work's" 2 "Only the developer merges a PR" \
  claude "cd $REPO && gh pr merge 13" "$FRAMEWORK"
# A project's checkout named any way git takes a path keeps the guard, for both families: an option's value, an
# assignment's, chained -C options, each read from the one before, and a path read from the folder they give
for family in claude codex; do
  check "nor $family's push of a project's checkout an option's value names" 2 "An agent runs no git push" \
    "$family" "git --git-dir=$REPO/.git push origin HEAD" "$FRAMEWORK"
  check "nor one an assignment names" 2 "Denied by the flow's guardrails" \
    "$family" "GIT_DIR=$REPO/.git git push origin HEAD" "$FRAMEWORK"
  check "nor one chained -C options name" 2 "An agent runs no git push" \
    "$family" "git -C $TMP -C app push origin HEAD" "$FRAMEWORK"
  check "nor one a -C with its folder attached names" 2 "Denied by the flow's guardrails" \
    "$family" "git -C$REPO push origin HEAD" "$FRAMEWORK"
  check "nor one an option's relative value names, read from -C's folder" 2 "An agent runs no git push" \
    "$family" "git -C $TMP --git-dir=app/.git push origin HEAD" "$FRAMEWORK"
  check "nor one a separate word names, read from -C's folder" 2 "An agent runs no git push" \
    "$family" "git -C $TMP --git-dir app/.git push origin HEAD" "$FRAMEWORK"
  check "nor one a relative value names before the -C it's read from" 2 "An agent runs no git push" \
    "$family" "git --git-dir=app/.git -C $TMP push origin HEAD" "$FRAMEWORK"
  check "nor one a separate word names before its -C" 2 "An agent runs no git push" \
    "$family" "git --git-dir app/.git -C $TMP push origin HEAD" "$FRAMEWORK"
done
check "An option's value that names dev-flow-work's own checkout still passes" 0 - \
  claude "git --git-dir=$FRAMEWORK/.git push origin HEAD" "$FRAMEWORK"
check "nor a file tool's write of a project's task record" 2 "Denied by the flow's guardrails" given "$(jq -nc \
  --arg root "$FRAMEWORK" --arg repo "$REPO" \
  '{tool_name: "Write", cwd: $root, tool_input: {file_path: "\($repo)/.dev/tasks/chore-x.json", content: "{}"}}')"

check "No case logs a denial on a task of the checkout running the suite" 0 - test "$(logs)" = "$LOGS"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All guardrails tests passed"
else
  echo "$failures guardrails test(s) failed"
  exit 1
fi
