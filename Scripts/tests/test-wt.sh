#!/bin/bash
# Regression tests for wt.sh new: a ticket's worktree, fresh from origin/main, set up as its own checkout
#
# Usage: ./Scripts/tests/test-wt.sh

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
# The tool the stand-ins' copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
mkdir -p "$TMP/fake"

# A stand-in adopted project's main checkout: its scripts committed, a bare origin, a file git doesn't track that
# its config syncs, and a skill and the process doc tracked as links through the git-ignored .dev/framework. Its
# install.sh and generate.sh stand in for the framework's: each logs where it ran and fails when $TMP/fake says
# so, and the install links .dev/framework to a framework's files, as the real one links the pinned checkout
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts" "$MAIN/.dev" "$MAIN/.agents/skills" "$MAIN/Docs" "$TMP/framework/Skills/process/opening-pr" \
  "$TMP/framework/Docs"
cp "$SCRIPTS/dev" "$SCRIPTS/wt.sh" "$MAIN/Scripts/"
echo "# Opening a PR" > "$TMP/framework/Skills/process/opening-pr/SKILL.md"
echo "# Development Process" > "$TMP/framework/Docs/development-process.md"
ln -s ../../.dev/framework/Skills/process/opening-pr "$MAIN/.agents/skills/opening-pr"
ln -s ../.dev/framework/Docs/development-process.md "$MAIN/Docs/development-process.md"
printf 'framework\ntasks/\n' > "$MAIN/.dev/.gitignore"
echo ".env.dev" > "$MAIN/.gitignore"
# A pattern at the root, .env*, matches .env.dev there, which it syncs to the worktree's root
jq '.sync = [".env*", ".netrc"]' "$SCRIPTS/tests/config.json" > "$MAIN/.dev/config.json"
cat > "$MAIN/Scripts/install.sh" <<STUB
#!/bin/bash
echo "install in \$(pwd -P)" >> "$TMP/calls.log"
[ ! -e "$TMP/fake/fail-install" ] || exit 1
ln -sfn "$TMP/framework" .dev/framework
STUB
cat > "$MAIN/Scripts/generate.sh" <<STUB
#!/bin/bash
echo "generate \$* in \$(pwd -P), scripts \${DEV_FLOW_SCRIPTS:-unset}" >> "$TMP/calls.log"
[ ! -e "$TMP/fake/fail-generate" ]
STUB
chmod +x "$MAIN/Scripts/install.sh" "$MAIN/Scripts/generate.sh"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Summit"
git init --quiet --bare -b main "$TMP/origin.git"
git -C "$MAIN" remote add origin "$TMP/origin.git"
git -C "$MAIN" push --quiet origin main
git -C "$MAIN" fetch --quiet origin main
echo "SUMMIT_API=dev" > "$MAIN/.env.dev"

# wt <args...>: the stand-in's wt.sh, run from the main checkout, or from the checkout WT_FROM names
wt() {
  (cd "${WT_FROM:-$MAIN}" && ./Scripts/wt.sh "$@" 2>&1)
}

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

# A name outside <type>/<kebab-slug> makes no worktree
for name in feature/hike-splits feat/Hike_Splits hike-splits feat/hike-splits/two; do
  output="$(wt new "$name")"
  status=$?
  expect "wt new refuses $name, naming the rule" test "$status" -eq 1 -a ! -e "$MAIN/.worktrees" \
    -a -n "$(grep -F "<type>/<kebab-slug>" <<< "$output")"
done
output="$(wt new)"
status=$?
expect "wt new refuses no name" test "$status" -eq 1 -a ! -e "$MAIN/.worktrees"

