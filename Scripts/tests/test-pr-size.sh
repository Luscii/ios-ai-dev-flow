#!/bin/bash
# Regression tests for pr-size.sh and the pre-push hook, run in throwaway repositories
#
# Usage: ./Scripts/tests/test-pr-size.sh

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
ZERO_SHA="0000000000000000000000000000000000000000"
failures=0
repos=("$(mktemp -d)")
cd "${repos[0]}" || exit 1
trap 'rm -rf ${repos[@]+"${repos[@]}"}' EXIT
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

lines() {
  for i in $(seq 1 "$1"); do echo "let value$i = $i"; done
}

commit_all() {
  git add -A && git -c user.name=test -c user.email=test@example.com commit -q -m "$1"
}

# A repo whose origin/main holds a 700-line Swift file, with a feature branch checked out
new_repo() {
  REPO="$(mktemp -d)" || exit 1
  repos+=("$REPO")
  cd "$REPO" || exit 1
  git init -q -b main
  mkdir -p Scripts/hooks Kit/Sources/Kit/Generated GuideKit/Sources/GuideKit/Models/Schema
  cp "$SCRIPTS/dev" "$SCRIPTS/pr-size.sh" Scripts/
  cp "$SCRIPTS/hooks/pre-push" Scripts/hooks/
  mkdir -p .dev && cp "$SCRIPTS/tests/config.json" .dev/config.json
  lines 700 > Kit/Sources/Kit/Big.swift
  commit_all "base"
  git update-ref refs/remotes/origin/main HEAD
  git checkout -q -b feat/test
}

# check <name> <expected exit> <expected count, or - to skip> <command...>
check() {
  local name="$1" expected_exit="$2" expected_count="$3"
  shift 3
  local output status count
  output="$("$@" 2>&1)"
  status=$?
  count="$(sed -n 's/.*PR size: \([0-9]*\) \/.*/\1/p' <<< "$output" | head -1)"

  if [ "$status" -ne "$expected_exit" ] || { [ "$expected_count" != "-" ] && [ "$count" != "$expected_count" ]; }; then
    echo "FAIL: $name (exit $status, count ${count:-none}; expected exit $expected_exit, count $expected_count)"
    echo "$output" | sed 's/^/    /'
    failures=$((failures + 1))
  else
    echo "ok:   $name"
  fi
}

# push <sha>: the pre-push hook given a branch push as publish makes it, with its marker
push() {
  echo "refs/heads/feat/test $1 refs/heads/feat/test $ZERO_SHA" | DEV_FLOW_PUBLISH=1 ./Scripts/hooks/pre-push origin url
}

new_repo
lines 300 > Kit/Sources/Kit/New.swift
check "untracked hand-written file counts" 0 300 ./Scripts/pr-size.sh

# Every file counts, whatever its kind or folder: tests, demo fixtures, generated files, snapshots, localizations,
# docs, assets and the development process, as a hand-written source does. A binary file, whose lines git doesn't
# count, counts nothing
new_repo
mkdir -p Kit/Tests/KitTests TestKit/Sources/TestKit Scripts/tests SummitKit/Sources/SummitKit/Seeds \
  Kit/Sources/Kit/Resources/de.lproj Kit/Sources/Kit/Resources/Colors.xcassets Docs/AppStore .agents/skills/new-skill
lines 10 > Kit/Tests/KitTests/HikeTests.swift
lines 11 > TestKit/Sources/TestKit/TestModelContainer.swift
lines 12 > Scripts/tests/test-new.sh
lines 13 > SummitKit/Sources/SummitKit/Seeds/SamplePeaks.swift
lines 14 > Kit/Sources/Kit/Generated/Mocks.generated.swift
lines 15 > GuideKit/Sources/GuideKit/Models/Schema/Climb_1_3_0.swift
lines 16 > Kit/Sources/Kit/Resources/de.lproj/Localizable.strings
lines 17 > Kit/Sources/Kit/Resources/Colors.xcassets/Contents.json
lines 18 > Docs/AppStore/en.txt
lines 19 > notes.md
lines 20 > .agents/skills/new-skill/SKILL.md
printf '\x89PNG\r\n\x1a\n\0\0\0\rIHDR' > Kit/Sources/Kit/Resources/Logo.png
check "tests, demo fixtures, generated files, snapshots, localizations, docs, assets and skills count, and a binary file doesn't" \
  0 165 ./Scripts/pr-size.sh

# The target and the limit are the config's: without them, 600 and 1,000
new_repo
jq 'del(.size)' .dev/config.json > .dev/next.json && mv .dev/next.json .dev/config.json
commit_all "No target or limit" && git update-ref refs/remotes/origin/main HEAD
lines 700 > Kit/Sources/Kit/New.swift
output="$(./Scripts/pr-size.sh 2>&1)"
if [ $? -eq 0 ] && grep -qF "PR size: 700 / 600 added lines, over the target but within the 1000-line limit" <<< "$output"; then
  echo "ok:   a config with no target or limit counts against 600 and 1,000"
