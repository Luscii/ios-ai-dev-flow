#!/bin/bash
# Regression tests for suites.sh's choice of the Swift tests it runs: the project's Scripts/Tool when it has
# tests, and none otherwise, as for a thin package without them or in the dev-flow-work repository, whose test check runs
# them, where its bash suites run four at a time
#
# Usage: ./Scripts/tests/test-suites.sh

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
TMP="$(cd "$TMP" && pwd -P)" || exit 1
failures=0
# The tool the stand-in's copy of the scripts runs, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

# A stand-in project with its own copy of the scripts, no bash suites of its own, and a swift stand-in that
# logs the package it was asked to test
REPO="$TMP/summit-ios"
mkdir -p "$REPO/Scripts" "$REPO/.dev" "$TMP/bin"
cp "$SCRIPTS/dev" "$SCRIPTS/suites.sh" "$REPO/Scripts/"
cat "$SCRIPTS/tests/config.json" > "$REPO/.dev/config.json"
cat > "$TMP/bin/swift" <<SWIFT
#!/bin/bash
echo "swift \$*" >> "$TMP/calls.log"
SWIFT
chmod +x "$TMP/bin/swift"

suites() {
  rm -f "$TMP/calls.log"
  (cd "$REPO" && PATH="$TMP/bin:$PATH" ./Scripts/suites.sh 2>&1)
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
$output
$(cat "$TMP/calls.log" 2> /dev/null)"
  fi
}

# A thin package with no tests, as the template starts: nothing to run, and the suites still pass
mkdir -p "$REPO/Scripts/Tool/Sources/tool"
echo "// the manifest" > "$REPO/Scripts/Tool/Package.swift"
output="$(suites)"
status=$?
expect "A Scripts/Tool with no tests runs none" test "$status" -eq 0 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")" -a -n "$(grep -F "Every suite passed" <<< "$output")"

# The tool's tests, when it has them
mkdir -p "$REPO/Scripts/Tool/Tests/ToolTests"
output="$(suites)"
status=$?
expect "A Scripts/Tool with tests runs them there" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "swift test --package-path $REPO/Scripts/Tool" \
  -a -n "$(grep -F "The tool's tests passed" <<< "$output")"

# No Scripts/Tool: no Swift tests, as in dev-flow-work's checkout, whose package's are its test check's
rm -rf "$REPO/Scripts/Tool" "$TMP/calls.log"
output="$(suites)"
status=$?
expect "Without a Scripts/Tool, no Swift tests run" test "$status" -eq 0 -a ! -e "$TMP/calls.log" \
  -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")"

# It takes no argument: a suite's name runs nothing, where it ran every suite and said they passed
output="$(cd "$REPO" && PATH="$TMP/bin:$PATH" ./Scripts/suites.sh test-install 2>&1)"
status=$?
expect "A suite's name, which suites.sh doesn't take, is refused by name, and no suite runs" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown argument: test-install" <<< "$output")" -a -z "$(grep -F "Every suite passed" <<< "$output")"
output="$(cd "$REPO" && ./Scripts/suites.sh --help 2>&1)"
status=$?
expect "Its help names the variables a suite doesn't get" test "$status" -eq 0 \
  -a -n "$(grep -F "environment less DEBUG, SCRIPT_DIR and the tool's own" <<< "$output")"

# The dev-flow-work repository itself, told by its Sources/DevFlow/Tool.swift: its test check runs the package's Swift
# tests, so suites.sh doesn't, and its bash suites run four at a time, the largest first, each to its own log,
# reported in their order. The four largest each wait for all four to start, which only four at once pass, and the
# smallest, first by name, refuses to start before them, though its result is read first. Its engine, which suites.sh
# builds before them and stops without, is the suite's own build. No suite sees this run's DEBUG, whose lines no
# case's expected output has
mkdir -p "$REPO/Sources/DevFlow" "$REPO/Scripts/tests" && echo "// The tool" > "$REPO/Sources/DevFlow/Tool.swift"
mv "$REPO/Scripts/dev" "$REPO/Scripts/dev.bootstrap"
printf '#!/bin/bash\n[ "$1" = engine ] && echo "%s" && exit 0\nexec "$(dirname "$0")/dev.bootstrap" "$@"\n' "$DEV_FLOW_TOOL" \
  > "$REPO/Scripts/dev"
