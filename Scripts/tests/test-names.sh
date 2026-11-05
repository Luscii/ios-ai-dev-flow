#!/bin/bash
# Regression tests for the names in the tree: the flow is any developer's, on any computer, so no file names a
# person or a project. Two forms stay: the package's GitHub URL, which names its owner's account, and the
# developer's role value before 1.6.0, quoted as the code and the configs read it, which still reads
#
# Usage: ./Scripts/tests/test-names.sh

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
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

# names <file>...: the lines that name a person or a project once the two allowed forms are taken out, as
# <file>:<line>:<text>
names() {
  grep -n -I -i -E 'javier|tepuy' /dev/null "$@" \
    | sed -E 's#github\.com/javierjosefernandes/dev-flow##g; s#"javier"|`javier`##g' \
    | grep -i -E 'javier|tepuy'
}

# The tree as git tracks it, without this suite, whose patterns name both
files=()
while IFS= read -r -d '' file; do
  [ "$file" = "Scripts/tests/test-names.sh" ] || files+=("$file")
done < <(git -C "$REPO" ls-files -z)
output="$(cd "$REPO" && names "${files[@]}")"
if [ -z "$output" ]; then
  pass "The tree names no person and no project"
else
  fail "The tree names no person and no project" "$output"
fi

# The check itself, on stand-in lines: a vault's path, a project and a name in prose fail it, and the two allowed
# forms pass it
printf '%s\n' '"vault": "~/Vaults/Brain/javier/personal/product/summit",' > "$TMP/vault.json"
printf '%s\n' 'Built in Tepuy first.' > "$TMP/project.md"
printf '%s\n' 'Ask Javier.' > "$TMP/prose.md"
printf '%s\n' '.package(url: "https://github.com/javierjosefernandes/dev-flow.git", exact: "1.6.0")' \
  'value == "javier" ? "developer" : value' 'A `--by` that still says `javier`' > "$TMP/allowed.swift"
for file in vault.json project.md prose.md; do
  if [ -n "$(names "$TMP/$file")" ]; then
    pass "A name in $file fails the check"
  else
    fail "A name in $file fails the check" "$(cat "$TMP/$file")"
  fi
done
if [ -z "$(names "$TMP/allowed.swift")" ]; then
  pass "The package's URL and the quoted role value pass it"
else
  fail "The package's URL and the quoted role value pass it" "$(names "$TMP/allowed.swift")"
fi

if [ "$failures" -gt 0 ]; then
  echo "$failures name test(s) failed"
  exit 1
fi
echo "All name tests passed"
