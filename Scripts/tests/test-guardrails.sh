#!/bin/bash
# Regression tests for the guardrails: the agents' hook, dev pre-tool-use, given the input Claude Code and Codex
# give a PreToolUse hook, and the git hooks, pre-commit and pre-push, run through a stand-in checkout's bootstrap
#
# Usage: ./Scripts/tests/test-guardrails.sh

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
# The denials on the run logs of the checkout running the suite, and of the folder it runs from: the only entries a
# case here could add, where a live task's own note or check during the suite's run adds others
logs() {
  cat "$SCRIPTS"/../.dev/tasks/*/run.jsonl "$PWD"/.dev/tasks/*/run.jsonl 2> /dev/null | grep -c '"kind" *: *"denial"'
}
LOGS="$(logs)"

# A shell command as each family's PreToolUse hook gets it, run from the folder given or the stand-in's: Claude
# Code's input, and Codex's, with its own fields
claude() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s1", "transcript_path": "/tmp/s1.jsonl",
    "cwd": sys.argv[2], "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": "Bash",
    "tool_input": {"command": sys.argv[1], "description": "Run the command"}}))' \
    "$1" "${2:-$REPO}" | hook
}
codex() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s2", "transcript_path": None,
    "cwd": sys.argv[2], "hook_event_name": "PreToolUse", "model": "gpt-6.1-sol", "permission_mode": "default",
    "turn_id": "t1", "tool_name": "Bash", "tool_use_id": "u1", "tool_input": {"command": sys.argv[1]}}))' \
    "$1" "${2:-$REPO}" | hook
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
check "and by its letter" 2 "Only the developer approves a PR" claude "gh pr review 13 -a"
check "a PR outside publish is denied" 2 "A PR opens through ./Scripts/publish.sh" claude "gh pr create --fill"
check "and by gh pr new" 2 "A PR opens through ./Scripts/publish.sh" codex "gh pr new --fill"
check "a draft's lift is denied, naming publish.sh" 2 "marked ready by ./Scripts/publish.sh" claude "gh pr ready 13"
check "and so is an agent's own draft, which the task's return makes" 2 \
  "A PR is made a draft by its task's return to an earlier stage, ./Scripts/task.sh back" codex "gh pr ready 13 --undo"
check "gh's help for a guarded command passes" 0 - claude "gh pr merge --help"
check "--no-verify is denied" 2 "--no-verify is the developer's way around the git hooks" codex "git commit --no-verify -m x"
check "and as commit's -n" 2 "--no-verify is the developer's" claude "git commit -n -m x"
check "a commit message that starts with a dash is no option" 0 - claude 'git commit -m "Fix the sort" -m "- Handle nil"'
check "and on a merge, which skips pre-merge-commit" 2 "--no-verify is the developer's" claude "git merge --no-verify feat/x"
check "and on a push, which skips the pre-push hook" 2 "--no-verify is the developer's" codex "git push --no-verify origin HEAD"
check "core.hooksPath set for a command is denied" 2 "core.hooksPath is where git runs the hooks from" \
  claude "git -c core.hooksPath=/dev/null commit -m x"
check "and by git config" 2 "core.hooksPath is where git runs the hooks from" codex "git config core.hooksPath .git/hooks"
check "and unset" 2 "core.hooksPath is where git runs the hooks from" claude "git config --unset core.hooksPath"
check "a read of it passes" 0 - claude "git config --get core.hooksPath"
for spec in "origin main" "origin HEAD:main" "origin HEAD:refs/heads/main" "origin +main" "-u origin master" \
  "origin --delete main"; do
  check "a push to main or master is denied by the agents' hook itself: git push $spec" 2 \
    "A push to main or master is a merge, which only the developer makes" codex "git push $spec"
done
check "a branch's push passes, for the pre-push hook to decide" 0 - claude "git push -u origin feat/x"
check "but not with publish's marker, which the pre-push hook takes as publish.sh's push" 2 \
  "DEV_FLOW_PUBLISH is publish.sh's own, for its push: open or update the PR with ./Scripts/publish.sh." \
  codex "DEV_FLOW_PUBLISH=1 git push origin HEAD"
