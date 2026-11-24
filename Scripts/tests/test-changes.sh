#!/bin/bash
# Regression tests for changes.sh: how a release gathers the changelog's files, in the order their PRs merged into
# origin/main, and what it refuses, changing nothing
#
# Usage: ./Scripts/tests/test-changes.sh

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
trap 'chmod -R u+w "$TMP" 2> /dev/null; rm -rf "$TMP"' EXIT
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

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

# g <folder> <git arguments...>: git in a folder, as a test identity
g() {
  local folder="$1"
  shift
  git -C "$folder" -c user.name=Test -c user.email=test@example.com "$@"
}

# The framework's origin, and GitHub's side of it: a clone where PRs merge into main, then push
git init --quiet --bare -b main "$TMP/origin.git"
GH="$TMP/github"
git init --quiet -b main "$GH"
mkdir -p "$GH/Sources/DevFlow" "$GH/Docs"
echo "// The tool" > "$GH/Sources/DevFlow/Tool.swift"
printf '# Changelog\n\nThe intro.\n\n## 1.2.0\n\n- First\n' > "$GH/CHANGELOG.md"
printf '# History\n\nThe intro.\n\n- **2026-11-01**: an old decision\n' > "$GH/Docs/development-history.md"
g "$GH" add -A
g "$GH" commit --quiet -m "The framework"
g "$GH" remote add origin "$TMP/origin.git"
g "$GH" push --quiet origin main

# pr <branch> <merge: ff|no-ff> <content>: a PR from main that adds its branch's file, merged into main and pushed
pr() {
  local file="Changes/${1//\//-}.md"
  g "$GH" checkout --quiet -b "$1" main
  mkdir -p "$GH/Changes"
  printf '%b' "$3" > "$GH/$file"
  g "$GH" add -A
  g "$GH" commit --quiet -m "Add $file"
  g "$GH" checkout --quiet main
  if [ "$2" = "ff" ]; then
    g "$GH" merge --quiet --ff-only "$1"
  else
    g "$GH" merge --quiet --no-ff -m "Merge $1" "$1"
  fi
  g "$GH" push --quiet origin main
}

# The release's worktree, a clone of the framework, with its own copy of the scripts and the configuration, which
# git doesn't see, so the stand-in holds exactly its commits
REPO="$TMP/release"
git clone --quiet "$TMP/origin.git" "$REPO"
mkdir -p "$REPO/Scripts" "$REPO/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/changes.sh" "$REPO/Scripts/"
cat "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
printf '.dev/\nScripts/\n' >> "$REPO/.git/info/exclude"
g "$REPO" checkout --quiet -b chore/release

# release [arguments...]: changes.sh in the release's worktree
release() {
  "$REPO/Scripts/changes.sh" "${@-release}" 2>&1
}

# untouched: the release's worktree has nothing uncommitted
untouched() {
  [ -z "$(git -C "$REPO" status --porcelain --untracked-files=all)" ]
}

output="$(release)"
status=$?
expect "A release with no file waiting is refused, changing nothing" \
  test "$status" -eq 1 -a -n "$(grep -F "No file waits in Changes/, so there's nothing to release" <<< "$output")"
untouched
expect "and leaves the worktree as it was" test $? -eq 0

output="$("$REPO/Scripts/changes.sh" 2>&1)"
status=$?
expect "changes.sh with no subcommand names it" \
  test "$status" -eq 1 -a -n "$(grep -F "changes.sh release" <<< "$output")"

# A project's checkout keeps no changelog files
PROJECT="$TMP/project"
git init --quiet -b main "$PROJECT"
mkdir -p "$PROJECT/Scripts" "$PROJECT/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/changes.sh" "$PROJECT/Scripts/"
cat "$SCRIPTS/tests/config.json" > "$PROJECT/.dev/config.json"
output="$("$PROJECT/Scripts/changes.sh" release 2>&1)"
status=$?
expect "A project's checkout is refused, since it keeps no changelog" \
  test "$status" -eq 1 -a -n "$(grep -F "Only dev-flow-work's own checkout keeps changelog files" <<< "$output")"

