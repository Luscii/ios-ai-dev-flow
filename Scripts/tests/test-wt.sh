#!/bin/bash
# Regression tests for wt.sh new: a ticket's worktree, fresh from origin/main, set up as its own checkout
#
# Usage: ./Scripts/tests/test-wt.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-ins' copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
mkdir -p "$TMP/fake"

# A stand-in adopted project's main checkout: its scripts committed, a bare origin, a file git doesn't track that
# its config syncs, and a skill and the process doc tracked as links through the git-ignored .dev/framework. Its
# install.sh and generate.sh stand in for the framework's: each logs where it ran and fails when $TMP/fake says
# so, and the install links .dev/framework to a framework's files, as the real one links the pinned checkout. Its
# bootstrap runs them for dev install and dev generate, as wt new's setup steps call them, and the real one, dev-real,
# for every other command
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts" "$MAIN/.dev" "$MAIN/.agents/skills" "$MAIN/Docs" "$TMP/framework/Skills/process/opening-pr" \
  "$TMP/framework/Docs"
# stand_in <Scripts folder>: the real bootstrap there as dev-real, and a dev that runs the folder's install.sh and
# generate.sh for dev install and dev generate, and dev-real for every other command
stand_in() {
  cp "$SCRIPTS/dev" "$1/dev-real"
  cat > "$1/dev" <<'STUB'
#!/bin/bash
case "$1" in
  install | generate) script="$(dirname "$0")/$1.sh" && shift && exec "$script" "$@" ;;
esac
exec "$(dirname "$0")/dev-real" "$@"
STUB
  chmod +x "$1/dev"
}
cp "$SCRIPTS/wt.sh" "$MAIN/Scripts/"
stand_in "$MAIN/Scripts"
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
git init --quiet --bare "$TMP/origin.git"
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
for name in feature/race-splits feat/Race_Splits race-splits feat/race-splits/two; do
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
echo "struct Race {}" > "$TMP/elsewhere/Race.swift"
git -C "$TMP/elsewhere" add -A
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Race"
git -C "$TMP/elsewhere" push --quiet origin main
MOVED="$(git -C "$TMP/elsewhere" rev-parse HEAD)"
output="$(wt new feat/race-splits)"
status=$?
NEW="$MAIN/.worktrees/race-splits"
expect "wt new makes the worktree at .worktrees/<slug>, on the new branch, from origin/main as fetched" \
  test "$status" -eq 0 -a "$(git -C "$NEW" branch --show-current 2> /dev/null)" = "feat/race-splits" \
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

output="$(wt new fix/race-splits)"
status=$?
expect "A slug whose folder exists is refused, and makes no branch" test "$status" -eq 1 \
  -a -n "$(grep -F "exists already" <<< "$output")" -a -z "$(git -C "$MAIN" branch --list fix/race-splits)"

# Run from inside another worktree, whose config syncs nothing: the new one is in the main checkout, and syncs
# what its own config, origin/main's, lists
jq '.sync = []' "$NEW/.dev/config.json" > "$TMP/config.json" && cp "$TMP/config.json" "$NEW/.dev/config.json"
: > "$TMP/calls.log"
output="$(WT_FROM="$NEW" wt new chore/race-form)"
status=$?
FORM="$MAIN/.worktrees/race-form"
expect "From inside another worktree, it makes the worktree in the main checkout, with origin/main's sync list" \
  test "$status" -eq 0 -a "$(git -C "$FORM" branch --show-current 2> /dev/null)" = "chore/race-form" \
  -a "$(cat "$FORM/.env.dev" 2> /dev/null)" = "SUMMIT_API=dev"

