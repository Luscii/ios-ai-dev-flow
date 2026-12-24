#!/bin/bash
# Regression tests for Scripts/dev's builds of the tool: one for each version of its sources, kept in the
# repository's shared git folder for every checkout, with the 20 built last kept
#
# Usage: ./Scripts/tests/test-dev.sh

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
# The stand-in checkouts build their own tool, with the swift stand-in below
unset DEV_FLOW_TOOL

# A stand-in main checkout with a copy of the script and a tool whose one source names its version, and a
# worktree, which gets both from the commit
MAIN="$TMP/summit-ios"
WORKTREE="$MAIN/.worktrees/other"
BUILDS="$MAIN/.git/dev-flow-tool"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts/Tool/Sources"
cp "$SCRIPTS/dev" "$MAIN/Scripts/"
echo "// the manifest" > "$MAIN/Scripts/Tool/Package.swift"
echo "v1" > "$MAIN/Scripts/Tool/Sources/main.swift"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$MAIN" worktree add --quiet -b chore/other "$WORKTREE"

# A swift stand-in: `swift build ... --package-path <package> --product <name>` logs the package it built and
# writes a tool of that name that prints its source's version and its arguments. A source saying "broken"
# fails the build
mkdir -p "$TMP/bin"
cat > "$TMP/bin/swift" <<EOF
#!/bin/bash
while [ "\$#" -gt 0 ] && [ "\$1" != "--package-path" ]; do shift; done
echo "\$2" >> "$TMP/builds.log"
echo "\${DEV_FLOW_PATH:-none}" >> "$TMP/overrides.log"
echo "\${HTTPS_PROXY:-none}|\${SSH_AUTH_SOCK:-none}|\${GIT_SSH_COMMAND:-none}|\${PLATFORM_NAME:-none}" >> "$TMP/environment.log"
version="\$(cat "\$2/Sources/main.swift")"
# A build during which the sources change, as an agent editing while flow.sh builds
[ -e "$TMP/edit-during-build" ] && echo "edited" >> "\$2/Sources/main.swift"
if [ "\$version" = "broken" ]; then
  echo "error: broken"
  exit 1
fi
mkdir -p "\$2/.build/release"
printf '#!/bin/bash\necho "%s \$*"\n' "\$version" > "\$2/.build/release/\$4"
chmod +x "\$2/.build/release/\$4"
EOF
chmod +x "$TMP/bin/swift"
touch "$TMP/builds.log"
BUILDING="🔄 Building the tool, Scripts/Tool..."

# dev <checkout> [argument]...: run that checkout's copy of the script
dev() {
  PATH="$TMP/bin:$PATH" "$1/Scripts/dev" "${@:2}" > "$TMP/output" 2>&1
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  sed 's/^/    /' "$TMP/output"
  failures=$((failures + 1))
}

# expect <name> <exit status> <expected exit status> <builds so far> <output>
expect() {
  local builds
  builds="$(wc -l < "$TMP/builds.log" | tr -d ' ')"
  if [ "$2" -eq "$3" ] && [ "$builds" -eq "$4" ] && [ "$(cat "$TMP/output")" = "$5" ]; then
    pass "$1"
  else
    fail "$1" "exit $2, $builds builds"
  fi
}

# set_version <checkout> <version>: change that checkout's tool source
set_version() {
  echo "$2" > "$1/Scripts/Tool/Sources/main.swift"
}

dev "$MAIN" hello
expect "the first run builds the tool" $? 0 1 "$BUILDING
v1 hello"

dev "$WORKTREE" hello
expect "a worktree with the same sources runs that build" $? 0 1 "v1 hello"

dev "$WORKTREE" engine
expect "which the shared git folder keeps" $? 0 1 "$BUILDS/$(ls "$BUILDS")/dev"

touch "$MAIN/Scripts/Tool/Package.swift" "$MAIN/Scripts/Tool/Sources/main.swift"
dev "$MAIN" hello
expect "sources with newer times but the same contents, as a pull leaves them, don't build" $? 0 1 "v1 hello"

set_version "$WORKTREE" v2
dev "$WORKTREE" hello
expect "changed sources build" $? 0 2 "$BUILDING
v2 hello"
[ "$(tail -n 1 "$TMP/builds.log")" = "$WORKTREE/Scripts/Tool" ] && pass "in their checkout's own package" \
  || fail "in their checkout's own package" "built: $(tail -n 1 "$TMP/builds.log")"

dev "$MAIN" hello
expect "while the other checkout keeps running its own" $? 0 2 "v1 hello"

set_version "$WORKTREE" v1
dev "$WORKTREE" hello
expect "sources back at a version built before run it with no build" $? 0 2 "v1 hello"

