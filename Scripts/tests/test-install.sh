#!/bin/bash
# Regression tests for install.sh, doctor.sh and config.sh: a project set up from an empty folder, run again
# with nothing to change, checked behind its version, on a path override, with a dangling link and links to
# skills no configured set holds, and its config read by key, and the framework's own checkout set up as this
# repository commits it
#
# Usage: ./Scripts/tests/test-install.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# A home of the suite's own, whose dev-flow-work settings name dev-flow-work's vault, a folder that exists, as a computer set up
# for the flow has them, so no case reads the computer's own
export HOME="$TMP/home"
mkdir -p "$HOME/.config/dev-flow" "$TMP/vaults/dev-flow"
echo "DEV_FLOW_FRAMEWORK_VAULT=$TMP/vaults/dev-flow" > "$HOME/.config/dev-flow/settings"

# A stand-in framework at version 1.2.0, with the files install reads: a git repository that is its own origin,
# with a later tag than its changelog names
FW="$TMP/dev-flow"
mkdir -p "$FW/Skills/process/opening-pr" "$FW/Skills/apple/bump-version" "$FW/Docs" "$FW/Templates" "$FW/Scripts/hooks"
cp "$SCRIPTS/dev" "$FW/Scripts/"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$SCRIPTS/hooks/pre-merge-commit" "$FW/Scripts/hooks/"
cp "$SCRIPTS/../Templates/AGENTS.md" "$SCRIPTS/../Templates/AGENTS-apple.md" "$SCRIPTS/../Templates/mcp-apple.json" \
  "$SCRIPTS/../Templates/codex-apple.toml" "$SCRIPTS/../Templates/codex-config.toml" \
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

# Stand-ins for the computer's tools doctor checks, each signed in until a case signs it out with a file named
# <tool>.out beside it, or with <tool>.needs, which names a variable its sign-in reads, as CODEX_HOME is Codex's,
# wherever that variable doesn't reach it, and the folder of the project's notes. gh api answers with gh.api, the
# repository's settings, when a case writes it, and fails otherwise, as it does without a GitHub remote
mkdir -p "$TMP/cli" "$TMP/vaults/summit"
for tool in mise gh codex claude; do
  printf '#!/bin/bash\nif [ "$1" = api ]; then cat "%s.api" 2> /dev/null; exit; fi\nif [ -e "%s.out" ] || { [ -e "%s.needs" ] && [ -z "$(printenv "$(cat "%s.needs")")" ]; }; then echo "{\\"loggedIn\\": false}"; exit 1; fi\necho "{\\"loggedIn\\": true}"\n' \
    "$TMP/cli/$tool" "$TMP/cli/$tool" "$TMP/cli/$tool" "$TMP/cli/$tool" > "$TMP/cli/$tool"
  chmod +x "$TMP/cli/$tool"
done
export PATH="$TMP/cli:$PATH"

# A stand-in project: an empty repository with its config, a sample app's, and a copy of the bootstrap to run
PROJECT="$TMP/app"
git init --quiet -b main "$PROJECT"
mkdir -p "$PROJECT/Scripts" "$PROJECT/.dev"
cp "$SCRIPTS/dev" "$PROJECT/Scripts/"
cp "$SCRIPTS/tests/config.json" "$PROJECT/.dev/config.json"
# The folders git must ignore, as every project ignores them, which doctor checks
printf '.worktrees/\nScripts/Tool/.build/\n' > "$PROJECT/.gitignore"
# The clone's vault, in the file git ignores once install writes .dev/.gitignore
echo "DEV_FLOW_VAULT=$TMP/vaults/summit" > "$PROJECT/.dev/.env"
printf '# App\n\nKeep this line, the project'"'"'s own.\n' > "$PROJECT/AGENTS.md"
# The project's own Claude settings, with a hook of its own, which install keeps
mkdir -p "$PROJECT/.claude"
printf '{"permissions": {"deny": ["Edit(.env)"]}, "hooks": {"PreToolUse": [{"matcher": "Edit", "hooks": [{"type": "command", "command": "./lint.sh"}]}]}}\n' \
  > "$PROJECT/.claude/settings.json"
# What Claude's settings hold once install adds the guardrails' hook after the project's own, before each shell
# command, Monitor command and file tool call, on the main checkout's tool, and turns Claude's auto memory off
GUARD='"$(git -C "$CLAUDE_PROJECT_DIR" rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev" pre-tool-use'
cat > "$TMP/guarded.jq" <<'JQ'
.permissions.deny == ["Edit(.env)"]
  and .autoMemoryEnabled == false
  and (.hooks.PreToolUse | length) == 2
  and .hooks.PreToolUse[0].matcher == "Edit"
  and .hooks.PreToolUse[1] == {matcher: "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit", hooks: [{type: "command", command: $guard, timeout: 600}]}
JQ

# dev <command>...: the project's bootstrap, on the stand-in framework as a path override
dev() {
  (cd "$PROJECT" && DEV_FLOW_PATH="$FW" ./Scripts/dev "$@" 2>&1)
}

# dev_pinned <command>...: the bootstrap with no override, resolving the pinned framework with a swift stand-in
# that copies the framework into the checkout SwiftPM would make, and writes the pin as Package.resolved
dev_pinned() {
  (cd "$PROJECT" && PATH="$TMP/bin:$PATH" ./Scripts/dev "$@" 2>&1)
}

# The thin package, a real manifest SwiftPM evaluates, with another dependency pinned by exact version before
# dev-flow-work. The swift stand-in hands its evaluation to the real swift, which fetches nothing for it
mkdir -p "$TMP/bin" "$PROJECT/Scripts/Tool"
cat > "$PROJECT/Scripts/Tool/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Tool",
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.5.0"),
    .package(url: "https://github.com/example/dev-flow-work.git", exact: "1.3.0"),
  ],
  targets: []
)
MANIFEST
REAL_SWIFT="$(command -v swift)"
cat > "$TMP/bin/swift" <<EOF
#!/bin/bash
[ "\$1 \$2" = "package dump-package" ] && exec "$REAL_SWIFT" "\$@"
[ "\$1 \$2" = "package resolve" ] || exit 1
mkdir -p "\$4/.build/checkouts"
rm -rf "\$4/.build/checkouts/dev-flow-work"
cp -R "$FW" "\$4/.build/checkouts/dev-flow-work"
printf '{"pins": [{"identity": "dev-flow-work", "location": "%s", "state": {"revision": "%s", "version": "1.3.0"}}], "version": 3}\n' \\
  "$FW" "\$(git -C "$FW" rev-parse HEAD)" > "\$4/Package.resolved"
EOF
chmod +x "$TMP/bin/swift"

