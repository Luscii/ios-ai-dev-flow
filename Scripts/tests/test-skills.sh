#!/bin/bash
# Regression tests for the generic skills and the process doc: the two sets hold the skills they name, each
# skill is named after its folder and reads the project's notes for it, its frontmatter is plain YAML with a short
# description, none names RocketSim, a flow command by its shim, a project's values or one app architecture's names,
# one outside its set is named with what to do without it, and every link in them resolves from a project that dev
# install set up on them
#
# Usage: ./Scripts/tests/test-skills.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$SCRIPTS/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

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
    fail "$1" "$output"
  fi
}

# The sets and their skills, as the spec names them
output="$(ls "$REPO/Skills/process" | tr '\n' ' ')"
expect "the process set holds its skills" '[ "$output" = "opening-pr roadmap run-review sync-worktrees writing-spec writing-tickets " ]'
output="$(ls "$REPO/Skills/apple" | tr '\n' ' ')"
expect "the apple set holds its skills" '[ "$output" = "bump-version deploy-device release-notes run-tests ux-design validate-ui " ]'

# The one xcodebuild run a skill gives, to register a device, starts from build.sh's own line: left with its
# -derivedDataPath it would fill the gate's folder, and the next build.sh would pass files it never checked for warnings
output="$(grep -F -- "-allowProvisioningDeviceRegistration" "$REPO/Skills/apple/deploy-device/SKILL.md")"
expect "deploy-device's registration build leaves out the gate's -derivedDataPath, and the result bundle's path" \
  'grep -qF "without its \`-resultBundlePath\` and \`-derivedDataPath\` and the path after each" <<< "$output"'

# Each skill is named after its folder, says when to use it, and reads the project's notes for it
output=""
for skill in "$REPO"/Skills/*/*/; do
  name="$(basename "$skill")"
  file="$skill/SKILL.md"
  [ "$(sed -n 's/^name: //p' "$file" | head -1)" = "$name" ] || output+="$name: its name isn't its folder's"$'\n'
  grep -q '^description: ' "$file" || output+="$name: no description"$'\n'
  grep -qF ".dev/skills/$name.md" "$file" || output+="$name: doesn't read .dev/skills/$name.md"$'\n'
done
expect "each skill is named after its folder and reads its notes" '[ -z "$output" ]'

# frontmatter <folder of sets>: names each skill whose frontmatter isn't plain YAML, which every loader reads the
# same: lines of a key and a plain value between two --- lines, with a description that's a sentence of at most
# 480 characters, since every session carries it on every turn. A quoted value, an indicator first, ": " or " #"
# inside, or ":" last isn't plain, and a strict loader refuses it or reads it otherwise while Claude Code's takes
# it. Exits 1 when it names one
frontmatter() {
  python3 -I - "$1" <<'PY'
import glob, os, re, sys

# A plain value: printable, with no space, quote or indicator first, no ": " or " #" inside, and no space or ":"
# last
printable = re.compile(r"[^\x00-\x1f\x7f-\x9f  ﻿￾￿]*")
plain = re.compile(r"[^ \"'#:?,\[\]{}&*!|>%@`-](?:(?!: | #).)*(?<![ :])")
problems = []
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*", "*", "SKILL.md"))):
    skill = os.path.relpath(os.path.dirname(path), sys.argv[1])
    lines = open(path, encoding="utf-8").read().split("\n")
    if lines[0] != "---" or "---" not in lines[1:]:
        problems.append(f"{skill}: its frontmatter isn't between two --- lines")
        continue
    keys = []
    for line in lines[1:lines.index("---", 1)]:
        key, _, value = line.partition(": ")
        if not re.fullmatch(r"[a-z][a-z-]*", key) or not printable.fullmatch(value) or not plain.fullmatch(value):
            problems.append(f"{skill}: its {key} line isn't a key with a plain YAML value")
        elif key in keys:
            problems.append(f"{skill}: its {key} is given twice")
        elif key == "description" and not re.fullmatch(r".* .*\.", value):
            problems.append(f"{skill}: its description isn't a sentence ending in a period, which YAML reads only as text")
        elif key == "description" and len(value) > 480:
            problems.append(f"{skill}: its description has {len(value)} characters, past 480")
        keys.append(key)
print("\n".join(problems))
sys.exit(1 if problems else 0)
PY
}
output="$(frontmatter "$REPO/Skills" 2>&1)"
status=$?
expect "each skill's frontmatter is plain YAML, with a description of at most 480 characters" \
  '[ "$status" -eq 0 ] && [ -z "$output" ]'