# Zeta merges first, as a fast-forward, and the release's branch takes it in. Then mid and alpha merge, as merge
# commits, both from main after zeta, so their files are added side by side: an order other than their names'.
# Zeta's migration is all in nested bullets, which the release lists one level up, mid's is a bare none, and alpha's a
# step with a command block: the release lists them after the entries.
# Both merges are signed, as GitHub signs its own, here with an SSH key
zeta='Kind: minor\n\n- Zeta'"'"'s entry\n- Migration:\n  - before the bump, run y;\n  - After it, run z.\n\n## History\n\n- **2026-11-07**: zeta'"'"'s decision\n'
pr feat/zeta ff "$zeta"
g "$REPO" pull --quiet --ff-only origin main
g "$GH" checkout --quiet -b feat/mid main
mkdir -p "$GH/Changes"
printf 'Kind: minor\n\n- Mid'"'"'s entry\n- Migration: none.\n\n## History\n\n- **2026-11-06**: mid'"'"'s decision\n  - Its part\n' > "$GH/Changes/feat-mid.md"
g "$GH" add -A
g "$GH" commit --quiet -m "Add mid"
g "$GH" checkout --quiet -b fix/alpha main
mkdir -p "$GH/Changes"
printf 'Kind: patch\n\n- Alpha'"'"'s fix\n  - Its detail\n- Migration: run x after the bump:\n\n  ```sh\n  x\n  ```\n\n## History\n\n- **2026-11-07**: alpha'"'"'s decision\n' > "$GH/Changes/fix-alpha.md"
g "$GH" add -A
g "$GH" commit --quiet -m "Add alpha"
g "$GH" checkout --quiet main
ssh-keygen -q -t ed25519 -N "" -f "$TMP/signing"
signed=(-c gpg.format=ssh -c user.signingkey="$TMP/signing")
g "$GH" "${signed[@]}" merge --quiet --no-ff -S -m "Merge feat/mid" feat/mid
g "$GH" "${signed[@]}" merge --quiet --no-ff -S -m "Merge fix/alpha" fix/alpha
status=$?
g "$GH" push --quiet origin main
expect "Two PRs that each add their file merge into main one after the other with no conflict" \
  test "$status" -eq 0 -a -z "$(git -C "$GH" diff --name-only --diff-filter=U)"

output="$(release)"
status=$?
expect "A release's branch behind origin/main's files is refused, naming them, changing nothing" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "origin/main has Changes/feat-mid.md, Changes/fix-alpha.md, which this branch doesn't. Merge origin/main first" <<< "$output")"
untouched
expect "and leaves the worktree as it was" test $? -eq 0

# The release's branch merges origin/main, which brings mid's and alpha's files in one merge
g "$REPO" merge --quiet --no-edit origin/main

# A malformed file, and a file origin/main never added, refuse it, changing nothing
g "$REPO" checkout --quiet -b chore/release-bad
printf -- '- No kind\n' > "$REPO/Changes/feat-bad.md"
g "$REPO" add -A
g "$REPO" commit --quiet -m "A malformed file"
output="$(release)"
status=$?
expect "A malformed file is refused, naming it, changing nothing" \
  test "$status" -eq 1 -a -n "$(grep -F "Changes/feat-bad.md names no kind on its first line" <<< "$output")"
untouched
expect "and leaves the worktree as it was" test $? -eq 0
printf 'Kind: patch\n\n- Local\n' > "$REPO/Changes/feat-bad.md"
g "$REPO" commit --quiet -am "A file origin/main never added"
output="$(release)"
status=$?
expect "A file origin/main's history doesn't add is refused, naming it, changing nothing" \
  test "$status" -eq 1 -a -n "$(grep -F "origin/main's history adds no Changes/feat-bad.md" <<< "$output")"
untouched
expect "and leaves the worktree as it was" test $? -eq 0
g "$REPO" checkout --quiet chore/release
g "$REPO" branch --quiet -D chore/release-bad

touch "$REPO/notes.txt"
output="$(release)"
status=$?
expect "A release in a worktree with changes is refused" \
  test "$status" -eq 1 -a -n "$(grep -F "Commit or discard the changes first" <<< "$output")" \
  -a -e "$REPO/Changes/feat-zeta.md"
rm "$REPO/notes.txt"

# A write that fails after another: with Docs/ read-only, the changelog is written and the History isn't, the files
# stay, and the next run is refused until both are restored
chmod a-w "$REPO/Docs"
output="$(release)"
status=$?
chmod u+w "$REPO/Docs"
expect "A History it can't write stops it after the changelog, naming what to restore" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "CHANGELOG.md has 1.3.0's entries, but Docs/development-history.md couldn't be written" <<< "$output")" \
  -a -n "$(grep -F "git checkout -- CHANGELOG.md Docs/development-history.md" <<< "$output")" \
  -a -e "$REPO/Changes/feat-zeta.md" -a -n "$(git -C "$REPO" diff --name-only -- CHANGELOG.md)"
output="$(release)"
status=$?
expect "and the next run is refused, since the worktree has its changes" \
  test "$status" -eq 1 -a -n "$(grep -F "Commit or discard the changes first" <<< "$output")"