# origin/main moves on after the main checkout's last fetch, so the worktree starts from origin's main as fetched
git clone --quiet "$TMP/origin.git" "$TMP/elsewhere"
echo "struct Hike {}" > "$TMP/elsewhere/Hike.swift"
git -C "$TMP/elsewhere" add -A
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Hike"
git -C "$TMP/elsewhere" push --quiet origin main
MOVED="$(git -C "$TMP/elsewhere" rev-parse HEAD)"
output="$(wt new feat/hike-splits)"
status=$?
NEW="$MAIN/.worktrees/hike-splits"
expect "wt new makes the worktree at .worktrees/<slug>, on the new branch, from origin/main as fetched" \
  test "$status" -eq 0 -a "$(git -C "$NEW" branch --show-current 2> /dev/null)" = "feat/hike-splits" \
  -a "$(git -C "$NEW" rev-parse HEAD 2> /dev/null)" = "$MOVED"
expect "It copies in the files the config syncs that the main checkout has" \
  test "$(cat "$NEW/.env.dev" 2> /dev/null)" = "SUMMIT_API=dev" -a ! -e "$NEW/.netrc"
expect "It installs, then generates, in the new worktree, which its scripts' bootstrap roots" \
  test "$(cat "$TMP/calls.log" 2> /dev/null)" = "install in $NEW
generate --auto in $NEW, scripts unset"
expect "The worktree's skill and process doc resolve through its own framework link, with no tracked change" \
  test -f "$NEW/.agents/skills/opening-pr/SKILL.md" -a -f "$NEW/Docs/development-process.md" \
  -a -z "$(git -C "$NEW" status --porcelain 2> /dev/null)"
expect "It prints the worktree's path last" test "$(tail -n 1 <<< "$output")" = "$NEW"
expect "It brings the main checkout to that origin/main too, since the main checkout's tool guards the worktree" \
  test "$(git -C "$MAIN" rev-parse HEAD)" = "$MOVED" -a "$(git -C "$MAIN" branch --show-current)" = "main"

output="$(wt new fix/hike-splits)"
status=$?
expect "A slug whose folder exists is refused, and makes no branch" test "$status" -eq 1 \
  -a -n "$(grep -F "exists already" <<< "$output")" -a -z "$(git -C "$MAIN" branch --list fix/hike-splits)"

# Run from inside another worktree, whose config syncs nothing: the new one is in the main checkout, and syncs
# what its own config, origin/main's, lists
jq '.sync = []' "$NEW/.dev/config.json" > "$TMP/config.json" && cp "$TMP/config.json" "$NEW/.dev/config.json"
: > "$TMP/calls.log"
output="$(WT_FROM="$NEW" wt new chore/hike-form)"
status=$?
FORM="$MAIN/.worktrees/hike-form"
expect "From inside another worktree, it makes the worktree in the main checkout, with origin/main's sync list" \
  test "$status" -eq 0 -a "$(git -C "$FORM" branch --show-current 2> /dev/null)" = "chore/hike-form" \
  -a "$(cat "$FORM/.env.dev" 2> /dev/null)" = "SUMMIT_API=dev"

# A sync entry's glob matches in any component of its path, leaving out the checkout's own .git, .worktrees and
# .dev, and sync-worktrees.sh takes a worktree's path, inside .worktrees/ or not, as well as its folder's name. Anything
# that isn't one of the repository's worktrees exits 1, syncing nothing
mkdir -p "$MAIN/Config/Dev" "$MAIN/Config/Prod"
echo "dev" > "$MAIN/Config/Dev/Secrets.plist" && echo "prod" > "$MAIN/Config/Prod/Secrets.plist"
cp "$MAIN/.dev/config.json" "$TMP/main-config.json"
jq '.sync = ["Config/*/Secrets.plist", ".*"]' "$TMP/main-config.json" > "$MAIN/.dev/config.json"
output="$(cd "$MAIN" && DRY_RUN=1 ./Scripts/dev sync-worktrees hike-form 2>&1)"
status=$?
expect "A glob matches in any component, but never the checkout's .git, .worktrees or .dev, nor a file git tracks" test "$status" -eq 0 \
  -a -n "$(grep -F "Config/Dev/Secrets.plist" <<< "$output")" -a -n "$(grep -F "Config/Prod/Secrets.plist" <<< "$output")" \
  -a -z "$(grep -F ".gitignore" <<< "$output")" -a -z "$(grep -E "^\.(git|worktrees|dev)(/|$)" <<< "$output")"