# The check refuses a quote left open and a frontmatter with no closing line, which a strict loader refuses too
mkdir -p "$TMP/skills/set/open-quote" "$TMP/skills/set/no-end"
printf -- '---\nname: open-quote\ndescription: "Opens a quote it never closes.\n---\n' > "$TMP/skills/set/open-quote/SKILL.md"
printf -- '---\nname: no-end\ndescription: Never closes its frontmatter.\n' > "$TMP/skills/set/no-end/SKILL.md"
output="$(frontmatter "$TMP/skills" 2>&1)"
status=$?
expect "the frontmatter check refuses a quote left open, and a frontmatter left open" \
  '[ "$status" -eq 1 ] && grep -q "^set/open-quote: its description line" <<< "$output" \
  && grep -q "^set/no-end: its frontmatter" <<< "$output"'

# No skill names RocketSim, which the flow no longer uses
output="$(grep -rn -i 'rocketsim' "$REPO/Skills")"
expect "no skill names RocketSim" '[ -z "$output" ]'

# shims <path>...: names each line of the files under the paths that names a flow command by its shim, <command>.sh,
# bare or by a path, where a skill, a template or the process doc names the bootstrap, ./Scripts/dev <command>: a
# private layer may leave a shim's path as the team's own script. The commands are the shims install writes here,
# every command's, so a project's own script, as Scripts/deploy.sh, and a suite aren't. The .DS_Store Finder writes
# in a folder it shows is no document.
# Exits 1 when it names one, and when Python fails, with its error
shims() {
  python3 -I - "$SCRIPTS" "$@" <<'PY'
import os, re, sys

names = sorted((name[:-3] for name in os.listdir(sys.argv[1]) if name.endswith(".sh")), key=len, reverse=True)
shim = re.compile(r"(?<![\w/.-])(?:\./)?(?:Scripts/)?(?:" + "|".join(map(re.escape, names)) + r")\.sh\b")
found = []
for top in sys.argv[2:]:
    paths = [top] if os.path.isfile(top) else [os.path.join(folder, file) for folder, _, files in os.walk(top) for file in files]
    for path in sorted(path for path in paths if os.path.basename(path) != ".DS_Store"):
        for number, line in enumerate(open(path, encoding="utf-8"), 1):
            if shim.search(line):
                found.append(f"{path}:{number}: {line.strip()}")
print("\n".join(found))
sys.exit(1 if found else 0)
PY
}
output="$(shims "$REPO/Skills" "$REPO/Templates" "$REPO/Docs/development-process.md" 2>&1)"
status=$?
expect "no skill, template or line of the process doc names a flow command by its shim, only by the bootstrap" '[ "$status" -eq 0 ] && [ -z "$output" ]'

# The check names a shim by its path, bare, or without ./, and passes the bootstrap, a suite and a project's own script
mkdir -p "$TMP/docs"
printf '%s\n' 'Run ./Scripts/flow.sh again.' 'Then `task.sh back S4`.' 'See Scripts/publish.sh.' 'Run ./Scripts/dev flow.' \
  'bash Scripts/tests/test-names.sh' 'The step ./Scripts/deploy.sh' > "$TMP/docs/a.md"
