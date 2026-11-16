#!/bin/bash
# Regression tests for check.sh's incremental pass, run in a throwaway repository: format.sh <file>... formats
# only those files, and sourcery.sh <Kit>... runs only for those Kits. What the pass formats and where it runs
# Sourcery is the tool's ChangedFiles, with its own Swift tests.
#
# Usage: ./Scripts/tests/test-changed-files.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
failures=0
repos=()
trap 'rm -rf "$TMP" ${repos[@]+"${repos[@]}"}' EXIT
# The tool the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# Fake mise and xcrun that only record their arguments, so no formatter or Sourcery really runs
mkdir -p "$TMP/bin"
printf '#!/bin/bash\necho "mise $* (in ${PWD##*/})" >> "%s/calls.log"\n' "$TMP" > "$TMP/bin/mise"
printf '#!/bin/bash\n[ "$1" = "--find" ] && exit 0\necho "xcrun $*" >> "%s/calls.log"\n' "$TMP" > "$TMP/bin/xcrun"
chmod +x "$TMP/bin/mise" "$TMP/bin/xcrun"

commit_all() {
  git add -A && git -c user.name=test -c user.email=test@example.com commit -q -m "$1"
}

# A Tuist app's repo whose origin/main has ModelKit, which has Sourcery, and DesignKit, which doesn't, with a
# feature branch checked out
new_repo() {
  REPO="$(mktemp -d)"
  repos+=("$REPO")
  cd "$REPO" || exit 1
  git init -q -b main
  mkdir -p ModelKit/Sources/ModelKit/Generated ModelKit/SourceryTemplates DesignKit/Sources/DesignKit
  echo "sources: [Sources]" > ModelKit/.sourcery.yml
  echo "{{ mocks }}" > ModelKit/SourceryTemplates/AutoMockable.stencil
  printf '// sourcery: AutoMockable\nprotocol Store: Sendable {}\n' > ModelKit/Sources/ModelKit/Store.swift
  echo "struct Plain {}" > ModelKit/Sources/ModelKit/Plain.swift
  echo "final class StoreMock: Store {}" > ModelKit/Sources/ModelKit/Generated/AutoMockable.generated.swift
  printf '// sourcery: AutoMockable\nprotocol Look {}\n' > DesignKit/Sources/DesignKit/Look.swift
  echo "Derived/" > .gitignore
  echo "[tools]" > mise.toml
  echo "--indent 2" > .swiftformat
  echo "{}" > swift-format.json
  echo "# Summit" > README.md
  echo 'let project = Project(name: "Summit")' > Project.swift
  commit_all "base"
  git update-ref refs/remotes/origin/main HEAD
  git checkout -q -b feat/test
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# run_script <script> [args...]: runs it in the repo with the fake tools, which log to calls.log
run_script() {
  local script="$1"
  shift
  : > "$TMP/calls.log"
  PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="$REPO" "$SCRIPTS/$script" "$@" 2>&1
}

# expect_calls <name> <expected calls.log, lines joined by spaces> <script> [args...]
expect_calls() {
  local name="$1" expected="$2" output calls
  shift 2
  output="$(run_script "$@")"
  calls="$(paste -sd ' ' - < "$TMP/calls.log")"
  if [ "$calls" = "$expected" ]; then pass "$name"; else fail "$name" "calls: $calls
expected: $expected
$output"; fi
}

# format.sh <file>... formats only those, minus the files it never formats
new_repo
EXCLUDE="**/SourceryTemplates/**,**/Generated/**,**/.build/**,**/cli-build/**,**/build/**,**/Project.swift,**/Tuist.swift"
expect_calls "format.sh formats only the files given" \
  "mise exec -- swiftformat ModelKit/Sources/ModelKit/Plain.swift --config .swiftformat --quiet --exclude $EXCLUDE (in ${REPO##*/}) xcrun swift-format format --in-place --configuration swift-format.json ModelKit/Sources/ModelKit/Plain.swift" \
  format.sh ModelKit/Sources/ModelKit/Plain.swift ModelKit/Sources/ModelKit/Generated/AutoMockable.generated.swift Project.swift
expect_calls "format.sh with only skipped files formats nothing" "" \
  format.sh ModelKit/Sources/ModelKit/Generated/AutoMockable.generated.swift ModelKit/SourceryTemplates/AutoMockable.stencil

# sourcery.sh <Kit>... runs only for those Kits
expect_calls "sourcery.sh runs only for the Kits given" \
  "mise exec -- sourcery --config .sourcery.yml (in ModelKit)" sourcery.sh ModelKit

output="$(run_script sourcery.sh DesignKit)"
status=$?
if [ "$status" -eq 1 ] && grep -q "DesignKit has no .sourcery.yml" <<< "$output" && [ ! -s "$TMP/calls.log" ]; then
  pass "sourcery.sh rejects a Kit without a Sourcery config"
else
  fail "sourcery.sh rejects a Kit without a Sourcery config" "exit $status, calls: $(cat "$TMP/calls.log")
$output"
fi

# Without Tuist's Project.swift at the root, a file of that name is the project's own, formatted like any other
new_repo
git rm --quiet Project.swift
mkdir -p App && echo "struct Project {}" > App/Project.swift
expect_calls "format.sh formats a Project.swift without Tuist's at the root, and excludes no Tuist manifest" \
  "mise exec -- swiftformat App/Project.swift --config .swiftformat --quiet --exclude **/SourceryTemplates/**,**/Generated/**,**/.build/**,**/cli-build/**,**/build/** (in ${REPO##*/}) xcrun swift-format format --in-place --configuration swift-format.json App/Project.swift" \
  format.sh App/Project.swift

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All changed-files tests passed"
else
  echo "$failures changed-files test(s) failed"
  exit 1
fi