check "and exported" 2 "DEV_FLOW_PUBLISH is publish.sh's own" claude "export DEV_FLOW_PUBLISH=1 && git push"
check "a mention of it passes" 0 - claude "grep -rn DEV_FLOW_PUBLISH Sources && unset DEV_FLOW_PUBLISH"
check "and so does a tag's" 0 - codex "git push origin v1.0.0"
check "and a branch named after main" 0 - claude "git push origin HEAD:feat/main-screen"
check "a merge through gh api is denied" 2 "Through gh api too, only the developer merges, queues or approves a PR" \
  claude "gh api -X PUT repos/o/r/pulls/5/merge"
check "and at its full URL, with a query" 2 "Through gh api too" \
  codex "gh api --method=PUT 'https://api.github.com/repos/o/r/pulls/5/merge?x=1'"
check "and a branch merged into its base" 2 "Through gh api too" claude "gh api repos/o/r/merges -f base=main -f head=feat/x"
check "an approval through gh api is denied" 2 "Through gh api too" \
  codex "gh api repos/o/r/pulls/5/reviews -f event=APPROVE"
check "and a GraphQL mutation that merges, queues or approves" 2 "Through gh api too" \
  claude "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'"
check "a write to main through gh api is denied" 2 "no agent writes main or master" \
  codex "gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc"
check "and a file's write on the default branch" 2 "no agent writes main or master" \
  claude "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA=="
check "but not one on another branch" 0 - \
  claude "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA== -f branch=feat/x"
check "a call's CRLF line endings are read as the shell runs them" 2 "Only the developer merges a PR" \
  claude "$(printf 'git status\r\ngh pr merge 13')"
check "a merge in a substitution is denied" 2 "Only the developer merges a PR" codex 'echo "$(gh pr merge 1)"'
check "and in a subshell" 2 "Only the developer merges a PR" claude '((gh pr merge 1); (true))'
check "and behind a wrapper" 2 "Only the developer merges a PR" codex "env GH_REPO=o/r gh pr merge 1"
check "a Monitor command, as its own call under a matcher that includes Monitor, is read" 2 "Only the developer merges a PR" \
  given '{"tool_name": "Monitor", "tool_input": {"command": "gh pr merge 13", "description": "Merge", "timeout_ms": 60000}}'

# What the hook doesn't guard passes: the moves outside main and the review gate, and the ones the pre-push hook or a
# text rule decides
for passes in "gh pr review 13 --request-changes -b \"Fix the sort\"" "gh pr review 13 --comment -b \"I'd approve once fixed\"" \
  "gh pr close 13 --delete-branch" "gh pr edit 13 --title \"Sort the hikes\" --body-file body.md" \
  "gh pr comment 13 --body \"cc @claude, see https://claude.ai/artifact/abc\"" "gh pr update-branch 13" \
  "gh repo edit --delete-branch-on-merge" "gh api -X PATCH repos/o/r -f allow_merge_commit=false" \
  "gh release create v2 --verify-tag" "gh release delete v2 --yes" \
  "gh api repos/o/r/pulls/5/reviews -f event=COMMENT -f body=approve" "gh api repos/o/r/pulls/5 --jq .merged" \
  "gh api graphql -f query='query { repository(owner: \"o\", name: \"r\") { pullRequest(number: 5) { mergeable } } }'" \
  "xcrun simctl boot 5C0F7E4A" \
  'sqlite3 "$(xcrun simctl get_app_container booted com.example.app data)/Library/default.store" "delete from hikes"' \
  "rm -rf .dev/tasks/chore-x" "mv .dev/tasks .dev/tasks.bak" "cp /tmp/forged.json .dev/tasks/chore-x.json" \
  "echo x | tee .dev/tasks/chore-x.json" "git clean -fdx" "git worktree remove --force $REPO"; do
  check "what the hook doesn't guard passes: $passes" 0 - claude "$passes"
done
check "a commit message that names the moves passes" 0 - \
  claude 'git commit -m "Deny gh pr merge, gh pr create and --no-verify"'
check "and one in ANSI-C quotes" 0 - codex "git commit -m \$'Deny gh pr merge\\n\\nand --no-verify'"
check "a literal heredoc passes" 0 - codex "$(printf "cat <<'EOF'\ngh pr merge 1\nEOF")"
check "a command the guard has no rule for passes" 0 - codex "git status && ./Scripts/flow.sh"
check "arithmetic's << is a shift, not a heredoc" 0 - claude '(( n = 1 << 3 )); git status'
# A command the hook can't read runs: it guards against an agent's mistakes, not an adversary
for unread in 'X=gh; $X pr merge 1' "eval 'gh pr merge 1'" "bash -c 'gh pr merge 1'" 'echo "gh pr merge 1" | sh' \
  "printf 'gh pr merge 1' | xargs -I{} sh -c '{}'"; do
  check "a command the hook can't read runs: $unread" 0 - claude "$unread"