# A sync entry's glob matches in any component of its path, leaving out the checkout's own .git, .worktrees and
# .dev, and sync-worktrees.sh takes a worktree's path, inside .worktrees/ or not, as well as its folder's name. Each
# worktree syncs what its own config lists, not the main checkout's. Anything that isn't one of the repository's
# worktrees exits 1, syncing nothing
mkdir -p "$MAIN/Config/Dev" "$MAIN/Config/Prod"
echo "dev" > "$MAIN/Config/Dev/Secrets.plist" && echo "prod" > "$MAIN/Config/Prod/Secrets.plist"
cp "$MAIN/.dev/config.json" "$TMP/main-config.json"
jq '.sync = ["Config/*/Secrets.plist", ".*"]' "$TMP/main-config.json" > "$TMP/sync-config.json"
cp "$TMP/sync-config.json" "$FORM/.dev/config.json"
output="$(cd "$MAIN" && DRY_RUN=1 ./Scripts/dev sync-worktrees race-form 2>&1)"
status=$?
expect "A glob matches in any component, but never the checkout's .git, .worktrees or .dev" test "$status" -eq 0 \
  -a -n "$(grep -F "Config/Dev/Secrets.plist" <<< "$output")" -a -n "$(grep -F "Config/Prod/Secrets.plist" <<< "$output")" \
  -a -n "$(grep -F ".gitignore" <<< "$output")" -a -z "$(grep -E "^\.(git|worktrees|dev)(/|$)" <<< "$output")"
git -C "$MAIN" worktree add --quiet -b chore/outside "$TMP/outside" origin/main
cp "$TMP/sync-config.json" "$TMP/outside/.dev/config.json"
git -C "$MAIN" worktree add --quiet -b chore/main-list "$MAIN/.worktrees/main-list" origin/main
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees "$FORM" "$TMP/outside" main-list 2>&1)"
status=$?
expect "sync-worktrees takes worktrees' paths, inside .worktrees/ or not, and syncs each by its own config's list" \
  test "$status" -eq 0 -a "$(cat "$FORM/Config/Prod/Secrets.plist" 2> /dev/null)" = "prod" \
  -a "$(cat "$TMP/outside/Config/Dev/Secrets.plist" 2> /dev/null)" = "dev" -a ! -e "$MAIN/.worktrees/main-list/Config"
git -C "$MAIN" worktree remove --force "$MAIN/.worktrees/main-list"
rm -rf "$TMP/outside/Config"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees "$TMP/outside" "$TMP" race-nowhere 2>&1)"
status=$?
expect "and exits 1 for what isn't one of the repository's worktrees, syncing nothing" test "$status" -eq 1 \
  -a -n "$(grep -F "Not a worktree of this repository, so nothing was synced: $TMP, $MAIN/.worktrees/race-nowhere" <<< "$output")" \
  -a ! -e "$TMP/outside/Config"
mkdir -p "$MAIN/.worktrees/stray"
output="$(cd "$MAIN" && ./Scripts/dev sync-worktrees 2>&1)"
status=$?
expect "With no arguments, it syncs the repository's worktrees under .worktrees/, and not a folder there that isn't one" \
  test "$status" -eq 0 -a -n "$(grep -F "syncing into race-form" <<< "$output")" -a -z "$(grep -F "stray" <<< "$output")" \
  -a ! -e "$MAIN/.worktrees/stray/Config"
rm -rf "$MAIN/.worktrees/stray"
git -C "$MAIN" worktree remove --force "$TMP/outside"
git -C "$FORM" checkout --quiet -- .dev/config.json
rm -rf "$MAIN/Config"

# What fails after the worktree is added leaves it, with the steps left, each by the worktree's path, as one command
# line
: > "$TMP/calls.log"
touch "$TMP/fake/fail-generate"
output="$(wt new fix/race-timer)"
status=$?
expect "A generate that fails leaves the worktree, naming the fix" test "$status" -eq 1 -a -d "$MAIN/.worktrees/race-timer" \
  -a -n "$(grep -F "its generate failed. Once fixed, run: $MAIN/.worktrees/race-timer/Scripts/dev generate --auto" <<< "$output")"