git -C "$MAIN" worktree add --quiet -b chore/outside "$TMP/outside" origin/main
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees "$FORM" "$TMP/outside" 2>&1)"
status=$?
expect "sync-worktrees takes worktrees' paths, inside .worktrees/ or not" test "$status" -eq 0 \
  -a "$(cat "$FORM/Config/Prod/Secrets.plist" 2> /dev/null)" = "prod" -a "$(cat "$TMP/outside/Config/Dev/Secrets.plist" 2> /dev/null)" = "dev"
rm -rf "$TMP/outside/Config"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees "$TMP/outside" "$TMP" hike-nowhere 2>&1)"
status=$?
expect "and exits 1 for what isn't one of the repository's worktrees, syncing nothing" test "$status" -eq 1 \
  -a -n "$(grep -F "Not a worktree of this repository, so nothing was synced: $TMP, $MAIN/.worktrees/hike-nowhere" <<< "$output")" \
  -a ! -e "$TMP/outside/Config"
mkdir -p "$MAIN/.worktrees/stray"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees 2>&1)"
status=$?
expect "With no arguments, it syncs the repository's worktrees under .worktrees/, and not a folder there that isn't one" \
  test "$status" -eq 0 -a -n "$(grep -F "syncing into hike-form" <<< "$output")" -a -z "$(grep -F "stray" <<< "$output")" \
  -a ! -e "$MAIN/.worktrees/stray/Config"
rm -rf "$MAIN/.worktrees/stray"
# A file newer in the worktree is its own edit, which a sync leaves, and a file git tracks in the main checkout, as
# the .gitignore that .* matches, is never copied, whichever copy is the newer: the worktree's checkout has its own
echo "the ticket's" > "$FORM/Config/Dev/Secrets.plist"
touch -t 202001010000 "$MAIN/Config/Dev/Secrets.plist"
echo "# The ticket's own line" >> "$FORM/.gitignore"
touch -t 202001010000 "$FORM/.gitignore"
rm "$FORM/Config/Prod/Secrets.plist"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees hike-form 2>&1)"
status=$?
expect "A sync leaves a file newer in the worktree, never copies a file git tracks, and copies what the worktree lacks" \
  test "$status" -eq 0 -a "$(cat "$FORM/Config/Dev/Secrets.plist")" = "the ticket's" \
  -a -n "$(grep -F "The ticket's own line" "$FORM/.gitignore")" -a "$(cat "$FORM/Config/Prod/Secrets.plist" 2> /dev/null)" = "prod"
git -C "$FORM" checkout --quiet .gitignore
# A tracked file is never copied, though the main checkout's copy is the newer, whatever its name and whichever way
# the list reaches it: an accent, which git quotes in a listing, a bracket, which is a pattern to git and to rsync, an
# entry spelled with ./, a file listed itself, and one reached through a link to its folder. The rest of a folder
# that holds one is copied as rsync copies it: a subfolder's files, an empty folder, and a link to a folder as a link
cp "$MAIN/.dev/config.json" "$TMP/globs-config.json"
jq '.sync = ["./Seeds", "./Loose[1].plist", "Alias/café.plist"]' "$TMP/main-config.json" > "$MAIN/.dev/config.json"
mkdir -p "$MAIN/Seeds/Media" "$MAIN/Seeds/Empty" "$FORM/Seeds"
for name in "Seeds/café.plist" "Seeds/hike[1].plist" "Loose[1].plist"; do
  echo "main's, tracked" > "$MAIN/$name"
  echo "the ticket's edit" > "$FORM/$name"
  touch -t 202001010000 "$FORM/$name"
