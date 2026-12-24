#!/bin/bash
# Regression tests for install.sh, doctor.sh and config.sh: a project set up from an empty folder, run again
# with nothing to change, checked behind its version, on a path override, with a dangling link and links to
# skills no configured set holds, and its config read by key, and the framework's own checkout set up as this
# repository commits it
#
# Usage: ./Scripts/tests/test-install.sh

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
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# A home of the suite's own, whose dev-flow-work settings name dev-flow-work's vault, a folder that exists, as a computer set up
# for the flow has them, so no case reads the computer's own
export HOME="$TMP/home"
mkdir -p "$HOME/.config/dev-flow" "$TMP/vaults/dev-flow-work"
echo "DEV_FLOW_FRAMEWORK_VAULT=$TMP/vaults/dev-flow-work" > "$HOME/.config/dev-flow/settings"

# A stand-in framework at version 1.2.0, with the files install reads: a git repository that is its own origin,
# with a later tag than its changelog names
FW="$TMP/dev-flow-work"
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
# and xcrun, whose mcp-server status doctor and install read for the apple set's .mcp.json, failing as one without
# it does, so no case reaches the Mac's own Xcode
printf '#!/bin/bash\necho "xcrun: error: unable to find utility \\"mcp-server\\", not a developer tool or in PATH" >&2\nexit 72\n' \
  > "$TMP/cli/xcrun"
chmod +x "$TMP/cli/xcrun"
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
# command and Monitor command, on the main checkout's tool, and turns Claude's auto memory off
GUARD='"$(git -C "$CLAUDE_PROJECT_DIR" rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev" pre-tool-use'
cat > "$TMP/guarded.jq" <<'JQ'
.permissions.deny == ["Edit(.env)"]
  and .autoMemoryEnabled == false
  and (.hooks.PreToolUse | length) == 2
  and .hooks.PreToolUse[0].matcher == "Edit"
  and .hooks.PreToolUse[1] == {matcher: "Bash|Monitor|Edit|Write|NotebookEdit", hooks: [{type: "command", command: $guard, timeout: 600}]}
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
mkdir -p "$TMP/swiftpm"
cat > "$TMP/bin/swift" <<EOF
#!/bin/bash
# With no manifest cache and a temp folder of the suite's, so the Mac's own SwiftPM cache is neither read nor written
[ "\$1 \$2" = "package dump-package" ] && TMPDIR="$TMP/swiftpm" exec "$REAL_SWIFT" package --manifest-cache none "\${@:2}"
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
expect "and tells the developer how to switch the flow" \
  'grep -qF "sending one of these alone, as the whole message: devflow on, devflow off or devflow status" <<< "$output"'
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
expect "Codex's config runs the guardrails before each shell command, and is given each patch, on the main checkout's tool" \
  'grep -qF "command = '"'"'\"\$(git rev-parse --path-format=absolute --git-common-dir)/../Scripts/dev\" pre-tool-use'"'"'" "$PROJECT/.codex/config.toml" \
  && grep -qxF '"'"'matcher = "^(Bash|apply_patch)$"'"'"' "$PROJECT/.codex/config.toml"'
expect "Claude's settings run them too, before each shell command and Monitor command, after the project's own settings and hooks, with auto memory off" \
  'grep -q ".claude/settings.json (the agents'"'"' guardrails, and Claude'"'"'s auto memory off)" <<< "$output" && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
expect "AGENTS.md keeps the project's lines and gets the version's block with the commands table" \
  '[ "$(head -3 "$PROJECT/AGENTS.md")" = "$(printf "# App\n\nKeep this line, the project'"'"'s own.")" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$PROJECT/AGENTS.md")" = 1 ] \
  && [ "$(grep -c "^<!-- /dev-flow -->$" "$PROJECT/AGENTS.md")" = 1 ] \
  && grep -q "^./Scripts/publish.sh *# Open or update the PR" "$PROJECT/AGENTS.md" \
  && grep -q "^## Development Process$" "$PROJECT/AGENTS.md"'
expect "The block has the Apple rules, since the project's skills list apple, and the project's own checks" \
  'grep -q "behind a development flag, a case of the enum its" "$PROJECT/AGENTS.md" \
  && grep -qF "results S8 reads: check (\`./Scripts/check.sh\`), build (\`./Scripts/build.sh\`), test (\`./Scripts/test.sh\`)." "$PROJECT/AGENTS.md" \
  && ! grep -q "{{" "$PROJECT/AGENTS.md"'
expect "Each row of the block's commands table has a space before its #, the longest names' included" \
  '[ "$(grep -c "^\./Scripts/[a-z-]*\.sh  *# " "$PROJECT/AGENTS.md")" -gt 20 ] && ! grep -qE "^\./Scripts/[^ ]+#" "$PROJECT/AGENTS.md"'
expect "The runtime state, a peer's reviews, the framework link and the clone's vault file are ignored" \
  '[ "$(cat "$PROJECT/.dev/.gitignore")" = "$(printf "tasks/\nreview/\npeer-reviews/\nswitch\nframework\n.env")" ] \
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
  && grep -qF "estimated at 150–250 added lines" "$PROJECT/AGENTS.md" && grep -qF "to 400, the hard limit. Over 250" "$PROJECT/AGENTS.md" \
  && ! grep -q "{{" "$PROJECT/AGENTS.md"'
expect "Without the PR options, the block says publish.sh marks a PR ready, and a rule goes in the repository, and it names the reviewing flow's commands" \
  'grep -qF "\`publish.sh\` marks it ready with the next candidate, as it does every PR it updates." "$PROJECT/AGENTS.md" \
  && grep -qF "Make the PR'"'"'s worktree with \`./Scripts/peer-review.sh start <PR>\`" "$PROJECT/AGENTS.md" \
  && grep -qF "as one review: \`./Scripts/peer-review.sh post <PR> --comments <file>\`." "$PROJECT/AGENTS.md" \
  && grep -qF "Put a rule the developer gives in the repository (AGENTS.md, a skill or a script), or in dev-flow-work" "$PROJECT/AGENTS.md"'
git -C "$PROJECT" checkout --quiet .
# The block follows the option its rules depend on, who marks a returned PR ready. A peer's review is posted the same
# way with pr.noTrace, by the command the hook lets through
jq '.pr = {draft: true, noTrace: true}' "$PROJECT/.dev/config.json" > "$TMP/config.json" \
  && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev install)"