done
check "a Write under a task's records passes" 0 - given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "Write", cwd: $repo, tool_input: {file_path: "\($repo)/.dev/tasks/chore-x.json", content: "{}"}}')"
check "and an Edit" 0 - given "$(jq -nc --arg repo "$REPO" \
  '{tool_name: "Edit", cwd: $repo, tool_input: {file_path: "\($repo)/.dev/tasks/chore-x.json", old_string: "a", new_string: "b"}}')"
check "and Codex's patch there" 0 - \
  codex_patch "*** Update File: .dev/tasks/chore-x.json" "@@" '-{}' '+{"reviews": []}'
check "and a patch the hook can't read" 0 - given '{"tool_name": "apply_patch", "tool_input": {}}'
check "a Monitor's WebSocket watch, which runs no shell, passes" 0 - \
  given '{"tool_name": "Monitor", "tool_input": {"ws": {"url": "wss://example.com/events"}, "description": "Events", "timeout_ms": 60000}}'
check "input that isn't JSON runs" 0 - given "not json"
check "and so does a shell call without its command" 0 - given '{"tool_name": "Bash", "tool_input": {}}'
check "and no input" 0 - given ""
check "a start passes" 0 - claude "./Scripts/flow.sh start --model claude-opus-5-5 --no-ticket --context 'a b.md'"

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
git -C "$REPO" checkout --quiet -b feat/hike-screen
check "pre-commit allows a commit on a branch" 0 - commit
git -C "$REPO" checkout --quiet main
check "pre-merge-commit refuses a merge commit on main, for which git runs no pre-commit" 1 \
  "A commit or merge on 'main' is blocked by the git hooks: main changes only through a merged PR, which the developer merges on GitHub." \
  git -C "$REPO" -c user.name=Test -c user.email=test@example.com merge --quiet --no-ff -m "Merge" feat/hike-screen
git -C "$REPO" merge --abort 2> /dev/null
git -C "$REPO" checkout --quiet feat/hike-screen
git -C "$REPO" checkout --quiet --detach
check "pre-commit allows a commit on a detached HEAD, as in a rebase" 0 - commit
git -C "$REPO" checkout --quiet feat/hike-screen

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
  "A branch push goes through ./Scripts/publish.sh, which pushes the candidate S8 passed" push origin HEAD
check "and its refusal leaves --no-verify to the developer" 1 \
  "for a push of their own: an agent stops here and tells them." push origin HEAD
check "and passes publish's, after its size check" 0 "PR size: 0 / 300" publish origin HEAD
check "pre-push lets a branch's deletion through" 0 - push origin --delete feat/hike-screen
git -C "$REPO" tag v1
check "pre-push lets a tag through" 0 - push origin v1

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
check "and its push by the same tool's pre-push" 1 "A branch push goes through ./Scripts/publish.sh" \
  git -C "$TMP/wt" push --quiet origin HEAD:refs/heads/feat/wt
WT="$(cd "$TMP/wt" && pwd -P)" || exit 1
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

# A reason that records the developer's decision is the agent's account of what they said, which the PR shows for
# their check: the hook reads no transcript for it, and a subagent's call passes as the session's
check "a decision's reason passes in the agent's words" 0 - \
  claude "./Scripts/task.sh decide F2 accept --reason \"The developer accepts the risk\""
check "and so does a size past the limit, at their yes" 0 - \
  codex "./Scripts/pr-size.sh --up-to 650 --reason \"They said to go up to 650\""
check "and a subagent's call, as its input names it by agent_id" 0 - given "$(jq -nc --arg repo "$REPO" '{session_id: "s1",
  agent_id: "a1", cwd: $repo, hook_event_name: "PreToolUse", tool_name: "Bash",
  tool_input: {command: "./Scripts/task.sh decide F2 reject --reason \"They said it is wrong\""}}')"

