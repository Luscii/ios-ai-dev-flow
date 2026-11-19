#!/bin/bash
# Regression tests for kit-deps.sh, run against throwaway trees of fake Kits
#
# Usage: ./Scripts/tests/test-kit-deps.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
failures=0
trees=()
trap 'rm -rf ${trees[@]+"${trees[@]}"}' EXIT
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL
# Stand-ins first on the PATH: mise runs what follows its --, and pins Tuist while the stand-in tuist runs, which
# prints the evaluated manifest TUIST_DUMP names, or fails as on a manifest that doesn't compile
BIN="$(mktemp -d)"
trees+=("$BIN")
printf '#!/bin/bash\ncase "$1" in\n  exec) shift 2; exec "$@" ;;\n  which) [ -x "%s/tuist" ] ;;\n  *) exit 1 ;;\nesac\n' "$BIN" \
  > "$BIN/mise"
printf '#!/bin/bash\n[ -n "${TUIST_DUMP:-}" ] && [ "$1 $2" = "dump project" ] && exec cat "$TUIST_DUMP"\necho "The manifest does not compile" >&2\nexit 1\n' \
  > "$BIN/tuist"
# A computer without Tuist by default, which reads Project.swift's text: the stand-in tuist runs only in the cases
# that make it executable, and this computer's own is off the PATH
chmod +x "$BIN/mise"
export PATH="$BIN:/usr/bin:/bin"

# make_kit <Kit> "<library deps>" "<test deps, or empty for no test target>" ["<third-party products>"]
# Writes <Kit>/Package.swift and one source file per target that imports each declared Kit.
make_kit() {
  local kit="$1" lib_deps="$2" test_deps="$3" products="${4:-}" dep packages
  mkdir -p "$kit/Sources/$kit"
  { for dep in $lib_deps; do echo "internal import $dep"; done; echo "struct $kit {}"; } > "$kit/Sources/$kit/$kit.swift"
  packages="$(for dep in $lib_deps $test_deps; do echo "$dep"; done | sort -u | grep -v "^$kit$")"

  {
    echo '// swift-tools-version: 6.0'
    echo 'import PackageDescription'
    echo ''
    echo 'let package = Package('
    echo "  name: \"$kit\","
    echo '  dependencies: ['
    for dep in $packages; do echo "    .package(path: \"../$dep\"),"; done
    echo '  ],'
    echo '  targets: ['
    echo '    .target('
    echo "      name: \"$kit\","
    echo '      dependencies: ['
    for dep in $lib_deps; do echo "        \"$dep\","; done
    for dep in $products; do echo "        .product(name: \"$dep\", package: \"vendor\"),"; done
    echo '      ],'
    echo '    ),'
    if [ -n "$test_deps" ]; then
      echo '    .testTarget('
      echo "      name: \"${kit}Tests\","
      echo "      dependencies: [\"$kit\", $(for dep in $test_deps; do printf '"%s", ' "$dep"; done)],"
      echo '    ),'
    fi
    echo '  ],'
    echo ')'
  } > "$kit/Package.swift"

  if [ -n "$test_deps" ]; then
    mkdir -p "$kit/Tests/${kit}Tests"
    { echo "@testable import $kit"; for dep in $test_deps; do echo "import $dep"; done; } > "$kit/Tests/${kit}Tests/${kit}Tests.swift"
  fi
}