status=$?
expect "With pr.draft and pr.noTrace, the block says only the developer marks a PR ready, and a peer's review is posted the same way" \
  '[ "$status" -eq 0 ] && grep -qF "Only the developer marks it ready: with the config'"'"'s \`pr.draft\`, \`publish.sh\` opens a PR as a draft and marks none ready." "$PROJECT/AGENTS.md" \
  && grep -qF "as one review: \`./Scripts/peer-review.sh post <PR> --comments <file>\`." "$PROJECT/AGENTS.md" \
  && ! grep -qF "marks it ready with the next candidate" "$PROJECT/AGENTS.md" \
  && ! grep -q "{{" "$PROJECT/AGENTS.md"'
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
# A repository whose git folder is apart from its checkout, as git init --separate-git-dir leaves it: the hooks run the
# tool from the folder that holds the git folder, where there is none, so install and doctor refuse it too. That
# folder being another repository's checkout changes nothing: it isn't this repository's
APART="$TMP/apart"
git init --quiet -b main "$TMP/apart-git"
git init --quiet -b main --separate-git-dir "$TMP/apart-git/repo.git" "$APART"
mkdir -p "$APART/Scripts" "$APART/.dev"
cp "$SCRIPTS/dev" "$APART/Scripts/"
cp "$SCRIPTS/tests/config.json" "$APART/.dev/config.json"
output="$(cd "$APART" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "install refuses a repository whose git folder is apart from its checkout, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "git folder is apart from its checkout, as git init --separate-git-dir or a submodule leaves it" <<< "$output" \
  && grep -qF "the hooks run the tool from the folder that holds it, $TMP/apart-git, where" <<< "$output" \
  && [ ! -e "$APART/Scripts/flow.sh" ] && [ -z "$(git -C "$APART" config core.hooksPath)" ]'
output="$(cd "$APART" && DEV_FLOW_PATH="$FW" ./Scripts/dev doctor 2>&1)"
status=$?
expect "and so does doctor" '[ "$status" -eq 1 ] && grep -qF "git folder is apart from its checkout" <<< "$output"'
# A .git that is a symlink to a git folder kept elsewhere: the folder the refusal names is that git folder's own
# parent, where the hooks look for the tool, not the checkout
SYM="$TMP/sym"
git init --quiet -b main "$SYM"
mkdir -p "$TMP/sym-home" "$SYM/Scripts" "$SYM/.dev"
mv "$SYM/.git" "$TMP/sym-home/.git" && ln -s "$TMP/sym-home/.git" "$SYM/.git"
cp "$SCRIPTS/dev" "$SYM/Scripts/"
cp "$SCRIPTS/tests/config.json" "$SYM/.dev/config.json"
output="$(cd "$SYM" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "install names the folder a symlinked git folder is in, where the hooks look for the tool" '[ "$status" -eq 1 ] \
  && grep -qF "the hooks run the tool from the folder that holds it, $TMP/sym-home, where" <<< "$output"'
ln -s "$PROJECT" "$TMP/linked"
output="$(cd "$TMP/linked" && DEV_FLOW_PATH="$FW" ./Scripts/dev doctor 2>&1)"
status=$?
expect "doctor passes the project reached through a symlink" '[ "$status" -eq 0 ]'
# dev-flow-work's own vault is optional, so doctor only notes it when it's missing or isn't a folder here
cp "$HOME/.config/dev-flow/settings" "$TMP/settings.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-work" > "$HOME/.config/dev-flow/settings"
output="$(dev doctor)"
status=$?
expect "doctor notes a dev-flow-work vault that isn't a folder here, and passes" '[ "$status" -eq 0 ] \
  && grep -qF "The dev-flow-work vault folder $HOME/Notes/dev-flow-work doesn'"'"'t exist on this computer: check DEV_FLOW_FRAMEWORK_VAULT in $HOME/.config/dev-flow/settings" <<< "$output"'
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
git -C "$PROJECT" checkout --quiet .
# A project without the apple set: no .mcp.json, Codex's block with the hook alone, no Apple rules in AGENTS.md
jq '.project.skills = ["process"]' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
rm "$PROJECT/.mcp.json"
output="$(dev install)"
status=$?
expect "install gives a project without the apple set neither Xcode's MCP server nor the Apple rules" '[ "$status" -eq 0 ] \
  && [ ! -e "$PROJECT/.mcp.json" ] && grep -qF "pre-tool-use" "$PROJECT/.codex/config.toml" \
  && ! grep -q "mcpbridge" "$PROJECT/.codex/config.toml" && ! grep -q "behind a development flag" "$PROJECT/AGENTS.md"'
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
missing=".claude/settings.json doesn't run the main checkout's guardrails alone before each shell command, Monitor command and file edit (dev pre-tool-use): run ./Scripts/dev install"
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
# An earlier version's entry, under the file tools too, runs the hook before tools it doesn't read: doctor names it,
# and install narrows it to the guarded tools
jq '.hooks.PreToolUse[1].matcher = "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit"' "$PROJECT/.claude/settings.json" \
  > "$TMP/settings.json" && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "An earlier entry under the file tools too is named by doctor" '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install narrows it to the guarded tools" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null \
  && [ -z "$(git -C "$PROJECT" status --porcelain .claude/settings.json)" ]'
git -C "$PROJECT" checkout --quiet .claude/settings.json

# Claude's settings that aren't JSON, or whose hooks aren't the shape Claude reads: install stops before it writes
# anything, a missing shim included, and doctor names them
unreadable=".claude/settings.json isn't a JSON object with its hooks an object and their PreToolUse and UserPromptSubmit lists, so the agents' guardrails can't be added to it: fix it, then install again"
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

# A guard whose timeout is under 600 seconds: doctor names it, and install puts one of 600 in its place
jq '.hooks.PreToolUse[1].hooks[0].timeout = 30' "$PROJECT/.claude/settings.json" > "$TMP/settings.json" \
  && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "doctor names a guard whose timeout is under 600 seconds, which install fixes" \
  '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output" && grep -qF "1 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install puts the guard's entry in its place" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null'
git -C "$PROJECT" checkout --quiet .claude/settings.json
# The guard's entry beside another of its hooks, as a merge of two branches' settings leaves them, where every call
# would run it twice: doctor names it, and install leaves the one entry
jq --arg guard "$GUARD" '.hooks.PreToolUse += [{matcher: "Bash", hooks: [{type: "command", command: $guard}]}]' \
  "$PROJECT/.claude/settings.json" > "$TMP/settings.json" && mv "$TMP/settings.json" "$PROJECT/.claude/settings.json"