# commit_project <message>: commits the stand-in's setup on main, past the pre-commit hook install sets, as the
# developer would
commit_project() {
  git -C "$PROJECT" add -A
  git -C "$PROJECT" -c user.name=Test -c user.email=test@example.com commit --quiet --no-verify -m "$1"
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# expect <name> <condition>: passes when the condition, a bash expression evaluated whole, holds, and shows the
# last output otherwise
expect() {
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "exit $status
$output"
  fi
}

# shimmed <file>: the lines of the file's dev-flow block that name a flow command by its shim, <command>.sh bare or by
# a path, where the block names the bootstrap, ./Scripts/dev <command>, the project's own checks it quotes left out
shimmed() {
  local names
  names="$(cd "$SCRIPTS" && ls -- *.sh | sed 's/\.sh$//' | paste -sd '|' -)"
  sed -n '/^<!-- dev-flow /,/^<!-- \/dev-flow -->$/p' "$1" | sed -E 's#`\./Scripts/(check|build|test)\.sh`##g' \
    | grep -nE "(^|[^[:alnum:]_/.-])(\./)?(Scripts/)?($names)\.sh([^[:alnum:]_-]|$)"
}
printf '%s\n' '<!-- dev-flow 1.2.0 -->' 'Run `./Scripts/check.sh`, then ./Scripts/dev flow, `flow.sh`.' '<!-- /dev-flow -->' \
  > "$TMP/shimmed.md"
output="$(shimmed "$TMP/shimmed.md")"
expect "The block's check of shim names finds a bare one, past a quoted check and the bootstrap" \
  '[ "$output" = "2:Run , then ./Scripts/dev flow, \`flow.sh\`." ]'

# Install into the empty project: the link to the framework, the bootstrap and the shims, the hook, the skills
# of both sets as links, the doc, the templates, and the block of AGENTS.md after the project's own lines
output="$(dev install)"
status=$?
expect "install sets an empty project up, with no shim for changes, since only the framework keeps changelog files" '[ "$status" -eq 0 ] \
  && [ "$(readlink "$PROJECT/.dev/framework")" = "$FW" ] \
  && [ -x "$PROJECT/Scripts/task.sh" ] && [ -x "$PROJECT/Scripts/build.sh" ] && [ ! -e "$PROJECT/Scripts/pre-push.sh" ] \
  && [ ! -e "$PROJECT/Scripts/pre-tool-use.sh" ] && [ ! -e "$PROJECT/Scripts/pre-commit.sh" ] \
  && [ ! -e "$PROJECT/Scripts/changes.sh" ] \
  && [ -x "$PROJECT/Scripts/hooks/pre-commit" ] && [ -x "$PROJECT/Scripts/hooks/pre-push" ] && [ -x "$PROJECT/Scripts/hooks/pre-merge-commit" ] \
  && [ "$(git -C "$PROJECT" config core.hooksPath)" = "Scripts/hooks" ]'
expect "The shims run the bootstrap's command" \
  'grep -q '"'"'exec "$(dirname "$0")/dev" task "$@"'"'"' "$PROJECT/Scripts/task.sh"'
expect "The skills of both sets link through the framework link, for both agents" \
  '[ "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# Opening a PR" ] \
  && [ "$(cat "$PROJECT/.claude/skills/bump-version/SKILL.md")" = "# Bumping the version" ] \
  && [ "$(readlink "$PROJECT/.agents/skills/opening-pr")" = "../../.dev/framework/Skills/process/opening-pr" ]'
expect "The process doc links through the framework link" \
  '[ "$(cat "$PROJECT/Docs/development-process.md")" = "# The process" ] \
  && [ "$(readlink "$PROJECT/Docs/development-process.md")" = "../.dev/framework/Docs/development-process.md" ]'
expect "The PR template is the version's, and both agents get Xcode's MCP server, as the apple set does" \
  'cmp -s "$PROJECT/.github/pull_request_template.md" "$FW/Templates/pull_request_template.md" \
  && [ "$(jq -cS .mcpServers.xcode "$PROJECT/.mcp.json")" = "$(jq -cS .mcpServers.xcode "$FW/Templates/mcp-apple.json")" ] \
  && [ "$(head -1 "$PROJECT/.codex/config.toml")" = "# <!-- dev-flow 1.2.0 -->" ] \
  && [ "$(tail -1 "$PROJECT/.codex/config.toml")" = "# <!-- /dev-flow -->" ] \
  && grep -qxF "[mcp_servers.xcode]" "$PROJECT/.codex/config.toml"'
expect "Codex's config runs the guardrails before each shell command and patch, on the main checkout's tool" \
  'grep -qF "command = '"'"'\"\$(git rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev\" pre-tool-use'"'"'" "$PROJECT/.codex/config.toml" \
  && grep -qxF '"'"'matcher = "^(Bash|apply_patch)$"'"'"' "$PROJECT/.codex/config.toml"'
expect "Claude's settings run them too, before each shell command, Monitor command and file tool call, after the project's own settings and hooks, with auto memory off" \
  'grep -q ".claude/settings.json (the agents'"'"' guardrails, and Claude'"'"'s auto memory off)" <<< "$output" && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
expect "AGENTS.md keeps the project's lines and gets the version's block with the commands table" \
  '[ "$(head -3 "$PROJECT/AGENTS.md")" = "$(printf "# App\n\nKeep this line, the project'"'"'s own.")" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$PROJECT/AGENTS.md")" = 1 ] \
  && [ "$(grep -c "^<!-- /dev-flow -->$" "$PROJECT/AGENTS.md")" = 1 ] \
  && grep -q "^\./Scripts/dev publish *# Open or update the PR" "$PROJECT/AGENTS.md" \
  && grep -q "^## Development Process$" "$PROJECT/AGENTS.md"'
expect "The block has the Apple rules, since the project's skills list apple, and the project's own checks" \
  'grep -q "goes behind a development flag, a case of the enum the config" "$PROJECT/AGENTS.md" \
  && grep -qF "results S8 reads: check (\`./Scripts/check.sh\`), build (\`./Scripts/build.sh\`), test (\`./Scripts/test.sh\`)." "$PROJECT/AGENTS.md" \
  && ! grep -q "{{" "$PROJECT/AGENTS.md"'
expect "Each row of the block's commands table names its command by the bootstrap, with a space before its #, the longest names' included" \
  '[ "$(grep -c "^\./Scripts/dev [a-z-]*  *# " "$PROJECT/AGENTS.md")" -gt 20 ] && ! grep -qE "^\./Scripts/(dev )?[^ ]+#" "$PROJECT/AGENTS.md"'
expect "The block names no flow command by its shim, but in the project's own checks it quotes, and dev publish marks a PR ready" \
  '[ -z "$(shimmed "$PROJECT/AGENTS.md")" ] && grep -qF "\`dev publish\` marks it ready with the next candidate" "$PROJECT/AGENTS.md"'
expect "The runtime state, the framework link and the clone's vault file are ignored" \
  '[ "$(cat "$PROJECT/.dev/.gitignore")" = "$(printf "tasks/\nreview/\nframework\n.env\napproved.log")" ] \
  && git -C "$PROJECT" check-ignore --quiet .dev/.env'

# A second run changes nothing
commit_project "Set up"
output="$(dev install)"
status=$?
expect "A second install changes nothing" \
  '[ "$status" -eq 0 ] && [ -z "$(git -C "$PROJECT" status --porcelain)" ] && grep -q "nothing to change" <<< "$output"'

# The block's size target and limit are the config's
jq '.size.target = 250 | .size.limit = 400' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "The block gives the config's size target and limit" '[ "$status" -eq 0 ] \
  && grep -qF "estimated at 150–250 counted lines" "$PROJECT/AGENTS.md" && grep -qF "to 400, the hard limit. Over 250" "$PROJECT/AGENTS.md" \
  && ! grep -q "{{" "$PROJECT/AGENTS.md"'
git -C "$PROJECT" checkout --quiet .
# The block follows the options its rules depend on: who marks a returned PR ready, and where a PR review's findings go
jq '.pr = {draft: true, noTrace: true}' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "With pr.draft and pr.noTrace, the block says only the developer marks a PR ready, and a PR review's findings go in the chat" \
  '[ "$status" -eq 0 ] && grep -qF "Only the developer marks it ready: with the config'"'"'s \`pr.draft\`, \`dev publish\` marks none ready." "$PROJECT/AGENTS.md" \
  && grep -qF "change and push nothing, and give the developer your findings in the chat, since the config'"'"'s \`pr.noTrace\` keeps them off the PR." "$PROJECT/AGENTS.md" \
  && ! grep -qF "marks it ready with the next candidate" "$PROJECT/AGENTS.md" && ! grep -qF "COMMENT" "$PROJECT/AGENTS.md" \
  && [ -z "$(shimmed "$PROJECT/AGENTS.md")" ] && ! grep -q "{{" "$PROJECT/AGENTS.md"'
git -C "$PROJECT" checkout --quiet .

# The doctor on the set-up project: nothing wrong, the override reported, and the later tag named
output="$(dev doctor)"
status=$?
expect "doctor passes a set-up project, naming the override and the latest tag" '[ "$status" -eq 0 ] \
  && grep -q "override is in use, DEV_FLOW_PATH=$FW" <<< "$output" && grep -q "dev-flow-work 1.2.0, the latest tag is 1.3.0" <<< "$output" \
  && ! grep -q "signed in\|vault\|installed\|GitHub allows" <<< "$output"'
# A project kept in a subfolder of its repository, whose git hooks would never run: install and doctor refuse it,
# writing nothing, while the project reached through a symlink is no subfolder, since the paths compare as on disk
MONO="$TMP/mono"
git init --quiet -b main "$MONO"
mkdir -p "$MONO/app/Scripts" "$MONO/app/.dev"
cp "$SCRIPTS/dev" "$MONO/app/Scripts/"
cp "$SCRIPTS/tests/config.json" "$MONO/app/.dev/config.json"
output="$(cd "$MONO/app" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "install refuses a project in a subfolder of its repository, naming its top, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "$MONO/app is a subfolder of its repository, $MONO, whose git hooks never run from there" <<< "$output" \
  && [ ! -e "$MONO/app/Scripts/flow.sh" ] && [ -z "$(git -C "$MONO" config core.hooksPath)" ]'
output="$(cd "$MONO/app" && DEV_FLOW_PATH="$FW" ./Scripts/dev doctor 2>&1)"
status=$?
expect "and so does doctor" '[ "$status" -eq 1 ] && grep -qF "$MONO/app is a subfolder of its repository" <<< "$output"'
ln -s "$PROJECT" "$TMP/linked"
output="$(cd "$TMP/linked" && DEV_FLOW_PATH="$FW" ./Scripts/dev doctor 2>&1)"
status=$?
expect "doctor passes the project reached through a symlink" '[ "$status" -eq 0 ]'
# dev-flow-work's own vault is optional, so doctor only notes it when it's missing or isn't a folder here
cp "$HOME/.config/dev-flow/settings" "$TMP/settings.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow" > "$HOME/.config/dev-flow/settings"
output="$(dev doctor)"
status=$?
expect "doctor notes a dev-flow-work vault that isn't a folder here, and passes" '[ "$status" -eq 0 ] \
  && grep -qF "The dev-flow-work vault folder $HOME/Notes/dev-flow doesn'"'"'t exist on this computer: check DEV_FLOW_FRAMEWORK_VAULT in $HOME/.config/dev-flow/settings" <<< "$output"'
rm "$HOME/.config/dev-flow/settings"
output="$(dev doctor)"
status=$?
unset_line="No dev-flow-work vault is set for this computer, so a run's review logs dev-flow-work's findings in the project's backlog: write DEV_FLOW_FRAMEWORK_VAULT=<the folder of dev-flow-work's notes, from / or ~/> in $HOME/.config/dev-flow/settings"
expect "doctor notes it's unset, and passes" '[ "$status" -eq 0 ] && grep -qF "$unset_line" <<< "$output"'
mv "$TMP/settings.kept" "$HOME/.config/dev-flow/settings"
# The clone's .dev/.env line wins over the computer's, so doctor names that file
cp "$PROJECT/.dev/.env" "$TMP/env.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/clone" >> "$PROJECT/.dev/.env"
output="$(dev doctor)"
status=$?
expect "doctor names the clone's .dev/.env for a dev-flow-work vault its line gives" '[ "$status" -eq 0 ] \
  && grep -qF "The dev-flow-work vault folder $HOME/Notes/clone doesn'"'"'t exist on this computer: check DEV_FLOW_FRAMEWORK_VAULT in $PROJECT/.dev/.env" <<< "$output"'
mv "$TMP/env.kept" "$PROJECT/.dev/.env"
# With pr.report "local", a PR template heading publish keeps for its own section fails every publish, so doctor fails it
jq '.pr.report = "local"' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
printf '\n## Screenshots\n' >> "$PROJECT/.github/pull_request_template.md"
output="$(dev doctor)"
status=$?
expect "doctor fails a PR template with a heading pr.report \"local\" keeps for publish, naming it" '[ "$status" -eq 1 ] \
  && grep -qF "The PR template has the heading ## Screenshots, which pr.report \"local\" keeps for dev publish'"'"'s own section, so every publish fails: rename it" <<< "$output" \
  && ! grep -qF "heading ## Follow-ups" <<< "$output"'
git -C "$PROJECT" checkout --quiet .dev/config.json
output="$(dev doctor)"
status=$?
expect "and names no heading without the option" '! grep -qF "The PR template has the heading" <<< "$output"'
git -C "$PROJECT" checkout --quiet .

# The hooks install wrote run: the set-up project's pre-commit refuses a commit on main
output="$(git -C "$PROJECT" -c user.name=Test -c user.email=test@example.com commit --allow-empty -m "On main" 2>&1)"
status=$?
expect "The set-up project's pre-commit hook refuses a commit on main" \
  '[ "$status" -eq 1 ] && grep -q "A commit or merge on '"'"'main'"'"' is blocked by the git hooks" <<< "$output"'

# The agents' configs are the project's, with the flow's entries among its own: its own MCP server, and its own
# Codex setting above the block, survive install, which then has nothing to change, and doctor passes them
jq '.mcpServers.docs = {type: "stdio", command: "docs-server"}' "$PROJECT/.mcp.json" > "$TMP/mcp.json" \
  && mv "$TMP/mcp.json" "$PROJECT/.mcp.json"
{ echo 'model = "gpt-6.1-sol"'; echo; cat "$PROJECT/.codex/config.toml"; } > "$TMP/codex.toml" \
  && mv "$TMP/codex.toml" "$PROJECT/.codex/config.toml"
cp "$PROJECT/.mcp.json" "$TMP/mcp.kept" && cp "$PROJECT/.codex/config.toml" "$TMP/codex.kept"
output="$(dev install)"
status=$?
expect "install keeps a project's own MCP server and Codex setting, and has nothing to change" '[ "$status" -eq 0 ] \
  && grep -q "nothing to change" <<< "$output" && cmp -s "$TMP/mcp.kept" "$PROJECT/.mcp.json" \
  && cmp -s "$TMP/codex.kept" "$PROJECT/.codex/config.toml"'
output="$(dev doctor)"
status=$?
expect "and doctor passes them" '[ "$status" -eq 0 ]'
# A Codex config with only the project's settings gets the block after them
printf 'model = "gpt-6.1-sol"\n' > "$PROJECT/.codex/config.toml"
output="$(dev install)"
status=$?
expect "A Codex config of the project's own gets the flow's block after its settings" '[ "$status" -eq 0 ] \
  && grep -qF ".codex/config.toml (the flow" <<< "$output" \
  && [ "$(head -1 "$PROJECT/.codex/config.toml")" = "model = \"gpt-6.1-sol\"" ] \
  && [ "$(tail -n +3 "$PROJECT/.codex/config.toml")" = "$(git -C "$PROJECT" show HEAD:.codex/config.toml)" ]'
# The whole file 2.2.0 wrote, Xcode's tables and the hook without markers: install refuses it before it writes
# anything, a missing shim included, since TOML refuses a table defined twice, and doctor names it
{ cat "$FW/Templates/codex-apple.toml"; echo; tail -n +4 "$FW/Templates/codex-config.toml"; } > "$PROJECT/.codex/config.toml"
cp "$PROJECT/.codex/config.toml" "$TMP/codex.old"
rm "$PROJECT/Scripts/flow.sh"
outside=".codex/config.toml has the flow's entries outside its dev-flow-work block: remove them, or the file when nothing else in it is the project's, then install again"
output="$(dev install)"
status=$?
expect "install refuses the whole Codex config an earlier version wrote, writing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "$outside" <<< "$output" && [ ! -e "$PROJECT/Scripts/flow.sh" ] && cmp -s "$TMP/codex.old" "$PROJECT/.codex/config.toml"'
output="$(dev doctor)"
status=$?
expect "and doctor names it" '[ "$status" -eq 1 ] && grep -qF "$outside" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
# A project without the apple set: no .mcp.json, Codex's block with the hook alone, no Apple rules in AGENTS.md
jq '.project.skills = ["process"]' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
rm "$PROJECT/.mcp.json"
output="$(dev install)"
status=$?
expect "install gives a project without the apple set neither Xcode's MCP server nor the Apple rules" '[ "$status" -eq 0 ] \
  && [ ! -e "$PROJECT/.mcp.json" ] && grep -qF "pre-tool-use" "$PROJECT/.codex/config.toml" \
  && ! grep -q "mcpbridge" "$PROJECT/.codex/config.toml" && ! grep -q "goes behind a development flag" "$PROJECT/AGENTS.md"'
output="$(dev doctor)"
status=$?
expect "and doctor passes it" '[ "$status" -eq 0 ]'
git -C "$PROJECT" checkout --quiet .

# Claude's guardrails hook removed, then under a matcher that doesn't cover the guarded tools, or under 2.2.0's
# Bash: doctor names each, and install gives the hook its own entry back, in place of the other
jq 'del(.hooks.PreToolUse[1])' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
missing=".claude/settings.json doesn't run the main checkout's guardrails before each shell command, Monitor command and file tool call (dev pre-tool-use): run ./Scripts/dev install"
expect "doctor names Claude's settings without the guardrails' hook, which install fixes" \
  '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output" && grep -qF "1 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
git -C "$PROJECT" checkout --quiet .claude/settings.json
jq '.hooks.PreToolUse[1].matcher = "Read"' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "and the guard's command under a matcher that doesn't cover the guarded tools" \
  '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output"'
output="$(dev install)"
status=$?
expect "install moves the hook to its own entry, in place of that one" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
git -C "$PROJECT" checkout --quiet .claude/settings.json
jq '.hooks.PreToolUse[1].matcher = "Bash"' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "A 2.2.0 entry under Bash is named by doctor" '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output"'
output="$(dev install)"
status=$?
expect "and gives way to the guarded tools' entry, so the hook runs once a call" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null \
  && [ "$(jq "[.hooks.PreToolUse[].hooks[] | select(.command | endswith(\"pre-tool-use\"))] | length" "$PROJECT/.claude/settings.json")" = 1 ]'
git -C "$PROJECT" checkout --quiet .claude/settings.json

# Claude's settings that aren't JSON, or whose hooks aren't the shape Claude reads: install stops before it writes
# anything, a missing shim included, and doctor names them
unreadable=".claude/settings.json isn't a JSON object with its hooks an object and their PreToolUse a list, so the agents' guardrails can't be added to it: fix it, then install again"
echo "not json" > "$PROJECT/.claude/settings.json"
rm "$PROJECT/Scripts/flow.sh"
output="$(dev install)"
status=$?
expect "install stops at Claude settings that aren't JSON, writing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "$unreadable" <<< "$output" && [ ! -e "$PROJECT/Scripts/flow.sh" ] \
  && [ "$(cat "$PROJECT/.claude/settings.json")" = "not json" ]'
output="$(dev doctor)"
status=$?
expect "and doctor names them" '[ "$status" -eq 1 ] && grep -qF "$unreadable" <<< "$output"'
echo '{"hooks": {"PreToolUse": {}}}' > "$PROJECT/.claude/settings.json"
output="$(dev install)"
status=$?
expect "install stops at hooks Claude wouldn't read" '[ "$status" -eq 1 ] && grep -qF "$unreadable" <<< "$output" \
  && [ ! -e "$PROJECT/Scripts/flow.sh" ]'
git -C "$PROJECT" checkout --quiet .claude/settings.json
# Settings that turn every hook off, the guard's included, stop install with the project's settings as they were
jq '.disableAllHooks = true' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" && cp "$TMP/settings.json" "$PROJECT/.claude/settings.json"
disabled=".claude/settings.json sets disableAllHooks, which turns off every hook, the agents' guardrails included: remove it, then install again"
output="$(dev install)"
status=$?
expect "install stops at settings that turn every hook off, writing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "$disabled" <<< "$output" && [ ! -e "$PROJECT/Scripts/flow.sh" ] && cmp -s "$TMP/settings.json" "$PROJECT/.claude/settings.json"'
output="$(dev doctor)"
status=$?
expect "and doctor names them" '[ "$status" -eq 1 ] && grep -qF "$disabled" <<< "$output"'
git -C "$PROJECT" checkout --quiet .

# A project with no Claude settings gets the file with the hook alone
rm "$PROJECT/.claude/settings.json"
output="$(dev install)"
status=$?
expect "install writes Claude's settings with only the hook and auto memory off when the project has none" '[ "$status" -eq 0 ] \
  && grep -q ".claude/settings.json (the agents'"'"' guardrails, and Claude'"'"'s auto memory off)" <<< "$output" \
  && jq -e "keys == [\"autoMemoryEnabled\", \"hooks\"] and (.hooks.PreToolUse | length) == 1" "$PROJECT/.claude/settings.json" > /dev/null'
git -C "$PROJECT" checkout --quiet .

# An earlier version's guard, 4.0.1's of the worktree's own tool, and one whose timeout is under 600 seconds: doctor
# names each, and install puts the main checkout's in its place, so the hook runs once a call
jq '.hooks.PreToolUse[1].hooks[0].command = "\"$CLAUDE_PROJECT_DIR\"/Scripts/dev pre-tool-use"' \
  "$PROJECT/.claude/settings.json" > "$TMP/settings.json" && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "doctor names a guard that runs the worktree's own tool, which install fixes" \
  '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output" && grep -qF "1 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install replaces it with the main checkout's" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
jq '.hooks.PreToolUse[1].hooks[0].timeout = 30' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "doctor names a guard whose timeout is under 600 seconds" '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output"'
git -C "$PROJECT" checkout --quiet .claude/settings.json
# Claude's auto memory on: doctor names it, and install turns it off, keeping the project's own keys
jq '.autoMemoryEnabled = true' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "doctor names settings that leave Claude's auto memory on, which install fixes" '[ "$status" -eq 1 ] \
  && grep -qF ".claude/settings.json doesn'"'"'t set autoMemoryEnabled to false, which keeps the flow'"'"'s rules out of Claude'"'"'s private memory: run ./Scripts/dev install" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install turns it off" '[ "$status" -eq 0 ] && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
# Local settings that turn every hook off: doctor names them as a problem install doesn't fix, and names install
# only for the first, when another is one it fixes
echo '{"disableAllHooks": true}' > "$PROJECT/.claude/settings.local.json"
output="$(dev doctor)"
status=$?
expect "doctor names local settings that turn every hook off, and no install for them" '[ "$status" -eq 1 ] \
  && grep -qF ".claude/settings.local.json sets disableAllHooks, which turns off every hook, the agents'"'"' guardrails included: remove it" <<< "$output" \
  && grep -qE "1 problem\(s\)$" <<< "$output"'
rm "$PROJECT/Scripts/flow.sh"
output="$(dev doctor)"
status=$?
expect "and with a problem install fixes, names install for that one" \
  '[ "$status" -eq 1 ] && grep -qF "2 problem(s). ./Scripts/dev install fixes the first 1" <<< "$output"'
rm "$PROJECT/.claude/settings.local.json"
git -C "$PROJECT" checkout --quiet .

# A project's own git hook where the flow's goes, and its own core.hooksPath: install refuses each, naming it, and
# writes nothing, and doctor names them as problems install doesn't fix
printf '#!/bin/bash\nswiftformat --lint .\n' > "$PROJECT/Scripts/hooks/pre-push"
rm "$PROJECT/Scripts/flow.sh"
output="$(dev install)"
status=$?
expect "install refuses a project's own git hook, writing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/hooks/pre-push is the project'"'"'s own, where the framework'"'"'s link, shim or git hook goes. Move it, then install again: nothing was written" <<< "$output" \
  && [ ! -e "$PROJECT/Scripts/flow.sh" ] && grep -q swiftformat "$PROJECT/Scripts/hooks/pre-push"'
output="$(dev doctor)"
status=$?
expect "and doctor names it as the project's own" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/hooks/pre-push is the project'"'"'s own, where the framework'"'"'s link, shim or git hook goes: move it" <<< "$output" \
  && grep -qF "2 problem(s). ./Scripts/dev install fixes the first 1" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
# One whose bytes aren't UTF-8, as a Latin-1 comment, is the project's own all the same, not a missing hook
printf '#!/bin/bash\n# caf\xe9\nswiftformat --lint .\n' > "$PROJECT/Scripts/hooks/pre-commit"
output="$(dev install)"
status=$?
expect "install refuses a project's own git hook that isn't UTF-8, writing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/hooks/pre-commit is the project'"'"'s own" <<< "$output" && grep -q swiftformat "$PROJECT/Scripts/hooks/pre-commit"'
output="$(dev doctor)"
status=$?
expect "and doctor names it as the project's own, not as missing" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/hooks/pre-commit is the project'"'"'s own" <<< "$output" && ! grep -qF "pre-commit is missing" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
git -C "$PROJECT" config core.hooksPath .husky
output="$(dev install)"
status=$?
expect "install refuses a core.hooksPath of the project's own, naming it, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "core.hooksPath is .husky, whose git hooks are the project'"'"'s own, and the flow'"'"'s in Scripts/hooks would stop them: ask the developer" <<< "$output" \
  && [ "$(git -C "$PROJECT" config core.hooksPath)" = ".husky" ] && [ -z "$(git -C "$PROJECT" status --porcelain)" ]'
output="$(dev doctor)"
status=$?
expect "and doctor names it, with no install for it" '[ "$status" -eq 1 ] && grep -qF "core.hooksPath is .husky" <<< "$output" \
  && ! grep -qF "core.hooksPath isn'"'"'t Scripts/hooks" <<< "$output" && grep -qE "1 problem\(s\)$" <<< "$output"'
git -C "$PROJECT" config core.hooksPath Scripts/hooks

# No .dev/config.json: install refuses, changing nothing, where it read the defaults and removed every skill link
mv "$PROJECT/.dev/config.json" "$TMP/config.moved"
output="$(dev install)"
status=$?
expect "install refuses a project with no .dev/config.json, changing nothing" '[ "$status" -eq 1 ] \
  && grep -qF "No .dev/config.json here" <<< "$output" && [ -L "$PROJECT/.claude/skills/bump-version" ] \
  && [ "$(git -C "$PROJECT" status --porcelain)" = " D .dev/config.json" ]'
mv "$TMP/config.moved" "$PROJECT/.dev/config.json"

# A file install writes, linked elsewhere, as AGENTS.md to CLAUDE.md: written through its link, which stays, and one
# whose target holds what install writes, as the PR template linked to a copy, left as it is
mv "$PROJECT/AGENTS.md" "$PROJECT/CLAUDE.md" && ln -s CLAUDE.md "$PROJECT/AGENTS.md"
sed -i '' 's/^<!-- dev-flow 1.2.0 -->$/<!-- dev-flow 1.1.0 -->/' "$PROJECT/CLAUDE.md"
cp "$PROJECT/.github/pull_request_template.md" "$PROJECT/template.md"
ln -sf ../template.md "$PROJECT/.github/pull_request_template.md"
output="$(dev install)"
status=$?
expect "install writes a linked AGENTS.md through its link, which stays" '[ "$status" -eq 0 ] \
  && [ "$(readlink "$PROJECT/AGENTS.md")" = "CLAUDE.md" ] && grep -qxF "<!-- dev-flow 1.2.0 -->" "$PROJECT/CLAUDE.md"'
expect "and leaves a linked file whose target holds its text" \
  '[ "$(readlink "$PROJECT/.github/pull_request_template.md")" = "../template.md" ] && ! grep -q "pull_request_template" <<< "$output"'
output="$(dev doctor)"
status=$?
expect "doctor passes both links" '[ "$status" -eq 0 ]'
rm "$PROJECT/AGENTS.md" "$PROJECT/.github/pull_request_template.md" "$PROJECT/template.md" "$PROJECT/CLAUDE.md"
git -C "$PROJECT" checkout --quiet .
# A link whose target is gone, as AGENTS.md linked to a CLAUDE.md not made yet: written through, the target made, and
# the link kept
rm "$PROJECT/AGENTS.md" && ln -s CLAUDE.md "$PROJECT/AGENTS.md"
output="$(dev install)"
status=$?
expect "install writes a dangling AGENTS.md link through to its target, which it makes, and keeps the link" \
  '[ "$status" -eq 0 ] && [ "$(readlink "$PROJECT/AGENTS.md")" = "CLAUDE.md" ] && grep -qxF "<!-- dev-flow 1.2.0 -->" "$PROJECT/CLAUDE.md"'
rm "$PROJECT/AGENTS.md" "$PROJECT/CLAUDE.md"
git -C "$PROJECT" checkout --quiet .

# A shim of a command the tool no longer has, as a later version removed it: doctor names it, and install removes it,
# keeping a script of the project's own, which runs one of the tool's commands under its own name
printf '#!/bin/bash\n# Gone\nexec "$(dirname "$0")/dev" gone "$@"\n' > "$PROJECT/Scripts/gone.sh"
printf '#!/bin/bash\nexec "$(dirname "$0")/dev" check "$@"\n' > "$PROJECT/Scripts/own.sh"
chmod +x "$PROJECT/Scripts/gone.sh" "$PROJECT/Scripts/own.sh"
output="$(dev doctor)"
status=$?
expect "doctor names a shim of a command the tool doesn't have, which install fixes" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/gone.sh runs a command version 1.2.0 doesn'"'"'t have: ./Scripts/dev install removes it" <<< "$output" \
  && grep -qF "1 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install removes it, keeping the project's own script" '[ "$status" -eq 0 ] && [ ! -e "$PROJECT/Scripts/gone.sh" ] \
  && grep -qF "Scripts/gone.sh removed: version 1.2.0 has no such command" <<< "$output" && [ -x "$PROJECT/Scripts/own.sh" ]'
rm "$PROJECT/Scripts/own.sh"

# What this computer lacks is warned of, and fails nothing: the reviewers' tools signed out, the vault folder
# missing, then the clone's vault file
touch "$TMP/cli/codex.out" "$TMP/cli/claude.out"
rm -r "$TMP/vaults/summit"
output="$(dev doctor)"
status=$?
expect "doctor warns of the reviewers' tools signed out and a vault folder this computer lacks, and passes" '[ "$status" -eq 0 ] \
  && grep -q "codex isn.t installed or signed in where a reviewer runs, and it reviews claude sessions. work: codex login" <<< "$output" \
  && grep -q "claude isn.t installed or signed in where a reviewer runs, and it reviews gpt sessions. work: claude auth login" <<< "$output" \
  && ! grep -q "gh isn.t installed\|mise isn.t installed" <<< "$output" \
  && grep -q "The vault folder $TMP/vaults/summit doesn.t exist on this computer: check DEV_FLOW_VAULT in $PROJECT/.dev/.env" <<< "$output"'
rm "$TMP/cli/codex.out" "$TMP/cli/claude.out"
mkdir "$TMP/vaults/summit"
mv "$PROJECT/.dev/.env" "$TMP/env.saved"
output="$(dev doctor)"
status=$?
expect "doctor warns of a clone without its vault file, naming the line to write and where" '[ "$status" -eq 0 ] \
  && grep -qF "No vault is set for this clone: write DEV_FLOW_VAULT=<the folder of the project'"'"'s notes, from / or ~/> in $PROJECT/.dev/.env, which git ignores" <<< "$output"'
mv "$TMP/env.saved" "$PROJECT/.dev/.env"
# The reviewers' sign-in is checked where a review runs them: under the config folders the shell names, CODEX_HOME
# and CLAUDE_CONFIG_DIR, which reach them with no line anywhere, and with another variable its sign-in needs only once
# the main checkout's .dev/.env names it in DEV_FLOW_REVIEWER_ENV
echo CODEX_HOME > "$TMP/cli/codex.needs" && echo CLAUDE_CONFIG_DIR > "$TMP/cli/claude.needs"
output="$(unset CODEX_HOME CLAUDE_CONFIG_DIR; dev doctor)"
status=$?
expect "doctor checks the reviewers' sign-in in a review's environment, which a shell without their folders signs out" '[ "$status" -eq 0 ] \
  && grep -q "codex isn.t installed or signed in where a reviewer runs, and it reviews claude sessions. work: codex login, or name what else its sign-in needs, such as a token or a proxy, in DEV_FLOW_REVIEWER_ENV in $PROJECT/.dev/.env" <<< "$output" \
  && grep -q "claude isn.t installed or signed in where a reviewer runs, and it reviews gpt sessions. work: claude auth login, or name what else" <<< "$output"'
output="$(export CODEX_HOME="$TMP/codex" CLAUDE_CONFIG_DIR="$TMP/claude"; dev doctor)"
status=$?
expect "and the shell's CODEX_HOME and CLAUDE_CONFIG_DIR reach it, with no DEV_FLOW_REVIEWER_ENV" '[ "$status" -eq 0 ] \
  && ! grep -q "signed in where a reviewer runs" <<< "$output"'
rm "$TMP/cli/claude.needs" && echo REVIEWER_TOKEN > "$TMP/cli/codex.needs"
output="$(export REVIEWER_TOKEN=token; dev doctor)"
status=$?
expect "while another variable the shell sets doesn't reach it" '[ "$status" -eq 0 ] && grep -q "codex isn.t installed" <<< "$output"'
cp "$PROJECT/.dev/.env" "$TMP/env.kept" && echo "DEV_FLOW_REVIEWER_ENV=REVIEWER_TOKEN" >> "$PROJECT/.dev/.env"
output="$(export REVIEWER_TOKEN=token; dev doctor)"
status=$?
expect "until DEV_FLOW_REVIEWER_ENV names it" '[ "$status" -eq 0 ] && ! grep -q "codex isn.t installed" <<< "$output"'
mv "$TMP/env.kept" "$PROJECT/.dev/.env"
rm "$TMP/cli/codex.needs"

# Behind its version: the block's marker names another version
sed -i '' 's/<!-- dev-flow 1.2.0 -->/<!-- dev-flow 1.1.0 -->/' "$PROJECT/AGENTS.md"
output="$(dev doctor)"
status=$?
expect "doctor fails a project behind its version, naming the block's" \
  '[ "$status" -eq 1 ] && grep -q "AGENTS.md'"'"'s dev-flow-work block is version 1.1.0, not 1.2.0" <<< "$output"'
git -C "$PROJECT" checkout --quiet AGENTS.md

# A dangling skill link, a missing shim, an MCP config install can't read, hooks not installed, and a config that
# lacks a key, which the block's checks line follows: each named, and the exit 1
ln -sfn ../../nowhere "$PROJECT/.agents/skills/opening-pr"
rm "$PROJECT/Scripts/flow.sh"
echo "edited" >> "$PROJECT/.mcp.json"
git -C "$PROJECT" config --unset core.hooksPath
jq 'del(.steps.check)' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a dangling link, a missing shim, an unreadable MCP config, the hooks and the config" '[ "$status" -eq 1 ] \
  && grep -q ".agents/skills/opening-pr links to ../../nowhere" <<< "$output" \
  && grep -q "Scripts/flow.sh is missing" <<< "$output" \
  && grep -q ".mcp.json isn.t a JSON object with its mcpServers an object, so Xcode.s MCP server can.t be added to it" <<< "$output" \
  && grep -q "core.hooksPath isn'"'"'t Scripts/hooks" <<< "$output" \
  && grep -q ".dev/config.json lacks steps.check, a list of checks each with its name and command" <<< "$output" \
  && grep -q "AGENTS.md'"'"'s dev-flow-work block differs from version 1.2.0'"'"'s" <<< "$output" \
  && grep -q "6 problem(s)" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
git -C "$PROJECT" config core.hooksPath Scripts/hooks
chmod -x "$PROJECT/Scripts/task.sh" "$PROJECT/Scripts/hooks/pre-push"
jq '.families = {} | .checklists.ticket = [{id: "S1", title: "Start", owner: "nobody"}]' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a shim and a hook that can't run, and a config of the wrong shape" '[ "$status" -eq 1 ] \
  && grep -q "Scripts/task.sh isn'"'"'t executable" <<< "$output" && grep -q "Scripts/hooks/pre-push isn'"'"'t executable" <<< "$output" \
  && grep -q "lacks families, each with its modelPrefix, its efforts, and its reviewer'"'"'s model and effort" <<< "$output" \
  && grep -q "lacks checklists.ticket, its stages each with id, title and an owner of session, reviewer or developer" <<< "$output" \
  && grep -q "4 problem(s)" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
chmod +x "$PROJECT/Scripts/task.sh" "$PROJECT/Scripts/hooks/pre-push"
jq 'del(.families.claude.reviewer.effort) | .families.gpt.reviewer.effort = "minimal"' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a reviewer without an effort, and one at an effort its family doesn't list" '[ "$status" -eq 1 ] \
  && grep -q "lacks families, each with its modelPrefix, its efforts, and its reviewer'"'"'s model and effort" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s gpt reviewer claude-opus-5-5 at minimal: claude models have no minimal effort" <<< "$output" \
  && grep -q "2 problem(s)" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
jq '.families.gpt.reviewer.model = "gemini-3" | .families.claude.reviewer.model = "claude-opus-5-5"' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names a reviewer of no family, and one of its own" '[ "$status" -eq 1 ] \
  && grep -q ".dev/config.json'"'"'s gpt reviewer gemini-3 is of no family: no modelPrefix starts it" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s claude reviewer claude-opus-5-5 is of its own family: give its reason, or a reviewer of another family" <<< "$output" \
  && grep -q "2 problem(s)" <<< "$output"'
jq '.families.claude.reviewer.reason = "Only Claude is set up here"' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor takes a reviewer of its own family with the config's reason" '[ "$status" -eq 1 ] \
  && ! grep -q "is of its own family" <<< "$output" && grep -q "1 problem(s)" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
# A reviewer of a third family needs this computer's review command for it, and only the commands the reviewers use
# are checked: no codex sign-in when no reviewer is a GPT model
jq '.families.other = {modelPrefix: "other-", efforts: ["high"], reviewer: {model: "claude-opus-5-5", effort: "high"}}
  | .families.claude.reviewer = {model: "other-2", effort: "high"}' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
touch "$TMP/cli/codex.out"
output="$(dev doctor)"
status=$?
expect "doctor warns of a reviewer's family this computer has no review command for, naming its line" '[ "$status" -eq 0 ] \
  && grep -q "No command on this computer reviews as the other family.s models, and it reviews claude sessions. work: set DEV_FLOW_REVIEW_OTHER=<command> in $PROJECT/.dev/.env" <<< "$output" \
  && ! grep -q "codex isn.t installed" <<< "$output"'
cp "$PROJECT/.dev/.env" "$TMP/env.kept" && echo "DEV_FLOW_REVIEW_OTHER=./Scripts/missing-review.sh" >> "$PROJECT/.dev/.env"
output="$(dev doctor)"
status=$?
expect "doctor warns of a review command that can't run" '[ "$status" -eq 0 ] \
  && grep -q "./Scripts/missing-review.sh isn.t installed or can.t run here, and it reviews claude sessions. work: see DEV_FLOW_REVIEW_OTHER in $PROJECT/.dev/.env" <<< "$output"'
mv "$TMP/env.kept" "$PROJECT/.dev/.env"
rm "$TMP/cli/codex.out"
git -C "$PROJECT" checkout --quiet .

# The steps: a skip needs its reason, and a configured command has to run
jq '.steps["deploy"] = {skip: ""} | .steps["after-merge"] = "./Scripts/nowhere.sh" | .steps["validate-release"] = "nosuchprogram --flag"
  | .steps.check[0].command = "./Scripts/gone.sh"' \
  "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
chmod -x "$PROJECT/Scripts/test.sh"
output="$(dev doctor)"
status=$?
expect "doctor names a skip with no reason and commands that can't run, the checks' included" '[ "$status" -eq 1 ] \
  && grep -q ".dev/config.json'"'"'s steps.deploy is a skip with no reason" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.after-merge runs ./Scripts/nowhere.sh, which is missing" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.validate-release runs nosuchprogram, which isn'"'"'t on PATH" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.check check runs ./Scripts/gone.sh, which is missing" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.check test runs ./Scripts/test.sh, which isn'"'"'t executable" <<< "$output" \
  && grep -q "7 problem(s)" <<< "$output"'
chmod +x "$PROJECT/Scripts/test.sh"
git -C "$PROJECT" checkout --quiet .
jq '.steps["after-merge"] = "DEV_MODE=1 NAME=\"a b\" ./Scripts/clean-derived.sh --flag" | .steps["validate-release"] = "\"./Scripts/clean-derived.sh\" now"' \
  "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor reads a command as bash does, past leading assignments, quoted values included, and quotes" '[ "$status" -eq 0 ]'
git -C "$PROJECT" checkout --quiet .
# What bash runs itself, a builtin or a command that starts with an operator, is bash's: doctor checks only a program
# it can find, as the start and S5 take the rest
jq '.steps["after-merge"] = "export X=1; ./Scripts/clean-derived.sh" | .steps["validate-release"] = "( cd Scripts && ./clean-derived.sh )"
  | .steps.deploy = "{ ./Scripts/clean-derived.sh; }"' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor takes a builtin, a keyword and an operator first, as bash runs them" '[ "$status" -eq 0 ] \
  && ! grep -q "isn.t on PATH" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
# A step a stage needs that the config leaves out is the start's refusal, which doctor names, and a script of its
# name stands for none
jq 'del(.steps["after-merge"])' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
printf '#!/bin/bash\n' > "$PROJECT/Scripts/after-merge.sh" && chmod +x "$PROJECT/Scripts/after-merge.sh"
output="$(dev doctor)"
status=$?
expect "doctor fails a project with no after-merge step, by the start's refusal, whatever Scripts/after-merge.sh there is" \
  '[ "$status" -eq 1 ] \
  && grep -qF "A start refuses it: .dev/config.json needs steps.after-merge: its command, or {\"skip\": \"<why>\"}" <<< "$output" \
  && grep -q "after-merge: none" <<< "$output" && ! grep -qF "Scripts/after-merge.sh" <<< "$output"'
rm "$PROJECT/Scripts/after-merge.sh"
git -C "$PROJECT" checkout --quiet .
# verify-ui is no step of the flow's: a config that still names it, with a skip doctor would have refused, passes,
# and doctor's list of the steps names neither it nor a Scripts/verify-ui.sh
jq '.steps["verify-ui"] = {skip: ""}' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
printf '#!/bin/bash\n' > "$PROJECT/Scripts/verify-ui.sh" && chmod +x "$PROJECT/Scripts/verify-ui.sh"
output="$(dev doctor)"
status=$?
expect "doctor reads no verify-ui step, a config's or a convention script's" \
  '[ "$status" -eq 0 ] && ! grep -q "verify-ui" <<< "$output"'
rm "$PROJECT/Scripts/verify-ui.sh"
git -C "$PROJECT" checkout --quiet .
# The idle step is optional: doctor warns an app without it, whose simulators would stay booted, and no other
output="$(dev doctor)"
status=$?
expect "doctor warns an app with no idle step, with the line to give, and still passes" '[ "$status" -eq 0 ] \
  && grep -q "No idle step, so a task.s simulators stay booted once its check ends: give steps.idle in .dev/config.json, \"./Scripts/dev simulators shutdown\"" <<< "$output" \
  && grep -q "idle: none" <<< "$output"'
jq '.steps.idle = "./Scripts/simulators.sh shutdown"' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "With the step, doctor checks its command and warns of nothing" '[ "$status" -eq 0 ] \
  && ! grep -q "No idle step" <<< "$output" && grep -q "idle: ./Scripts/simulators.sh shutdown;" <<< "$output"'
jq '.steps.idle = {skip: "This app holds no simulator"}' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "A skip with its reason silences the warning too" '[ "$status" -eq 0 ] && ! grep -q "No idle step" <<< "$output"'
jq 'del(.steps.idle) | .project.skills = ["process"]' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "A project without the Apple set gets no warning" '! grep -q "No idle step" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
# The UI-test schemes the config names: doctor checks each against the Xcode project's listing, its Schemes
# section alone, so a target of the name doesn't pass, and notes it can't check them before there's one
jq '.project.uiTestScheme = "Gone" | .project.watchUITestScheme = "SummitWatchUITests"' "$PROJECT/.dev/config.json" \
  > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "Without a workspace or an Xcode project yet, doctor notes the UI-test schemes aren't checked, and passes" \
  '[ "$status" -eq 0 ] && grep -qF "The UI-test schemes aren'"'"'t checked: neither Summit.xcworkspace nor Summit.xcodeproj is here yet" <<< "$output"'
mkdir "$PROJECT/Summit.xcodeproj"
cat > "$TMP/cli/xcodebuild" <<'EOF'
#!/bin/bash
[ "$*" = "-project Summit.xcodeproj -list" ] || exit 1
cat <<'LIST'
Information about project "Summit":
    Targets:
        Summit
        SummitWatchUITests

    Build Configurations:
        Debug

    Schemes:
        Summit
        SummitUITests
LIST
EOF
chmod +x "$TMP/cli/xcodebuild"
output="$(dev doctor)"
status=$?
expect "doctor fails a UI-test scheme the Xcode project lacks, and one it has only as a target" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/config.json'"'"'s project.uiTestScheme, Gone, names no scheme of Summit.xcodeproj" <<< "$output" \
  && grep -qF ".dev/config.json'"'"'s project.watchUITestScheme, SummitWatchUITests, names no scheme of Summit.xcodeproj" <<< "$output"'
jq '.project.uiTestScheme = "SummitUITests" | del(.project.watchUITestScheme)' "$PROJECT/.dev/config.json" \
  > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "and passes one it has" '[ "$status" -eq 0 ] && ! grep -qF "names no scheme" <<< "$output"'
rm -rf "$TMP/cli/xcodebuild" "$PROJECT/Summit.xcodeproj"
git -C "$PROJECT" checkout --quiet .
# No shim over Scripts/deploy.sh: it's the project's own step
printf '#!/bin/bash\necho shipped\n' > "$PROJECT/Scripts/deploy.sh" && chmod +x "$PROJECT/Scripts/deploy.sh"
dev install > /dev/null
expect "install leaves the project's Scripts/deploy.sh as it is" '[ "$(sed -n 2p "$PROJECT/Scripts/deploy.sh")" = "echo shipped" ]'
rm "$PROJECT/Scripts/deploy.sh"
rm -rf "$PROJECT/Docs/development-process.md"
ln -s ../.dev/framework/Docs/development-process.md "$PROJECT/Docs/development-process.md"
rm "$FW/Docs/development-process.md"
output="$(dev doctor)"
status=$?
expect "doctor names a link whose framework file is gone" \
  '[ "$status" -eq 1 ] && grep -q "Docs/development-process.md is a dangling link" <<< "$output"'
git -C "$FW" checkout --quiet Docs/development-process.md

# A project's own skill, and its own process doc, where the framework's links go: install names both at once,
# before it writes anything, a missing shim included
rm "$PROJECT/.agents/skills/opening-pr" "$PROJECT/Scripts/flow.sh" "$PROJECT/Docs/development-process.md"
mkdir "$PROJECT/.agents/skills/opening-pr" && echo "# The project's own" > "$PROJECT/.agents/skills/opening-pr/SKILL.md"
echo "# The project's own process" > "$PROJECT/Docs/development-process.md"
output="$(dev install)"
status=$?
expect "install refuses to replace a project's own skill and doc, naming both, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF ".agents/skills/opening-pr and Docs/development-process.md are the project'"'"'s own, where the framework'"'"'s links, shims or git hooks go. Move each, then install again: nothing was written" <<< "$output" \
  && [ ! -e "$PROJECT/Scripts/flow.sh" ] && [ "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# The project'"'"'s own" ] \
  && [ "$(cat "$PROJECT/Docs/development-process.md")" = "# The project'"'"'s own process" ]'
rm -rf "$PROJECT/.agents/skills/opening-pr"
git -C "$PROJECT" checkout --quiet Scripts/flow.sh Docs/development-process.md
# A script of the project's own where a shim goes, told by the shim's exec line, which install doesn't overwrite
printf '#!/bin/bash\necho "The project'"'"'s own build"\n' > "$PROJECT/Scripts/build.sh"
rm "$PROJECT/Scripts/flow.sh"
output="$(dev install)"
status=$?
expect "install refuses to replace a script of the project's own where a shim goes, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/build.sh is the project'"'"'s own, where the framework'"'"'s link, shim or git hook goes. Move it, then install again: nothing was written" <<< "$output" \
  && [ ! -e "$PROJECT/Scripts/flow.sh" ] && grep -q "The project'"'"'s own build" "$PROJECT/Scripts/build.sh"'
git -C "$PROJECT" checkout --quiet Scripts/

# Links to skills no configured set holds: one a later version removed, in both agents' folders, and a set the
# config no longer lists. doctor names each, and install removes them, keeping the project's own skill
ln -s ../../.dev/framework/Skills/process/gone "$PROJECT/.agents/skills/gone"
ln -s ../../.dev/framework/Skills/process/gone "$PROJECT/.claude/skills/gone"
mkdir "$PROJECT/.agents/skills/own" && echo "# The project's own" > "$PROJECT/.agents/skills/own/SKILL.md"
ln -s ../../.agents/skills/own "$PROJECT/.claude/skills/own"
cp "$PROJECT/.dev/config.json" "$TMP/current.json"
jq '.project.skills = ["process"]' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor names the links to skills no configured set holds, a removed skill's and a dropped set's" '[ "$status" -eq 1 ] \
  && grep -qF ".agents/skills/gone links to a skill no configured set has at 1.2.0" <<< "$output" \
  && grep -qF ".claude/skills/gone links to a skill" <<< "$output" \
  && grep -qF ".claude/skills/bump-version links to a skill" <<< "$output" && ! grep -qF "skills/own" <<< "$output"'
output="$(dev install)"
status=$?
expect "install removes them, saying so, and keeps the project's own skill" '[ "$status" -eq 0 ] \
  && grep -qF ".agents/skills/gone removed: no configured set has it at 1.2.0" <<< "$output" \
  && [ ! -L "$PROJECT/.agents/skills/gone" ] && [ ! -L "$PROJECT/.claude/skills/gone" ] \
  && [ ! -L "$PROJECT/.agents/skills/bump-version" ] && [ ! -L "$PROJECT/.claude/skills/bump-version" ] \
  && [ -f "$PROJECT/.agents/skills/own/SKILL.md" ] && [ -L "$PROJECT/.claude/skills/own" ] \
  && [ -L "$PROJECT/.agents/skills/opening-pr" ]'
cp "$TMP/current.json" "$PROJECT/.dev/config.json"
rm -rf "$PROJECT/.agents/skills/own" "$PROJECT/.claude/skills/own"
dev install > /dev/null
# The link the override left, once DEV_FLOW_PATH is unset: doctor reads no files of it, and names install
output="$(cd "$PROJECT" && ./Scripts/dev doctor 2>&1)"
status=$?
expect "doctor names a framework link an earlier DEV_FLOW_PATH left once it's unset, with install" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/framework links to $FW, which DEV_FLOW_PATH named, not the pin'"'"'s checkout: run ./Scripts/dev install with DEV_FLOW_PATH unset" <<< "$output"'

# With no override, install resolves the pinned framework into the thin package's checkout and links that
output="$(dev_pinned install)"
status=$?
expect "install with no override resolves the pinned framework and links its checkout" '[ "$status" -eq 0 ] \
  && [ "$(readlink "$PROJECT/.dev/framework")" = "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow-work" ] \
  && [ "$(cat "$PROJECT/.agents/skills/opening-pr/SKILL.md")" = "# Opening a PR" ]'
output="$(dev_pinned doctor)"
status=$?
expect "doctor on the pinned framework reports no override, reading dev-flow-work's own pin past another exact one" \
  '[ "$status" -eq 0 ] && ! grep -q "override" <<< "$output" && grep -q "dev-flow-work 1.2.0" <<< "$output"'
# The project reached through a symlinked folder, while install linked the framework by the project's path on disk:
# the link compares as on disk, so doctor passes and install leaves it
output="$(cd "$TMP/linked" && PATH="$TMP/bin:$PATH" ./Scripts/dev doctor 2>&1)"
status=$?
expect "doctor on the pinned framework passes the project reached through a symlinked folder" \
  '[ "$status" -eq 0 ] && ! grep -q "DEV_FLOW_PATH" <<< "$output"'
output="$(cd "$TMP/linked" && PATH="$TMP/bin:$PATH" ./Scripts/dev install 2>&1)"
status=$?
expect "and install there leaves the link as it was" '[ "$status" -eq 0 ] && grep -q "nothing to change" <<< "$output" \
  && [ "$(readlink "$PROJECT/.dev/framework")" = "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow-work" ]'
# A bump that runs a binary another checkout built leaves this checkout's checkout behind: doctor says so
# against the pin, and install resolves it
jq --arg rev "$(git -C "$FW" rev-parse 1.2.0)" '.pins[0].state.revision = $rev' "$PROJECT/Scripts/Tool/Package.resolved" > "$TMP/resolved.json" \
  && mv "$TMP/resolved.json" "$PROJECT/Scripts/Tool/Package.resolved"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names a checkout that isn't the pin's revision" '[ "$status" -eq 1 ] \
  && grep -q "Scripts/Tool/.build/checkouts/dev-flow-work is at $(git -C "$FW" rev-parse --short=7 HEAD), not the pin'"'"'s $(git -C "$FW" rev-parse --short=7 1.2.0) (1.3.0): run ./Scripts/dev install" <<< "$output"'
# A bump of the manifest's exact version that reuses a cached binary leaves the resolve and the checkout at the
# version before, both consistent: doctor reads the pin from the manifest
"$TMP/bin/swift" package resolve --package-path "$PROJECT/Scripts/Tool"
sed -i '' 's/exact: "1.3.0"/exact: "1.4.0"/' "$PROJECT/Scripts/Tool/Package.swift"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names a manifest pin the last resolve was not of" '[ "$status" -eq 1 ] \
  && grep -q "Scripts/Tool/Package.swift pins dev-flow-work 1.4.0, but the last resolve was of 1.3.0: run ./Scripts/dev install" <<< "$output"'
# The version before may lack a file this one's setup reads, as 3.0.0's checkout lacked the pre-merge-commit hook
# after a pull of the bump to 3.1.0: the checkout behind its pin is doctor's first problem, and none names that file
rm "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow-work/Scripts/hooks/pre-merge-commit"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names a checkout behind its pin first, with install, and no file the version before lacks" \
  '[ "$status" -eq 1 ] && ! grep -q "pre-merge-commit" <<< "$output" \
    && grep -m 1 "❌" <<< "$output" | grep -qF "Scripts/Tool/Package.swift pins dev-flow-work 1.4.0, but the last resolve was of 1.3.0: run ./Scripts/dev install"'
sed -i '' 's/exact: "1.4.0"/exact: "1.3.0"/' "$PROJECT/Scripts/Tool/Package.swift"
printf '# Changelog\n\n## 1.1.0\n' > "$PROJECT/Scripts/Tool/.build/checkouts/dev-flow-work/CHANGELOG.md"
output="$(dev_pinned install)"
status=$?
expect "install resolves the pin every time, so a checkout left behind is the pin's version again" '[ "$status" -eq 0 ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$PROJECT/AGENTS.md")" = 1 ] && grep -q "nothing to change" <<< "$output"'
output="$(dev_pinned doctor)"
status=$?
expect "and doctor passes it again" '[ "$status" -eq 0 ]'
# The checkout gone, as rm -rf Scripts/Tool/.build leaves it: the link dangles, and doctor names install, not the
# changelog it can't read
mv "$PROJECT/Scripts/Tool/.build" "$TMP/tool-build.kept"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names a framework link to a folder that's gone, with install" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/framework links to $PROJECT/Scripts/Tool/.build/checkouts/dev-flow-work, which doesn'"'"'t exist: run ./Scripts/dev install" <<< "$output" \
  && ! grep -q "CHANGELOG" <<< "$output"'
mv "$TMP/tool-build.kept" "$PROJECT/Scripts/Tool/.build"

# config <key>: a project key, a list one value per line, a path into the file, and a key the file lacks
expect "config prints a project key" '[ "$(dev config name)" = "Summit" ]'
expect "config prints a list one value per line" '[ "$(dev config platforms)" = "$(printf "ios\nwatchos")" ]'
expect "config prints a path into the file" '[ "$(dev config size.target)" = "300" ]'
expect "config prints the checks S5 runs, one name: command line each" \
  '[ "$(dev config checks)" = "$(printf "check: ./Scripts/check.sh\nbuild: ./Scripts/build.sh\ntest: ./Scripts/test.sh")" ]'
expect "config prints the vault as this clone's: DEV_FLOW_VAULT in its .dev/.env" '[ "$(dev config vault)" = "$TMP/vaults/summit" ]'
printf 'DEV_FLOW_VAULT="~/Notes/summit"\n' > "$PROJECT/.dev/.env"
expect "config prints the file's vault from ~ with the home folder in its place" '[ "$(dev config vault)" = "$HOME/Notes/summit" ]'
printf 'export DEV_FLOW_VAULT=%s  # the notes\n' "$TMP/vaults/summit" > "$PROJECT/.dev/.env"
expect "config reads an export line in .dev/.env, without its inline comment" '[ "$(dev config vault)" = "$TMP/vaults/summit" ]'
printf 'DEV_FLOW_VAULT="%s" # quoted, then a comment\n' "$TMP/vaults/summit" > "$PROJECT/.dev/.env"
expect "and a quoted value before one" '[ "$(dev config vault)" = "$TMP/vaults/summit" ]'
rm "$PROJECT/.dev/.env"
output="$(export DEV_FLOW_VAULT="$TMP/vaults"; dev config vault)"
status=$?
expect "config refuses a clone without its vault file, whatever 1.6.0's DEV_FLOW_VAULT says, naming the line and where" '[ "$status" -eq 1 ] \
  && grep -qF "write DEV_FLOW_VAULT=<the folder of the project'"'"'s notes, from / or ~/> in $PROJECT/.dev/.env, which git ignores" <<< "$output"'
echo "DEV_FLOW_VAULT=$TMP/vaults/summit" > "$PROJECT/.dev/.env"
expect "config prints the file's vault" '[ "$(dev config vault)" = "$TMP/vaults/summit" ]'
output="$(dev config nothing)"
status=$?
expect "config exits 1 for a key the file lacks" '[ "$status" -eq 1 ] && grep -q "has no nothing" <<< "$output"'
# dev-flow-work's own vault is this computer's, in its settings outside any project
expect "config prints dev-flow-work's vault from this computer's settings" '[ "$(dev config frameworkVault)" = "$TMP/vaults/dev-flow" ]'
cp "$HOME/.config/dev-flow/settings" "$TMP/settings.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow" > "$HOME/.config/dev-flow/settings"
expect "config prints it from ~ with the home folder in its place" '[ "$(dev config frameworkVault)" = "$HOME/Notes/dev-flow" ]'
rm "$HOME/.config/dev-flow/settings"
output="$(dev config frameworkVault)"
status=$?
expect "config exits 1 without it, naming the line and the file" '[ "$status" -eq 1 ] && grep -qF "$unset_line" <<< "$output"'
cp "$PROJECT/.dev/.env" "$TMP/env.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=" >> "$PROJECT/.dev/.env"
output="$(dev config frameworkVault)"
status=$?
expect "and with the clone's empty line, names that file" '[ "$status" -eq 1 ] \
  && grep -qF "DEV_FLOW_FRAMEWORK_VAULT in $PROJECT/.dev/.env names no folder, and wins over $HOME/.config/dev-flow/settings" <<< "$output"'
mv "$TMP/env.kept" "$PROJECT/.dev/.env"
mv "$TMP/settings.kept" "$HOME/.config/dev-flow/settings"
# The size rules and the sync list a config leaves out print as the engine reads them, as the skills call them
jq 'del(.size, .sync)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
expect "config prints the size rules and the sync list the engine uses when a config leaves them out" \
  '[ "$(dev config size.target)" = "300" ] && [ "$(dev config size.limit)" = "500" ] && [ -z "$(dev config sync)" ] \
    && dev config sync > /dev/null'
jq 'del(.project.platforms, .project.environmentPrefix, .kitDependencies)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
expect "and the platforms, the launch variables' prefix and the Kit rules' file" '[ "$(dev config platforms)" = "ios" ] \
  && [ "$(dev config environmentPrefix)" = "APP" ] && [ "$(dev config kitDependencies)" = ".dev/kit-dependencies.txt" ]'
output="$(dev config uiTestScheme)"
status=$?
expect "while a key with no default still exits 1" '[ "$status" -eq 1 ] && grep -q "has no uiTestScheme" <<< "$output"'
cp "$TMP/current.json" "$PROJECT/.dev/config.json"

# A config that doesn't parse, or whose project.skills isn't a list, as a misspelt key leaves it, reads as the
# defaults, with no skill sets: install and doctor refuse it, naming the file, and every skill link stays
printf '{"project": {"name": "Summit",}\n' > "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "install refuses a config that doesn't parse, naming it, and keeps every skill link" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/config.json can'"'"'t be read" <<< "$output" && grep -qF "Fix it: nothing was changed" <<< "$output" \
  && [ -L "$PROJECT/.agents/skills/opening-pr" ] && [ -L "$PROJECT/.claude/skills/bump-version" ]'
output="$(dev_pinned doctor)"
status=$?
expect "and doctor names it alone" '[ "$status" -eq 1 ] && grep -qF ".dev/config.json can'"'"'t be read" <<< "$output" \
  && ! grep -q "links to a skill" <<< "$output"'
jq '.project.skill = .project.skills | del(.project.skills)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "install refuses a config whose project.skills isn't a list" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/config.json'"'"'s project.skills isn'"'"'t a list of skill sets" <<< "$output" && [ -L "$PROJECT/.agents/skills/opening-pr" ]'
output="$(dev_pinned doctor)"
status=$?
expect "and so does doctor" '[ "$status" -eq 1 ] && grep -qF "project.skills isn'"'"'t a list" <<< "$output"'
# An option its reader would take for left out, as install.private, which would have install write a team's tracked
# files, and a key no option has: install and doctor refuse each, naming it, and every skill link stays
jq '.install = {private: "true"}' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "install refuses an option of the wrong type, naming it, and keeps every skill link" '[ "$status" -eq 1 ] \
  && grep -qF "install.private in .dev/config.json is \"true\": give true or false. Fix it: nothing was changed" <<< "$output" \
  && [ -L "$PROJECT/.agents/skills/opening-pr" ]'
jq '.pr = {drafts: true}' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev_pinned doctor)"
status=$?
expect "and doctor a key no option has" '[ "$status" -eq 1 ] \
  && grep -qF "pr.drafts in .dev/config.json is no option the flow has: pr takes attribution, draft, noTrace, report, title, viewed" <<< "$output"'
# A config a ticket's or a release's start would refuse, by the start's own validation, which install doesn't fix
jq 'del(.risks, .checklists.release)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names what a ticket's and a release's start would refuse, and not install for it" '[ "$status" -eq 1 ] \
  && grep -qF "A start refuses it: .dev/config.json needs risks" <<< "$output" \
  && grep -qF "A start refuses it: .dev/config.json has no release checklist" <<< "$output" && grep -q "2 problem(s)$" <<< "$output"'
cp "$TMP/current.json" "$PROJECT/.dev/config.json"

# The folders git must ignore, which install doesn't write: doctor names one git doesn't ignore, and install only
# for the problems it fixes
cp "$PROJECT/.gitignore" "$TMP/gitignore.kept"
echo "Scripts/Tool/.build/" > "$PROJECT/.gitignore"
rm "$PROJECT/Scripts/flow.sh"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names .worktrees/ when git doesn't ignore it, and install only for the missing shim" '[ "$status" -eq 1 ] \
  && grep -qF "git doesn'"'"'t ignore .worktrees/: add it to .gitignore" <<< "$output" \
  && grep -qF "2 problem(s). ./Scripts/dev install fixes the first 1" <<< "$output"'
cp "$TMP/gitignore.kept" "$PROJECT/.gitignore"
git -C "$PROJECT" checkout --quiet Scripts/flow.sh

# The repository's GitHub settings: doctor warns of a merge the flow doesn't make, with the command the developer
# runs, and passes, since they're the repository's
printf '{"full_name": "summit/app", "html_url": "https://github.example.com/summit/app", "allow_merge_commit": true, "allow_rebase_merge": false, "allow_squash_merge": true, "squash_merge_commit_title": "COMMIT_OR_PR_TITLE", "squash_merge_commit_message": "PR_BODY", "delete_branch_on_merge": true}\n' \
  > "$TMP/cli/gh.api"
output="$(dev_pinned doctor)"
status=$?
expect "doctor warns of GitHub settings that allow a merge the flow doesn't make, with the command for the repository it read, and passes" '[ "$status" -eq 0 ] \
  && grep -qF "GitHub allows merge commits, a squash commit'"'"'s title other than the PR'"'"'s in this repository" <<< "$output" \
  && grep -qF "They'"'"'re the developer'"'"'s to decide: ask them, and on their yes run ./Scripts/dev approved --reason \"<their words>\" -- gh api --hostname github.example.com -X PATCH repos/summit/app -F allow_merge_commit=false -F allow_rebase_merge=false -F allow_squash_merge=true -F squash_merge_commit_title=PR_TITLE -F squash_merge_commit_message=PR_BODY -F delete_branch_on_merge=true" <<< "$output"'
printf '{"allow_merge_commit": false, "allow_rebase_merge": false, "allow_squash_merge": true, "squash_merge_commit_title": "PR_TITLE", "squash_merge_commit_message": "PR_BODY", "delete_branch_on_merge": true}\n' \
  > "$TMP/cli/gh.api"
output="$(dev_pinned doctor)"
status=$?
expect "and nothing once they're the flow's" '[ "$status" -eq 0 ] && ! grep -q "GitHub allows" <<< "$output"'
# A private repository of a personal account takes no draft PRs, so a return after the PR opens leaves it ready:
# doctor warns of it, and of nothing for a public one
printf '{"full_name": "someone/app", "html_url": "https://github.com/someone/app", "private": true, "owner": {"login": "someone", "type": "User"}}\n' \
  > "$TMP/cli/gh.api"
output="$(dev_pinned doctor)"
status=$?
expect "doctor warns that a private repository of a personal account takes no draft PRs, and passes" '[ "$status" -eq 0 ] \
  && grep -qF "GitHub takes no draft PRs in someone/app, a private repository of a personal account: a return after the PR opens leaves it ready" <<< "$output"'
printf '{"full_name": "someone/app", "html_url": "https://github.com/someone/app", "private": false, "owner": {"login": "someone", "type": "User"}}\n' \
  > "$TMP/cli/gh.api"
output="$(dev_pinned doctor)"
status=$?
expect "and of nothing for a public one" '[ "$status" -eq 0 ] && ! grep -q "no draft PRs" <<< "$output"'
rm "$TMP/cli/gh.api"

# An AGENTS.md whose block lost its closing marker, as an edit or a conflict can leave it: install refuses, naming
# the file, and writes nothing, where it appended a second block that the next run swallowed the project's lines into
cp "$PROJECT/AGENTS.md" "$TMP/agents.saved"
sed -i '' '/^<!-- \/dev-flow -->$/d' "$PROJECT/AGENTS.md"
printf '\nThe project'"'"'s own line below the block.\n' >> "$PROJECT/AGENTS.md"
cp "$PROJECT/AGENTS.md" "$TMP/agents.broken"
output="$(dev install)"
status=$?
expect "install refuses an AGENTS.md whose dev-flow markers don't pair, and writes nothing to it" \
  '[ "$status" -eq 1 ] && grep -q "AGENTS.md has 1 opening and 0 closing dev-flow marker" <<< "$output" \
    && cmp -s "$PROJECT/AGENTS.md" "$TMP/agents.broken"'
output="$(dev doctor)"
status=$?
expect "and doctor names it as install does, after the link install fixes, which it names install for" '[ "$status" -eq 1 ] \
  && grep -qF "AGENTS.md has 1 opening and 0 closing dev-flow marker(s): leave one of each around the flow'"'"'s block, or none, then install again" <<< "$output" \
  && ! grep -qF "has no dev-flow-work block" <<< "$output" && grep -qF "2 problem(s). ./Scripts/dev install fixes the first 1" <<< "$output"'
cp "$TMP/agents.saved" "$PROJECT/AGENTS.md"

# An AGENTS.md or a Codex config that isn't UTF-8, as a Latin-1 é makes one, read as empty, and install replaced it
# with the flow's block alone: install refuses it, naming the file, and writes nothing to it, and doctor names it too
cp "$PROJECT/.codex/config.toml" "$TMP/codex.saved"
for file in AGENTS.md .codex/config.toml; do
  printf "The project's own, caf\xe9 au lait.\n" > "$PROJECT/$file"
  cp "$PROJECT/$file" "$TMP/latin1"
  output="$(dev install)"
  status=$?
  expect "install refuses a $file that isn't UTF-8, and writes nothing to it" '[ "$status" -eq 1 ] \
    && grep -qF "$file isn'"'"'t UTF-8, so install can'"'"'t merge the flow'"'"'s block into it without losing its text: save it as UTF-8, then install again" <<< "$output" \
    && cmp -s "$PROJECT/$file" "$TMP/latin1"'
  output="$(dev doctor)"
  status=$?
  expect "and doctor names $file as not UTF-8, not as lacking the block" '[ "$status" -eq 1 ] \
    && grep -qF "$file isn'"'"'t UTF-8" <<< "$output" && ! grep -qF "has no dev-flow-work block" <<< "$output"'
  cp "$TMP/agents.saved" "$PROJECT/AGENTS.md"
  cp "$TMP/codex.saved" "$PROJECT/.codex/config.toml"
done

# The build names the Apple commands use, which the config leaves out: Xcode's defaults from the app's name and
# bundle id, the config's once it sets them, and the app's scheme for its tests when it sets no test scheme
build_names() {
  output="$(dev config scheme)|$(dev config configuration)|$(dev config testScheme)|$(dev config devBundleID)"
}
build_names
expect "config prints Xcode's defaults for the build names a config leaves out" \
  '[ "$output" = "$(dev config name)|Debug|$(dev config name)|$(dev config bundleID)" ]'
cp "$PROJECT/.dev/config.json" "$TMP/current.json"
jq '.project += {scheme: "Summit Dev", configuration: "Dev-Debug", testScheme: "AllTests", devBundleID: "com.example.summit.dev"}' \
  "$TMP/current.json" > "$PROJECT/.dev/config.json"
build_names
expect "config prints the build names a config sets" '[ "$output" = "Summit Dev|Dev-Debug|AllTests|com.example.summit.dev" ]'
jq '.project.scheme = "Summit Dev"' "$TMP/current.json" > "$PROJECT/.dev/config.json"
build_names
expect "config prints the app's scheme as the test scheme when the config sets none" \
  '[ "$output" = "Summit Dev|Debug|Summit Dev|$(dev config bundleID)" ]'
cp "$TMP/current.json" "$PROJECT/.dev/config.json"

# The thin package's template pins the version the changelog names first, which a release tags
pinned="$(sed -n 's/.*exact: "\([0-9.]*\)".*/\1/p' "$SCRIPTS/../Templates/Tool/Package.swift")"
released="$(sed -n 's/^## \([0-9][0-9.]*\)$/\1/p' "$SCRIPTS/../CHANGELOG.md" | head -1)"
expect "The thin package's template pins the version the changelog names first" '[ -n "$pinned" ] && [ "$pinned" = "$released" ]'

# The framework's own checkout, a copy of this repository's tracked and unignored files: install writes only what
# derives from its sources, which the repository commits, so it sets the git hooks and changes nothing else, and
# with the agents' folders and a shim removed it writes them back as committed, and nothing else
SELF="$TMP/self"
mkdir -p "$SELF"
(cd "$SCRIPTS/.." && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar -xf - -C "$SELF"
git init --quiet -b main "$SELF"
git -C "$SELF" add -A
git -C "$SELF" -c user.name=Test -c user.email=test@example.com commit --quiet --no-verify -m "The framework"
self() {
  (cd "$SELF" && ./Scripts/dev "$@" 2>&1)
}
output="$(self install)"
status=$?
expect "install in the framework's own checkout sets only the git hooks, the rest as the repository commits it" \
  '[ "$status" -eq 0 ] && grep -q "core.hooksPath = Scripts/hooks" <<< "$output" && grep -q ": 1 changed" <<< "$output" \
  && [ -z "$(git -C "$SELF" status --porcelain)" ]'
rm -rf "$SELF/.agents" "$SELF/.claude" "$SELF/.codex" "$SELF/Scripts/flow.sh" "$SELF/Scripts/changes.sh"
output="$(self install)"
status=$?
expect "There, it writes back the shims, changes.sh's included, the process skills linked from its own Skills/ and the agents' hooks, and nothing else" \
  '[ "$status" -eq 0 ] && [ -z "$(git -C "$SELF" status --porcelain)" ] && [ -x "$SELF/Scripts/changes.sh" ] \
  && [ "$(readlink "$SELF/.agents/skills/opening-pr")" = "../../Skills/process/opening-pr" ] \
  && cmp -s "$SELF/.claude/skills/opening-pr/SKILL.md" "$SCRIPTS/../Skills/process/opening-pr/SKILL.md"'
output="$(self doctor)"
status=$?
expect "doctor passes the framework's own checkout" '[ "$status" -eq 0 ]'
# There, install writes the block into AGENTS.md as in a project, between this repository's own sections, and doctor
# names a block that differs. DEV_FLOW_PATH is never read there, so install, doctor and the setup check read its own
# templates and skills
cp "$SELF/AGENTS.md" "$TMP/self-agents.md"
sed -i '' '/^### Working$/,/^### Review and the PR$/{/^- /d;}' "$SELF/AGENTS.md"
output="$(DEV_FLOW_PATH="$TMP/nowhere" self doctor)"
status=$?
expect "doctor there names a block that differs from the template's, whatever DEV_FLOW_PATH names" '[ "$status" -eq 1 ] \
  && grep -qF "AGENTS.md'"'"'s dev-flow-work block differs from version" <<< "$output" && ! grep -qF "A path override is in use" <<< "$output"'
output="$(DEV_FLOW_PATH="$TMP/nowhere" self install)"
status=$?
expect "and install writes it back as committed, between the repository's own sections" '[ "$status" -eq 0 ] \
  && grep -qF "AGENTS.md (the dev-flow-work" <<< "$output" && cmp -s "$TMP/self-agents.md" "$SELF/AGENTS.md" \
  && [ "$(grep -c "^<!-- dev-flow " "$SELF/AGENTS.md")" = 1 ] && grep -q "^## Vision$" "$SELF/AGENTS.md" \
  && [ "$(sed -n "/^<!-- \/dev-flow -->$/,\$p" "$SELF/AGENTS.md" | grep -c "^## Here in dev-flow-work$")" = 1 ]'
# There, the settings are the flow's, as in a project: doctor names merge commits when GitHub allows them, with the
# command that turns them off
printf '{"full_name": "summit/flow", "html_url": "https://github.com/summit/flow", "allow_merge_commit": true, "allow_rebase_merge": false, "allow_squash_merge": true, "squash_merge_commit_title": "PR_TITLE", "squash_merge_commit_message": "PR_BODY", "delete_branch_on_merge": true}\n' \
  > "$TMP/cli/gh.api"
output="$(self doctor)"
status=$?
expect "doctor in the framework's own checkout names the merge commits GitHub allows, as in a project" \
  '[ "$status" -eq 0 ] && grep -qF "GitHub allows merge commits in this repository" <<< "$output" \
  && grep -qF -- "-- gh api -X PATCH repos/summit/flow -F allow_merge_commit=false -F allow_rebase_merge=false -F allow_squash_merge=true" <<< "$output"'
printf '{"allow_merge_commit": false, "allow_rebase_merge": false, "allow_squash_merge": true, "squash_merge_commit_title": "PR_TITLE", "squash_merge_commit_message": "PR_BODY", "delete_branch_on_merge": true}\n' \
  > "$TMP/cli/gh.api"
output="$(self doctor)"
status=$?
rm "$TMP/cli/gh.api"
expect "and nothing once it allows none, with the rest as the flow's" '[ "$status" -eq 0 ] && ! grep -q "GitHub allows" <<< "$output"'
expect "Its S5 checks the names right after format, and the size after lint, before the build: a size past the limit waits for the developer there" \
  '[ "$(self config checks | sed -n 2p)" = "names: bash Scripts/tests/test-names.sh" ] && [ "$(self config checks | sed -n 4p)" = "size: ./Scripts/pr-size.sh" ]'
# Its agents' hooks run the main checkout's tool: from a linked worktree whose own tool lets every command
# through, as a broken build would, Claude's command and Codex's each deny a merge made in a project's checkout,
# the one call the framework's own checkout is still read for
git -C "$SELF" worktree add --quiet -b chore/hooks "$SELF/.worktrees/hooks"
printf '#!/bin/bash\nexit 0\n' > "$SELF/.worktrees/hooks/Scripts/dev"
merge='{"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "gh pr merge 1"}}'
elsewhere="$(jq -c --arg project "$PROJECT" '.tool_input.command = "cd \($project) && gh pr merge 1"' <<< "$merge")"
hook="$(jq -r '.hooks.PreToolUse[-1].hooks[0].command' "$SELF/.claude/settings.json")"
output="$(cd "$SELF/.worktrees/hooks" && CLAUDE_PROJECT_DIR="$SELF/.worktrees/hooks" bash -c "$hook" <<< "$elsewhere" 2>&1)"
status=$?
expect "Claude's hook there runs the main checkout's tool, which denies a merge in a project's checkout" \
  '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'
hook="$(sed -n "s/^command = '\(.*\)'$/\1/p" "$SELF/.codex/config.toml")"
output="$(cd "$SELF/.worktrees/hooks" && bash -c "$hook" <<< "$elsewhere" 2>&1)"
status=$?
expect "and so does Codex's" '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'
# A project's agents' hooks run the main checkout's tool too, so a worktree whose own tool lets every command through,
# as a branch's broken build would, keeps its guard
git -C "$PROJECT" worktree add --quiet -b chore/hooks "$PROJECT/.worktrees/hooks"
printf '#!/bin/bash\nexit 0\n' > "$PROJECT/.worktrees/hooks/Scripts/dev"
hook="$(jq -r '.hooks.PreToolUse[-1].hooks[0].command' "$PROJECT/.claude/settings.json")"
output="$(cd "$PROJECT/.worktrees/hooks" && CLAUDE_PROJECT_DIR="$PROJECT/.worktrees/hooks" bash -c "$hook" <<< "$merge" 2>&1)"
status=$?
expect "A project's Claude hook in a worktree runs the main checkout's tool, which denies a merge" \
  '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'
hook="$(sed -n "s/^command = '\(.*\)'$/\1/p" "$PROJECT/.codex/config.toml")"
output="$(cd "$PROJECT/.worktrees/hooks" && bash -c "$hook" <<< "$merge" 2>&1)"
status=$?
expect "and so does its Codex hook" '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'

# The private layer (Docs/options.md): a stand-in team's repository, which tracks its own build and
# generate scripts, PR template, AGENTS.md, git hooks and .gitignore, with an origin. The layer's config, bootstrap,
# thin package and own skill are files git doesn't track there
TEAM="$TMP/team"
git init --quiet -b main "$TEAM"
mkdir -p "$TEAM/Scripts/Tool" "$TEAM/.github" "$TEAM/hooks" "$TEAM/.dev" "$TEAM/.agents/skills/opening-pr"
printf '#!/bin/bash\necho "The team builds"\n' > "$TEAM/Scripts/build.sh"
printf '#!/bin/bash\necho 0\n' > "$TEAM/Scripts/pr-size.sh"
printf '#!/bin/bash\n[ $# -eq 0 ] || { echo "unknown option $1" >&2; exit 1; }\n' > "$TEAM/Scripts/generate.sh"
echo "## Description" > "$TEAM/.github/PULL_REQUEST_TEMPLATE.md"
printf '# Team\n\n@AGENTS.local.md\n' > "$TEAM/AGENTS.md"
printf '.agents/\n.claude/\nAGENTS.local.md\n' > "$TEAM/.gitignore"
# Each of the team's hooks logs its call, and fails when a file named fail-<hook> says so
for hook in pre-commit post-checkout post-merge; do
  printf '#!/bin/bash\necho "%s" >> "%s/team-hooks.log"\n[ ! -e "%s/fail-%s" ]\n' "$hook" "$TMP" "$TMP" "$hook" > "$TEAM/hooks/$hook"
done
chmod +x "$TEAM/Scripts/build.sh" "$TEAM/Scripts/pr-size.sh" "$TEAM/Scripts/generate.sh" "$TEAM/hooks/"*
team_git() {
  git -C "$TEAM" -c user.name=Test -c user.email=test@example.com "$@" 2>&1
}
team_commit() {
  team_git commit --quiet --no-verify -m "$1"
}
git -C "$TEAM" add -A
team_commit "The team's app"
git init --quiet --bare "$TMP/team.git"
git -C "$TEAM" remote add origin "$TMP/team.git"
git -C "$TEAM" push --quiet origin main
cp "$SCRIPTS/dev" "$TEAM/Scripts/"
jq --arg log "$TMP/generate.log" '.install = {private: true, hooks: "hooks", skipSkills: ["opening-pr"]}
  | .worktree = {generate: "echo \"generated in $(pwd -P)\" >> \"\($log)\""} | .sync = ["Scripts/Tool/Package.swift"]' \
  "$SCRIPTS/tests/config.json" > "$TEAM/.dev/config.json"
cp "$TEAM/.dev/config.json" "$TMP/team-config.json"
echo "DEV_FLOW_VAULT=$TMP/vaults/summit" > "$TEAM/.dev/.env"
echo "# The team's own" > "$TEAM/.agents/skills/opening-pr/SKILL.md"
# The thin package pins dev-flow-work by exact version
PINNED="$(git -C "$FW" rev-parse HEAD)"
cat > "$TEAM/Scripts/Tool/Package.swift" <<MANIFEST
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Tool",
  dependencies: [.package(url: "https://github.com/example/dev-flow-work.git", exact: "1.3.0")],
  targets: []
)
MANIFEST
# The swift stand-in for the team: the checkout and the pin, and a log of each resolve
mkdir -p "$TMP/team-bin"
cat > "$TMP/team-bin/swift" <<EOF
#!/bin/bash
[ "\$1 \$2" = "package dump-package" ] && exec "$REAL_SWIFT" "\$@"
[ "\$1 \$2" = "package resolve" ] || exit 1
echo "resolve" >> "$TMP/resolves.log"
mkdir -p "\$4/.build/checkouts"
rm -rf "\$4/.build/checkouts/dev-flow-work"
cp -R "$FW" "\$4/.build/checkouts/dev-flow-work"
printf '{"pins": [{"identity": "dev-flow-work", "location": "%s", "state": {"revision": "%s", "version": "1.3.0"}}], "version": 3}\n' \\
  "$FW" "$PINNED" > "\$4/Package.resolved"
EOF
chmod +x "$TMP/team-bin/swift"
# team <command>...: the layer's bootstrap on the stand-in framework as a path override, and team_pinned on its pin
team() {
  (cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/dev "$@" 2>&1)
}
team_pinned() {
  (cd "$TEAM" && PATH="$TMP/team-bin:$PATH" ./Scripts/dev "$@" 2>&1)
}
# unwritten: nothing of an install is there
unwritten() {
  [ ! -e "$TEAM/.dev/framework" ] && [ ! -e "$TEAM/AGENTS.local.md" ] && [ ! -e "$TEAM/Scripts/flow.sh" ] \
    && ! grep -q "^/" "$TEAM/.git/info/exclude" 2> /dev/null
}

# A tracked file where the layer writes anything but a shim is refused before anything is written
git -C "$TEAM" add -f Scripts/dev
team_commit "Track the bootstrap"
output="$(team install)"
status=$?
expect "A private layer refuses a tracked bootstrap, with nothing written" '[ "$status" -eq 1 ] && unwritten \
  && grep -qF "git tracks Scripts/dev, and the private layer never writes or removes a tracked file" <<< "$output"'
git -C "$TEAM" rm --quiet --cached Scripts/dev
team_commit "Untrack it"
printf '#!/bin/bash\n' > "$TEAM/Scripts/task.sh"
git -C "$TEAM" add Scripts/task.sh
team_commit "A task script of the team's"
output="$(team install)"
status=$?
expect "and a tracked task.sh, which the agents' hook reads a start by, unlike a tracked build.sh" '[ "$status" -eq 1 ] \
  && unwritten && grep -qF "git tracks Scripts/task.sh, and" <<< "$output" && ! grep -q "build.sh" <<< "$output"'
git -C "$TEAM" rm --quiet Scripts/task.sh
team_commit "Drop it"
echo '{"pins": [], "version": 3}' > "$TEAM/Scripts/Tool/Package.resolved"
git -C "$TEAM" add -f Scripts/Tool/Package.resolved
team_commit "Track the lockfile"
output="$(team_pinned install)"
status=$?
expect "and a tracked, outdated Package.resolved, before any resolve" '[ "$status" -eq 1 ] && unwritten \
  && grep -qF "git tracks files under Scripts/Tool" <<< "$output" && [ ! -e "$TMP/resolves.log" ] \
  && [ "$(cat "$TEAM/Scripts/Tool/Package.resolved")" = "{\"pins\": [], \"version\": 3}" ]'
git -C "$TEAM" rm --quiet -f Scripts/Tool/Package.resolved
team_commit "Untrack it"
# A pin that isn't an exact version stops install before its resolve, with none of the project's files written. The
# bootstrap's own build comes before any command, and isn't this suite's: it runs the tool past it
not_exact="Scripts/Tool/Package.swift pins dev-flow-work by a commit, not an exact version: pin a version, as exact: \"<version>\", then run ./Scripts/dev install"
sed -i '' "s/exact: \"1.3.0\"/revision: \"$PINNED\"/" "$TEAM/Scripts/Tool/Package.swift"
output="$(team_pinned install)"
status=$?
expect "A pin by commit stops install before any resolve, with nothing of the project's written" '[ "$status" -eq 1 ] \
  && unwritten && grep -qF "$not_exact" <<< "$output" && [ ! -e "$TMP/resolves.log" ] \
  && [ ! -e "$TEAM/Scripts/Tool/Package.resolved" ]'
sed -i '' "s/revision: \"$PINNED\"/exact: \"1.3.0\"/" "$TEAM/Scripts/Tool/Package.swift"
# A thin package that names the package dev-flow resolves into a checkout of that name, which isn't the framework's
mkdir -p "$TMP/other-bin"
sed -e 's#checkouts/dev-flow-work#checkouts/dev-flow#g' -e 's#"identity": "dev-flow-work"#"identity": "dev-flow"#' \
  "$TMP/team-bin/swift" > "$TMP/other-bin/swift"
chmod +x "$TMP/other-bin/swift"
sed -i '' 's#example/dev-flow-work.git#example/dev-flow.git#' "$TEAM/Scripts/Tool/Package.swift"
output="$(cd "$TEAM" && PATH="$TMP/other-bin:$PATH" ./Scripts/dev install 2>&1)"
status=$?
expect "A thin package that names the package dev-flow isn't the framework's pin, so install stops where none resolved" \
  '[ "$status" -eq 1 ] && unwritten \
  && grep -qF "The pinned framework didn'"'"'t resolve into Scripts/Tool/.build/checkouts/dev-flow-work" <<< "$output"'
sed -i '' 's#example/dev-flow.git#example/dev-flow-work.git#' "$TEAM/Scripts/Tool/Package.swift"
rm -rf "$TEAM/Scripts/Tool/.build" "$TEAM/Scripts/Tool/Package.resolved" "$TMP/resolves.log"
# A tracked link among a destination's folders: .codex links to the team's config/codex, so the flow's block would
# land in the team's tracked config.toml, which git lists under that name alone
mkdir -p "$TEAM/config/codex"
echo "# The team's Codex config" > "$TEAM/config/codex/config.toml"
ln -s config/codex "$TEAM/.codex"
git -C "$TEAM" add config .codex
team_commit "The team's Codex config"
output="$(team install)"
status=$?
expect "and a tracked file a destination reaches through a link among its folders" '[ "$status" -eq 1 ] && unwritten \
  && grep -qF "config/codex/config.toml" <<< "$output" && grep -qF "never writes or removes a tracked file" <<< "$output" \
  && [ "$(cat "$TEAM/config/codex/config.toml")" = "# The team'"'"'s Codex config" ]'
git -C "$TEAM" rm --quiet -r config .codex
team_commit "Drop it"
# A rule of the team's .gitignore that brings the shims back outranks .git/info/exclude: install stops before it
# writes any of the layer's files, naming the rule, and a second run adds no line twice
cp "$TEAM/.gitignore" "$TMP/team-gitignore"
echo '!Scripts/*.sh' >> "$TEAM/.gitignore"
git -C "$TEAM" add .gitignore
team_commit "Never ignore a script"
output="$(team install)"
status=$?
expect "A path the team's ignore rules keep visible stops install before it writes the layer, naming the rule" \
  '[ "$status" -eq 1 ] && [ ! -e "$TEAM/.dev/framework" ] && [ ! -e "$TEAM/AGENTS.local.md" ] && [ ! -e "$TEAM/Scripts/flow.sh" ] \
  && grep -qF "Scripts/task.sh" <<< "$output" && grep -qF "would still show in git status" <<< "$output" \
  && grep -qF ".gitignore:4:!Scripts/*.sh" <<< "$output"'
output="$(team install)"
status=$?
expect "and a second run adds no line to .git/info/exclude twice" \
  '[ "$status" -eq 1 ] && [ "$(grep -cxF "/Scripts/task.sh" "$TEAM/.git/info/exclude")" = 1 ]'
cp "$TMP/team-gitignore" "$TEAM/.gitignore"
git -C "$TEAM" add .gitignore
team_commit "Ignore as before"

# Install: the team's tracked files stay as they are, the rules go in AGENTS.local.md, and git status stays clean
output="$(team install)"
status=$?
expect "install on a private layer changes no tracked file and leaves git status clean" '[ "$status" -eq 0 ] \
  && [ -z "$(git -C "$TEAM" status --porcelain)" ] && [ "$("$TEAM/Scripts/build.sh")" = "The team builds" ] \
  && [ "$(cat "$TEAM/.github/PULL_REQUEST_TEMPLATE.md")" = "## Description" ] && [ -x "$TEAM/Scripts/task.sh" ]'
expect "The flow's rules go in AGENTS.local.md, and name every command by the bootstrap, a left shim's as a written one's" \
  '[ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$TEAM/AGENTS.local.md")" = 1 ] && ! grep -q "dev-flow" "$TEAM/AGENTS.md" \
  && grep -q "^\./Scripts/dev build " "$TEAM/AGENTS.local.md" && grep -q "^\./Scripts/dev task " "$TEAM/AGENTS.local.md" \
  && [ -z "$(shimmed "$TEAM/AGENTS.local.md")" ] \
  && grep -qF -- "-- PR_SIZE_OVERRIDE=\"<their words>\" ./Scripts/dev pr-size --up-to <count>\` in the worktree." "$TEAM/AGENTS.local.md" \
  && ! grep -qF "./Scripts/pr-size.sh" "$TEAM/AGENTS.local.md"'
excluded() {
  for path in "$@"; do
    grep -qxF "$path" "$TEAM/.git/info/exclude" || return 1
  done
}
expect ".git/info/exclude lists what install wrote that the team's .gitignore doesn't cover" \
  'excluded /.dev /.worktrees /Scripts/Tool /Scripts/dev /Scripts/task.sh /Scripts/hooks/pre-commit \
    /Scripts/hooks/post-merge /Docs/development-process.md /.codex/config.toml /.mcp.json \
  && ! grep -qE "AGENTS|\.claude|\.agents|build\.sh|generate\.sh|\.github" "$TEAM/.git/info/exclude"'
expect "A skipped skill isn't linked, and the project's own folder of its name isn't refused" \
  '[ "$(cat "$TEAM/.agents/skills/opening-pr/SKILL.md")" = "# The team'"'"'s own" ] && [ ! -L "$TEAM/.agents/skills/opening-pr" ] \
  && [ ! -e "$TEAM/.claude/skills/opening-pr" ] && [ -L "$TEAM/.agents/skills/bump-version" ]'
output="$(team install)"
status=$?
expect "A second install there changes nothing" '[ "$status" -eq 0 ] && grep -q "nothing to change" <<< "$output"'
output="$(team doctor)"
status=$?
expect "doctor reports no problem on a private layer" '[ "$status" -eq 0 ]'
# The team's repository merges as the team decides: doctor checks none of its GitHub settings
printf '{"full_name": "team/app", "html_url": "https://github.com/team/app", "allow_merge_commit": true, "allow_rebase_merge": true, "allow_squash_merge": true, "squash_merge_commit_title": "COMMIT_OR_PR_TITLE", "squash_merge_commit_message": "COMMIT_MESSAGES", "delete_branch_on_merge": false}\n' \
  > "$TMP/cli/gh.api"
output="$(team doctor)"
status=$?
rm "$TMP/cli/gh.api"
expect "and checks none of the team repository's GitHub settings, which are the team's" \
  '[ "$status" -eq 0 ] && ! grep -q "GitHub allows" <<< "$output"'
grep -vxF "/Scripts/dev" "$TEAM/.git/info/exclude" > "$TMP/exclude" && cp "$TMP/exclude" "$TEAM/.git/info/exclude"
output="$(team doctor)"
status=$?
expect "doctor names a path of the layer that git no longer ignores" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/dev isn'"'"'t ignored, so the private layer would show in git status" <<< "$output"'
output="$(team install)"
status=$?
expect "and install ignores it again" '[ "$status" -eq 0 ] && [ -z "$(git -C "$TEAM" status --porcelain)" ] \
  && grep -qF ".git/info/exclude (1 of the private layer'"'"'s paths)" <<< "$output"'

# The team's hooks run after dev-flow-work's, by real checkouts, commits and merges
: > "$TMP/team-hooks.log"
team_git checkout --quiet -b feat/layer
echo "# Team" > "$TEAM/README.md"
team_git add README.md
output="$(team_git commit -m "Add the readme")"
status=$?
expect "The team's post-checkout and pre-commit run, after dev-flow-work's pre-commit lets a branch's commit through" \
  '[ "$status" -eq 0 ] && [ "$(cat "$TMP/team-hooks.log")" = "$(printf "post-checkout\npre-commit")" ]'
touch "$TMP/fail-pre-commit"
echo "More" >> "$TEAM/README.md"
output="$(team_git commit -a -m "More")"
status=$?
expect "A team hook that fails refuses the commit" '[ "$status" -ne 0 ] && [ -n "$(git -C "$TEAM" status --porcelain)" ]'
rm "$TMP/fail-pre-commit"
team_git commit --quiet -a -m "More"
team_git checkout --quiet -b feat/other HEAD~1
echo "Notes" > "$TEAM/NOTES.md"
team_git add NOTES.md
team_git commit --quiet -m "Add the notes"
team_git checkout --quiet feat/layer
: > "$TMP/team-hooks.log"
output="$(team_git merge --no-ff -m "Merge the notes" feat/other)"
status=$?
expect "The team's post-merge runs after a merge" \
  '[ "$status" -eq 0 ] && grep -qx "post-merge" "$TMP/team-hooks.log"'
team_git checkout --quiet main
: > "$TMP/team-hooks.log"
echo "Notes" > "$TEAM/NOTES.md"
team_git add NOTES.md
MAIN_HEAD="$(git -C "$TEAM" rev-parse main)"
output="$(team_git commit -m "On main")"
status=$?
expect "dev-flow-work's pre-commit refuses a commit on main, and the team's hook never runs" \
  '[ "$status" -ne 0 ] && [ ! -s "$TMP/team-hooks.log" ] && [ "$(git -C "$TEAM" rev-parse main)" = "$MAIN_HEAD" ]'
team_git reset --quiet
rm "$TEAM/NOTES.md"

# A core.hooksPath of the folder install.hooks names, as a team's own setup leaves it: install takes it over, since its
# chain hooks go on running the folder's, and finds the chain hooks an earlier install wrote its own
git -C "$TEAM" config core.hooksPath hooks
output="$(team doctor)"
status=$?
expect "doctor names a core.hooksPath of the folder install.hooks names as one install fixes" '[ "$status" -eq 1 ] \
  && grep -qF "core.hooksPath isn'"'"'t Scripts/hooks" <<< "$output" && ! grep -qF "core.hooksPath is hooks" <<< "$output"'
output="$(team install)"
status=$?
expect "and install sets it to the chain hooks, which it finds its own" '[ "$status" -eq 0 ] \
  && grep -qF "core.hooksPath = Scripts/hooks" <<< "$output" && grep -q ": 1 changed" <<< "$output" \
  && [ "$(git -C "$TEAM" config core.hooksPath)" = "Scripts/hooks" ]'

# A chain hook the config no longer asks for goes: another folder without that hook, then no folder at all
mkdir "$TEAM/githooks"
cp "$TEAM/hooks/pre-commit" "$TEAM/githooks/"
jq '.install.hooks = "githooks"' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(team doctor)"
status=$?
expect "doctor names a chain hook the config no longer asks for" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/hooks/post-merge is a chain hook the config'"'"'s install.hooks no longer asks for" <<< "$output"'
output="$(team install)"
status=$?
expect "install removes it, and chains the new folder's hook" '[ "$status" -eq 0 ] \
  && grep -qF "Scripts/hooks/post-merge removed: install.hooks no longer chains it" <<< "$output" \
  && [ ! -e "$TEAM/Scripts/hooks/post-merge" ] && [ ! -e "$TEAM/Scripts/hooks/post-checkout" ] \
  && grep -qF "/githooks/pre-commit" "$TEAM/Scripts/hooks/pre-commit"'
jq 'del(.install.hooks)' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(team install)"
status=$?
expect "Without the option, the hooks are the framework's own again, and no chain hook is left" '[ "$status" -eq 0 ] \
  && cmp -s "$TEAM/Scripts/hooks/pre-commit" "$FW/Scripts/hooks/pre-commit" \
  && ! grep -rqF "dev-flow chains this hook" "$TEAM/Scripts/hooks"'
rm -rf "$TEAM/githooks"
cp "$TMP/team-config.json" "$TEAM/.dev/config.json"
team install > /dev/null

# A shim git tracks, as one a team committed before its layer went private: install removes a shim it no longer
# writes, but never the team's. One of a command the tool has stays, with its local edits, and one of a command the
# tool doesn't have, which install would remove, stops it before anything is written
git -C "$TEAM" add -f Scripts/lint.sh
team_commit "The team's lint shim"
echo "# The team's edit" >> "$TEAM/Scripts/lint.sh"
output="$(team install)"
status=$?
expect "A private layer leaves a tracked shim of a command the tool has, with its local edits" '[ "$status" -eq 0 ] \
  && [ "$(tail -n 1 "$TEAM/Scripts/lint.sh")" = "# The team'"'"'s edit" ] \
  && [ "$(git -C "$TEAM" status --porcelain)" = " M Scripts/lint.sh" ]'
printf '#!/bin/bash\nexec "$(dirname "$0")/dev" retired "$@"\n' > "$TEAM/Scripts/retired.sh"
chmod +x "$TEAM/Scripts/retired.sh"
git -C "$TEAM" add -f Scripts/retired.sh
team_commit "A shim of a command the tool no longer has"
output="$(team install)"
status=$?
expect "and refuses to remove a tracked shim of a command the tool lacks, naming it" '[ "$status" -eq 1 ] \
  && grep -qF "git tracks Scripts/retired.sh, and the private layer never writes or removes a tracked file" <<< "$output" \
  && [ -x "$TEAM/Scripts/retired.sh" ] && [ "$(git -C "$TEAM" status --porcelain)" = " M Scripts/lint.sh" ]'
output="$(team doctor)"
status=$?
expect "which doctor names as tracked, not as a shim install removes" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/retired.sh is tracked by git" <<< "$output"'
git -C "$TEAM" rm --quiet -f Scripts/lint.sh Scripts/retired.sh
team_commit "Drop the team's shims"
team install > /dev/null

# A dangling link to a tracked file the team deleted without staging: install writes a file through its link, to a
# target that isn't there too, so the layer refuses that target, and makes nothing
mkdir -p "$TEAM/config"
echo '{}' > "$TEAM/config/claude.json"
git -C "$TEAM" add -f config/claude.json
team_commit "The team's Claude settings"
rm "$TEAM/config/claude.json"
mv "$TEAM/.claude/settings.json" "$TMP/settings.kept"
ln -s ../config/claude.json "$TEAM/.claude/settings.json"
output="$(team install)"
status=$?
expect "A private layer refuses a tracked file behind a dangling link, and writes nothing through it" '[ "$status" -eq 1 ] \
  && grep -qF "config/claude.json" <<< "$(grep -F "the private layer never writes or removes a tracked file" <<< "$output")" \
  && [ ! -e "$TEAM/config/claude.json" ] && [ "$(git -C "$TEAM" status --porcelain)" = " D config/claude.json" ]'
rm "$TEAM/.claude/settings.json"
mv "$TMP/settings.kept" "$TEAM/.claude/settings.json"
git -C "$TEAM" rm --quiet --cached config/claude.json
team_commit "Drop the team's Claude settings"
rmdir "$TEAM/config" 2> /dev/null
team install > /dev/null

# wt.sh new there: the worktree has no config, bootstrap or shim of its own, since git tracks none of them. It syncs
# from the main checkout's config, the config included, installs by the bootstrap, and runs the project's generate
# command, not the team's generate.sh --auto, which refuses the option
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/race 2>&1)"
status=$?
RACE="$TEAM/.worktrees/race"
expect "wt.sh new sets a private layer's worktree up from the main checkout's config, with its generate command" \
  '[ "$status" -eq 0 ] && cmp -s "$TEAM/.dev/config.json" "$RACE/.dev/config.json" && [ -f "$RACE/Scripts/Tool/Package.swift" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$RACE/AGENTS.local.md")" = 1 ] && [ -x "$RACE/Scripts/flow.sh" ] \
  && [ "$("$RACE/Scripts/build.sh")" = "The team builds" ] && [ -z "$(git -C "$RACE" status --porcelain)" ] \
  && [ "$(cat "$TMP/generate.log")" = "generated in $RACE" ]'
# The main checkout's config decides the layer. A worktree that lost its copy is refused, as any checkout with no
# config is, with nothing written, and one whose copy leaves the option out still installs as private
rm "$RACE/.dev/config.json" "$RACE/AGENTS.local.md"
output="$(cd "$RACE" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "A worktree with no config of its own is refused, with nothing written" '[ "$status" -eq 1 ] \
  && grep -qF "No .dev/config.json here" <<< "$output" && [ ! -e "$RACE/AGENTS.local.md" ] \
  && [ -z "$(git -C "$RACE" status --porcelain)" ]'
jq 'del(.install.private)' "$TEAM/.dev/config.json" > "$RACE/.dev/config.json"
output="$(cd "$RACE" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "and one whose own config leaves the option out still installs as private" '[ "$status" -eq 0 ] \
  && [ "$("$RACE/Scripts/build.sh")" = "The team builds" ] && [ -z "$(git -C "$RACE" status --porcelain)" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$RACE/AGENTS.local.md")" = 1 ]'
jq '.worktree.generate = "exit 3"' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/pace 2>&1)"
status=$?
expect "A generate command that fails leaves the worktree, naming the command, run in the worktree" '[ "$status" -eq 1 ] \
  && [ -d "$TEAM/.worktrees/pace" ] \
  && grep -qF "its generate failed. Once fixed, run: (cd $TEAM/.worktrees/pace && bash -c '"'"'exit 3'"'"')" <<< "$output"'
# A sync that fails leaves the worktree, naming what's left to run, which restores what the sync would have, the
# config included, whether it copied nothing or all but the config, as a stand-in rsync does before it fails
cp "$TMP/team-config.json" "$TEAM/.dev/config.json"
REAL_RSYNC="$(command -v rsync)"
mkdir -p "$TMP/failing"
cat > "$TMP/failing/rsync" <<'SCRIPT'
#!/bin/bash
if [ -n "$PARTIAL" ]; then
  kept=()
  for argument in "$@"; do
    [ "$argument" = .dev/config.json ] || kept+=("$argument")
  done
  "$REAL_RSYNC" "${kept[@]}"
fi
exit 23
SCRIPT
chmod +x "$TMP/failing/rsync"
failing() {
  env PATH="$TMP/failing:$PATH" REAL_RSYNC="$REAL_RSYNC" PARTIAL="${PARTIAL:-}" DEV_FLOW_PATH="$FW" "$@" 2>&1
}
for slug in miles split; do
  PARTIAL="$([ "$slug" = miles ] || echo 1)"
  output="$(cd "$TEAM" && failing ./Scripts/wt.sh new "feat/$slug")"
  status=$?
  again="$(grep -o "Once fixed, run: .*" <<< "$output" | sed 's/^Once fixed, run: //')"
  expect "A sync that fails in a private layer's worktree ($slug) leaves it with no config, naming the sync again by the main checkout's bootstrap" \
    '[ "$status" -eq 1 ] && [ ! -e "$TEAM/.worktrees/$slug/.dev/config.json" ] \
    && [[ "$again" == "$TEAM/Scripts/dev sync-worktrees $TEAM/.worktrees/$slug && "* ]]'
  output="$(cd "$TMP" && DEV_FLOW_PATH="$FW" bash -c "$again" 2>&1)"
  status=$?
  expect "and what it names, run from elsewhere, restores the config and the setup ($slug)" '[ "$status" -eq 0 ] \
    && cmp -s "$TEAM/.dev/config.json" "$TEAM/.worktrees/$slug/.dev/config.json" \
    && [ -x "$TEAM/.worktrees/$slug/Scripts/flow.sh" ] && [ -z "$(git -C "$TEAM/.worktrees/$slug" status --porcelain)" ] \
    && grep -qx "generated in $TEAM/.worktrees/$slug" "$TMP/generate.log"'
done
# A private layer's worktree wt.sh new didn't make has none of the layer: the sync from the main checkout, by its shim,
# brings it the config and the bootstrap, besides what the config lists, and the bootstrap installs it there
git -C "$TEAM" worktree add --quiet -b feat/added "$TEAM/.worktrees/added" origin/main
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/sync-worktrees.sh added 2>&1)"
status=$?
expect "The sync from the main checkout brings a private layer's worktree it didn't make its config and bootstrap" \
  '[ "$status" -eq 0 ] && cmp -s "$TEAM/.dev/config.json" "$TEAM/.worktrees/added/.dev/config.json" \
  && cmp -s "$TEAM/Scripts/dev" "$TEAM/.worktrees/added/Scripts/dev" && [ -f "$TEAM/.worktrees/added/Scripts/Tool/Package.swift" ]'
