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
# The tool the stand-in's copies of the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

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

# The hook, given what's on stdin
hook() {
  "$REPO/Scripts/dev" pre-tool-use
}

# A shell command as each family's PreToolUse hook gets it: Claude Code's input, and Codex's, with its own fields
claude() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s1", "transcript_path": "/tmp/s1.jsonl",
    "cwd": sys.argv[2], "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": "Bash",
    "tool_input": {"command": sys.argv[1], "description": "Run the command"}}))' "$1" "$REPO" | hook
}
codex() {
  python3 -I -c 'import json, sys; print(json.dumps({"session_id": "s2", "transcript_path": None, "cwd": sys.argv[2],
    "hook_event_name": "PreToolUse", "model": "gpt-6.1-sol", "permission_mode": "default", "turn_id": "t1",
    "tool_name": "Bash", "tool_use_id": "u1", "tool_input": {"command": sys.argv[1]}}))' "$1" "$REPO" | hook
}
# Input given as is
given() {
  printf '%s' "$1" | hook
}

check "Claude's gh pr merge is denied, with the guard's name" 2 \
  "Denied by the flow's guardrails (dev pre-tool-use): Only the developer merges a PR" claude "gh pr merge 13 --squash"
check "Codex's gh pr merge is denied" 2 "Only the developer merges a PR" codex "gh pr merge 13"
check "an approval is denied" 2 "Only the developer approves a PR" codex "gh pr review 13 --approve"
check "a PR outside publish is denied" 2 "A PR opens through ./Scripts/publish.sh" claude "gh pr create --fill"
check "the size override is denied" 2 "Only the developer sets PR_SIZE_OVERRIDE" \
  claude 'PR_SIZE_OVERRIDE="approved" ./Scripts/publish.sh --title T'
check "--no-verify is denied" 2 "--no-verify is the developer's way around the git hooks" codex "git push --no-verify"
check "sqlite3 on a simulator's store is denied" 2 "never from sqlite3 on its store" \
  claude 'sqlite3 "$(xcrun simctl get_app_container booted com.example.app data)/Library/default.store" "select 1"'
check "a merge in a substitution is denied" 2 "Only the developer merges a PR" codex 'echo "$(gh pr merge 1)"'
check "a commit message that names the moves passes" 0 - \
  claude 'git commit -m "Deny gh pr merge, gh pr create and --no-verify"'
check "a literal heredoc passes" 0 - codex "$(printf "cat <<'EOF'\ngh pr merge 1\nEOF")"
check "a command the guard has no rule for passes" 0 - codex "git status && ./Scripts/flow.sh"
check "a call to another tool passes" 0 - given '{"tool_name": "Edit", "tool_input": {"file_path": "a.swift"}}'
check "input that isn't JSON is denied" 2 "couldn't read the shell command" given "not json"
check "a shell call without its command is denied" 2 "couldn't read the shell command" \
  given '{"tool_name": "Bash", "tool_input": {}}'
check "no input is denied" 2 "couldn't read the shell command" given ""
check "publish's marker is denied" 2 "DEV_FLOW_PUBLISH is publish.sh's own" claude "DEV_FLOW_PUBLISH=1 git push origin HEAD"

# The git hooks, installed in the stand-in as install sets them, with a bare repository as its origin
mkdir -p "$REPO/Scripts/hooks"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$REPO/Scripts/hooks/"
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
  "A commit on 'main' is blocked by the pre-commit hook: main changes only through a merged PR." commit
check "pre-commit's refusal leaves --no-verify to the developer" 1 \
  "for a commit of their own: an agent stops here and tells them." commit
check "--no-verify is the developer's way around pre-commit" 0 - commit --no-verify
git -C "$REPO" branch --quiet -m main master
check "pre-commit refuses a commit on master" 1 "A commit on 'master' is blocked by the pre-commit hook" commit
git -C "$REPO" branch --quiet -m master main
git -C "$REPO" checkout --quiet -b feat/race-screen
check "pre-commit allows a commit on a branch" 0 - commit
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
  "A branch push goes through ./Scripts/publish.sh, which pushes the candidate S8 passed" push origin HEAD
check "and its refusal leaves --no-verify to the developer" 1 \
  "for a push of their own: an agent stops here and tells them." push origin HEAD
check "and passes publish's, after its size check" 0 "PR size: 0 / 300" publish origin HEAD
check "pre-push lets a branch's deletion through" 0 - push origin --delete feat/race-screen
git -C "$REPO" tag v1
check "pre-push lets a tag through" 0 - push origin v1

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All guardrails tests passed"
else
  echo "$failures guardrails test(s) failed"
  exit 1
fi