else
  echo "FAIL: a config with no target or limit counts against 600 and 1,000"
  echo "$output" | sed 's/^/    /'
  failures=$((failures + 1))
fi
lines 301 > Kit/Sources/Kit/More.swift
check "and past 1,000 fails" 1 1001 ./Scripts/pr-size.sh

new_repo
git rm -q Kit/Sources/Kit/Big.swift
check "deletions are free" 0 0 ./Scripts/pr-size.sh

new_repo
mv Kit/Sources/Kit/Big.swift Kit/Sources/Kit/Moved.swift
check "unstaged move counts zero" 0 0 ./Scripts/pr-size.sh
echo "let changed = true" >> Kit/Sources/Kit/Moved.swift
check "unstaged move with one changed line counts one" 0 1 ./Scripts/pr-size.sh
git diff --cached --quiet || { echo "FAIL: the real index was modified"; failures=$((failures + 1)); }

# A file moved out of a tests folder into a source counts only its changed lines, as any move does
new_repo
mkdir -p Kit/Tests/KitTests
for i in $(seq 1 120); do echo "let helper$i = $i"; done > Kit/Tests/KitTests/Helpers.swift
commit_all "a test helper"
git update-ref refs/remotes/origin/main HEAD
git mv Kit/Tests/KitTests/Helpers.swift Kit/Sources/Kit/Helpers.swift
git mv Kit/Sources/Kit/Big.swift Kit/Sources/Kit/Moved.swift
echo "let changed = true" >> Kit/Sources/Kit/Moved.swift
check "A move out of a tests folder, and one between sources, count only their changed lines" 0 1 ./Scripts/pr-size.sh
commit_all "the helper as a source"
check "and so does their commit" 0 1 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"

new_repo
lines 500 > Kit/Sources/Kit/Big2.swift
commit_all "within the limit"
check "over the target, up to the limit, passes" 0 500 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "pre-push allows up to the limit" 0 500 push "$(git rev-parse HEAD)"

new_repo
lines 501 > Kit/Sources/Kit/Huge.swift
commit_all "huge"
check "over the limit fails" 1 501 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "a count the developer approves, with what they said, allows going over" 0 501 \
  ./Scripts/pr-size.sh --up-to 600 --reason "One PR" "$(git rev-parse HEAD)"
check "a count below the size approves nothing" 1 501 ./Scripts/pr-size.sh --up-to 500 --reason "One PR" "$(git rev-parse HEAD)"
check "the count without what they said is refused, with nothing counted" 1 "" ./Scripts/pr-size.sh --up-to 600
check "what they said without the count is refused, with nothing counted" 1 "" ./Scripts/pr-size.sh --reason "One PR"
check "pre-push rejects over the limit" 1 501 push "$(git rev-parse HEAD)"
check "pre-push skips tags" 0 - sh -c "echo 'refs/tags/v1 $(git rev-parse HEAD) refs/tags/v1 $ZERO_SHA' | ./Scripts/hooks/pre-push origin url"
# dev-flow-work's own checkout runs no guard: its pre-push takes a branch push past the limit, publish's or not, and main
mkdir -p Sources/DevFlow && touch Sources/DevFlow/Tool.swift
check "In dev-flow-work's own checkout, pre-push takes any push, past the limit, to main too" 0 - sh -c \
  "echo 'refs/heads/feat/test $(git rev-parse HEAD) refs/heads/feat/test $ZERO_SHA
refs/heads/main $(git rev-parse HEAD) refs/heads/main $ZERO_SHA' | ./Scripts/hooks/pre-push origin url"
rm -rf Sources

new_repo
lines 501 > Kit/Sources/Kit/Huge.swift
commit_all "huge"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.algorithm GIT_CONFIG_VALUE_0=bogus
check "failed diff fails in commit mode" 1 - ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
# The copy of the index the working-tree count makes, in the system's temporary folder, which other suites share: a
# copy left behind is one whose process, named in it, has exited, while another suite's live run keeps its own
left_copies() {
  local copy pid
  for copy in $(find "$(getconf DARWIN_USER_TEMP_DIR 2> /dev/null || echo "${TMPDIR:-/tmp}")" -maxdepth 1 \
    -name 'dev-flow-index-*' -newer "$1" 2> /dev/null); do
    pid="$(basename "$copy" | cut -d- -f4)"
    kill -0 "$pid" 2> /dev/null || echo "$copy"
  done
}
index_before="$(git rev-parse --git-path index | xargs shasum | cut -d' ' -f1)"
marker="$(mktemp)" && repos+=("$marker")
output="$(./Scripts/pr-size.sh 2>&1)"
status=$?
if [ "$status" -eq 1 ] && grep -qF "git diff failed, so the PR size can't be counted." <<< "$output" \
  && [ "$(git rev-parse --git-path index | xargs shasum | cut -d' ' -f1)" = "$index_before" ] \
  && [ -z "$(left_copies "$marker")" ]; then
  echo "ok:   failed diff fails in working-tree mode, naming it, and leaves the real index as it was, with no copy behind"