output="$(dev doctor)"
status=$?
expect "doctor names a guard entry that another entry beside it undoes, which install fixes" \
  '[ "$status" -eq 1 ] && grep -qF "$missing" <<< "$output" && grep -qF "1 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install leaves the main checkout's entry alone, so the hook runs once a call" '[ "$status" -eq 0 ] \
  && jq -e --arg guard "$GUARD" -f "$TMP/guarded.jq" "$PROJECT/.claude/settings.json" > /dev/null \
  && [ "$(jq "[.hooks.PreToolUse[].hooks[] | select(.command | endswith(\"pre-tool-use\"))] | length" "$PROJECT/.claude/settings.json")" = 1 ]'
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
# Local settings that turn Claude's auto memory on, over the project's: a problem install doesn't fix either
echo '{"autoMemoryEnabled": true}' > "$PROJECT/.claude/settings.local.json"
git -C "$PROJECT" checkout --quiet .
output="$(dev doctor)"
status=$?
expect "doctor names local settings that turn Claude's auto memory on, and no install for them" '[ "$status" -eq 1 ] \
  && grep -qF ".claude/settings.local.json sets autoMemoryEnabled, which turns Claude'"'"'s private memory on over the project'"'"'s settings: remove it" <<< "$output" \
  && grep -qE "1 problem\(s\)$" <<< "$output"'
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
# The flow's own folder, spelled another way, is no other folder: install takes it, and writes it as it sets it
for spelling in ./Scripts/hooks Scripts/hooks/ "$PROJECT/Scripts/hooks"; do
  git -C "$PROJECT" config core.hooksPath "$spelling"
  output="$(dev install)"
  status=$?
  expect "install takes core.hooksPath spelled ${spelling#"$TMP"/} as the flow's own folder" \
    '[ "$status" -eq 0 ] && [ "$(git -C "$PROJECT" config core.hooksPath)" = "Scripts/hooks" ]'
done
# One set for every repository on this computer, in git's global config, is worded as that, since unsetting it would
# stop its hooks everywhere: the developer sets this repository's own
git -C "$PROJECT" config --unset core.hooksPath
git config --file "$TMP/gitconfig" core.hooksPath "$TMP/githooks"
output="$(GIT_CONFIG_GLOBAL="$TMP/gitconfig" dev install)"
status=$?
expect "install refuses a global core.hooksPath as this computer's, not the project's own, and sets nothing" '[ "$status" -eq 1 ] \
  && grep -qF "core.hooksPath is $TMP/githooks in git'"'"'s global config, whose git hooks run in every repository on this computer" <<< "$output" \
  && grep -qF "to set this repository'"'"'s own core.hooksPath to Scripts/hooks, then install again" <<< "$output" \
  && [ -z "$(git -C "$PROJECT" config --local core.hooksPath)" ]'
git -C "$PROJECT" config core.hooksPath Scripts/hooks
# An executable hook in the repository's own hooks folder, as git-lfs or a linter installs one, stops running once
# core.hooksPath names the flow's: install refuses it as it refuses a project's own in Scripts/hooks, and git's samples
# beside it are none
printf '#!/bin/bash\ngit lfs pre-push "$@"\n' > "$PROJECT/.git/hooks/pre-push"
chmod +x "$PROJECT/.git/hooks/pre-push"
rm "$PROJECT/Scripts/flow.sh"
output="$(dev install)"
status=$?
expect "install refuses an executable hook in .git/hooks that is no sample, naming it, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "$PROJECT/.git/hooks holds the project'"'"'s own git hooks, pre-push, which git runs only until core.hooksPath names the flow'"'"'s in Scripts/hooks: ask the developer" <<< "$output" \
  && [ ! -e "$PROJECT/Scripts/flow.sh" ] && ls "$PROJECT/.git/hooks/"*.sample > /dev/null'
output="$(dev doctor)"
status=$?
expect "and doctor names it, with install for the missing shim alone" '[ "$status" -eq 1 ] \
  && grep -qF ".git/hooks holds the project'"'"'s own git hooks, pre-push" <<< "$output" \
  && grep -qF "2 problem(s). ./Scripts/dev install fixes the first 1" <<< "$output"'
rm "$PROJECT/.git/hooks/pre-push"
# An option a command doesn't take is refused by name before anything changes: install --dry-run writes nothing
output="$(dev install --dry-run)"
status=$?
expect "install --dry-run, which it doesn't take, is refused by name, and writes nothing" '[ "$status" -eq 1 ] \
  && grep -qF "Unknown option: --dry-run. See --help for what it takes" <<< "$output" && [ ! -e "$PROJECT/Scripts/flow.sh" ]'
git -C "$PROJECT" checkout --quiet .
output="$(dev doctor --fix)"
status=$?
expect "doctor --fix is refused by name, and checks nothing" '[ "$status" -eq 1 ] \
  && grep -qF "Unknown option: --fix" <<< "$output" && ! grep -qF "The project is set up" <<< "$output"'
output="$(dev config name extra)"
status=$?
expect "config given a second argument refuses it by name" '[ "$status" -eq 1 ] && grep -qF "Unknown argument: extra" <<< "$output"'
# and so does every Apple command given a word past what it takes, clean.sh's --dry-run on its siblings included
# A stand-in log first on the PATH: with no refusal, logs --mac would stream the Mac's own log without end
mkdir -p "$TMP/quiet" && printf '#!/bin/bash\necho "log $*"\n' > "$TMP/quiet/log" && chmod +x "$TMP/quiet/log"
for call in "generate --auto extra" "lint extra" "graph extra" "logs --mac extra" "swiftgen extra" "kit-deps extra" \
  "check --all extra" "format --check" "clean-packages --dry-run" "local-pipeline --dry-run"; do
  output="$(PATH="$TMP/quiet:$PATH" dev $call < /dev/null)"
  status=$?
  expect "dev $call refuses its last word by name" \
    '[ "$status" -eq 1 ] && grep -qF "Unknown $([[ "${call##* }" == -* ]] && echo option || echo argument): ${call##* }. See --help" <<< "$output"'
done
# Every command takes -h, the three hooks' included, which read their input otherwise
for command in $(dev --help | sed -n '/^Commands:/,$p' | awk 'NR > 1 {print $1}'); do
  output="$(dev "$command" --help < /dev/null)"
  status=$?
  expect "dev $command --help prints its usage" '[ "$status" -eq 0 ] && grep -q "^Usage: " <<< "$output"'