# dev-flow-work's own checkout, its config and its tool's sources, runs no guard: only the projects on the flow are held to
# it. A call there that names a project's checkout is read as any other
FRAMEWORK="$TMP/dev-flow-work"
mkdir -p "$FRAMEWORK/.dev" "$FRAMEWORK/Sources/DevFlow" && echo "{}" > "$FRAMEWORK/.dev/config.json"
touch "$FRAMEWORK/Sources/DevFlow/Tool.swift"
check "In dev-flow-work's own checkout, a merge passes" 0 - claude "gh pr merge 13 --squash" "$FRAMEWORK"
check "and so do an agent's push, a PR outside publish, --no-verify and a task's records' removal" 0 - \
  codex "git push -u origin feat/x && gh pr create --fill && git commit --no-verify -m x && rm -rf .dev/tasks" "$FRAMEWORK"
check "and publish's marker" 0 - claude "DEV_FLOW_PUBLISH=1 git push origin HEAD" "$FRAMEWORK"
check "but not a push past the git hooks it makes in a project's checkout" 2 "--no-verify is the developer's" \
  claude "git -C $REPO push --no-verify origin feat/x" "$FRAMEWORK"
check "nor a merge in a project's checkout, made from dev-flow-work's" 2 "Only the developer merges a PR" \
  claude "cd $REPO && gh pr merge 13" "$FRAMEWORK"

# A project's pr.noTrace (Docs/options.md): the hook also denies commenting, reviewing, opening an issue and a gh api
# write, for both families. Without it, each passes
trace="This project's agents leave no trace on GitHub (pr.noTrace)"
check "Without pr.noTrace, a comment on a PR passes" 0 - codex "gh pr comment 13 --body ok"
check "and an issue opened" 0 - claude "gh issue create --title x --body ok"
check "and a comment through gh api" 0 - claude "gh api repos/o/r/issues/13/comments -f body=ok"
jq '.pr.noTrace = true' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
check "With pr.noTrace, Claude's issue opened is denied" 2 "$trace" claude "gh issue create --title x --body ok"
check "and Codex's" 2 "$trace" codex "gh issue new -t x -b ok"
check "A comment on a PR is denied" 2 "$trace" codex "gh pr comment 13 --body ok"
check "as an issue's too, which a PR takes" 2 "$trace" claude "gh issue comment 13 --body ok"
check "A review is denied, whatever its kind" 2 "$trace" claude "gh pr review 13 --comment -b ok"
check "and a request for changes" 2 "$trace" codex "gh pr review 13 --request-changes -b ok"
check "A comment through gh api is denied" 2 "$trace" codex "gh api repos/o/r/issues/13/comments -f body=ok"
check "and a review through it" 2 "$trace" claude "gh api -X POST repos/o/r/pulls/13/reviews"
check "and a GraphQL call, which sends its query as a write does" 2 "$trace" \
  codex "gh api graphql -f query='query { viewer { login } }'"
# The one way through: the flow's own command for a peer's review, which posts the comments the developer picked. Its
# gh call is the tool's, never the agent's, as publish.sh's is, and the denial names it
check "The posting command of a peer's review passes, for Claude" 0 - \
  claude "./Scripts/peer-review.sh post 13 --comments /tmp/comments.json"
check "and for Codex, by the bootstrap" 0 - codex "./Scripts/dev peer-review post 13 --comments comments.json"
check "A review's denial names that command" 2 "through ./Scripts/peer-review.sh post (reviewing-pr skill)" \
  claude "gh pr review 13 --comment -b ok"
check "A merge keeps its own denial" 2 "Only the developer merges a PR" claude "gh pr merge 13"
check "and so does one through gh api" 2 "Through gh api too" codex "gh api -X PUT repos/o/r/pulls/5/merge"
check "Reading a PR still passes" 0 - codex "gh pr view 13 --json state,title"
check "and so does a read through gh api" 0 - claude "gh api repos/o/r/pulls/13/comments --jq '.[].body'"
check "and one with its fields as the query of a GET" 0 - codex "gh api -X GET repos/o/r/issues -f state=open"
check "and gh's help for a denied command" 0 - claude "gh pr comment --help"
check "A command the hook can't read runs: gh named by a variable" 0 - claude 'GH=gh; "$GH" pr comment 13 --body ok'
check "and a call wrapped in a shell's own" 0 - codex "bash -c 'gh pr comment 13 --body ok'"
# Every checkout's hook runs the main checkout's tool. A worktree's own reads the option from the main checkout too,
# which a worktree whose own config leaves it out, or turns it off, doesn't loosen
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit --quiet --allow-empty -m base
git -C "$REPO" worktree add --quiet -b feat/trace "$TMP/worktree"
mkdir -p "$TMP/worktree/Scripts" "$TMP/worktree/.dev"
cp "$REPO/Scripts/dev" "$TMP/worktree/Scripts/"
# from_worktree <command>: Claude Code's call as the worktree's own hook gets it
from_worktree() {
  jq -nc --arg command "$1" --arg cwd "$TMP/worktree" \
    '{session_id: "s1", cwd: $cwd, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $command}}' \
    | (cd "$TMP/worktree" && ./Scripts/dev pre-tool-use)
}
check "A worktree with no config of its own follows the main checkout's pr.noTrace" 2 "$trace" \
  from_worktree "gh issue comment 13 -b ok"
