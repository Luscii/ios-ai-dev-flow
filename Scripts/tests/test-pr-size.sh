#!/bin/bash
# Regression tests for pr-size.sh and the pre-push hook, run in throwaway repositories
#
# Usage: ./Scripts/tests/test-pr-size.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
ZERO_SHA="0000000000000000000000000000000000000000"
failures=0
repos=()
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
  REPO="$(mktemp -d)"
  repos+=("$REPO")
  cd "$REPO" || exit 1
  git init -q -b main
  mkdir -p Scripts/hooks Kit/Sources/Kit/Generated ModelKit/Sources/ModelKit/Models/Schema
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

new_repo
mkdir -p Kit/Tests/KitTests SummitWatch/Tests TestSupportKit/Sources/TestSupportKit Scripts/tests \
  DataKit/Sources/DataKit/Services/DebugSeed ModelPreviewKit/Sources/ModelPreviewKit Kit/Sources/Kit/Resources/de.lproj \
  Kit/Sources/Kit/Resources/Colors.xcassets Docs/AppStore
lines 1000 > Kit/Tests/KitTests/RaceTests.swift
lines 1000 > SummitWatch/Tests/WatchTests.swift
lines 1000 > TestSupportKit/Sources/TestSupportKit/TestModelContainer.swift
lines 1000 > Scripts/tests/test-new.sh
lines 1000 > DataKit/Sources/DataKit/Services/DebugSeed/DebugNewRecipe.swift
lines 1000 > ModelPreviewKit/Sources/ModelPreviewKit/SampleData.swift
lines 1000 > Kit/Sources/Kit/Generated/Mocks.generated.swift
lines 1000 > ModelKit/Sources/ModelKit/Models/Schema/WorkoutSession_1_3_0.swift
lines 1000 > Kit/Sources/Kit/Resources/de.lproj/Localizable.strings
lines 1000 > Kit/Sources/Kit/Resources/de.lproj/Localizable.stringsdict
lines 1000 > Kit/Sources/Kit/Resources/Colors.xcassets/Contents.json
lines 1000 > Docs/AppStore/en.txt
lines 900 > notes.md
lines 30 > ModelKit/Sources/ModelKit/Models/Schema/Schema_1_4_0.swift
check "tests, demo fixtures, generated files, snapshots, localizations, docs, and assets are skipped" 0 30 ./Scripts/pr-size.sh

new_repo
mkdir -p App Kit/Sources/Kit/Resources Docs .agents/skills/new-skill .claude/skills .github Skills/process/new-skill
lines 10 > Scripts/new.sh
lines 5 > Scripts/hooks/pre-commit
lines 1 > Scripts/kit-dependencies.txt
lines 4 > .swiftlint.yml
lines 3 > mise.toml
lines 2 > App/Info.plist
lines 6 > Kit/Sources/Kit/Resources/prompt-v1.txt
lines 7 > AGENTS.md
lines 8 > Docs/development-process.md
lines 9 > .agents/skills/new-skill/SKILL.md
ln -s ../../.agents/skills/new-skill .claude/skills/new-skill
lines 2 > .github/pull_request_template.md
lines 11 > Skills/process/new-skill/SKILL.md
lines 900 > Docs/CloudKitSync.md
check "scripts, build and tool config, prompts, and the development process count, but neither the process doc nor a Skills/ folder a project's config doesn't name" \
  0 50 ./Scripts/pr-size.sh

# A config without the size patterns: no app's layout is a rule, and 2.2.0's frozenSnapshots is read no more
new_repo
jq '.size = {target: 300, limit: 500, frozenSnapshots: "ModelKit/"}' .dev/config.json > .dev/next.json \
  && mv .dev/next.json .dev/config.json
commit_all "The size rules 2.2.0 read" && git update-ref refs/remotes/origin/main HEAD
mkdir -p TestSupportKit/Sources/TestSupportKit Kit/Sources/Kit/Resources
lines 10 > TestSupportKit/Sources/TestSupportKit/Helper.swift
lines 5 > Kit/Sources/Kit/Resources/prompt.txt
lines 20 > ModelKit/Sources/ModelKit/Models/Schema/Workout_1_2_0.swift
check "A config without the size patterns counts a test-helper package and a frozen snapshot, and no text file under Sources/, with 2.2.0's frozenSnapshots read no more" \
  0 30 ./Scripts/pr-size.sh