output="$(cd "$TEAM/.worktrees/added" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "and its bootstrap installs it there, out of git status" '[ "$status" -eq 0 ] \
  && [ -x "$TEAM/.worktrees/added/Scripts/flow.sh" ] && [ -z "$(git -C "$TEAM/.worktrees/added" status --porcelain)" ]'
jq '.project.name = "Edited"' "$TEAM/.dev/config.json" > "$TEAM/.worktrees/added/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/sync-worktrees.sh added 2>&1)"
status=$?
expect "A worktree's own config, once it has one, stays as it is" \
  '[ "$status" -eq 0 ] && [ "$(jq -r .project.name "$TEAM/.worktrees/added/.dev/config.json")" = "Edited" ]'
git -C "$TEAM" worktree remove --force "$TEAM/.worktrees/added"
# A compound generate runs whole in the worktree, and only once the steps before it pass
jq --arg log "$TMP/fallback.log" '.worktree.generate = "false || echo \"fallback in $(pwd -P)\" >> \"\($log)\""' \
  "$TMP/team-config.json" > "$TEAM/.dev/config.json"
PARTIAL=""
output="$(cd "$TEAM" && failing ./Scripts/wt.sh new feat/tempo)"
again="$(grep -o "Once fixed, run: .*" <<< "$output" | sed 's/^Once fixed, run: //')"
output="$(cd "$TMP" && failing bash -c "$again")"
status=$?
expect "What a failed sync names runs nothing past a step that fails again, a compound generate included" \
  '[ "$status" -ne 0 ] && [ -n "$again" ] && [ ! -e "$TMP/fallback.log" ]'