set_version "$WORKTREE" broken
dev "$WORKTREE" hello
expect "a build that fails stops with its log, by its path" $? 1 3 "$BUILDING
error: broken
❌ The tool, Scripts/Tool, didn't build. Its log: $WORKTREE/Scripts/Tool/.build/build.log."
# The package's last binary is v1's, which must not stand in for the broken sources. The agents' hook's call runs, and
# the agent is told why, in the context both CLIs give it from a hook's additionalContext
dev "$WORKTREE" pre-tool-use
expect "and keeps nothing for its sources, so the next run builds again, which lets the agents' hook's call run, saying why" \
  $? 0 4 "$BUILDING
error: broken
❌ The tool, Scripts/Tool, didn't build. Its log: $WORKTREE/Scripts/Tool/.build/build.log.
{\"hookSpecificOutput\": {\"hookEventName\": \"PreToolUse\", \"additionalContext\": \"dev-flow-work's guardrails didn't check this call, which runs unguarded: The tool, Scripts/Tool, didn't build. Its log: $WORKTREE/Scripts/Tool/.build/build.log. Tell the developer.\"}}"

dev "$WORKTREE" user-prompt-submit
expect "and lets a prompt go on, saying the switch wasn't read" $? 0 5 "$BUILDING
error: broken
❌ The tool, Scripts/Tool, didn't build. Its log: $WORKTREE/Scripts/Tool/.build/build.log.
{\"hookSpecificOutput\": {\"hookEventName\": \"UserPromptSubmit\", \"additionalContext\": \"DevFlow's switch couldn't be read or changed for this prompt: The tool, Scripts/Tool, didn't build. Its log: $WORKTREE/Scripts/Tool/.build/build.log. Tell the developer.\"}}"

# Twenty versions built before any of these, the oldest first
for minute in $(seq 10 29); do
  mkdir -p "$BUILDS/old$minute"
  touch -t "2020010100$minute" "$BUILDS/old$minute"
done
set_version "$WORKTREE" v3
dev "$WORKTREE" hello
expect "a new version builds" $? 0 6 "$BUILDING
v3 hello"
kept="$(ls "$BUILDS" | wc -l | tr -d ' ')"
gone="$(for minute in 10 11 12 13; do [ -e "$BUILDS/old$minute" ] || echo "$minute"; done | paste -sd ' ' -)"
[ "$kept" -eq 20 ] && [ "$gone" = "10 11 12" ] && pass "and only the 20 versions built last are kept" \
  || fail "and only the 20 versions built last are kept" "kept $kept, gone: $gone"

dev "$MAIN" hello
expect "the ones built last among them" $? 0 6 "v1 hello"

# A build in use stays among the 20 kept, which go by when each was last used: v1, built long ago, runs between
# new builds and stays, while builds no run used since go
for build in "$BUILDS"/*/; do
  [ "$("$build/dev" probe 2> /dev/null)" = "v1 probe" ] && V1="${build%/}"
done
touch -t 201901010000 "$V1"
for minute in 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39; do
  mkdir -p "$BUILDS/idle$minute"
  touch -t "2020010100$minute" "$BUILDS/idle$minute"
done
dev "$MAIN" hello
set_version "$WORKTREE" v4
dev "$WORKTREE" hello
kept="$(ls "$BUILDS" | wc -l | tr -d ' ')"
[ -d "$V1" ] && [ "$kept" -eq 20 ] && [ ! -e "$BUILDS/idle20" ] && pass "a build in use outlives the ones no run used since" \
  || fail "a build in use outlives the ones no run used since" "kept $kept, v1 $( [ -d "$V1" ] && echo kept || echo gone), idle20 $( [ -e "$BUILDS/idle20" ] && echo kept || echo gone)"

# A build during which the sources changed is of neither version: nothing caches or runs it, and engine prints no
# path, so the next run builds the sources as they are
set_version "$MAIN" v5
touch "$TMP/edit-during-build"
before="$(ls "$BUILDS" | wc -l | tr -d ' ')"
PATH="$TMP/bin:$PATH" "$MAIN/Scripts/dev" hello > "$TMP/output" 2>&1
status=$?
engine="$(PATH="$TMP/bin:$PATH" "$MAIN/Scripts/dev" engine 2> /dev/null)"
rm "$TMP/edit-during-build"
[ "$status" -eq 1 ] && grep -qF "The sources changed while the tool built" "$TMP/output" && ! grep -q "hello" "$TMP/output" \
  && [ -z "$engine" ] && [ "$(ls "$BUILDS" | wc -l | tr -d ' ')" -le "$before" ] \
  && pass "a build whose sources changed while it built is neither cached nor run, and engine prints no path" \
  || fail "a build whose sources changed while it built is neither cached nor run, and engine prints no path" "exit $status: $(cat "$TMP/output") | engine: $engine"
set_version "$MAIN" v1

# DEV_FLOW_PATH: the package builds against that folder of the framework's sources, which count in the hash,
# and the tool gets the folder
mkdir -p "$TMP/framework/Sources"
echo "// the framework" > "$TMP/framework/Package.swift"
echo "f1" > "$TMP/framework/Sources/Tool.swift"
DEV_FLOW_PATH="$TMP/framework" dev "$MAIN" hello
expect "an override builds the sources against the framework's folder" $? 0 10 "🔄 Building the tool, Scripts/Tool on $TMP/framework...
v1 hello"
[ "$(tail -n 1 "$TMP/overrides.log")" = "$TMP/framework" ] && pass "which the build reads from DEV_FLOW_PATH" \
  || fail "which the build reads from DEV_FLOW_PATH" "built with: $(tail -n 1 "$TMP/overrides.log")"
echo "f2" > "$TMP/framework/Sources/Tool.swift"
DEV_FLOW_PATH="$TMP/framework" dev "$MAIN" hello
expect "a change in the framework's sources builds again" $? 0 11 "🔄 Building the tool, Scripts/Tool on $TMP/framework...
v1 hello"
dev "$MAIN" hello
expect "while the pinned build stays" $? 0 11 "v1 hello"
DEV_FLOW_PATH="$TMP/nowhere" dev "$MAIN" hello
expect "an override that names no folder is refused" $? 1 11 "❌ DEV_FLOW_PATH names no folder: $TMP/nowhere."
# No md5 on the PATH, which the sources' hash needs: the bootstrap stops, where it would cache one build under an empty
# key for every version of the sources
mkdir -p "$TMP/nomd5"
for tool in bash git find sort xargs dirname cat mkdir tail sed ls rm mv cp env; do
  ln -sf "$(command -v "$tool")" "$TMP/nomd5/$tool"
done
builds="$(wc -l < "$TMP/builds.log" | tr -d ' ')"
PATH="$TMP/bin:$TMP/nomd5" "$MAIN/Scripts/dev" hello > "$TMP/output" 2>&1
status=$?
[ "$status" -eq 1 ] && grep -qF "couldn't be hashed: find, sort, xargs and md5 have to be on PATH" "$TMP/output" \
  && [ "$(wc -l < "$TMP/builds.log" | tr -d ' ')" = "$builds" ] && [ ! -e "$BUILDS//dev" ] \
  && pass "sources that can't be hashed stop the bootstrap, naming md5, with nothing built or cached" \
  || fail "sources that can't be hashed stop the bootstrap, naming md5, with nothing built or cached" "exit $status: $(cat "$TMP/output")"
# A step of the hash that fails after it printed, so the last md5 still gives a digest, of half the sources
mkdir -p "$TMP/halffind"
printf '#!/bin/bash\n/usr/bin/find "$@"\nexit 1\n' > "$TMP/halffind/find" && chmod +x "$TMP/halffind/find"
builds="$(wc -l < "$TMP/builds.log" | tr -d ' ')"
PATH="$TMP/halffind:$TMP/bin:$PATH" "$MAIN/Scripts/dev" hello > "$TMP/output" 2>&1
status=$?
[ "$status" -eq 1 ] && grep -qF "couldn't be hashed" "$TMP/output" && [ "$(wc -l < "$TMP/builds.log" | tr -d ' ')" = "$builds" ] \
  && pass "a step of the hash that fails stops the bootstrap, though the last one printed a digest" \
  || fail "a step of the hash that fails stops the bootstrap, though the last one printed a digest" "exit $status: $(cat "$TMP/output")"

# The build runs in a fresh environment, with nothing of an Xcode build phase's, as its PLATFORM_NAME, but for a
# proxy's and SSH's variables, which the pin's fetch may need, a command with spaces included
set_version "$MAIN" v6
HTTPS_PROXY="http://proxy:3128" SSH_AUTH_SOCK="$TMP/agent.sock" GIT_SSH_COMMAND="ssh -i $TMP/key" \
  PLATFORM_NAME=iphoneos dev "$MAIN" hello
status=$?
[ "$status" -eq 0 ] && [ "$(tail -n 1 "$TMP/environment.log")" = "http://proxy:3128|$TMP/agent.sock|ssh -i $TMP/key|none" ] \
  && pass "a build keeps a proxy's and SSH's variables, and drops the rest, as an Xcode build phase's PLATFORM_NAME" \
  || fail "a build keeps a proxy's and SSH's variables, and drops the rest, as an Xcode build phase's PLATFORM_NAME" \
    "exit $status, built with: $(tail -n 1 "$TMP/environment.log")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All dev tests passed"
else
  echo "$failures dev test(s) failed"
  exit 1
fi
