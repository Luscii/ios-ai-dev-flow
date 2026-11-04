#!/bin/bash
# Regression tests for Scripts/dev's builds of the tool: one for each version of its sources, kept in the
# repository's shared git folder for every checkout, with the 20 built last kept
#
# Usage: ./Scripts/tests/test-dev.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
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
version="\$(cat "\$2/Sources/main.swift")"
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
expect "a build that fails stops with its log" $? 1 3 "$BUILDING
error: broken
❌ The tool didn't build. Its log: Scripts/Tool/.build/build.log"
# The package's last binary is v1's, which must not stand in for the broken sources
dev "$WORKTREE" hello
expect "and keeps nothing for its sources, so the next run builds again" $? 1 4 "$BUILDING
error: broken
❌ The tool didn't build. Its log: Scripts/Tool/.build/build.log"

# Twenty versions built before any of these, the oldest first
for minute in $(seq 10 29); do
  mkdir -p "$BUILDS/old$minute"
  touch -t "2020010100$minute" "$BUILDS/old$minute"
done
set_version "$WORKTREE" v3
dev "$WORKTREE" hello
expect "a new version builds" $? 0 5 "$BUILDING
v3 hello"
kept="$(ls "$BUILDS" | wc -l | tr -d ' ')"
gone="$(for minute in 10 11 12 13; do [ -e "$BUILDS/old$minute" ] || echo "$minute"; done | paste -sd ' ' -)"
[ "$kept" -eq 20 ] && [ "$gone" = "10 11 12" ] && pass "and only the 20 versions built last are kept" \
  || fail "and only the 20 versions built last are kept" "kept $kept, gone: $gone"

dev "$MAIN" hello
expect "the ones built last among them" $? 0 5 "v1 hello"

# DEV_FLOW_PATH: the package builds against that folder of the framework's sources, which count in the hash,
# and the tool gets the folder
mkdir -p "$TMP/framework/Sources"
echo "// the framework" > "$TMP/framework/Package.swift"
echo "f1" > "$TMP/framework/Sources/Tool.swift"
DEV_FLOW_PATH="$TMP/framework" dev "$MAIN" hello
expect "an override builds the sources against the framework's folder" $? 0 6 "🔄 Building the tool, Scripts/Tool on $TMP/framework...
v1 hello"
[ "$(tail -n 1 "$TMP/overrides.log")" = "$TMP/framework" ] && pass "which the build reads from DEV_FLOW_PATH" \
  || fail "which the build reads from DEV_FLOW_PATH" "built with: $(tail -n 1 "$TMP/overrides.log")"
echo "f2" > "$TMP/framework/Sources/Tool.swift"
DEV_FLOW_PATH="$TMP/framework" dev "$MAIN" hello
expect "a change in the framework's sources builds again" $? 0 7 "🔄 Building the tool, Scripts/Tool on $TMP/framework...
v1 hello"
dev "$MAIN" hello
expect "while the pinned build stays" $? 0 7 "v1 hello"
DEV_FLOW_PATH="$TMP/nowhere" dev "$MAIN" hello
expect "an override that names no folder is refused" $? 1 7 "❌ DEV_FLOW_PATH names no folder: $TMP/nowhere"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All dev tests passed"
else
  echo "$failures dev test(s) failed"
  exit 1
fi