output="$(cd "$TMP" && DEV_FLOW_PATH="$FW" bash -c "$again" 2>&1)"
status=$?
expect "and once each step passes, the compound generate runs whole in the worktree" '[ "$status" -eq 0 ] \
  && [ "$(cat "$TMP/fallback.log")" = "fallback in $TEAM/.worktrees/tempo" ]'
jq '.sync = []' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/laps 2>&1)"
status=$?
expect "A worktree the sync gave no thin package is left, naming the fix, with nothing installed" '[ "$status" -eq 1 ] \
  && [ -d "$TEAM/.worktrees/laps" ] && [ ! -e "$TEAM/.worktrees/laps/Scripts/flow.sh" ] \
  && grep -qF "it has no Scripts/Tool/Package.swift, the private layer'"'"'s thin package" <<< "$output"'
cp "$TMP/team-config.json" "$TEAM/.dev/config.json"

# A layer whose team tracks no generate.sh, with no worktree.generate, and whose sync brings the main checkout's shim:
# wt.sh new reads its steps once the sync has run, so it generates, and a sync that fails names the generate too
LAYER="$TMP/layer"
git clone --quiet "$TMP/team.git" "$LAYER"
git init --quiet --bare "$TMP/layer.git"
git -C "$LAYER" remote set-url origin "$TMP/layer.git"
git -C "$LAYER" rm --quiet --cached Scripts/generate.sh
git -C "$LAYER" -c user.name=Test -c user.email=test@example.com commit --quiet --no-verify -m "Untrack generate.sh"
git -C "$LAYER" push --quiet origin main
rm "$LAYER/Scripts/generate.sh"
mkdir -p "$LAYER/.dev" "$LAYER/Scripts/Tool"
jq '.sync += ["Scripts/generate.sh"] | del(.worktree)' "$TMP/team-config.json" > "$LAYER/.dev/config.json"
cp "$TEAM/.dev/.env" "$LAYER/.dev/"
cp "$TEAM/Scripts/dev" "$LAYER/Scripts/"
cp "$TEAM/Scripts/Tool/Package.swift" "$LAYER/Scripts/Tool/"
output="$(cd "$LAYER" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "A layer whose team tracks no generate.sh installs its shim" '[ "$status" -eq 0 ] \
  && [ -x "$LAYER/Scripts/generate.sh" ] && [ -z "$(git -C "$LAYER" status --porcelain)" ]'