rm "$TMP/fake/fail-generate"
: > "$TMP/calls.log"
touch "$TMP/fake/fail-install"
output="$(wt new fix/race-pace)"
status=$?
expect "An install that fails leaves the worktree, naming the fix, and generates nothing" test "$status" -eq 1 \
  -a -d "$MAIN/.worktrees/race-pace" \
  -a -n "$(grep -F "its install failed. Once fixed, run: $MAIN/.worktrees/race-pace/Scripts/dev install && $MAIN/.worktrees/race-pace/Scripts/dev generate --auto" <<< "$output")" \
  -a -z "$(grep -F generate "$TMP/calls.log")"
rm "$TMP/fake/fail-install"
# A sync that fails names the sync again by the main checkout's bootstrap, which every layout has, then the rest
mkdir -p "$TMP/failing" && printf '#!/bin/bash\nexit 23\n' > "$TMP/failing/rsync" && chmod +x "$TMP/failing/rsync"
output="$(export PATH="$TMP/failing:$PATH"; wt new fix/race-sync)"
status=$?
expect "A sync that fails leaves the worktree, naming the sync again by the main checkout's bootstrap" test "$status" -eq 1 \
  -a -d "$MAIN/.worktrees/race-sync" \
  -a -n "$(grep -F "its files didn't sync. Once fixed, run: $MAIN/Scripts/dev sync-worktrees $MAIN/.worktrees/race-sync && $MAIN/.worktrees/race-sync/Scripts/dev install" <<< "$output")"
git -C "$MAIN" remote set-url origin "$TMP/missing.git"
output="$(wt new fix/race-laps)"
status=$?
expect "A fetch that fails is refused, and makes no worktree" test "$status" -eq 1 -a ! -e "$MAIN/.worktrees/race-laps" \
  -a -n "$(grep -F "Couldn't fetch origin/main" <<< "$output")"
git -C "$MAIN" remote set-url origin "$TMP/origin.git"

# worktree.generate (Docs/options.md): the project's own command runs in place of generate.sh --auto
git -C "$TMP/elsewhere" pull --quiet origin main
jq --arg log "$TMP/calls.log" '.worktree = {generate: "echo \"own generate in $(pwd -P)\" >> \"\($log)\""}' \
  "$TMP/elsewhere/.dev/config.json" > "$TMP/config.json" && cp "$TMP/config.json" "$TMP/elsewhere/.dev/config.json"
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet -a -m "The project's generate"
git -C "$TMP/elsewhere" push --quiet origin main
: > "$TMP/calls.log"
output="$(wt new feat/race-map)"
status=$?
expect "With worktree.generate, it runs the project's command, and no generate.sh --auto" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "install in $MAIN/.worktrees/race-map
own generate in $MAIN/.worktrees/race-map"
# A config git doesn't track, as a private layer's: the worktree has none of its own, so the sync list is the main
# checkout's, and the config itself comes first
git -C "$MAIN" pull --quiet origin main
git -C "$TMP/elsewhere" rm --quiet --cached .dev/config.json
git -C "$TMP/elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Untrack the config"
git -C "$TMP/elsewhere" push --quiet origin main
cp "$MAIN/.dev/config.json" "$TMP/config.json"
git -C "$MAIN" pull --quiet origin main
cp "$TMP/config.json" "$MAIN/.dev/config.json"
: > "$TMP/calls.log"
output="$(wt new feat/race-pin)"
status=$?
PIN="$MAIN/.worktrees/race-pin"
expect "A worktree with no config of its own syncs from the main checkout's list, the config first" \
  test "$status" -eq 0 -a "$(cat "$PIN/.env.dev" 2> /dev/null)" = "SUMMIT_API=dev" \
  -a "$(cat "$PIN/.dev/config.json" 2> /dev/null)" = "$(cat "$MAIN/.dev/config.json")" \
  -a -n "$(grep -F "own generate in $PIN" "$TMP/calls.log")"