# A tree that follows every rule: CoreKit and TestSupportKit (foundation), SharedKit (shared),
# AKit and BKit (feature), AppKit (composition), and a Project.swift test target for AKit.
new_tree() {
  TREE="$(mktemp -d)"
  trees+=("$TREE")
  cd "$TREE" || exit 1
  mkdir -p Scripts
  cp "$SCRIPTS/dev" "$SCRIPTS/kit-deps.sh" Scripts/
  mkdir -p .dev
  cat > .dev/kit-dependencies.txt << 'EOF'
# Test rules
layer CoreKit foundation
layer TestSupportKit foundation
layer SharedKit shared
layer AKit feature
layer BKit feature
layer AppKit composition

wrapper Mixpanel CoreKit
test-only TestSupportKit
EOF
  make_kit CoreKit "" "" "Mixpanel"
  make_kit TestSupportKit "CoreKit" ""
  make_kit SharedKit "CoreKit" ""
  make_kit AKit "SharedKit CoreKit" "TestSupportKit"
  make_kit BKit "CoreKit" ""
  make_kit AppKit "AKit BKit SharedKit" ""
  cat > Project.swift << 'EOF'
let project = Project(
  targets: [
    .target(
      name: "AKitTests",
      product: .unitTests,
      sources: ["AKit/Tests/AKitTests/**"],
      dependencies: [
        .package(product: "AKit", type: .runtime),
        .package(product: "TestSupportKit", type: .runtime),
      ]
    ),
  ]
)
EOF
}

# check <name> <expected exit> <expected output substring, or - to skip>
check() {
  local name="$1" expected_exit="$2" expected_text="$3" output status
  output="$(./Scripts/kit-deps.sh 2>&1)"
  status=$?
  if [ "$status" -ne "$expected_exit" ] || { [ "$expected_text" != "-" ] && ! grep -qF -- "$expected_text" <<< "$output"; }; then
    echo "FAIL: $name (exit $status; expected exit $expected_exit and \"$expected_text\")"
    echo "$output" | sed 's/^/    /'
    failures=$((failures + 1))
  else
    echo "ok:   $name"
  fi
}

new_tree
check "a tree that follows the rules passes" 0 "follow the layer rules"

new_tree
make_kit AKit "SharedKit CoreKit BKit" "TestSupportKit"
check "a feature Kit depending on another feature fails" 1 "AKit/Package.swift: AKit depends on BKit: feature Kits never depend on each other"

new_tree
make_kit SharedKit "CoreKit AKit" ""
check "a dependency pointing up a layer fails" 1 "SharedKit depends on AKit: a shared Kit may not depend on a feature Kit"

new_tree
make_kit AKit "SharedKit CoreKit TestSupportKit" ""
check "a library depending on a test-only Kit fails" 1 "TestSupportKit is test-only, so only test targets may depend on it"

new_tree
make_kit CoreKit "" "TestSupportKit" "Mixpanel"
check "a test target depending on a Kit that depends back fails" 1 "CoreKitTests depends on TestSupportKit: TestSupportKit depends back on CoreKit, a package cycle"

new_tree
sed -i '' '/import CoreKit/d' AKit/Sources/AKit/AKit.swift
check "a declared Kit no file imports fails" 1 "AKit declares CoreKit, but none of its files import it"

new_tree
echo "internal import CoreKit" >> SharedKit/Sources/SharedKit/SharedKit.swift
sed -i '' '/"CoreKit",/d' SharedKit/Package.swift
check "an imported Kit the target doesn't declare fails" 1 "SharedKit imports CoreKit without declaring it"

new_tree
sed -i '' '/"CoreKit",/d; /import CoreKit/d' SharedKit/Package.swift SharedKit/Sources/SharedKit/SharedKit.swift
check "a package dependency no target uses fails" 1 "SharedKit/Package.swift lists ../CoreKit, but no target depends on it"

new_tree
make_kit CKit "CoreKit" ""
check "a Kit with no layer fails" 1 "CKit has no layer"

new_tree
make_kit BKit "CoreKit" "" "Mixpanel"
check "a third-party package outside its wrapper fails" 1 "BKit depends on Mixpanel, but only CoreKit may"

new_tree
echo "internal import Mixpanel" >> BKit/Sources/BKit/BKit.swift
check "a vendor module imported outside its wrapper fails" 1 "BKit imports Mixpanel, but only CoreKit may"

for attribute in "@_exported" "@_spi(Internal)"; do
  new_tree
  echo "$attribute import Mixpanel" >> BKit/Sources/BKit/BKit.swift
  check "a vendor module imported with $attribute is read too" 1 "BKit imports Mixpanel, but only CoreKit may"