done
# The main checkout's tool guards every checkout: doctor warns of one behind origin/main or with commits it lacks,
# off main, or with a change to the tool's sources no commit holds, and of none as merged.sh and wt.sh new leave it
git clone --quiet --bare "$PROJECT" "$TMP/app-origin.git"
git -C "$PROJECT" remote add origin "$TMP/app-origin.git"
git clone --quiet "$TMP/app-origin.git" "$TMP/app-elsewhere"
git -C "$TMP/app-elsewhere" -c user.name=Test -c user.email=test@example.com commit --quiet --allow-empty -m "Move on"
git -C "$TMP/app-elsewhere" push --quiet origin main
git -C "$PROJECT" switch --quiet -c local/work
echo "// An edit" >> "$PROJECT/Scripts/Tool/Package.swift"
output="$(dev doctor)"
status=$?
expect "doctor warns of a main checkout behind origin/main, off main, and with an edit of the tool's sources, and passes" '[ "$status" -eq 0 ] \
  && grep -qF "The main checkout, $PROJECT, has local/work checked out, not main, and every checkout'"'"'s guard runs its tool, so it isn'"'"'t origin/main'"'"'s: ask the developer how to bring it to origin/main" <<< "$output" \
  && grep -qF "The main checkout, $PROJECT, is behind origin/main or has commits it lacks, and" <<< "$output" \
  && grep -qF "The main checkout, $PROJECT, has changes to the tool'"'"'s sources no commit holds, and" <<< "$output"'
git -C "$PROJECT" checkout --quiet .
git -C "$PROJECT" switch --quiet main
git -C "$PROJECT" branch --quiet -D local/work
git -C "$PROJECT" merge --quiet --ff-only origin/main
output="$(dev doctor)"
status=$?
expect "and of none once it is on main, at origin/main, with the tool's sources as committed" \
  '[ "$status" -eq 0 ] && ! grep -qF "The main checkout, " <<< "$output"'
git -C "$PROJECT" -c user.name=Test -c user.email=test@example.com commit --quiet --no-verify --allow-empty -m "Here only"
output="$(dev doctor)"
status=$?
expect "doctor warns of a main checkout with a commit origin/main lacks, whose tool is another than origin/main has too" \
  '[ "$status" -eq 0 ] && grep -qF "The main checkout, $PROJECT, is behind origin/main or has commits it lacks, and" <<< "$output"'
git -C "$PROJECT" reset --quiet --hard origin/main
git -C "$PROJECT" remote remove origin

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

# The files a version before 7.0.0 wrote, which nothing reads any more: doctor names each, and install removes them
mkdir -p "$PROJECT/.dev/tasks"
echo '{"id": 1}' > "$PROJECT/.dev/approved.log"
echo '{}' > "$PROJECT/.dev/tasks/hook-stamp.json"
output="$(dev doctor)"
status=$?
expect "doctor names approved.sh's log and the hook's stamp, which install fixes" '[ "$status" -eq 1 ] \
  && grep -qF ".dev/approved.log is a file nothing reads at 1.2.0: ./Scripts/dev install removes it" <<< "$output" \
  && grep -qF ".dev/tasks/hook-stamp.json is a file nothing reads at 1.2.0: ./Scripts/dev install removes it" <<< "$output" \
  && grep -qF "2 problem(s), which ./Scripts/dev install fixes" <<< "$output"'
output="$(dev install)"
status=$?
expect "and install removes them" '[ "$status" -eq 0 ] && [ ! -e "$PROJECT/.dev/approved.log" ] \
  && [ ! -e "$PROJECT/.dev/tasks/hook-stamp.json" ] && grep -qF ".dev/approved.log removed: nothing reads it at 1.2.0" <<< "$output"'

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
jq '.steps.idle = {skip: ""} | .steps["after-merge"] = "./Scripts/nowhere.sh" | .steps.check[1].command = "nosuchprogram --flag"
  | .steps.check[0].command = "./Scripts/gone.sh"' \
  "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
chmod -x "$PROJECT/Scripts/test.sh"
output="$(dev doctor)"
status=$?
expect "doctor names a skip with no reason and commands that can't run, the checks' included" '[ "$status" -eq 1 ] \
  && grep -q ".dev/config.json'"'"'s steps.idle is a skip with no reason" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.after-merge runs ./Scripts/nowhere.sh, which is missing" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.check build runs nosuchprogram, which isn'"'"'t on PATH" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.check check runs ./Scripts/gone.sh, which is missing" <<< "$output" \
  && grep -q ".dev/config.json'"'"'s steps.check test runs ./Scripts/test.sh, which isn'"'"'t executable" <<< "$output" \
  && grep -q "7 problem(s)" <<< "$output"'
chmod +x "$PROJECT/Scripts/test.sh"
git -C "$PROJECT" checkout --quiet .
jq '.steps["after-merge"] = "DEV_MODE=1 NAME=\"a b\" ./Scripts/clean-derived.sh --flag" | .steps.idle = "\"./Scripts/clean-derived.sh\" now"' \
  "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "doctor reads a command as bash does, past leading assignments, quoted values included, and quotes" '[ "$status" -eq 0 ]'
git -C "$PROJECT" checkout --quiet .
# A missing after-merge step, which the config neither gives nor skips and no convention script provides: doctor names
# it, since every ticket's task runs it at its merge, where its fix would come too late
jq 'del(.steps["after-merge"])' "$PROJECT/.dev/config.json" > "$TMP/config.json" && cp "$TMP/config.json" "$PROJECT/.dev/config.json"
dev install > /dev/null
output="$(dev doctor)"
status=$?
expect "doctor names a missing after-merge step" '[ "$status" -eq 1 ] \
  && grep -qF "This project has no after-merge step. Give steps.after-merge in .dev/config.json, its command or {\"skip\": \"<why>\"}, or an executable Scripts/after-merge.sh" <<< "$output"'
printf '#!/bin/bash\n' > "$PROJECT/Scripts/after-merge.sh" && chmod +x "$PROJECT/Scripts/after-merge.sh"
output="$(dev doctor)"
status=$?
expect "and passes it once the convention script provides it" \
  '[ "$status" -eq 0 ] && grep -qF "after-merge: ./Scripts/after-merge.sh (convention)" <<< "$output"'
rm "$PROJECT/Scripts/after-merge.sh"
git -C "$PROJECT" checkout --quiet .dev/config.json
dev install > /dev/null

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
  && grep -q "No idle step, so a task.s simulators stay booted once its check ends: give steps.idle in .dev/config.json, \"./Scripts/simulators.sh shutdown\"" <<< "$output" \
  && grep -q "idle: none; Scripts/idle.sh by convention when it exists" <<< "$output"'