# What size.counted names counts whatever its kind, as dev-flow-work's config counts its templates, and a test there
# still doesn't
new_repo
jq '.size.counted = "^Templates/"' .dev/config.json > .dev/next.json && mv .dev/next.json .dev/config.json
commit_all "Count the templates" && git update-ref refs/remotes/origin/main HEAD
mkdir -p Templates/Tool/Tests/ToolTests
lines 12 > Templates/AGENTS.md
lines 40 > Templates/Tool/Tests/ToolTests/ToolTests.swift
check "A template size.counted names counts whatever its kind, and a test under it doesn't" 0 12 ./Scripts/pr-size.sh

# dev-flow-work's own size.counted names its process doc and its generic skills, which the engine leaves to the config
new_repo
jq '.size.counted = "^(Templates|Skills)/|^Docs/development-process\\.md$"' .dev/config.json > .dev/next.json \
  && mv .dev/next.json .dev/config.json
commit_all "Count the process" && git update-ref refs/remotes/origin/main HEAD
mkdir -p Docs Skills/process/new-skill
lines 8 > Docs/development-process.md
lines 11 > Skills/process/new-skill/SKILL.md
check "dev-flow-work's size.counted counts its process doc and its generic skills" 0 19 ./Scripts/pr-size.sh

# An entry of size.uncounted that's a pattern leaves out every path it matches, such as any Kit's copy of one
# template, beside the prefixes, which still leave out what they start
new_repo
jq '.size.uncounted += [{pattern: "^[A-Za-z]+Kit/SourceryTemplates/"}]' .dev/config.json > .dev/next.json \
  && mv .dev/next.json .dev/config.json
commit_all "Uncount any Kit's templates" && git update-ref refs/remotes/origin/main HEAD
mkdir -p AlphaKit/SourceryTemplates BetaKit/SourceryTemplates Tools/SourceryTemplates AlphaKit/Sources/AlphaKit \
  DataKit/Sources/DataKit/Services/DebugSeed ModelPreviewKit/Sources/ModelPreviewKit
lines 432 > AlphaKit/SourceryTemplates/AutoMockable.stencil
lines 432 > BetaKit/SourceryTemplates/AutoMockable.stencil
lines 1000 > DataKit/Sources/DataKit/Services/DebugSeed/DebugNewRecipe.swift
lines 1000 > ModelPreviewKit/Sources/ModelPreviewKit/SampleData.swift
lines 5 > Tools/SourceryTemplates/AutoMockable.stencil
lines 7 > AlphaKit/Sources/AlphaKit/Alpha.swift
check "A pattern in size.uncounted leaves out two Kits' folders it matches, beside the prefixes, and counts what it doesn't match" \
  0 12 ./Scripts/pr-size.sh

new_repo
git rm -q Kit/Sources/Kit/Big.swift
check "deletions are free" 0 0 ./Scripts/pr-size.sh

new_repo
mv Kit/Sources/Kit/Big.swift Kit/Sources/Kit/Moved.swift
check "unstaged move counts zero" 0 0 ./Scripts/pr-size.sh
echo "let changed = true" >> Kit/Sources/Kit/Moved.swift
check "unstaged move with one changed line counts one" 0 1 ./Scripts/pr-size.sh
git diff --cached --quiet || { echo "FAIL: the real index was modified"; failures=$((failures + 1)); }

# A file moved into a counted path from one the size leaves out, as a test helper made a source, counts every line,
# while a move between two counted paths still counts only its changed lines
new_repo
mkdir -p Kit/Tests/KitTests
for i in $(seq 1 120); do echo "let helper$i = $i"; done > Kit/Tests/KitTests/Helpers.swift
commit_all "a test helper"
git update-ref refs/remotes/origin/main HEAD
git mv Kit/Tests/KitTests/Helpers.swift Kit/Sources/Kit/Helpers.swift
git mv Kit/Sources/Kit/Big.swift Kit/Sources/Kit/Moved.swift
echo "let changed = true" >> Kit/Sources/Kit/Moved.swift
check "A move out of what the size leaves out counts every line, and one between counted paths its changed lines" \
  0 121 ./Scripts/pr-size.sh