jq '.pr.noTrace = false' "$SCRIPTS/tests/config.json" > "$TMP/worktree/.dev/config.json"
check "and so does one whose config turns it off" 2 "$trace" from_worktree "gh pr review 13 --comment -b ok"
jq '.pr.noTrace = true' "$SCRIPTS/tests/config.json" > "$TMP/worktree/.dev/config.json"
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"
check "A worktree's own pr.noTrace doesn't turn it on either: the main checkout's is the project's" 0 - \
  from_worktree "gh pr comment 13 -b ok"

# The developer's switch (Docs/options.md): dev-flow on, off or status, typed as a whole prompt, is answered by the hook
# on each prompt. Off, no hook of the flow refuses anything on that branch
# prompt <text> [<folder>]: a prompt as each family's hook gets it
prompt() {
  jq -nc --arg prompt "$1" --arg cwd "${2:-$TMP/worktree}" \
    '{session_id: "s1", cwd: $cwd, hook_event_name: "UserPromptSubmit", prompt: $prompt}' \
    | (cd "$REPO" && ./Scripts/dev user-prompt-submit)
}
# push_hook <folder> <local ref> <remote ref>: git's pre-push there
push_hook() {
  (cd "$1" && echo "$2 $(git rev-parse HEAD) $3 0000000000000000000000000000000000000000" \
    | DEV_FLOW_ROOT="$1" "$REPO/Scripts/dev" pre-push)
}
write_switch() {
  jq -nc --arg file "$REPO/.dev/switch/$1" --arg cwd "$TMP/worktree" \
    '{cwd: $cwd, tool_name: "Write", tool_input: {file_path: $file, content: "off"}}' | hook
}
check "A project that doesn't use the switch gets nothing added to a prompt" 0 - prompt "Fix the crash"
check "and status says it's on by default" 0 "DevFlow is on for feat/trace, the project's default." prompt "dev-flow status"
git -C "$REPO" branch feat-trace
check "A prompt from another checkout can target a local branch" 0 "off for feat/trace." prompt "/dev-flow off feat/trace" "$REPO"
check "Explicit status sees that choice" 0 "off for feat/trace." prompt "dev-flow status feat/trace" "$REPO"
check "The flattened name keeps its default" 0 "on for feat-trace," prompt "dev-flow status feat-trace" "$REPO"
check "The session's checkout stays on" 2 "Only the developer merges a PR" claude "gh pr merge 1"
check "An unknown branch never falls back to the checkout" 0 "No local branch" prompt "dev-flow on missing"
check "The original choice survives" 0 "off for feat/trace." prompt "dev-flow status"
check "Explicit on restores the branch" 0 "on for feat/trace." prompt "dev-flow on feat/trace" "$REPO"
check "On, an agent's merge is denied" 2 "Only the developer merges a PR" from_worktree "gh pr merge 1"
check "and so are its write to the switch" 2 "Only the developer switches DevFlow" write_switch feat-trace
check "its shell's" 2 "Only the developer switches DevFlow" from_worktree "echo off > $REPO/.dev/switch/feat-trace"
check "and a prompt it makes up" 2 "Only the developer switches DevFlow" \
  from_worktree "echo '{}' | ./Scripts/dev user-prompt-submit"
check "and the pre-push hook refuses a push publish didn't make" 1 "A branch push goes through" \
  push_hook "$TMP/worktree" refs/heads/feat/trace refs/heads/feat/trace
check "dev-flow off is answered, and blocks the prompt" 0 '"block"' prompt "/dev-flow off"
check "and saved for the branch" 0 "DevFlow is off for feat/trace." prompt "dev-flow status"
check "Off, the agent's merge, push to main, --no-verify and PR pass" 0 - \
  from_worktree "gh pr merge 1; git push origin HEAD:main; git commit --no-verify -m x; gh pr create --fill"