expected="$(printf '%s\n' "$TMP/docs/a.md:1: Run ./Scripts/flow.sh again." "$TMP/docs/a.md:2: Then \`task.sh back S4\`." \
  "$TMP/docs/a.md:3: See Scripts/publish.sh.")"
output="$(shims "$TMP/docs" 2>&1)"
status=$?
expect "the shims check names a shim by a path, bare and without ./, and passes the bootstrap, a suite and a project's script" \
  '[ "$status" -eq 1 ] && [ "$output" = "$expected" ]'
printf '\xff\n' > "$TMP/docs/.DS_Store"
output="$(shims "$TMP/docs" 2>&1)"
status=$?
expect "and reads past a .DS_Store" '[ "$status" -eq 1 ] && [ "$output" = "$expected" ]'
printf '\xff\n' > "$TMP/docs/b.md"
output="$(shims "$TMP/docs" 2>&1)"
status=$?
expect "the shims check fails when Python does, with its error" '[ "$status" -ne 0 ] && grep -q "UnicodeDecodeError" <<< "$output"'

# The text every project gets: the skills, the process doc, and the AGENTS.md block's templates
# What every project gets: the skills, the doc, the block, and the Apple commands, whose help and messages it reads
shared=("$REPO/Skills" "$REPO/Docs/development-process.md" "$REPO/Templates/AGENTS.md" "$REPO/Templates/AGENTS-apple.md"
  "$REPO/Sources/DevFlowApple")

# changes_history <checkout> <grep's options and pattern>: greps the History entries of the checkout's Changes files,
# which a release moves into the History doc, and names each line it finds by its file and number. The lines down to
# a file's "## History", its entry for the changelog, read as blank, since the changelog isn't checked
changes_history() {
  local checkout="$1" file
  shift
  for file in "$checkout"/Changes/*.md; do
    [ -e "$file" ] || continue
    awk '{ print history ? $0 : "" } /^[ \t]*## History[ \t\r]*$/ { history = 1 }' "$file" | grep -Hn --label "$file" "$@"
  done
}

# No project's values: its bundle ids, its vault folder, its checkout, its simulators, its PRs. dev-flow-work's own
# History included, since its decisions are told without the project they were made in, and the Changes files'
# entries for it, so that one naming such a value fails its own PR's checks, not the release's
history="$REPO/Docs/development-history.md"
values='Vaults/|~/Code/|"iPhone [0-9]|PR #[0-9]|\(#[0-9]'
output="$(grep -rn -i -E "$values" "${shared[@]}" "$history"; changes_history "$REPO" -i -E "$values")"
expect "no skill, nothing in the doc, the block or the Apple commands names a project's values" '[ -z "$output" ]'

# No app architecture's names, since each project keeps the skills of its own: the Kits, their tests, the types
# and lint rules of the one the skills came from. And no device's id, an iPhone's or a simulator's
kits='(Analytics|Bootstrap|Config|Container|Design|ErrorTracker|FeatureFlag|Localization|Model|ModelPreview|TestSupport)Kit'
types='AppInitializer|DataStoring|DesignAnimation|DevelopmentFlag|EmptyStateView|LocalDataStore|Registrable|ServiceContainer'
rules='data_store_outside_services|explicit_kit_import_access|model_context_outside_data_store|service_container_in_tests|singleton_outside_container'
ids='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}'
names="\b($kits)(Tests)?\b|\b($types)\b|$rules|$ids"
output="$(grep -rn -E "$names" "${shared[@]}" "$history"; changes_history "$REPO" -E "$names")"
expect "no skill, nothing in the doc, the block or the Apple commands names one app architecture's Kits, types or lint rules, or a device's id" \
  '[ -z "$output" ]'

# Both checks read a Changes file's History entries, and only them: the bullets above, which go to the changelog,
# may name a PR or a Kit. A checkout after a release has no Changes file, and nothing to read there
mkdir -p "$TMP/checkout/Changes" "$TMP/released"
printf -- '%s\n' 'Kind: patch' '' '- Names PR #1 and DesignKit, which go to the changelog.' '- Migration: none.' '' \
  '## History' '' '- **2026-11-15**: names PR #2.' '- **2026-11-15**: names DesignKit.' > "$TMP/checkout/Changes/fix-a.md"
output="$(changes_history "$TMP/checkout" -i -E "$values")"
expect "the check of a project's values names a Changes file's History entry by its file and line, and no bullet above it" \
  '[ "$output" = "$TMP/checkout/Changes/fix-a.md:8:- **2026-11-15**: names PR #2." ]'
output="$(changes_history "$TMP/checkout" -E "$names")"
expect "the check of one app architecture's names and a device's id names a Changes file's History entry the same way" \
  '[ "$output" = "$TMP/checkout/Changes/fix-a.md:9:- **2026-11-15**: names DesignKit." ]'
output="$(changes_history "$TMP/released" -E . 2>&1)"
expect "a checkout with no Changes file adds nothing to either check" '[ -z "$output" ]'

# No build names, which config.sh prints as the Apple commands use them: one app's scheme, configuration, test
# scheme and Dev bundle id. And Project.swift only as Tuist's manifest, which a project without Tuist lacks
output="$(grep -rn -E 'Dev-Debug|AllTests|<name> Dev|<bundleID>\.dev' "$REPO/Skills")"
expect "no skill restates the build names config.sh prints" '[ -z "$output" ]'
output="$(grep -rn 'Project\.swift' "$REPO/Skills" | grep -v Tuist)"
expect "a skill names Project.swift only as Tuist's" '[ -z "$output" ]'

# cross_set <folder of sets>: names each skill that names one of another set, or of none, such as a computer's own,
# with nothing to do without it: a line that names it says so. Each set installs without the others. Only folders are
# sets and skills, so a file beside them, such as the .DS_Store Finder writes in a folder it shows, is neither
cross_set() {
  python3 -I - "$1" <<'PY'
import os, re, sys

root = sys.argv[1]
fallback = re.compile(r"without|otherwise|when (it|the project|the computer) (has|doesn't)", re.I)
folders = lambda path: {name for name in os.listdir(path) if os.path.isdir(os.path.join(path, name))}
for kind in sorted(folders(root)):
    own = folders(os.path.join(root, kind))
    for skill in sorted(own):
        lines = open(os.path.join(root, kind, skill, "SKILL.md"), encoding="utf-8").read().split("\n")
        named = {name for line in lines for name in re.findall(r"`([a-z][a-z0-9-]+)` skill", line)}
        for name in sorted(named - own):
            if not any(f"`{name}` skill" in line and fallback.search(line) for line in lines):
                print(f"{kind}/{skill} names {name}, outside its set, with nothing to do without it")
PY
}
output="$(cross_set "$REPO/Skills" 2>&1)"
status=$?
expect "a skill names one outside its set only with what to do without it" '[ "$status" -eq 0 ] && [ -z "$output" ]'

# The check reads past a .DS_Store, still naming what it finds, and fails when Python does, with Python's error, as
# on a skill's folder with no SKILL.md
mkdir -p "$TMP/sets/one/names-other" "$TMP/sets/two/other"
echo 'Use the `other` skill.' > "$TMP/sets/one/names-other/SKILL.md"
touch "$TMP/sets/two/other/SKILL.md" "$TMP/sets/.DS_Store" "$TMP/sets/one/.DS_Store"
output="$(cross_set "$TMP/sets" 2>&1)"
status=$?
expect "the cross-set check reads only folders, and names a skill beside a .DS_Store" \
  '[ "$status" -eq 0 ] && [ "$output" = "one/names-other names other, outside its set, with nothing to do without it" ]'
mkdir -p "$TMP/sets/two/no-file"
output="$(cross_set "$TMP/sets" 2>&1)"
status=$?
expect "the cross-set check fails when Python does, with its error" \
  '[ "$status" -ne 0 ] && grep -q "FileNotFoundError" <<< "$output"'

# The AGENTS.md block takes its size target and limit from the config, and the PR template names no app's commands
# or checks
output="$(grep -n -w -E '300|500' "$REPO/Templates/AGENTS.md" "$REPO/Templates/pull_request_template.md"
  grep -n -E '\./Scripts/dev (run|check|build|test)\b|validate-ui' "$REPO/Templates/pull_request_template.md")"
expect "The AGENTS.md block and the PR template give no size or app command of their own" '[ -z "$output" ]'

# Every part of the doc that dev-flow-work's code, its messages, the README, the templates and the skills cite, wherever
# a comment or a message wraps it: a section or a phrase by name ("Task progress" in Docs/development-process.md,
# Docs/development-process.md's Releases, or its Task progress ("Recording a merge")) is a heading of the doc or in
# one of its bold leads, and an anchor (development-process.md#task-progress) is a heading's. A Python that fails
# fails the case, with its error
output="$(python3 -I - "$REPO" 2>&1 <<'PY'
import os, re, sys

root = sys.argv[1]
doc = open(os.path.join(root, "Docs/development-process.md"), encoding="utf-8").read()
headings = set(re.findall(r"^#+ (.+?)\s*$", doc, flags=re.M))
slugs = {re.sub(r"[^\w\- ]", "", h.lower()).replace(" ", "-") for h in headings}
bold = [b.lower() for b in re.findall(r"\*\*(.+?)\*\*", doc)]
d = re.escape("Docs/development-process.md")
cites = [
    rf'\\?"([^"\\]+)\\?" in \[?`?{d}',
    rf"(?:{d}`?|the process doc)'s ([A-Z][\w' ]*?)(?= \(|[.,;:]|$)",
    rf"{d}`?'s [A-Z][\w' ]*? \(\"([^\"]+)\"\)",
    rf'{d}`? \("([^"]+)"',
    r"the (S\d checklist) in " + d,
]
paths = [os.path.join(root, name) for name in ("README.md", "AGENTS.md", "Docs/development-flow.html")]
for top in ("Sources", "Templates", "Skills", "Scripts"):
    for folder, _, names in os.walk(os.path.join(root, top)):
        if "tests" not in os.path.relpath(folder, root).split(os.sep):
            paths += [os.path.join(folder, name) for name in names]