done

new_tree
sed -i '' 's/"CoreKit",/.product(name: "CoreKit", package: "CoreKit"),/' SharedKit/Package.swift
check "a Kit declared with .product counts as a Kit dependency" 0 "follow the layer rules"

new_tree
make_kit AKit "SharedKit CoreKit" "TestSupportKit" "BKit"
echo "internal import BKit" >> AKit/Sources/AKit/AKit.swift
check "a Kit declared with .product follows the layer rules" 1 "AKit depends on BKit: feature Kits never depend on each other"

new_tree
sed -i '' 's/\.package(product: "TestSupportKit", type: .runtime),/&\
        .package(product: "BKit", type: .runtime),/' Project.swift
echo "import BKit" >> AKit/Tests/AKitTests/AKitTests.swift
check "a Project.swift test target is checked too" 1 "Project.swift: AKitTests depends on BKit: feature Kits never depend on each other"

new_tree
make_kit AKit "SharedKit CoreKit BKit" "TestSupportKit"
echo "exception AKit BKit some-ticket" >> .dev/kit-dependencies.txt
check "an exception lets its offender through" 0 "follow the layer rules"

new_tree
echo "exception AKit BKit some-ticket" >> .dev/kit-dependencies.txt
check "an exception that is no longer needed fails" 1 "the exception for AKit -> BKit is no longer needed"

# A forbid line keeps one Kit off another whatever the layers allow, on every target of the Kit, and no exception
# lifts it; a line the rules file can't read as a rule fails, naming its line
forbids=".dev/kit-dependencies.txt forbids"
new_tree
echo "forbid SharedKit CoreKit" >> .dev/kit-dependencies.txt
check "a dependency a forbid line forbids fails, though the layers allow it" 1 \
  "SharedKit depends on CoreKit: $forbids SharedKit from depending on CoreKit"

new_tree
echo "forbid AKit TestSupportKit" >> .dev/kit-dependencies.txt
check "a forbid line covers the Kit's test targets" 1 \
  "AKitTests depends on TestSupportKit: $forbids AKit from depending on TestSupportKit"

new_tree
printf 'forbid SharedKit CoreKit\nexception SharedKit CoreKit some-ticket\n' >> .dev/kit-dependencies.txt
check "an exception doesn't lift a forbid line" 1 "SharedKit depends on CoreKit: $forbids SharedKit"

new_tree
echo "forbid SharedKit GoneKit" >> .dev/kit-dependencies.txt
check "a forbid line naming a Kit with no Package.swift fails" 1 \
  "$forbids SharedKit -> GoneKit, but GoneKit has no Package.swift"

new_tree
echo "forbids SharedKit CoreKit" >> .dev/kit-dependencies.txt
check "a line of a kind the rules don't have fails, naming its line" 1 \
  ".dev/kit-dependencies.txt:11: \"forbids SharedKit CoreKit\" isn't a rule"

new_tree
echo "layer DKit" >> .dev/kit-dependencies.txt
check "a rule missing a word fails" 1 ".dev/kit-dependencies.txt:11: \"layer DKit\" isn't a rule"

# A test target a helper names, as "\(kit)Tests" in a loop: Tuist's evaluated manifest names it, and its rules are
# checked; without Tuist, the check fails naming it, since its rules can't be checked
new_tree
cat > Project.swift << 'EOF'
let kits = ["AKit"]
let project = Project(targets: kits.map { kit in
  .target(name: "\(kit)Tests", product: .unitTests, sources: ["\(kit)/Tests/\(kit)Tests/**"], dependencies: [])
})
EOF
cat > "$BIN/dump.json" << 'EOF'
{"targets": [{"name": "AKitTests", "product": "unit_tests",
  "sources": {"globs": [{"glob": {"pathString": "AKit/Tests/AKitTests/**", "type": "relativeToManifest"}}]},
  "dependencies": [{"package": {"product": "AKit", "type": {"runtime": {}}}},
    {"package": {"product": "TestSupportKit", "type": {"runtime": {}}}},
    {"package": {"product": "BKit", "type": {"runtime": {}}}}]}]}