jq '.steps.idle = "./Scripts/simulators.sh shutdown"' "$PROJECT/.dev/config.json" > "$TMP/config.json" && mv "$TMP/config.json" "$PROJECT/.dev/config.json"
output="$(dev doctor)"
status=$?
expect "With the step, doctor checks its command and warns of nothing" '[ "$status" -eq 0 ] \
  && ! grep -q "No idle step" <<< "$output" && grep -q "idle: ./Scripts/simulators.sh shutdown (config)" <<< "$output"'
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
  && grep -qF ".dev/framework links to $FW, which an earlier DEV_FLOW_PATH left, and it'"'"'s unset: run ./Scripts/dev install" <<< "$output"'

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
# The resolve's file gone, with the pinned checkout and its link left, as clean.sh leaves a project that ignores
# Package.resolved: the checkout's own version stands in for the resolve's, so a checkout of its pin passes
mv "$PROJECT/Scripts/Tool/Package.resolved" "$TMP/resolved.kept"
# The stand-in's 1.3.0 is a tag on the commit whose changelog names 1.2.0, where a real version's names itself: the
# manifest pins what the checkout says it is
sed -i '' 's/exact: "1.3.0"/exact: "1.2.0"/' "$PROJECT/Scripts/Tool/Package.swift"
output="$(dev_pinned doctor)"
status=$?
expect "doctor passes a pinned checkout of its pin with no resolve, as clean.sh leaves it" \
  '[ "$status" -eq 0 ] && ! grep -q "Package.resolved" <<< "$output"'
# And a bump pulled with no resolve is still named, by the two versions
sed -i '' 's/exact: "1.2.0"/exact: "1.4.0"/' "$PROJECT/Scripts/Tool/Package.swift"
output="$(dev_pinned doctor)"
status=$?
expect "and names a manifest pin the pinned checkout isn't, with no resolve" '[ "$status" -eq 1 ] \
  && grep -qF "Scripts/Tool/Package.swift pins dev-flow-work 1.4.0, but its pinned checkout is 1.2.0: run ./Scripts/dev install" <<< "$output"'
sed -i '' 's/exact: "1.4.0"/exact: "1.3.0"/' "$PROJECT/Scripts/Tool/Package.swift"
mv "$TMP/resolved.kept" "$PROJECT/Scripts/Tool/Package.resolved"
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
output="$(dev config nothing)"
status=$?
expect "config exits 1 for a key the file lacks" '[ "$status" -eq 1 ] && grep -q "has no nothing" <<< "$output"'
# dev-flow-work's own vault is this computer's, in its settings outside any project
expect "config prints dev-flow-work's vault from this computer's settings" '[ "$(dev config frameworkVault)" = "$TMP/vaults/dev-flow-work" ]'
cp "$HOME/.config/dev-flow/settings" "$TMP/settings.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-work" > "$HOME/.config/dev-flow/settings"
expect "config prints it from ~ with the home folder in its place" '[ "$(dev config frameworkVault)" = "$HOME/Notes/dev-flow-work" ]'
rm "$HOME/.config/dev-flow/settings"
output="$(dev config frameworkVault)"
status=$?
expect "config exits 1 without it, naming the line and the file" '[ "$status" -eq 1 ] && grep -qF "$unset_line" <<< "$output"'
mv "$TMP/settings.kept" "$HOME/.config/dev-flow/settings"
# The clone's own line wins over the computer's, whatever its value, an empty one included
cp "$PROJECT/.dev/.env" "$TMP/env.kept"
echo "DEV_FLOW_FRAMEWORK_VAULT=~/Notes/clone" >> "$PROJECT/.dev/.env"
expect "config prints the vault the clone's .dev/.env names, over the computer's" '[ "$(dev config frameworkVault)" = "$HOME/Notes/clone" ]'
echo "DEV_FLOW_FRAMEWORK_VAULT=" >> "$PROJECT/.dev/.env"
output="$(dev config frameworkVault)"
status=$?
expect "and with the clone's empty line, exits 1 naming that file" '[ "$status" -eq 1 ] \
  && grep -qF "DEV_FLOW_FRAMEWORK_VAULT in $PROJECT/.dev/.env names no folder, and wins over $HOME/.config/dev-flow/settings" <<< "$output"'
mv "$TMP/env.kept" "$PROJECT/.dev/.env"
# The size's target and limit and the sync list a config leaves out print as the engine reads them, as the skills
# call them
jq 'del(.size, .sync)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
expect "config prints the size's target and limit and the sync list the engine uses when a config leaves them out" \
  '[ "$(dev config size.target)" = "600" ] && [ "$(dev config size.limit)" = "1000" ] && [ -z "$(dev config sync)" ] \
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
# A config a start would refuse, by the start's own validation, which install doesn't fix
jq 'del(.risks)' "$TMP/current.json" > "$PROJECT/.dev/config.json"
output="$(dev_pinned doctor)"
status=$?
expect "doctor names what a start would refuse, and not install for it" '[ "$status" -eq 1 ] \
  && grep -qF "A start refuses it: .dev/config.json needs risks" <<< "$output" && grep -q "1 problem(s)$" <<< "$output"'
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
  && grep -qF "They'"'"'re the developer'"'"'s to decide: ask them, and on their yes run gh api --hostname github.example.com -X PATCH repos/summit/app -F allow_merge_commit=false -F allow_rebase_merge=false -F allow_squash_merge=true -F squash_merge_commit_title=PR_TITLE -F squash_merge_commit_message=PR_BODY -F delete_branch_on_merge=true" <<< "$output"'
printf '{"allow_merge_commit": false, "allow_rebase_merge": false, "allow_squash_merge": true, "squash_merge_commit_title": "PR_TITLE", "squash_merge_commit_message": "PR_BODY", "delete_branch_on_merge": true}\n' \
  > "$TMP/cli/gh.api"
output="$(dev_pinned doctor)"
status=$?
expect "and nothing once they're the flow's" '[ "$status" -eq 0 ] && ! grep -q "GitHub allows" <<< "$output"'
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
  output="$(dev config scheme)|$(dev config configuration)|$(dev config testScheme)|$(dev config devBundleID)|$(dev config appName)"
}
build_names
expect "config prints Xcode's defaults for the build names a config leaves out" \
  '[ "$output" = "$(dev config name)|Debug|$(dev config name)|$(dev config bundleID)|$(dev config name)" ]'
cp "$PROJECT/.dev/config.json" "$TMP/current.json"
jq '.project += {scheme: "Summit Dev", configuration: "Dev-Debug", testScheme: "AllTests", devBundleID: "com.example.summit.dev", appName: "Summit Go"}' \
  "$TMP/current.json" > "$PROJECT/.dev/config.json"
build_names
expect "config prints the build names a config sets" '[ "$output" = "Summit Dev|Dev-Debug|AllTests|com.example.summit.dev|Summit Go" ]'
jq '.project.scheme = "Summit Dev"' "$TMP/current.json" > "$PROJECT/.dev/config.json"
build_names
expect "config prints the app's scheme as the test scheme when the config sets none" \
  '[ "$output" = "Summit Dev|Debug|Summit Dev|$(dev config bundleID)|$(dev config name)" ]'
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
expect "Its S5 checks the names right after format, and the size after lint, before the build: a size past the limit waits for the developer there" \
  '[ "$(self config checks | sed -n 2p)" = "names: bash Scripts/tests/test-names.sh" ] && [ "$(self config checks | sed -n 4p)" = "size: ./Scripts/pr-size.sh" ]'