chmod +x "$REPO/Scripts/dev"
cat > "$REPO/Scripts/tests/test-a.sh" <<SUITE
#!/bin/bash
[ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] || { echo "test-a started before the largest"; exit 1; }
[ -z "\${DEBUG:-}" ] || { echo "test-a saw DEBUG"; exit 1; }
SUITE
for name in b c d e; do
  cat > "$REPO/Scripts/tests/test-$name.sh" <<SUITE
#!/bin/bash
# Larger than test-a: $(printf '%0100d' 0)
touch "$TMP/started-$name"
for _ in \$(seq 50); do [ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] && break; sleep 0.1; done
[ "\$(ls "$TMP" | grep -c '^started-')" -eq 4 ] || { echo "test-$name ran alone"; exit 1; }
echo "suite $name's log"
[ "$name" != c ]
SUITE
done
output="$(DEBUG=1 suites)"
status=$?
expect "In the dev-flow-work repository, four suites run at once, the largest first, reported in their order, and no Swift tests" \
  test "$status" -eq 1 -a ! -e "$TMP/calls.log" -a -n "$(grep -F "No Swift tests in Scripts/Tool/Tests to run" <<< "$output")" \
  -a "$(grep -oE "test-[a-e] (passed|failed)|suite c's log|ran alone|before the largest" <<< "$output")" = "$(printf "test-a passed\ntest-b passed\nsuite c's log\ntest-c failed\ntest-d passed\ntest-e passed")" \
  -a -n "$(grep -F "Script tests failed: test-c" <<< "$output")"

# A suite's input is empty, whatever this run's is: a command that reads it by mistake ends at once, where the open
# input of an agent's background shell would keep it waiting for good. Here this run's is a FIFO nothing writes to
rm "$REPO/Scripts/tests/"test-[a-e].sh
cat > "$REPO/Scripts/tests/test-f.sh" <<'SUITE'
#!/bin/bash
started=$SECONDS
read -r -t 5 _
[ "$((SECONDS - started))" -lt 3 ] || { echo "test-f's input was left open"; exit 1; }
SUITE
mkfifo "$TMP/open-input"
exec 3<> "$TMP/open-input"
output="$(suites <&3)"
status=$?
exec 3>&-
expect "A suite that reads its input finds it empty, in a run whose own input stays open" test "$status" -eq 0 \
  -a -n "$(grep -F "test-f passed" <<< "$output")"

# The dev-flow-work repository's suites are its acceptance tests: a run that finds none there fails, where a project
# without suites of its own passes, as the first cases have it
rm "$REPO/Scripts/tests/test-f.sh"
output="$(suites)"
status=$?
expect "In the dev-flow-work repository, a run that finds no suite fails" test "$status" -eq 1 \
  -a -n "$(grep -F "No suite in Scripts/tests, so nothing of the flow was tested" <<< "$output")" \
  -a -z "$(grep -F "Every suite passed" <<< "$output")"

# A suite whose stand-in can't be made stops at once, with nothing run in the folder it was started from: the five
# that take their stand-in's paths from a worktree, given a git that fails to make it, and started from a repository
# of this suite's with an untracked file their later lines would remove
VICTIM="$TMP/victim"
git init --quiet -b main "$VICTIM"
git -C "$VICTIM" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Start"
echo "kept" > "$VICTIM/untracked.txt"
mkdir -p "$TMP/nogit"
cat > "$TMP/nogit/git" <<GIT
#!/bin/bash
echo "\$PWD: \$*" >> "$TMP/git.log"
# It can't list git's variables when a case says so
[[ " \$* " != *" --local-env-vars "* ]] || [ ! -e "$TMP/fail-lookup" ] || exit 1
# It fails to add a worktree, leaving the folder behind when a case says so, as a git that stops halfway does
if [[ " \$* " == *" worktree add "* ]]; then
  [ ! -e "$TMP/leave-folder" ] || mkdir -p "\${@: -2:1}"
  exit 1
fi
exec "$(command -v git)" "\$@"
GIT
chmod +x "$TMP/nogit/git"
for left in "" folder; do
  rm -f "$TMP/leave-folder" && { [ -z "$left" ] || touch "$TMP/leave-folder"; }
  for suite in task flow review publish; do
    : > "$TMP/git.log"
    output="$(cd "$VICTIM" && PATH="$TMP/nogit:$PATH" bash "$SCRIPTS/tests/test-$suite.sh" 2>&1)"
    status=$?
    # Its one git call where it started lists git's variables, and reads no repository
    expect "test-$suite.sh stops when its stand-in's worktree can't be added${left:+, its folder left behind}, with nothing run where it started" \
      test "$status" -eq 1 -a -n "$(grep -F "worktree add" "$TMP/git.log")" \
      -a -z "$(grep -F "$VICTIM" "$TMP/git.log" | grep -vF "rev-parse --local-env-vars")" \
      -a -e "$VICTIM/untracked.txt" -a -z "$(grep -E "^(ok|FAIL):" <<< "$output")"
  done