done
echo "untracked" > "$MAIN/Seeds/Media/clip[2].mov"
ln -s Media "$MAIN/Seeds/latest"
ln -s Seeds "$MAIN/Alias"
git -C "$MAIN" add -f "Seeds/café.plist" "Seeds/hike[1].plist" "Loose[1].plist"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees hike-form 2>&1)"
status=$?
expect "A tracked file is never copied, whatever its name and whichever way the list reaches it" \
  test "$status" -eq 0 -a "$(cat "$FORM/Seeds/café.plist")" = "the ticket's edit" \
  -a "$(cat "$FORM/Seeds/hike[1].plist")" = "the ticket's edit" -a "$(cat "$FORM/Loose[1].plist")" = "the ticket's edit" \
  -a ! -e "$FORM/Alias"
expect "and the rest of its folder is copied as it was: a subfolder's files, an empty folder, and a link as a link" \
  test "$(cat "$FORM/Seeds/Media/clip[2].mov" 2> /dev/null)" = "untracked" -a -d "$FORM/Seeds/Empty" \
  -a "$(readlink "$FORM/Seeds/latest" 2> /dev/null)" = "Media"
git -C "$MAIN" rm --quiet -r --cached Seeds "Loose[1].plist"
rm -rf "$MAIN/Seeds" "$MAIN/Alias" "$MAIN/Loose[1].plist" "$FORM/Seeds" "$FORM/Loose[1].plist"
cp "$TMP/globs-config.json" "$MAIN/.dev/config.json"
git -C "$MAIN" worktree remove --force "$TMP/outside"
cp "$TMP/main-config.json" "$MAIN/.dev/config.json"
rm -rf "$MAIN/Config"

# What fails after the worktree is added leaves it, with the steps left, each by the worktree's path, as one command
# line
: > "$TMP/calls.log"
touch "$TMP/fake/fail-generate"
output="$(wt new fix/hike-timer)"
status=$?
expect "A generate that fails leaves the worktree, naming the fix" test "$status" -eq 1 -a -d "$MAIN/.worktrees/hike-timer" \
  -a -n "$(grep -F "its generate failed. Once fixed, run: $MAIN/.worktrees/hike-timer/Scripts/generate.sh --auto" <<< "$output")"
rm "$TMP/fake/fail-generate"
: > "$TMP/calls.log"
touch "$TMP/fake/fail-install"
output="$(wt new fix/hike-pace)"
status=$?
expect "An install that fails leaves the worktree, naming the fix, and generates nothing" test "$status" -eq 1 \
  -a -d "$MAIN/.worktrees/hike-pace" \
  -a -n "$(grep -F "its install failed. Once fixed, run: $MAIN/.worktrees/hike-pace/Scripts/install.sh && $MAIN/.worktrees/hike-pace/Scripts/generate.sh --auto" <<< "$output")" \
  -a -z "$(grep -F generate "$TMP/calls.log")"
rm "$TMP/fake/fail-install"
git -C "$MAIN" remote set-url origin "$TMP/missing.git"
output="$(wt new fix/hike-legs)"
status=$?
expect "A fetch that fails is refused, and makes no worktree" test "$status" -eq 1 -a ! -e "$MAIN/.worktrees/hike-legs" \
  -a -n "$(grep -F "Couldn't fetch origin/main" <<< "$output")"
git -C "$MAIN" remote set-url origin "$TMP/origin.git"