# Its agents' hooks run the main checkout's tool: from a linked worktree whose own tool lets every command
# through, as a broken build would, Claude's command and Codex's each deny a merge in a project's checkout, which
# dev-flow-work's own checkout, guarded by nothing itself, names
git -C "$SELF" worktree add --quiet -b chore/hooks "$SELF/.worktrees/hooks"
printf '#!/bin/bash\nexit 0\n' > "$SELF/.worktrees/hooks/Scripts/dev"
merge="$(jq -cn --arg project "$PROJECT" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "cd \($project) && gh pr merge 1"}}')"
hook="$(jq -r '.hooks.PreToolUse[-1].hooks[0].command' "$SELF/.claude/settings.json")"
output="$(cd "$SELF/.worktrees/hooks" && CLAUDE_PROJECT_DIR="$SELF/.worktrees/hooks" bash -c "$hook" <<< "$merge" 2>&1)"
status=$?
expect "Claude's hook there runs the main checkout's tool, which denies a merge in a project's checkout" \
  '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'
hook="$(sed -n "s/^command = '\(.*pre-tool-use\)'$/\1/p" "$SELF/.codex/config.toml")"
output="$(cd "$SELF/.worktrees/hooks" && bash -c "$hook" <<< "$merge" 2>&1)"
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
hook="$(sed -n "s/^command = '\(.*pre-tool-use\)'$/\1/p" "$PROJECT/.codex/config.toml")"
output="$(cd "$PROJECT/.worktrees/hooks" && bash -c "$hook" <<< "$merge" 2>&1)"
status=$?
expect "and so does its Codex hook" '[ "$status" -eq 2 ] && grep -q "Denied by the flow'"'"'s guardrails" <<< "$output"'

# The private layer (Docs/options.md): a stand-in team's repository, which tracks its own build and generate
# scripts, PR template, AGENTS.md, git hooks and .gitignore, with an origin. The layer's config, bootstrap, thin
# package and own skill are files git doesn't track there
TEAM="$TMP/team"
git init --quiet -b main "$TEAM"
mkdir -p "$TEAM/Scripts/Tool" "$TEAM/.github" "$TEAM/hooks" "$TEAM/.dev" "$TEAM/.agents/skills/opening-pr"
printf '#!/bin/bash\necho "The team builds"\n' > "$TEAM/Scripts/build.sh"
printf '#!/bin/bash\n[ $# -eq 0 ] || { echo "unknown option $1" >&2; exit 1; }\n' > "$TEAM/Scripts/generate.sh"
echo "## Description" > "$TEAM/.github/PULL_REQUEST_TEMPLATE.md"
printf '# Team\n\n@AGENTS.local.md\n' > "$TEAM/AGENTS.md"
printf '.agents/\n.claude/\nAGENTS.local.md\n' > "$TEAM/.gitignore"
# Each of the team's hooks logs its call, and fails when a file named fail-<hook> says so
for hook in pre-commit post-checkout post-merge; do
  printf '#!/bin/bash\necho "%s" >> "%s/team-hooks.log"\n[ ! -e "%s/fail-%s" ]\n' "$hook" "$TMP" "$TMP" "$hook" > "$TEAM/hooks/$hook"