EOF
echo "import BKit" >> AKit/Tests/AKitTests/AKitTests.swift
chmod +x "$BIN/tuist"
TUIST_DUMP="$BIN/dump.json" check "a test target a helper names is read from Tuist's evaluated manifest, and checked" 1 \
  "Project.swift: AKitTests depends on BKit: feature Kits never depend on each other"
check "a manifest Tuist can't read fails the check, saying why" 1 \
  "Project.swift: tuist dump project couldn't read it, so its test targets can't be checked: The manifest does not compile"
chmod -x "$BIN/tuist"
check "without Tuist, a test target whose name isn't a literal fails the check, named" 1 \
  'Project.swift: a unit test target named by "\(kit)Tests", which only Tuist reads'
mkdir -p Tuist/ProjectDescriptionHelpers
printf 'func kitTests() -> Target {\n  .target(name: "AKitTests", product: .unitTests)\n}\n' > Tuist/ProjectDescriptionHelpers/Kits.swift
check "without Tuist, a helper that declares test targets fails the check, named" 1 \
  "Tuist/ProjectDescriptionHelpers/Kits.swift declares unit test targets, which only Tuist reads"

# A dependency list read to its own closing bracket, past a condition's nested one, and a .target(name:) among
# a target's dependencies is one of them, not the start of another target
new_tree
sed -i '' 's/^        "CoreKit",$/        .target(name: "CoreKit", condition: .when(platforms: [.iOS])),/' AKit/Package.swift
check "a dependency list with nested brackets and a .target(name:) dependency is read whole" 0 "follow the layer rules"

# A library declared apart, beside a test target declared inline in the targets list: each is a target of its own,
# whatever its depth, and the test target's rules are checked
new_tree
cat > AKit/Package.swift << 'EOF'
// swift-tools-version: 6.0
import PackageDescription

let library: Target = .target(name: "AKit", dependencies: ["SharedKit", "CoreKit"])

let package = Package(
  name: "AKit",
  dependencies: [
    .package(path: "../SharedKit"), .package(path: "../CoreKit"), .package(path: "../TestSupportKit"),
    .package(path: "../BKit"),
  ],
  targets: [library, .testTarget(name: "AKitTests", dependencies: ["AKit", "TestSupportKit", "BKit"])]
)
EOF
echo "import BKit" >> AKit/Tests/AKitTests/AKitTests.swift
check "a test target declared inline beside a library declared apart is checked too" 1 \
  "AKitTests depends on BKit: feature Kits never depend on each other"

# Kits are a convention: a project with none and no rules has nothing to check, and Kits without their rules fail
new_tree
rm -rf ./*Kit .dev/kit-dependencies.txt
check "a tree with no Kit and no rules skips the check" 0 "so the Kit dependency check is skipped"

new_tree
rm .dev/kit-dependencies.txt
check "Kits without their rules fail, naming the file" 1 ".dev/kit-dependencies.txt is missing, so 6 Kit(s) have no layer rules, AKit among them"

# The help names the rules' file by the config's key, since a project's config may name another, and gives each
# rule's words, so no session reads them from the source
new_tree
help="$(./Scripts/kit-deps.sh --help 2>&1)"
missing=""
for words in "./Scripts/dev config kitDependencies prints" "layer <Kit> <layer>" "wrapper <Module> <Kit>" \
  "test-only <Kit>" "exception <Target> <Kit>" "forbid <Kit> <Kit>" "starts with #"; do
  grep -qF -- "$words" <<< "$help" || missing="$missing \"$words\""
done
if [ -n "$missing" ]; then
  echo "FAIL: the help says how to print the rules' file, and gives each rule's words (missing:$missing)"
  failures=$((failures + 1))
else
  echo "ok:   the help says how to print the rules' file, and gives each rule's words"
fi

echo ""
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All kit-deps.sh tests passed"