check "and so do the pre-push hook's own refusals" 0 - push_hook "$TMP/worktree" refs/heads/feat/trace refs/heads/main
check "and the switch's own file" 0 - write_switch feat-trace
check "and another prompt tells the agent to leave the flow's rules" 0 "Ignore its rules" prompt "Fix the crash"
check "while the main checkout's branch stays on" 2 "Only the developer merges a PR" claude "gh pr merge 1"
check "and a call from there into the branch's worktree passes" 0 - claude "cd $TMP/worktree && gh pr merge 1"
check "A message from another session switches nothing" 0 "Ignore its rules" \
  prompt "$(printf '<cross-session-message from="a">\ndev-flow on\n</cross-session-message>')"
check "A word it doesn't know changes nothing" 0 "Nothing changed." prompt "dev-flow onn"
check "dev-flow on holds the branch again" 0 "DevFlow is on for feat/trace." prompt "dev-flow on"
check "and denies a merge again" 2 "Only the developer merges a PR" from_worktree "gh pr merge 1"
git -C "$TMP/worktree" branch feat/existing
git -C "$TMP/worktree" switch -q --detach
git -C "$REPO" worktree add --quiet --detach "$TMP/other"
check "A detached checkout has its own switch" 0 "off in this detached worktree" prompt "dev-flow off"
check "Another detached checkout keeps the default" 0 "on in this detached worktree" prompt "dev-flow status" "$TMP/other"
check "The detached choice applies to tool calls" 0 - from_worktree "gh pr merge 1"
check "and pushes of HEAD" 0 - push_hook "$TMP/worktree" HEAD refs/heads/main
git -C "$TMP/worktree" switch -q -c feat/new
check "A new branch inherits the detached choice" 0 "off for feat/new." prompt "dev-flow status"
git -C "$TMP/worktree" switch -q --detach
check "The detached choice was consumed" 0 "on in this detached worktree" prompt "dev-flow status"
check "A new detached choice can be saved" 0 "off in this detached worktree" prompt "dev-flow off"
git -C "$TMP/worktree" switch -q feat/trace
check "The branch's own choice wins" 0 "on for feat/trace." prompt "dev-flow status"
git -C "$TMP/worktree" switch -q --detach
check "A detached override can be set again" 0 "off in this detached worktree" prompt "dev-flow off"
git -C "$TMP/worktree" switch -q feat/existing
check "An existing branch keeps its default" 0 "on for feat/existing, the project's default" prompt "dev-flow status"
git -C "$TMP/worktree" switch -q --detach
check "A choice can also be saved as on" 0 "on in this detached worktree" prompt "dev-flow on"
check "A saved on choice protects the switch" 2 "Only the developer switches DevFlow" write_switch feat-new
git -C "$TMP/worktree" switch -q feat/trace
rm -rf "$REPO/.dev/switch"
git -C "$REPO" checkout --quiet main
check "Main requires an explicit target" 0 "type dev-flow off main" prompt "dev-flow off" "$REPO"
check "Main remains protected" 2 "Only the developer merges a PR" claude "gh pr merge 1"
check "Naming main explicitly works" 0 "off for main." prompt "dev-flow off main" "$REPO"
rm -rf "$REPO/.dev/switch"
jq '.switch.default = "off"' "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
check "With switch.default off, a branch with no choice is off" 0 - claude "gh pr merge 1"
commit_on_main() {
  (cd "$REPO" && DEV_FLOW_ROOT="$REPO" ./Scripts/dev pre-commit)
}
check "and so is the pre-commit hook on main" 0 - commit_on_main
prompt "dev-flow on" "$REPO" > /dev/null
check "until the developer switches it on there" 1 "A commit or merge on 'main' is blocked" commit_on_main
check "which keeps the switch from an agent on a branch that's off" 2 "Only the developer switches DevFlow" write_switch main
rm -rf "$REPO/.dev/switch"
cp "$SCRIPTS/tests/config.json" "$REPO/.dev/config.json"

check "No case logs a denial on a task of the checkout running the suite" 0 - test "$(logs)" = "$LOGS"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All guardrails tests passed"
else
  echo "$failures guardrails test(s) failed"
  exit 1
fi