g "$REPO" checkout --quiet -- CHANGELOG.md Docs/development-history.md

# The developer's git shows a log's signatures, which reads the signed merges' adds as it does without
g "$REPO" config log.showSignature true
output="$(release)"
status=$?
g "$REPO" config --unset log.showSignature
expected_changelog="$(printf '# Changelog\n\nThe intro.\n\n## 1.3.0\n\n- Zeta'"'"'s entry\n- Mid'"'"'s entry\n- Alpha'"'"'s fix\n  - Its detail\n\n### Migration\n\n- Before the bump, run y;\n- After it, run z.\n- Run x after the bump:\n\n  ```sh\n  x\n  ```\n\n## 1.2.0\n\n- First')"
expected_history="$(printf '# History\n\nThe intro.\n\n- **2026-11-07**: alpha'"'"'s decision\n- **2026-11-07**: zeta'"'"'s decision\n- **2026-11-06**: mid'"'"'s decision\n  - Its part\n\n- **2026-11-01**: an old decision')"
expect "The release names the version from the largest kind, and prints it, with log.showSignature set" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "1.3.0"
expect "Its entries go under the version in the order their PRs merged into origin/main, not their names', with their migrations after them, but a bare none" \
  test "$(cat "$REPO/CHANGELOG.md")" = "$expected_changelog"
expect "Its History entries go first in Docs/development-history.md, by date, newest first, then the later merge first" \
  test "$(cat "$REPO/Docs/development-history.md")" = "$expected_history"
expect "It deletes the files and changes nothing else" \
  test ! -e "$REPO/Changes" \
  -a "$(git -C "$REPO" status --porcelain | sort | tr '\n' ' ')" \
  = " D Changes/feat-mid.md  D Changes/feat-zeta.md  D Changes/fix-alpha.md  M CHANGELOG.md  M Docs/development-history.md "
g "$REPO" commit --quiet -am "Release 1.3.0"

# A PR merged after the release's commit, a major one: a plain rerun is refused, naming the revert, and the revert,
# the merge and one run give a single version, from the last released one and the whole set's largest kind
pr feat/late no-ff 'Kind: major\n\n- Late'"'"'s entry\n'
output="$(release)"
status=$?
expect "A rerun after another PR merged is refused, naming the revert of the release's commits" \
  test "$status" -eq 1 \
  -a -n "$(grep -F "This branch deleted Changes/feat-mid.md, Changes/feat-zeta.md, Changes/fix-alpha.md, which origin/main still has" <<< "$output")" \
  -a -n "$(grep -F "Revert the release's commits, merge origin/main, and run this again" <<< "$output")"
g "$REPO" revert --no-edit HEAD > /dev/null
g "$REPO" merge --quiet --no-edit origin/main
output="$(release)"
status=$?
expect "After the revert and the merge, one run gathers every file into one version, from the last released one" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "2.0.0" \
  -a "$(grep -c '^## ' "$REPO/CHANGELOG.md")" = "2" -a "$(grep -c "^## 1.3.0" "$REPO/CHANGELOG.md")" = "0" \
  -a "$(grep -cF -- "- Zeta's entry" "$REPO/CHANGELOG.md")" = "1" \
  -a "$(sed -n '/^## 2.0.0/,/^## 1.2.0/p' "$REPO/CHANGELOG.md" | grep '^- ' | tr '\n' '|')" \
  = "- Zeta's entry|- Mid's entry|- Alpha's fix|- Late's entry|- Before the bump, run y;|- After it, run z.|- Run x after the bump:|" \
  -a "$(grep -c "^- \*\*2026-11-0[67]\*\*" "$REPO/Docs/development-history.md")" = "3"

# A PR that replaces a waiting entry with its own, a similar one, in its one squashed commit, which git's log reads
# as a rename unless told not to: its file is gathered as any merged PR's
g "$REPO" reset --quiet --hard
g "$GH" rm --quiet Changes/feat-late.md
printf 'Kind: major\n\n- Late'"'"'s entry\n- And later'"'"'s\n' > "$GH/Changes/fix-later.md"
g "$GH" add -A
g "$GH" commit --quiet -m "Replace late's entry with later's"
g "$GH" push --quiet origin main
g "$REPO" fetch --quiet origin
g "$REPO" merge --quiet --no-edit origin/main
output="$(release)"
status=$?
expect "A merged PR's file is gathered when its commit also deleted a similar entry, which a log reads as a rename" \
  test "$status" -eq 0 -a "$(grep -cF -- "- And later's" "$REPO/CHANGELOG.md")" = "1" \
  -a "$(git -C "$GH" log -1 --format= --name-status -M | cut -c1)" = "R"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All changes.sh tests passed"