output="$(cd "$LAYER" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/relay 2>&1)"
status=$?
expect "wt.sh new there generates, by the shim the sync brought" '[ "$status" -eq 0 ] \
  && [ -x "$LAYER/.worktrees/relay/Scripts/generate.sh" ] && grep -qF "no workspace to generate" <<< "$output"'
PARTIAL=""
output="$(cd "$LAYER" && failing ./Scripts/wt.sh new feat/sprint)"
again="$(grep -o "Once fixed, run: .*" <<< "$output" | sed 's/^Once fixed, run: //')"
expect "A sync that fails there names the generate, by the shim the sync brings" \
  '[[ "$again" == *" && $LAYER/.worktrees/sprint/Scripts/dev generate --auto" ]]'
output="$(cd "$TMP" && DEV_FLOW_PATH="$FW" bash -c "$again" 2>&1)"
status=$?
expect "and what it names, run, generates there" '[ "$status" -eq 0 ] && grep -qF "no workspace to generate" <<< "$output"'

# Pinned as dev-flow-work, by exact version: install resolves into the checkout of that name, and doctor reads the pin
output="$(team_pinned install)"
status=$?
expect "A project pinning dev-flow-work by exact version installs from its checkout" '[ "$status" -eq 0 ] \
  && [ "$(readlink "$TEAM/.dev/framework")" = "$TEAM/Scripts/Tool/.build/checkouts/dev-flow-work" ] \
  && [ "$(cat "$TMP/resolves.log")" = "resolve" ] && [ -z "$(git -C "$TEAM" status --porcelain)" ]'
