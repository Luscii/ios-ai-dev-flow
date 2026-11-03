#!/bin/bash
# Regression tests for install.sh, doctor.sh and config.sh: a project set up from an empty folder, run again
# with nothing to change, checked behind its version, on a path override, with a dangling link, and its config
# read by key
#
# Usage: ./Scripts/tests/test-install.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copies of the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

# A stand-in framework at version 1.2.0, with the files install reads: a git repository that is its own origin,
# with a later tag than its changelog names
FW="$TMP/dev-flow"
mkdir -p "$FW/Skills/process/opening-pr" "$FW/Skills/apple/bump-version" "$FW/Docs" "$FW/Templates" "$FW/Scripts/hooks"
cp "$SCRIPTS/dev" "$FW/Scripts/"
cp "$SCRIPTS/hooks/pre-push" "$FW/Scripts/hooks/"
cp "$SCRIPTS/../Templates/AGENTS.md" "$SCRIPTS/../Templates/AGENTS-apple.md" "$SCRIPTS/../Templates/mcp.json" "$SCRIPTS/../Templates/codex-config.toml" \
  "$SCRIPTS/../Templates/pull_request_template.md" "$FW/Templates/"
echo "# Opening a PR" > "$FW/Skills/process/opening-pr/SKILL.md"
echo "# Bumping the version" > "$FW/Skills/apple/bump-version/SKILL.md"
echo "# The process" > "$FW/Docs/development-process.md"
printf '# Changelog\n\n## Unreleased\n\n- Next\n\n## 1.2.0\n\n- First\n' > "$FW/CHANGELOG.md"
git init --quiet -b main "$FW"
git -C "$FW" add -A
git -C "$FW" -c user.name=Test -c user.email=test@example.com commit --quiet -m "1.2.0"
git -C "$FW" tag 1.2.0
git -C "$FW" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "1.3.0"
git -C "$FW" tag 1.3.0
git -C "$FW" remote add origin "$FW"

# A stand-in project: an empty repository with its config, Tepuy's, and a copy of the bootstrap to run
PROJECT="$TMP/app"
git init --quiet -b main "$PROJECT"
mkdir -p "$PROJECT/Scripts" "$PROJECT/.dev"
cp "$SCRIPTS/dev" "$PROJECT/Scripts/"
cp "$SCRIPTS/tests/config.json" "$PROJECT/.dev/config.json"
printf '# App\n\nKeep this line, the project'"'"'s own.\n' > "$PROJECT/AGENTS.md"

# dev <command>...: the project's bootstrap, on the stand-in framework as a path override
dev() {
  (cd "$PROJECT" && DEV_FLOW_PATH="$FW" ./Scripts/dev "$@" 2>&1)
}

# dev_pinned <command>...: the bootstrap with no override, resolving the pinned framework with a swift stand-in
# that copies the framework into the checkout SwiftPM would make
dev_pinned() {
  (cd "$PROJECT" && PATH="$TMP/bin:$PATH" ./Scripts/dev "$@" 2>&1)
}

mkdir -p "$TMP/bin" "$PROJECT/Scripts/Tool"
echo "// the thin package" > "$PROJECT/Scripts/Tool/Package.swift"
cat > "$TMP/bin/swift" <<EOF
#!/bin/bash
[ "\$1 \$2" = "package resolve" ] || exit 1
mkdir -p "\$4/.build/checkouts"
rm -rf "\$4/.build/checkouts/dev-flow"
cp -R "$FW" "\$4/.build/checkouts/dev-flow"
EOF
chmod +x "$TMP/bin/swift"