done
# A suite started with GIT_DIR set, as git sets it for a hook's process, passes and leaves that repository as it was
kept() {
  echo "$(git -C "$VICTIM" rev-parse HEAD) $(git -C "$VICTIM" for-each-ref | wc -l | tr -d ' ') $(git -C "$VICTIM" config --get core.bare) $(git -C "$VICTIM" remote) $(git -C "$VICTIM" worktree list | wc -l | tr -d ' ')"
}
before="$(kept)"
output="$(cd "$VICTIM" && GIT_DIR="$VICTIM/.git" GIT_WORK_TREE="$VICTIM" bash "$SCRIPTS/tests/test-changes.sh" 2>&1)"
status=$?
expect "A suite started with GIT_DIR set passes, and leaves that repository as it was" test "$status" -eq 0 \
  -a "$(kept)" = "$before" -a -e "$VICTIM/untracked.txt"
# and one given that repository's objects and refs, and a config, by the other variables git reads
output="$(cd "$VICTIM" && GIT_COMMON_DIR="$VICTIM/.git" GIT_OBJECT_DIRECTORY="$VICTIM/.git/objects" \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=true bash "$SCRIPTS/tests/test-pr-size.sh" 2>&1)"
status=$?
expect "and so does one started with that repository's common folder, objects and a config in git's variables" \
  test "$status" -eq 0 -a "$(kept)" = "$before" -a -e "$VICTIM/untracked.txt"
# A suite that can't list git's variables stops there: unset given nothing would clear none, and pass
touch "$TMP/fail-lookup"
: > "$TMP/git.log"
output="$(cd "$VICTIM" && PATH="$TMP/nogit:$PATH" GIT_COMMON_DIR="$VICTIM/.git" bash "$SCRIPTS/tests/test-changes.sh" 2>&1)"
status=$?
expect "A suite that can't list git's variables stops before any other git command" test "$status" -eq 1 \
  -a "$(wc -l < "$TMP/git.log" | tr -d ' ')" = 1 -a -n "$(grep -F "rev-parse --local-env-vars" "$TMP/git.log")" \
  -a "$(kept)" = "$before"
rm "$TMP/fail-lookup"
# A suite started with the tool's own root and scripts named in the shell, as a session's shell may have them, works
# on its stand-in all the same: wt.sh new there adds no worktree or branch to the repository those name
output="$(cd "$VICTIM" && DEV_FLOW_ROOT="$VICTIM" DEV_FLOW_SCRIPTS="$VICTIM/Scripts" DEV_FLOW_PATH="$VICTIM" \
  bash "$SCRIPTS/tests/test-wt.sh" 2>&1)"
status=$?
expect "A suite started with DEV_FLOW_ROOT naming another repository passes, and leaves that one as it was" \
  test "$status" -eq 0 -a "$(kept)" = "$before" -a -e "$VICTIM/untracked.txt"
# A global git config that signs commits with a key it can't use, which fails a stand-in's first commit: a suite
# reads none of it, so it passes, and the repository it was started from is as it was
mkdir -p "$TMP/signing"
printf '[commit]\n\tgpgsign = true\n[user]\n\tsigningkey = NOKEY\n[gpg]\n\tprogram = /usr/bin/false\n' > "$TMP/signing/.gitconfig"
env -u GIT_CONFIG_GLOBAL HOME="$TMP/signing" git -C "$VICTIM" -c user.name=Test -c user.email=test@example.com \
  commit --quiet --allow-empty -m "Signed" > /dev/null 2>&1
expect "That config fails a commit of git's own" test "$?" -ne 0 -a "$(kept)" = "$before"
output="$(cd "$VICTIM" && env -u GIT_CONFIG_GLOBAL HOME="$TMP/signing" bash "$SCRIPTS/tests/test-pr-size.sh" 2>&1)"
status=$?
expect "A suite passes under a global git config that signs with a key it can't use, with the repository it started from kept" \
  test "$status" -eq 0 -a "$(kept)" = "$before" -a -e "$VICTIM/untracked.txt"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All suites tests passed"
else
  echo "$failures suites test(s) failed"
  exit 1
fi