output="$(team_pinned doctor)"
status=$?
expect "and passes doctor, which reads the pin under that name" \
  '[ "$status" -eq 0 ] && ! grep -q "override" <<< "$output" && grep -q "dev-flow-work 1.2.0" <<< "$output"'
# A pin moved to a commit once the project is installed: doctor names it, with or without the last resolve's record
sed -i '' "s/exact: \"1.3.0\"/revision: \"$PINNED\"/" "$TEAM/Scripts/Tool/Package.swift"
output="$(team_pinned doctor)"
status=$?
expect "doctor names a pin by commit in an installed project" '[ "$status" -eq 1 ] && grep -qF "$not_exact" <<< "$output"'
mv "$TEAM/Scripts/Tool/Package.resolved" "$TMP/resolved.kept"
output="$(team_pinned doctor)"
status=$?
expect "and with no Package.resolved, whose removal rebuilds nothing" '[ "$status" -eq 1 ] && grep -qF "$not_exact" <<< "$output"'
mv "$TMP/resolved.kept" "$TEAM/Scripts/Tool/Package.resolved"
output="$(team_pinned install)"
status=$?
expect "and install refuses it there too, resolving nothing more" '[ "$status" -eq 1 ] && grep -qF "$not_exact" <<< "$output" \
  && [ "$(cat "$TMP/resolves.log")" = "resolve" ]'
sed -i '' "s/revision: \"$PINNED\"/exact: \"1.3.0\"/" "$TEAM/Scripts/Tool/Package.swift"
output="$(team_pinned doctor)"
status=$?
expect "The exact pin back, doctor passes again" '[ "$status" -eq 0 ]'

echo
if [ "$failures" -eq 0 ]; then
  echo "All install tests passed"
else
  echo "$failures install test(s) failed"
  exit 1
fi