# The main checkout's tool guards every worktree, so wt new brings it to the origin/main it fetched, as merged.sh does:
# set up again with its install when the pull leaves it with a thin package and no link to its pinned checkout, as
# after a bump of the pin (test-merged.sh has each way of being behind it), and left with a question for the developer
# when main isn't checked out there, the worktree made all the same
mkdir -p "$TMP/elsewhere/Scripts/Tool" && echo "// The pin, bumped" > "$TMP/elsewhere/Scripts/Tool/Package.swift"
git -C "$TMP/elsewhere" add -A
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Bump the pin"
git -C "$TMP/elsewhere" push --quiet origin main
: > "$TMP/calls.log"
output="$(wt new fix/hike-tool)"
status=$?
expect "After a bump of the pin on origin/main, wt new pulls the main checkout and sets it up again, before the worktree" \
  test "$status" -eq 0 -a "$(git -C "$MAIN" rev-parse HEAD)" = "$(git -C "$TMP/elsewhere" rev-parse HEAD)" \
  -a "$(head -1 "$TMP/calls.log")" = "install in $MAIN" -a "$(sed -n 2p "$TMP/calls.log")" = "install in $MAIN/.worktrees/hike-tool" \
  -a -n "$(grep -F "The main checkout isn't set up for its pin, so it is set up again" <<< "$output")"
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Move on"
git -C "$TMP/elsewhere" push --quiet origin main
git -C "$MAIN" switch --quiet -c local/work
output="$(wt new fix/hike-zone)"
status=$?
expect "With another branch checked out in the main checkout, it asks the developer, and makes the worktree all the same" \
  test "$status" -eq 0 -a "$(git -C "$MAIN/.worktrees/hike-zone" rev-parse HEAD)" = "$(git -C "$TMP/elsewhere" rev-parse HEAD)" \
  -a -n "$(grep -F "The main checkout has local/work checked out, not main, so it wasn't pulled: ask the developer whether to switch it to main" <<< "$output")"
git -C "$MAIN" switch --quiet main
git -C "$MAIN" merge --quiet --ff-only origin/main
git -C "$MAIN" branch --quiet -D local/work
: > "$TMP/calls.log"
output="$(wt new fix/hike-zulu)"
status=$?
# A bump pulled by hand leaves the main checkout at origin/main and behind its pin, which no later pull would mend
expect "A main checkout at origin/main already, and behind its pin, is set up again, as merged.sh does" \
  test "$status" -eq 0 -a "$(head -1 "$TMP/calls.log")" = "install in $MAIN" \
  -a -n "$(grep -F "The main checkout isn't set up for its pin, so it is set up again" <<< "$output")" \
  -a -z "$(grep -F "wasn't pulled" <<< "$output")" -a -z "$(grep -F "didn't fast-forward" <<< "$output")"
# from what it fetched, with no second trip to origin: a pull that failed there would leave the pin as it was
mkdir -p "$TMP/nopull"
printf '#!/bin/bash\n[[ " $* " != *" pull "* ]] || exit 1\nexec %s "$@"\n' "$(command -v git)" > "$TMP/nopull/git"
chmod +x "$TMP/nopull/git"
: > "$TMP/calls.log"
output="$(PATH="$TMP/nopull:$PATH" wt new fix/hike-yard)"
status=$?
expect "and with no pull, whose failure would leave it behind its pin" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/calls.log")" = "install in $MAIN" -a -z "$(grep -F "didn't fast-forward" <<< "$output")"

# A stand-in of the framework's own repository, whose worktree installs as a project's does, and a config that syncs
# nothing, where rsync given only a destination would list it
FW="$TMP/dev-flow-work"
git init --quiet -b main "$FW"
mkdir -p "$FW/Scripts" "$FW/Sources/DevFlow" "$FW/.dev"
cp "$SCRIPTS/dev" "$SCRIPTS/wt.sh" "$MAIN/Scripts/install.sh" "$MAIN/Scripts/generate.sh" \
  "$FW/Scripts/"
echo "// The tool" > "$FW/Sources/DevFlow/Tool.swift"
jq '.sync = []' "$SCRIPTS/tests/config.json" > "$FW/.dev/config.json"
git -C "$FW" add -A
git -C "$FW" -c user.name=Test -c user.email=test@example.com commit --quiet -m "dev-flow-work"
git init --quiet --bare "$TMP/dev-flow-work.git"
git -C "$FW" remote add origin "$TMP/dev-flow-work.git"
git -C "$FW" push --quiet origin main
: > "$TMP/calls.log"
output="$(WT_FROM="$FW" wt new feat/merged)"
status=$?
expect "In the framework's own repository it installs too, and generates" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "$(printf 'install in %s\ngenerate --auto in %s, scripts unset' "$FW/.worktrees/merged" "$FW/.worktrees/merged")"
expect "A config that syncs nothing says so, and lists no files" test -n "$(grep -F "Nothing to sync" <<< "$output")" \
  -a -z "$(grep -F "Tool.swift" <<< "$output")"