commit_project() {
  git -C "$PROJECT" add -A
  git -C "$PROJECT" -c user.name=Test -c user.email=test@example.com commit --quiet -m "$1"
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

# Install into the empty project: the link to the framework, the bootstrap and the shims, the hook, the skills
# of both sets as links, the doc, the templates, and the block of AGENTS.md after the project's own lines
output="$(dev install)"
status=$?
expect "install sets an empty project up" test "$status" -eq 0 \
  -a "$(readlink "$PROJECT/.dev/framework")" = "$FW" \
  -a -x "$PROJECT/Scripts/task.sh" -a -x "$PROJECT/Scripts/build.sh" -a ! -e "$PROJECT/Scripts/pre-push.sh" \
  -a -x "$PROJECT/Scripts/hooks/pre-push" \
  -a "$(git -C "$PROJECT" config core.hooksPath)" = "Scripts/hooks"
expect "The shims run the bootstrap's command" grep -q 'exec "$(dirname "$0")/dev" task "$@"' "$PROJECT/Scripts/task.sh"
expect "The skills of both sets link through the framework link, for both agents" \
  test "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# Opening a PR" \
  -a "$(cat "$PROJECT/.claude/skills/bump-version/SKILL.md")" = "# Bumping the version" \
  -a "$(readlink "$PROJECT/.agents/skills/opening-pr")" = "../../.dev/framework/Skills/process/opening-pr"
expect "The process doc links through the framework link" \
  test "$(cat "$PROJECT/Docs/development-process.md")" = "# The process" \
  -a "$(readlink "$PROJECT/Docs/development-process.md")" = "../.dev/framework/Docs/development-process.md"
expect "The PR template and the MCP configs are the version's" \
  cmp -s "$PROJECT/.github/pull_request_template.md" "$FW/Templates/pull_request_template.md" \
  && cmp -s "$PROJECT/.mcp.json" "$FW/Templates/mcp.json" && cmp -s "$PROJECT/.codex/config.toml" "$FW/Templates/codex-config.toml"
expect "AGENTS.md keeps the project's lines and gets the version's block with the commands table" \
  test "$(head -3 "$PROJECT/AGENTS.md")" = "$(printf '# App\n\nKeep this line, the project'"'"'s own.')" \
  -a "$(grep -c '^<!-- dev-flow 1.2.0 -->$' "$PROJECT/AGENTS.md")" = 1 \
  -a "$(grep -c '^<!-- /dev-flow -->$' "$PROJECT/AGENTS.md")" = 1 \
  && grep -q '^./Scripts/publish.sh *# Open or update the PR' "$PROJECT/AGENTS.md" \
  && grep -q '^## Development Process$' "$PROJECT/AGENTS.md"
expect "The block has the Apple rules, since the tool has the Apple commands, and the project's own checks" \
  grep -q 'goes behind a `DevelopmentFlag`' "$PROJECT/AGENTS.md" \
  && grep -q 'gate (S5) runs on the commit: `./Scripts/check.sh`, `./Scripts/build.sh`, `./Scripts/test.sh`.' "$PROJECT/AGENTS.md" \
  && ! grep -q '{{' "$PROJECT/AGENTS.md"
expect "The runtime state and the framework link are ignored" test "$(cat "$PROJECT/.dev/.gitignore")" = "$(printf 'tasks/\nreview/\nframework')"

# A second run changes nothing
commit_project "Set up"
output="$(dev install)"
status=$?
expect "A second install changes nothing" test "$status" -eq 0 -a -z "$(git -C "$PROJECT" status --porcelain)" \
  && grep -q "nothing to change" <<< "$output"

# The doctor on the set-up project: nothing wrong, the override reported, and the later tag named
output="$(dev doctor)"
status=$?
expect "doctor passes a set-up project, naming the override and the latest tag" test "$status" -eq 0 \
  && grep -q "override is in use, DEV_FLOW_PATH=$FW" <<< "$output" && grep -q "dev-flow 1.2.0, the latest tag is 1.3.0" <<< "$output"

# Behind its version: the block's marker names another version
sed -i '' 's/<!-- dev-flow 1.2.0 -->/<!-- dev-flow 1.1.0 -->/' "$PROJECT/AGENTS.md"
output="$(dev doctor)"
status=$?
expect "doctor fails a project behind its version, naming the block's" test "$status" -eq 1 \
  && grep -q "AGENTS.md's dev-flow block is version 1.1.0, not 1.2.0" <<< "$output"
git -C "$PROJECT" checkout --quiet AGENTS.md

# A dangling skill link, a missing shim, a template that drifted, hooks not installed, and a config that lacks
# a key: each named, and the exit 1
ln -sfn ../../nowhere "$PROJECT/.agents/skills/opening-pr"
rm "$PROJECT/Scripts/flow.sh"
echo "edited" >> "$PROJECT/.mcp.json"
git -C "$PROJECT" config --unset core.hooksPath
jq 'del(.checks)' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a dangling link, a missing shim, a drifted template, the hooks and the config" test "$status" -eq 1 \
  && grep -q ".agents/skills/opening-pr links to ../../nowhere" <<< "$output" \
  && grep -q "Scripts/flow.sh is missing" <<< "$output" \
  && grep -q ".mcp.json differs from version 1.2.0's" <<< "$output" \
  && grep -q "core.hooksPath isn't Scripts/hooks" <<< "$output" \
  && grep -q ".dev/config.json lacks checks, each with its name and command" <<< "$output" \
  && grep -q "5 problem(s)" <<< "$output"
git -C "$PROJECT" checkout --quiet .
chmod -x "$PROJECT/Scripts/task.sh" "$PROJECT/Scripts/hooks/pre-push"
jq '.families = {} | .checklists.ticket = [{id: "S1"}]' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a shim and a hook that can't run, and a config of the wrong shape" test "$status" -eq 1 \
  && grep -q "Scripts/task.sh isn't executable" <<< "$output" && grep -q "Scripts/hooks/pre-push isn't executable" <<< "$output" \
  && grep -q "lacks families, each with its modelPrefix and reviewer.model" <<< "$output" \
  && grep -q "lacks checklists.ticket, its stages each with id, title and owner" <<< "$output" \
  && grep -q "4 problem(s)" <<< "$output"
git -C "$PROJECT" checkout --quiet .
chmod +x "$PROJECT/Scripts/task.sh" "$PROJECT/Scripts/hooks/pre-push"
rm -rf "$PROJECT/Docs/development-process.md"
ln -s ../.dev/framework/Docs/development-process.md "$PROJECT/Docs/development-process.md"
rm "$FW/Docs/development-process.md"
output="$(dev doctor)"
status=$?
expect "doctor names a link whose framework file is gone" test "$status" -eq 1 \
  && grep -q "Docs/development-process.md is a dangling link" <<< "$output"
git -C "$FW" checkout --quiet Docs/development-process.md

# A project's own skill where the framework's link goes: refused by name
rm "$PROJECT/.agents/skills/opening-pr"
mkdir "$PROJECT/.agents/skills/opening-pr" && echo "# The project's own" > "$PROJECT/.agents/skills/opening-pr/SKILL.md"
output="$(dev install)"
status=$?
expect "install refuses to replace a project's own skill" test "$status" -eq 1 \
  -a "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# The project's own" \
  && grep -q ".agents/skills/opening-pr is the project's own" <<< "$output"
rm -rf "$PROJECT/.agents/skills/opening-pr"

# With no override, install resolves the pinned framework into the thin package's checkout and links that
output="$(dev_pinned install)"
status=$?
expect "install with no override resolves the pinned framework and links its checkout" test "$status" -eq 0 \
  -a "$(readlink "$PROJECT/.dev/framework")" = "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow" \
  -a "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# Opening a PR"
output="$(dev_pinned doctor)"
status=$?
expect "doctor on the pinned framework reports no override" test "$status" -eq 0 \
  && ! grep -q "override" <<< "$output" && grep -q "dev-flow 1.2.0" <<< "$output"
# A bump that runs a binary another checkout built leaves this checkout's checkout behind: install resolves it
printf '# Changelog\n\n## 1.1.0\n' > "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow/CHANGELOG.md"
output="$(dev_pinned install)"
status=$?
expect "install resolves the pin every time, so a checkout left behind is the pin's version again" test "$status" -eq 0 \
  -a "$(grep -c '^<!-- dev-flow 1.2.0 -->$' "$PROJECT/AGENTS.md")" = 1 \
  && grep -q "nothing to change" <<< "$output"

# config <key>: a project key, a list one value per line, a path into the file, and a key the file lacks
expect "config prints a project key" test "$(dev config name)" = "Tepuy"
expect "config prints a list one value per line" test "$(dev config platforms)" = "$(printf 'ios\nwatchos')"
expect "config prints a path into the file" test "$(dev config size.target)" = "300"
output="$(dev config nothing)"
status=$?
expect "config exits 1 for a key the file lacks" test "$status" -eq 1 && grep -q "has no nothing" <<< "$output"

echo
if [ "$failures" -eq 0 ]; then
  echo "All install tests passed"
else
  echo "$failures install test(s) failed"
  exit 1
fi