commit_all "the helper as a source"
check "and so does their commit" 0 121 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"

new_repo
lines 500 > Kit/Sources/Kit/Big2.swift
commit_all "within the limit"
check "over the target, up to the limit, passes" 0 500 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "pre-push allows up to the limit" 0 500 push "$(git rev-parse HEAD)"

new_repo
lines 501 > Kit/Sources/Kit/Huge.swift
commit_all "huge"
check "over the limit fails" 1 501 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
# The approval is the worktree's task's to record, so a checkout with none refuses it, saying so, before any count:
# test-publish.sh and test-approved.sh run it with a task
output="$(env PR_SIZE_OVERRIDE="approved" ./Scripts/pr-size.sh --up-to 550 "$(git rev-parse HEAD)" 2>&1)"
status=$?
if [ "$status" -eq 1 ] && grep -qF "has no task to record it, so nothing would keep the developer's yes: run it in the task's worktree" <<< "$output" \
  && ! grep -qF "PR size:" <<< "$output"; then
  echo "ok:   override with no task to record it is refused, before any count"
else
  echo "FAIL: override with no task to record it is refused, before any count (exit $status)"
  echo "$output" | sed 's/^/    /'
  failures=$((failures + 1))
fi
check "override without a count is refused, before any count" 1 - env PR_SIZE_OVERRIDE="approved" ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "pre-push rejects over the limit" 1 501 push "$(git rev-parse HEAD)"
check "pre-push skips tags" 0 - sh -c "echo 'refs/tags/v1 $(git rev-parse HEAD) refs/tags/v1 $ZERO_SHA' | ./Scripts/hooks/pre-push origin url"

new_repo
lines 501 > Kit/Sources/Kit/Huge.swift
commit_all "huge"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.algorithm GIT_CONFIG_VALUE_0=bogus
check "failed diff fails in commit mode" 1 - ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "failed diff fails in working-tree mode" 1 - ./Scripts/pr-size.sh
check "pre-push rejects when the diff fails" 1 - push "$(git rev-parse HEAD)"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

# A project's size.command gives the count in place of the built-in rules, to pr-size and pre-push alike: run from
# the root with the commit and the base in its environment, it prints the count alone. Here it counts tests too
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
mkdir -p Kit/Tests/KitTests
lines 40 > Kit/Sources/Kit/New.swift
lines 60 > Kit/Tests/KitTests/NewTests.swift
commit_all "logic and tests"
check "without a size command, tests don't count" 0 40 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
size_command 'echo "commit=$DEV_FLOW_SIZE_COMMIT base=$DEV_FLOW_SIZE_BASE in=$PWD" >> .git/size.log
git diff --numstat "$DEV_FLOW_SIZE_BASE" "${DEV_FLOW_SIZE_COMMIT:-HEAD}" -- "*.swift" | awk "{ total += \$1 } END { print total + 0 }"'
check "a size command's count is the size, tests included when it counts them" 0 100 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
expect_text "and the size says the command counted it" 0 "100 / 300 lines counted by size.command" \
  ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
expect_text "It runs from the root, with the commit and the base in its environment" 0 \
  "commit=$(git rev-parse HEAD) base=origin/main in=$PWD" cat .git/size.log
: > .git/size.log
check "With no commit, it's asked for the working tree" 0 100 ./Scripts/pr-size.sh
expect_text "with an empty commit" 0 "commit= base=origin/main" cat .git/size.log
check "pre-push takes the command's count" 0 100 push "$(git rev-parse HEAD)"
size_command 'echo 501'
check "A count past the limit fails, as the built-in one does" 1 501 ./Scripts/pr-size.sh "$(git rev-parse HEAD)"
check "and pre-push refuses it" 1 501 push "$(git rev-parse HEAD)"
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