else
  echo "FAIL: failed diff fails in working-tree mode, naming it, and leaves the real index as it was, with no copy behind"
  echo "$output" | sed 's/^/    /'
  failures=$((failures + 1))
fi
check "pre-push rejects when the diff fails" 1 - push "$(git rev-parse HEAD)"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

# A word past the commit, and an option alone, are ones it doesn't take: refused by name, by the rule the commands
# share, with nothing counted
for arguments in "$(git rev-parse HEAD) --dry-run" "--dry-run" "--dry-run $(git rev-parse HEAD)"; do
  # shellcheck disable=SC2086
  output="$(./Scripts/pr-size.sh $arguments 2>&1)"
  status=$?
  if [ "$status" -eq 1 ] && grep -qF "Unknown option: --dry-run" <<< "$output" && ! grep -qF "PR size:" <<< "$output"; then
    echo "ok:   an argument it doesn't take is refused by name, with nothing counted (${arguments%% *} first)"
  else
    echo "FAIL: an argument it doesn't take is refused by name, with nothing counted: $arguments (exit $status)"
    echo "$output" | sed 's/^/    /'
    failures=$((failures + 1))
  fi
done

# A project's size.command gives the count in place of the built-in one, to pr-size and pre-push alike: run from the
# root with the commit and the base in its environment, it prints the count alone. Here it counts Swift alone
# size_command <script's body>: the config's size.command, a script outside what git tracks
size_command() {
  printf '#!/bin/bash\n%s\n' "$1" > .git/size.sh
  jq '.size.command = "bash .git/size.sh"' "$SCRIPTS/tests/config.json" > .dev/config.json
}
# expect_text <name> <expected exit> <expected text> <command...>
expect_text() {
  local name="$1" expected_exit="$2" expected_text="$3"
  shift 3
  local output status
  output="$("$@" 2>&1)"
  status=$?
  if [ "$status" -ne "$expected_exit" ] || ! grep -qF -- "$expected_text" <<< "$output"; then
    echo "FAIL: $name (exit $status; expected exit $expected_exit and \"$expected_text\")"
    echo "$output" | sed 's/^/    /'
    failures=$((failures + 1))
  else
    echo "ok:   $name"
  fi
}
new_repo
lines 40 > Kit/Sources/Kit/New.swift
lines 60 > notes.md
commit_all "logic and notes"
check "without a size command, every file counts" 0 100 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
size_command 'echo "commit=$DEV_FLOW_SIZE_COMMIT base=$DEV_FLOW_SIZE_BASE in=$PWD" >> .git/size.log
git diff --numstat "$DEV_FLOW_SIZE_BASE" "${DEV_FLOW_SIZE_COMMIT:-HEAD}" -- "*.swift" | awk "{ total += \$1 } END { print total + 0 }"'
check "a size command's count is the size" 0 40 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
expect_text "and the size says the command counted it" 0 "40 / 300 lines counted by size.command" \
  ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
expect_text "It runs from the root, with the commit and the base in its environment" 0 \
  "commit=$(git rev-parse HEAD) base=origin/main in=$PWD" cat .git/size.log
: > .git/size.log
check "With no commit, it's asked for the working tree" 0 40 ./Scripts/pr-size.sh
expect_text "with an empty commit" 0 "commit= base=origin/main" cat .git/size.log
check "pre-push takes the command's count" 0 40 push "$(git rev-parse HEAD)"
size_command 'echo 501'
check "A count past the limit fails, as the built-in one does" 1 501 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "and pre-push refuses it" 1 501 push "$(git rev-parse HEAD)"
check "and passes up to the count the developer approves" 0 501 \
  ./Scripts/pr-size.sh --up-to 600 --reason "One PR" "$(git rev-parse HEAD)"
size_command 'echo "counting failed" >&2; exit 3'
expect_text "A size command that fails counts nothing" 1 "size.command (bash .git/size.sh) exited with 3" \
  ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
expect_text "and pre-push refuses the push" 1 "so the PR size can't be counted" push "$(git rev-parse HEAD)"
size_command 'echo "about 100 lines"'
expect_text "One that prints anything but the count counts nothing either" 1 \
  'printed "about 100 lines", not the count alone' ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
size_command 'true'
expect_text "nor does one that prints nothing" 1 'printed "", not the count alone' ./Scripts/pr-size.sh

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All pr-size tests passed"
else
  echo "$failures pr-size test(s) failed"
  exit 1
fi