# The two go, so the cases below pick among the worktrees they did before
git -C "$MAIN" worktree remove --force "$MAIN/.worktrees/race-map"
git -C "$MAIN" worktree remove --force "$PIN"

# A stand-in of the framework's own repository, whose worktree installs as a project's does, and a config that syncs
# nothing, where rsync given only a destination would list it
FW="$TMP/dev-flow"
git init --quiet -b main "$FW"
mkdir -p "$FW/Scripts" "$FW/Sources/DevFlow" "$FW/.dev"
cp "$SCRIPTS/wt.sh" "$MAIN/Scripts/install.sh" "$MAIN/Scripts/generate.sh" "$FW/Scripts/"
stand_in "$FW/Scripts"
echo "// The tool" > "$FW/Sources/DevFlow/Tool.swift"
jq '.sync = []' "$SCRIPTS/tests/config.json" > "$FW/.dev/config.json"
git -C "$FW" add -A
git -C "$FW" -c user.name=Test -c user.email=test@example.com commit --quiet -m "dev-flow"
git init --quiet --bare "$TMP/dev-flow.git"
git -C "$FW" remote add origin "$TMP/dev-flow.git"
git -C "$FW" push --quiet origin main
: > "$TMP/calls.log"
output="$(WT_FROM="$FW" wt new feat/merged)"
status=$?
expect "In the framework's own repository it installs too, and generates" test "$status" -eq 0 \
  -a "$(cat "$TMP/calls.log")" = "$(printf 'install in %s\ngenerate --auto in %s, scripts unset' "$FW/.worktrees/merged" "$FW/.worktrees/merged")"
expect "A config that syncs nothing says so, and lists no files" test -n "$(grep -F "Nothing to sync" <<< "$output")" \
  -a -z "$(grep -F "Tool.swift" <<< "$output")"
# A branch whose changelog file waits on origin/main for its release, an earlier PR's of that name, is refused before
# anything is made, asking for another name: the branch couldn't add its own
mkdir -p "$FW/Changes"
printf 'Kind: patch\n\n- Keep the race map.\n- Migration: none.\n' > "$FW/Changes/feat-race-map.md"
git -C "$FW" add -A
git -C "$FW" -c user.name=Test -c user.email=test@example.com commit --quiet -m "Keep the race map"
git -C "$FW" push --quiet origin main
output="$(WT_FROM="$FW" wt new feat/race-map)"
status=$?
expect "A branch whose changelog file is on origin/main is refused, naming it, with nothing made" test "$status" -eq 1 \
  -a ! -e "$FW/.worktrees/race-map" -a -z "$(git -C "$FW" branch --list feat/race-map)" \
  -a -n "$(grep -F "Changes/feat-race-map.md is on origin/main, the entry of an earlier PR on a branch of this name, waiting for its release, so this branch couldn't add its own: name the branch otherwise, dev wt new <type>/<another-slug>" <<< "$output")"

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
  -a "$(head -1 "$TMP/session.log" | cut -d, -f1)" = "claude in $MAIN/.worktrees/race-form" \
  -a "$(tail -n +2 "$TMP/session.log")" = "$(printf -- '--name\nrace-form')"
echo "DEV_FLOW_SESSION='other-cli --title \"\$DEV_FLOW_SESSION_NAME\"'" > "$MAIN/.dev/.env"
output="$(export PATH="$TMP/bin:$PATH"; printf '2\nRace pace\n' | wt)"
status=$?
expect "DEV_FLOW_SESSION starts this computer's CLI there instead, with the name in DEV_FLOW_SESSION_NAME" test "$status" -eq 0 \
  -a "$(head -1 "$TMP/session.log")" = "other-cli in $MAIN/.worktrees/race-pace, DEV_FLOW_SESSION_NAME=Race pace" \
  -a "$(tail -n +2 "$TMP/session.log")" = "$(printf -- '--title\nRace pace')"
rm "$MAIN/.dev/.env"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All wt.sh tests passed"