for path in sorted(paths):
    try:
        text = open(path, encoding="utf-8").read()
    except (UnicodeDecodeError, OSError):
        continue
    name = os.path.relpath(path, root)
    # As a reader takes a comment or a message that wraps: one line, with no comment markers or indent
    flat = re.sub(r"\s*\n\s*(?:///?|#)?\s*", " ", text)
    for cited in sorted({c for pattern in cites for c in re.findall(pattern, flat)} - headings):
        if not any(cited.lower() in b for b in bold):
            print(f'{name}: "{cited}" is no heading or bold lead of the doc')
    for anchor in sorted(set(re.findall(r"development-process\.md#([\w-]+)", text)) - slugs):
        print(f"{name}: #{anchor} is no heading of the doc")
PY
)"
status=$?
expect "every section, phrase and anchor dev-flow-work's code, messages, README, templates and skills cite is in the doc" \
  '[ "$status" -eq 0 ] && [ -z "$output" ]'

# A stand-in framework with the real skills, doc and templates, at a version its changelog names, and a
# project with its own vision and AGENTS.md, set up on it by install
FW="$TMP/dev-flow"
mkdir -p "$FW/Scripts/hooks"
cp -R "$REPO/Skills" "$REPO/Docs" "$REPO/Templates" "$FW/"
cp "$SCRIPTS/dev" "$FW/Scripts/"
cp "$SCRIPTS/hooks/pre-commit" "$SCRIPTS/hooks/pre-push" "$SCRIPTS/hooks/pre-merge-commit" "$FW/Scripts/hooks/"
printf '# Changelog\n\n## 1.0.0\n\n- First\n' > "$FW/CHANGELOG.md"
PROJECT="$TMP/app"
git init --quiet -b main "$PROJECT"
mkdir -p "$PROJECT/Scripts" "$PROJECT/.dev" "$PROJECT/Docs"
cp "$SCRIPTS/dev" "$PROJECT/Scripts/"
cp "$SCRIPTS/tests/config.json" "$PROJECT/.dev/config.json"
echo "# Vision" > "$PROJECT/Docs/vision.md"
echo "# App" > "$PROJECT/AGENTS.md"
output="$(cd "$PROJECT" && DEV_FLOW_PATH="$FW" ./Scripts/dev install 2>&1)"
status=$?
expect "install sets the project up on the real skills" '[ "$status" -eq 0 ] \
  && [ "$(ls "$PROJECT/.agents/skills" | wc -l | tr -d " ")" = 12 ] && [ "$(ls "$PROJECT/.claude/skills" | wc -l | tr -d " ")" = 12 ] \
  && [ -f "$PROJECT/.claude/skills/roadmap/SKILL.md" ] && [ -f "$PROJECT/Docs/development-process.md" ]'