# A picked worktree's session starts in it: Claude Code, named, unless the main checkout's .dev/.env names this
# computer's CLI in DEV_FLOW_SESSION, which gets the name in DEV_FLOW_SESSION_NAME. The fakes log their folder, the
# name they got and their arguments
mkdir -p "$TMP/bin"
for cli in claude other-cli; do
  cat > "$TMP/bin/$cli" <<EOF
#!/bin/bash
{ echo "$cli in \$(pwd -P), DEV_FLOW_SESSION_NAME=\${DEV_FLOW_SESSION_NAME:-unset}"; printf '%s\n' "\$@"; } > "$TMP/session.log"
EOF
  chmod +x "$TMP/bin/$cli"
done
output="$(export PATH="$TMP/bin:$PATH"; printf '1\n\n' | wt)"
status=$?
expect "A picked worktree starts Claude Code in it, named after the worktree unless given a name" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/session.log" | cut -d, -f1)" = "claude in $MAIN/.worktrees/hike-form" \
  -a "$(tail -n +2 "$TMP/session.log")" = "$(printf -- '--name\nhike-form')"
echo "DEV_FLOW_SESSION='other-cli --title \"\$DEV_FLOW_SESSION_NAME\"'" > "$MAIN/.dev/.env"
output="$(export PATH="$TMP/bin:$PATH"; printf '2\nHike pace\n' | wt)"
status=$?
expect "DEV_FLOW_SESSION starts this computer's CLI there instead, with the name in DEV_FLOW_SESSION_NAME" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/session.log")" = "other-cli in $MAIN/.worktrees/hike-pace, DEV_FLOW_SESSION_NAME=Hike pace" \
  -a "$(tail -n +2 "$TMP/session.log")" = "$(printf -- '--title\nHike pace')"
rm "$MAIN/.dev/.env" "$TMP/session.log"
output="$(export PATH="$TMP/bin:$PATH"; wt hike-form extra)"
status=$?
expect "A worktree named with a word after it is refused, naming the word, and starts no session" test "$status" -eq 1 \
  -a ! -e "$TMP/session.log" -a -n "$(grep -F "Unknown argument: extra" <<< "$output")"
output="$(export PATH="$TMP/bin:$PATH"; wt --dry-run)"
status=$?
expect "and so is an option alone, which names no worktree" test "$status" -eq 1 -a ! -e "$TMP/session.log" \
  -a -n "$(grep -F "Unknown option: --dry-run" <<< "$output")"
output="$(wt new --help)"
status=$?
expect "wt new --help prints the usage, in place of the branch's rule" test "$status" -eq 0 \
  -a -n "$(grep -F "Usage: wt.sh [<worktree>]" <<< "$output")" -a -z "$(grep -F "Name the worktree's branch" <<< "$output")"

# The developer's switch: a ticket's branch takes the choice made for the branch it's made from
switch_file() {
  printf '%s/.dev/switch/.branches/%s' "$MAIN" "$(printf %s "$1" | shasum -a 256 | cut -d' ' -f1)"
}
mkdir -p "$MAIN/.dev/switch/.branches" && echo on > "$(switch_file main)" && echo off > "$(switch_file feat/switched)"
output="$(wt new feat/switched)"
status=$?
expect "A ticket's branch takes the DevFlow choice of the branch it's made from, over one left by its name" \
  test "$status" -eq 0 -a "$(cat "$(switch_file feat/switched)")" = on
rm "$(switch_file main)" && echo off > "$(switch_file feat/unswitched)"
output="$(wt new feat/unswitched)"
status=$?
expect "and none when that one has none" test "$status" -eq 0 -a ! -e "$(switch_file feat/unswitched)"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All wt.sh tests passed"
