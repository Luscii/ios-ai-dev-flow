#!/bin/bash
# Regression tests for the names in the tree: the flow knows nothing of the projects built on it, so no tracked file
# names a person, a project, a studio or one app's architecture. The names are this computer's, since a list kept
# here would name them: DEV_FLOW_PRIVATE_NAMES in ~/.config/dev-flow/settings, an extended pattern matched whatever
# its case, as DEV_FLOW_PRIVATE_NAMES=<name>|<project>|\b<Type>\b. A computer that lists none checks none, and says
# so. One form stays: the package's URL, as the thin package's manifest gives it, which names its owner's account.
# The released CHANGELOG.md isn't read: each of its entries was read as its PR's file in Changes/
#
# Usage: ./Scripts/tests/test-names.sh

set -uo pipefail
# A suite works on its stand-ins alone, whatever started it: none of the variables that name a repository, its objects
# or a config to git, as a hook's process has them, by git's own list of them, which it prints reading no repository,
# and none of the developer's own git config, as a signing key or a hooks path, which can fail a stand-in's set-up
GIT_VARIABLES="$(git rev-parse --local-env-vars)" && [ -n "$GIT_VARIABLES" ] && unset $GIT_VARIABLES || exit 1
export GIT_CONFIG_GLOBAL=/dev/null
# nor a root, a scripts folder or a framework's folder a caller's shell names to the tool, which a stand-in's own tool
# would read before its own
unset DEV_FLOW_ROOT DEV_FLOW_SCRIPTS DEV_FLOW_PATH

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)" && cd "$TMP" || exit 1
trap 'rm -rf "$TMP"' EXIT
failures=0

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "$2" | sed 's/^/    /'
  failures=$((failures + 1))
}

# The package's URL without its scheme and its .git, as github.com/<owner>/<repository>, and its owner
ALLOWED="$(grep -o 'https://github\.com/[^"]*' "$REPO/Templates/Tool/Package.swift" | head -n 1)"
ALLOWED="${ALLOWED#https://}"
ALLOWED="${ALLOWED%.git}"
OWNER="$(cut -d/ -f2 <<< "$ALLOWED")"
[ -n "$OWNER" ] || { echo "FAIL: Templates/Tool/Package.swift names no package URL"; exit 1; }

# listed <settings file>: the names the file lists, by the last line that gives them, without quotes around them
listed() {
  sed -n 's/^DEV_FLOW_PRIVATE_NAMES=//p' "$1" 2> /dev/null | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"
}

# names <pattern> <file>...: the lines that match the pattern once the allowed form is taken out, as
# <file>:<line>:<text>
names() {
  local pattern="$1"
  shift
  grep -n -I -i -E "$pattern" /dev/null "$@" \
    | sed "s#$(sed 's/[.[\*^$]/\\&/g' <<< "$ALLOWED")##g" \
    | grep -i -E "$pattern"
}

# The tree as git tracks it, less the released changelog, against the names this computer lists
pattern="$(listed "$HOME/.config/dev-flow/settings")"
if [ -z "$pattern" ]; then
  pass "This computer lists no names, DEV_FLOW_PRIVATE_NAMES in ~/.config/dev-flow/settings, so the tree's aren't checked"
else
  grep -q -E "$pattern" /dev/null
  if [ $? -gt 1 ]; then
    fail "DEV_FLOW_PRIVATE_NAMES in ~/.config/dev-flow/settings is a pattern grep -E reads" "$pattern"
  else
    files=()
    while IFS= read -r -d '' file; do
      [ "$file" = "CHANGELOG.md" ] || files+=("$file")
    done < <(git -C "$REPO" ls-files -z)
    output="$(cd "$REPO" && names "$pattern" "${files[@]}")"
    if [ -z "$output" ]; then
      pass "The tree names none of the names this computer lists"
    else
      fail "The tree names none of the names this computer lists" "$output"
    fi
  fi
fi

# The check itself, on stand-in lines and a stand-in list: a name in prose, in a path and in code fails it, whatever
# its case, the package's URL passes it, and its owner anywhere else fails it
printf '%s\n' '# A comment' 'DEV_FLOW_PRIVATE_NAMES=first' 'DEV_FLOW_PRIVATE_NAMES="orchard|ridgeline|\bCanopyKit\b"' > "$TMP/settings"
stand_in="$(listed "$TMP/settings")"
if [ "$stand_in" = 'orchard|ridgeline|\bCanopyKit\b' ]; then
  pass "The names are the settings' last line that gives them, without its quotes"
else
  fail "The names are the settings' last line that gives them, without its quotes" "$stand_in"
fi
if [ -z "$(listed "$TMP/none")" ]; then
  pass "A computer with no settings lists none"
else
  fail "A computer with no settings lists none" "$(listed "$TMP/none")"
fi
printf '%s\n' 'Built in Orchard first.' > "$TMP/prose.md"
printf '%s\n' '"vault": "~/Notes/ridgeline",' > "$TMP/vault.json"
printf '%s\n' 'import CanopyKit' > "$TMP/code.swift"
printf '%s\n' 'import CanopyKitchen' > "$TMP/other.swift"
for file in prose.md vault.json code.swift; do
  if [ -n "$(names "$stand_in" "$TMP/$file")" ]; then
    pass "A name in $file fails the check"
  else
    fail "A name in $file fails the check" "$(cat "$TMP/$file")"
  fi
done
if [ -z "$(names "$stand_in" "$TMP/other.swift")" ]; then
  pass "A word that only starts as a listed one passes it"
else
  fail "A word that only starts as a listed one passes it" "$(names "$stand_in" "$TMP/other.swift")"
fi
printf '%s\n' ".package(url: \"https://$ALLOWED.git\", exact: \"1.6.0\")" > "$TMP/allowed.swift"
printf '%s\n' "Ask $OWNER." > "$TMP/owner.md"
if [ -z "$(names "$OWNER" "$TMP/allowed.swift")" ]; then
  pass "The package's URL passes it"
else
  fail "The package's URL passes it" "$(names "$OWNER" "$TMP/allowed.swift")"
fi
if [ -n "$(names "$OWNER" "$TMP/owner.md")" ]; then
  pass "Its owner's account anywhere else fails it"
else
  fail "Its owner's account anywhere else fails it" "$(cat "$TMP/owner.md")"
fi

if [ "$failures" -gt 0 ]; then
  echo "$failures name test(s) failed"
  exit 1
fi
echo "All name tests passed"