done
chmod +x "$TEAM/Scripts/build.sh" "$TEAM/Scripts/generate.sh" "$TEAM/hooks/"*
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
cp "$PROJECT/Scripts/Tool/Package.swift" "$TEAM/Scripts/Tool/"
# team <command>...: the layer's bootstrap, on the stand-in framework as a path override
team() {
  (cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/dev "$@" 2>&1)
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
git -C "$TEAM" add -f Scripts/Tool/Package.swift
team_commit "Track the thin package"
output="$(team install)"
status=$?
expect "and a tracked thin package, where resolving the pin writes" '[ "$status" -eq 1 ] && unwritten \
  && grep -qF "git tracks files under Scripts/Tool" <<< "$output"'
git -C "$TEAM" rm --quiet --cached Scripts/Tool/Package.swift
team_commit "Untrack it"
# On a disk that ignores case, as macOS's does by default, a script git tracks in a lowercase scripts/ folder is the
# file its shim's path names
if [ -d "$TEAM/scripts" ]; then
  printf '#!/bin/bash\necho "The team cleans"\n' > "$TEAM/Scripts/clean.sh"
  chmod +x "$TEAM/Scripts/clean.sh"
  git -C "$TEAM" update-index --add --cacheinfo "100755,$(git -C "$TEAM" hash-object -w Scripts/clean.sh),scripts/clean.sh"
  team_commit "The team's clean script, in its lowercase folder"
fi

# Install: the team's tracked files stay as they are, the rules go in AGENTS.local.md, and git status stays clean
output="$(team install)"
status=$?
expect "install on a private layer changes no tracked file, writes no PR template, and leaves git status clean" \
  '[ "$status" -eq 0 ] && [ -z "$(git -C "$TEAM" status --porcelain)" ] && [ "$("$TEAM/Scripts/build.sh")" = "The team builds" ] \
  && [ "$(cat "$TEAM/.github/PULL_REQUEST_TEMPLATE.md")" = "## Description" ] && [ -x "$TEAM/Scripts/task.sh" ] \
  && [ "$(ls "$TEAM/.github")" = "PULL_REQUEST_TEMPLATE.md" ]'
if [ -d "$TEAM/scripts" ]; then
  expect "A team script git tracks in another case keeps its content, and the rules name its command by the bootstrap" \
    '[ "$("$TEAM/Scripts/clean.sh")" = "The team cleans" ] && grep -q "^\./Scripts/dev clean  *# " "$TEAM/AGENTS.local.md"'
fi
expect "The flow's rules go in AGENTS.local.md, and name by the bootstrap a command whose shim the team's script left out" \
  '[ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$TEAM/AGENTS.local.md")" = 1 ] && ! grep -q "dev-flow" "$TEAM/AGENTS.md" \
  && grep -q "^\./Scripts/dev build  *# " "$TEAM/AGENTS.local.md" && grep -q "^\./Scripts/dev generate  *# " "$TEAM/AGENTS.local.md" \
  && grep -q "^\./Scripts/task\.sh  *# " "$TEAM/AGENTS.local.md" && ! grep -q "^\./Scripts/build\.sh " "$TEAM/AGENTS.local.md"'
expect "and say a rule the developer gives goes in the main checkout's AGENTS.local.md, not the team's AGENTS.md" \
  'grep -qF "Put a rule the developer gives in the main checkout'"'"'s \`AGENTS.local.md\` outside this block" "$TEAM/AGENTS.local.md" \
  && ! grep -qF "in the repository (AGENTS.md" "$TEAM/AGENTS.local.md"'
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
expect "A second install there changes nothing" '[ "$status" -eq 0 ] && grep -q "nothing to change" <<< "$output" \
  && [ -z "$(git -C "$TEAM" status --porcelain)" ]'
# The team's repository merges as the team decides: doctor checks none of its GitHub settings
printf '{"full_name": "team/app", "html_url": "https://github.com/team/app", "allow_merge_commit": true, "allow_rebase_merge": true, "allow_squash_merge": true, "squash_merge_commit_title": "COMMIT_OR_PR_TITLE", "squash_merge_commit_message": "COMMIT_MESSAGES", "delete_branch_on_merge": false}\n' \
  > "$TMP/cli/gh.api"
output="$(team doctor)"
status=$?
rm "$TMP/cli/gh.api"
expect "doctor reports no problem on a private layer, and checks none of the team repository's GitHub settings" \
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

# Claude's settings: the layer's go in .claude/settings.local.json, which git doesn't track, so a team may track its
# .claude/settings.json. Install merges the flow's entries with the permissions Claude Code saves there
expect "The flow's Claude settings go in .claude/settings.local.json, with auto memory off, and none in settings.json" \
  '[ ! -e "$TEAM/.claude/settings.json" ] && jq -e "(.hooks.PreToolUse | length) == 1 and (.hooks.UserPromptSubmit | length) == 1 and .autoMemoryEnabled == false" \
    "$TEAM/.claude/settings.local.json" > /dev/null'
echo '{"permissions": {"deny": ["Read(.env)"]}}' > "$TEAM/.claude/settings.json"
git -C "$TEAM" add -f .claude/settings.json
team_commit "The team's Claude settings"
jq 'del(.autoMemoryEnabled) | .permissions = {allow: ["Bash(make test)"]}' "$TEAM/.claude/settings.local.json" > "$TMP/local.json" \
  && mv "$TMP/local.json" "$TEAM/.claude/settings.local.json"
cat > "$TMP/local.jq" <<'JQ'
.permissions.allow == ["Bash(make test)"]
  and .autoMemoryEnabled == false
  and .hooks.PreToolUse == [{matcher: "Bash|Monitor|Edit|Write|NotebookEdit", hooks: [{type: "command", command: $guard, timeout: 600}]}]
JQ
output="$(team install)"
status=$?
expect "A team's tracked Claude settings stay as they are, and install keeps the permissions Claude saved locally" \
  '[ "$status" -eq 0 ] && [ -z "$(git -C "$TEAM" status --porcelain)" ] \
  && grep -qF ".claude/settings.local.json (the agents'"'"' guardrails, and Claude'"'"'s auto memory off)" <<< "$output" \
  && jq -e --arg guard "$GUARD" -f "$TMP/local.jq" "$TEAM/.claude/settings.local.json" > /dev/null'

# The team's hooks run after the flow's, by real checkouts, commits and merges
: > "$TMP/team-hooks.log"
team_git checkout --quiet -b feat/layer
echo "# Team" > "$TEAM/README.md"
team_git add README.md
output="$(team_git commit -m "Add the readme")"
status=$?
expect "The team's post-checkout and pre-commit run, after the flow's pre-commit lets a branch's commit through" \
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
expect "The team's post-merge, a hook the flow has none of, runs after a merge" \
  '[ "$status" -eq 0 ] && grep -qx "post-merge" "$TMP/team-hooks.log"'
team_git checkout --quiet main
: > "$TMP/team-hooks.log"
echo "Notes" > "$TEAM/NOTES.md"
team_git add NOTES.md
MAIN_HEAD="$(git -C "$TEAM" rev-parse main)"
output="$(team_git commit -m "On main")"
status=$?
expect "The flow's pre-commit refuses a commit on main, and the team's hook never runs" \
  '[ "$status" -ne 0 ] && [ ! -s "$TMP/team-hooks.log" ] && [ "$(git -C "$TEAM" rev-parse main)" = "$MAIN_HEAD" ]'
team_git reset --quiet
rm "$TEAM/NOTES.md"

# A worktree another tool made has none of the layer, since git ignores .dev, and may name the main checkout's hooks by
# their path. The chain hooks find the flow's in the main checkout, so its commits and pushes run both hooks
BARE="$TMP/bare"
team_git worktree add --quiet -b feat/bare "$BARE" feat/layer
bare_git() {
  git -C "$BARE" -c user.name=Test -c user.email=test@example.com -c core.hooksPath="$TEAM/Scripts/hooks" "$@"
}
: > "$TMP/team-hooks.log"
output="$(bare_git commit --allow-empty -m "From another tool's worktree" 2>&1)"
status=$?
expect "A commit in a worktree without the layer runs the flow's pre-commit and the team's" \
  '[ ! -e "$BARE/.dev" ] && [ "$status" -eq 0 ] && grep -qx "pre-commit" "$TMP/team-hooks.log"'
output="$(bare_git push origin HEAD:main 2>&1)"
status=$?
expect "and its push to main is refused by the flow's pre-push" '[ "$status" -ne 0 ] \
  && grep -qF "A push to '"'"'main'"'"' is blocked by the pre-push hook" <<< "$output"'
team_git worktree remove --force "$BARE"
team_git branch --quiet -D feat/bare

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

# A shim git tracks of a command the tool doesn't have, which install would remove, stops it before anything is
# written: the layer removes no tracked file either
printf '#!/bin/bash\nexec "$(dirname "$0")/dev" retired "$@"\n' > "$TEAM/Scripts/retired.sh"
chmod +x "$TEAM/Scripts/retired.sh"
git -C "$TEAM" add -f Scripts/retired.sh
team_commit "A shim of a command the tool no longer has"
output="$(team install)"
status=$?
expect "A private layer refuses to remove a tracked shim of a command the tool lacks, naming it" '[ "$status" -eq 1 ] \
  && grep -qF "git tracks Scripts/retired.sh, and the private layer never writes or removes a tracked file" <<< "$output" \
  && [ -x "$TEAM/Scripts/retired.sh" ] && [ -z "$(git -C "$TEAM" status --porcelain)" ]'
git -C "$TEAM" rm --quiet -f Scripts/retired.sh
team_commit "Drop it"
git -C "$TEAM" push --quiet --no-verify origin main

# wt.sh new there: the worktree has no config, bootstrap or shim of its own, since git tracks none of them. It syncs
# from the main checkout's config, the config and the bootstrap included, installs by the bootstrap, and runs the
# project's generate command, not the team's generate.sh --auto, which refuses the option
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/race 2>&1)"
status=$?
RACE="$TEAM/.worktrees/race"
expect "wt.sh new sets a private layer's worktree up from the main checkout's config, with its generate command" \
  '[ "$status" -eq 0 ] && cmp -s "$TEAM/.dev/config.json" "$RACE/.dev/config.json" && [ -f "$RACE/Scripts/Tool/Package.swift" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$RACE/AGENTS.local.md")" = 1 ] && [ -x "$RACE/Scripts/flow.sh" ] \
  && [ "$("$RACE/Scripts/build.sh")" = "The team builds" ] && [ -z "$(git -C "$RACE" status --porcelain)" ] \
  && [ "$(cat "$TMP/generate.log")" = "generated in $RACE" ]'
