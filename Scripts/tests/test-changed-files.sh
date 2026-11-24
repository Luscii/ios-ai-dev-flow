#!/bin/bash
# Regression tests for check.sh's incremental pass, run in a throwaway repository: format.sh <file>... formats
# only those files, and sourcery.sh <Kit>... runs only for those Kits. What the pass formats and where it runs
# Sourcery is the tool's ChangedFiles, with its own Swift tests.
#
# Usage: ./Scripts/tests/test-changed-files.sh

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

# A Tuist app's repo whose origin/main has GuideKit, which has Sourcery, and DisplayKit, which doesn't, with a
# feature branch checked out
new_repo() {
  REPO="$(mktemp -d)" || exit 1
  repos+=("$REPO")
  cd "$REPO" || exit 1
  git init -q -b main
  mkdir -p GuideKit/Sources/GuideKit/Generated GuideKit/SourceryTemplates DisplayKit/Sources/DisplayKit
  echo "sources: [Sources]" > GuideKit/.sourcery.yml
  echo "{{ mocks }}" > GuideKit/SourceryTemplates/AutoMockable.stencil
  printf '// sourcery: AutoMockable\nprotocol Store: Sendable {}\n' > GuideKit/Sources/GuideKit/Store.swift
  echo "struct Plain {}" > GuideKit/Sources/GuideKit/Plain.swift
  echo "final class StoreMock: Store {}" > GuideKit/Sources/GuideKit/Generated/AutoMockable.generated.swift
  printf '// sourcery: AutoMockable\nprotocol Look {}\n' > DisplayKit/Sources/DisplayKit/Look.swift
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
EXCLUDE="**/SourceryTemplates/**,**/Generated/**,**/.build/**,**/build/**,**/Project.swift,**/Tuist.swift"
expect_calls "format.sh formats only the files given" \
  "mise exec -- swiftformat GuideKit/Sources/GuideKit/Plain.swift --config .swiftformat --quiet --exclude $EXCLUDE (in ${REPO##*/}) xcrun swift-format format --in-place --configuration swift-format.json GuideKit/Sources/GuideKit/Plain.swift" \
  format.sh GuideKit/Sources/GuideKit/Plain.swift GuideKit/Sources/GuideKit/Generated/AutoMockable.generated.swift Project.swift
expect_calls "format.sh with only skipped files formats nothing" "" \
  format.sh GuideKit/Sources/GuideKit/Generated/AutoMockable.generated.swift GuideKit/SourceryTemplates/AutoMockable.stencil

# sourcery.sh <Kit>... runs only for those Kits
expect_calls "sourcery.sh runs only for the Kits given" \
  "mise exec -- sourcery --config .sourcery.yml (in GuideKit)" sourcery.sh GuideKit

output="$(run_script sourcery.sh DisplayKit)"
status=$?
if [ "$status" -eq 1 ] && grep -q "DisplayKit has no .sourcery.yml" <<< "$output" && [ ! -s "$TMP/calls.log" ]; then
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
  "mise exec -- swiftformat App/Project.swift --config .swiftformat --quiet --exclude **/SourceryTemplates/**,**/Generated/**,**/.build/**,**/build/** (in ${REPO##*/}) xcrun swift-format format --in-place --configuration swift-format.json App/Project.swift" \
  format.sh App/Project.swift

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All changed-files tests passed"
else
  echo "$failures changed-files test(s) failed"
  exit 1
fi