# Every link in the skills and the doc, read where the project has them: a relative path from the file's
# folder in the project, as an agent resolves it, and an anchor to a heading of the file it names. A Python that
# fails fails the case, with its error
output="$(cd "$PROJECT" && python3 -I - .agents/skills/*/SKILL.md .claude/skills/*/SKILL.md Docs/development-process.md 2>&1 <<'PY'
import os, re, sys

def anchors(path):
    text = open(path, encoding="utf-8").read()
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    slugs = set()
    for heading in re.findall(r"^#+ (.+)$", text, flags=re.M):
        slug = re.sub(r"[^\w\- ]", "", heading.lower()).replace(" ", "-")
        slugs.add(slug)
    return slugs

for path in sys.argv[1:]:
    text = re.sub(r"```.*?```", "", open(path, encoding="utf-8").read(), flags=re.S)
    for target in re.findall(r"\]\(([^)\s]+)\)", text):
        if re.match(r"[a-z]+:", target):
            continue
        file, _, anchor = target.partition("#")
        linked = os.path.normpath(os.path.join(os.path.dirname(path), file)) if file else path
        if not os.path.exists(linked):
            print(f"{path}: {target} names no file from the project")
        elif anchor and linked.endswith(".md") and anchor not in anchors(linked):
            print(f"{path}: {target} names no heading of {linked}")
PY
)"
status=$?
expect "every link in the skills and the doc resolves from the project" '[ "$status" -eq 0 ] && [ -z "$output" ]'

echo
if [ "$failures" -eq 0 ]; then
  echo "All skills tests passed"
else
  echo "$failures skills test(s) failed"
  exit 1
fi