# The main checkout's config decides the layer: a worktree whose own copy leaves the option out still installs as one
jq 'del(.install.private)' "$TEAM/.dev/config.json" > "$RACE/.dev/config.json"
rm "$RACE/AGENTS.local.md"
output="$(cd "$RACE" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "A worktree whose own config leaves the option out still installs as private" '[ "$status" -eq 0 ] \
  && [ "$("$RACE/Scripts/build.sh")" = "The team builds" ] && [ -z "$(git -C "$RACE" status --porcelain)" ] \
  && [ "$(grep -c "^<!-- dev-flow 1.2.0 -->$" "$RACE/AGENTS.local.md")" = 1 ]'
# The team's own branch types, which the config lists, take the place of the flow's
jq '.branches.types = ["feature", "bugfix"]' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feature/laps 2>&1)"
status=$?
expect "wt.sh new makes a worktree on a branch of a type the config lists" '[ "$status" -eq 0 ] \
  && [ "$(git -C "$TEAM/.worktrees/laps" branch --show-current)" = "feature/laps" ]'
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/laps-two 2>&1)"
status=$?
expect "and refuses a type of the flow's that the config leaves out, naming the config's" '[ "$status" -eq 1 ] \
  && [ ! -e "$TEAM/.worktrees/laps-two" ] && grep -qF "with a type of feature, bugfix: wt.sh new feature/dark-mode" <<< "$output"'
jq '.worktree.generate = "exit 3"' "$TMP/team-config.json" > "$TEAM/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/pace 2>&1)"
status=$?
expect "A generate command that fails leaves the worktree, naming the command, run in the worktree" '[ "$status" -eq 1 ] \
  && [ -d "$TEAM/.worktrees/pace" ] \
  && grep -qF "its generate failed. Once fixed, run: bash -c '"'"'cd $TEAM/.worktrees/pace && exit 3'"'"'" <<< "$output"'
cp "$TMP/team-config.json" "$TEAM/.dev/config.json"
# A sync that fails leaves the worktree with none of the layer, naming what's left to run, the sync by the main
# checkout's bootstrap, which the worktree has no shim for yet
mkdir -p "$TMP/failing"
printf '#!/bin/bash\nexit 23\n' > "$TMP/failing/rsync"
chmod +x "$TMP/failing/rsync"
: > "$TMP/generate.log"
output="$(cd "$TEAM" && PATH="$TMP/failing:$PATH" DEV_FLOW_PATH="$FW" ./Scripts/wt.sh new feat/miles 2>&1)"
status=$?
again="$(grep -o "Once fixed, run: .*" <<< "$output" | sed 's/^Once fixed, run: //')"
expect "A sync that fails in a private layer's worktree leaves it with no config, naming the sync by the main checkout's bootstrap" \
  '[ "$status" -eq 1 ] && [ ! -e "$TEAM/.worktrees/miles/.dev/config.json" ] \
  && [[ "$again" == "$TEAM/Scripts/dev sync-worktrees $TEAM/.worktrees/miles && $TEAM/.worktrees/miles/Scripts/dev install && bash -c "* ]]'
output="$(cd "$TMP" && DEV_FLOW_PATH="$FW" bash -c "$again" 2>&1)"
status=$?
expect "and what it names, run from elsewhere, brings the config and finishes the setup" '[ "$status" -eq 0 ] \
  && cmp -s "$TEAM/.dev/config.json" "$TEAM/.worktrees/miles/.dev/config.json" \
  && [ -x "$TEAM/.worktrees/miles/Scripts/flow.sh" ] && [ -z "$(git -C "$TEAM/.worktrees/miles" status --porcelain)" ] \
  && [ "$(cat "$TMP/generate.log")" = "generated in $TEAM/.worktrees/miles" ]'
# A worktree's own config, once it has one, stays as it is
jq '.project.name = "Edited"' "$TEAM/.dev/config.json" > "$TEAM/.worktrees/miles/.dev/config.json"
output="$(cd "$TEAM" && DEV_FLOW_PATH="$FW" ./Scripts/sync-worktrees.sh miles 2>&1)"
status=$?
expect "A sync leaves a worktree's own config, once it has one, as it is" \
  '[ "$status" -eq 0 ] && [ "$(jq -r .project.name "$TEAM/.worktrees/miles/.dev/config.json")" = "Edited" ]'

# peer-review.sh start there: a peer's PR, whose head the origin keeps as GitHub does and whose branch has nothing of
# the layer, gets a detached worktree set up as wt.sh new sets one up. gh answers with the PR's base and title
git -C "$TMP/team.git" update-ref refs/pull/7/head "$(git -C "$TMP/team.git" rev-parse main)"
mkdir -p "$TMP/peer-gh"
printf '#!/bin/bash\necho "{\\"baseRefName\\": \\"main\\", \\"title\\": \\"Race\\"}"\n' > "$TMP/peer-gh/gh"
chmod +x "$TMP/peer-gh/gh"
: > "$TMP/generate.log"
output="$(cd "$TEAM" && PATH="$TMP/peer-gh:$PATH" DEV_FLOW_PATH="$FW" ./Scripts/peer-review.sh start 7 2>&1)"
status=$?
PEER="$TEAM/.worktrees/pr-7"
expect "peer-review.sh start sets a peer's PR's worktree up as a private layer's, detached, with no tracked change" \
  '[ "$status" -eq 0 ] && [ -z "$(git -C "$PEER" branch --show-current)" ] && cmp -s "$TEAM/.dev/config.json" "$PEER/.dev/config.json" \
  && [ -x "$PEER/Scripts/flow.sh" ] && [ "$("$PEER/Scripts/build.sh")" = "The team builds" ] \
  && [ -z "$(git -C "$PEER" status --porcelain)" ] && [ "$(cat "$TMP/generate.log")" = "generated in $PEER" ] \
  && [ "$(tail -n 1 <<< "$output")" = "$PEER" ]'


echo
if [ "$failures" -eq 0 ]; then
  echo "All install tests passed"
else
  echo "$failures install test(s) failed"
  exit 1
fi
