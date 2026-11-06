#!/bin/bash
# Regression tests for build.sh, test.sh and analyze.sh on a project as Xcode makes it, unlike the sample app the
# other suites carry: an iPhone app with no Kits, no workspace, no Tuist manifest and no lint or format config, on
# Xcode's default scheme and configuration
#
# Usage: ./Scripts/tests/test-xcode-project.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
status=0
# The tool the stand-in's copies of the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

REPO="$TMP/lantern"

# configure '<fields>': the stand-in's config, the app's name and bundle id with these fields after them
configure() {
  printf '{"project": {"name": "Lantern", "bundleID": "com.example.lantern"%s}}\n' "$1" > "$REPO/.dev/config.json"
}

# schemes <name>...: the schemes the stand-in's xcodebuild lists
schemes() {
  printf '%s\n' "$@" > "$TMP/schemes"
}

# The stand-in: a new app as Xcode makes it, whose Xcode project git tracks, since no Tuist generates it, with one
# view, a thin package with no tests, as the template starts, and the shims. It's committed as origin/main, with a
# branch off it checked out, as a ticket's worktree is
mkdir -p "$REPO/Lantern.xcodeproj" "$REPO/Lantern" "$REPO/Scripts/Tool" "$REPO/.dev" "$TMP/bin" "$TMP/home"
echo '// !$*UTF8*$!' > "$REPO/Lantern.xcodeproj/project.pbxproj"
cat > "$REPO/Lantern/ContentView.swift" <<'EOF'
import SwiftUI

struct ContentView: View {
  var body: some View {
    Text("Lantern")
  }
}
EOF
echo '// swift-tools-version: 6.0' > "$REPO/Scripts/Tool/Package.swift"
cp "$SCRIPTS/dev" "$SCRIPTS/build.sh" "$SCRIPTS/test.sh" "$SCRIPTS/analyze.sh" "$REPO/Scripts/"
configure ''
git init --quiet -b main "$REPO"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b feat/plain

# The stand-ins, first on the PATH, each recording its call in calls.log. xcodebuild lists a project as Xcode
# 27.2 does, with its targets and configurations before the schemes in $TMP/schemes, and builds nothing
cat > "$TMP/listing" <<'EOF'
Information about project "Lantern":
    Targets:
        Lantern
        LanternTests

    Build Configurations:
        Debug
        Release

    If no build configuration is specified and -scheme is not passed then "Release" is used.

    Schemes:
EOF
cat > "$TMP/bin/xcodebuild" <<EOF
#!/bin/bash
echo "xcodebuild \$*" >> "$TMP/calls.log"
if [ "\${!#}" = "-list" ]; then
  cat "$TMP/listing"
  sed 's/^/        /' "$TMP/schemes"
fi
EOF
# xcrun finds every tool, lists the app's simulator and its test simulator, and reads a build with no warning
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
case "\$1" in
  --find) echo "/usr/bin/\$2" ;;
  simctl)
    [ "\$2 \$3" = "list devices" ] || { echo "unexpected xcrun \$*" >&2; exit 1; }
    cat "$TMP/devices"
    ;;
  xcresulttool) echo '{"warnings": []}' ;;
  swift-format) ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' '    Lantern (11111111-1111-4111-8111-111111111111) (Shutdown)' \
  '    Lantern Tests (22222222-2222-4222-8222-222222222222) (Shutdown)' > "$TMP/devices"
# xcbeautify passes the output through, so the developer's own never reads the stand-ins'
printf '#!/bin/bash\necho "xcbeautify $*" >> "%s/calls.log"\nexec cat\n' "$TMP" > "$TMP/bin/xcbeautify"
# mise runs the pinned tool from the PATH, so the tools are these stand-ins, not the computer's
cat > "$TMP/bin/mise" <<EOF
#!/bin/bash
echo "mise \$*" >> "$TMP/calls.log"
case "\$1" in
  exec) shift 2; exec "\$@" ;;
  install) ;;
  *) echo "unexpected mise \$*" >&2; exit 1 ;;
esac
EOF
printf '#!/bin/bash\necho "swiftlint $*" >> "%s/calls.log"\n' "$TMP" > "$TMP/bin/swiftlint"
chmod +x "$TMP"/bin/*

# run <script> [<argument>...]: that script of the stand-in, from its root, with the stand-ins first on the PATH,
# a HOME of its own, and calls.log emptied first
run() {
  local script="$1"
  shift
  : > "$TMP/calls.log"
  (cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" "./Scripts/$script" "$@") > "$TMP/output" 2>&1
  status=$?
}

# called <ERE>: whether a stand-in logged a call that matches it whole
called() {
  grep -qxE "$1" "$TMP/calls.log"
}

pass() {
  echo "ok:   $1"
}

fail() {
  echo "FAIL: $1"
  echo "    exit $status"
  sed 's/^/    /' "$TMP/output"
  echo "    calls:"
  sed 's/^/      /' "$TMP/calls.log"
  failures=$((failures + 1))
}

# expect <name> <condition>: passes when the condition, a bash expression evaluated whole, holds, and shows the
# last run's output and calls otherwise
expect() {
  if eval "$2"; then
    pass "$1"
  else
    fail "$1"
  fi
}

# Xcode's defaults: the Xcode project, with no workspace, its app's scheme in Debug, on the app's simulator for a
# build and on its test simulator for the tests, with no language or region over the test scheme's
schemes Lantern
run build.sh
expect "build.sh builds the app's scheme in Debug from the Xcode project" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -list" \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111 -resultBundlePath [^ ]+\.xcresult build"'
run test.sh
expect "test.sh runs the app's scheme in Debug on its test simulator, in the scheme's language and region" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS Simulator,id=22222222-2222-4222-8222-222222222222 -parallel-testing-enabled YES"'

# --kit reads the Kits with tests from a Tuist manifest, which this project doesn't have
run test.sh --kit Lantern
expect "test.sh --kit refuses a project without a Tuist Project.swift, before any tool runs" '[ "$status" -eq 1 ] \
  && grep -qF -- "--kit reads the Kits with tests from allTestTargets in a Tuist Project.swift" "$TMP/output" \
  && [ ! -s "$TMP/calls.log" ]'

# The Mac: analyze builds for it when asked, and a Mac-only app builds, tests and analyzes there with no option.
# analyze reads its analyzer rules from .swiftlint.yml, which these cases give it
echo 'analyzer_rules: [unused_import]' > "$REPO/.swiftlint.yml"
run analyze.sh --mac
expect "analyze.sh --mac clean-builds the app for the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS clean build" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
configure ', "platforms": ["macos"]'
run build.sh
expect "build.sh builds a Mac-only app for the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS -resultBundlePath [^ ]+\.xcresult build" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
run test.sh
expect "test.sh tests a Mac-only app on the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS -parallel-testing-enabled YES" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
run analyze.sh
expect "analyze.sh analyzes a Mac-only app on the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS clean build" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
rm "$REPO/.swiftlint.yml"

# A scheme the project lacks is refused before any build, naming the keys, and the schemes listed are the
# project's schemes, not its targets
configure ', "scheme": "Lantern Dev"'
run build.sh
missing="Scheme 'Lantern Dev' not found in Lantern.xcodeproj: project.scheme and project.testScheme in .dev/config.json name the schemes the scripts build and test"
expect "build.sh refuses a scheme the Xcode project lacks, naming the keys and listing its schemes" '[ "$status" -eq 1 ] \
  && grep -qF "$missing" "$TMP/output" \
  && [ "$(sed -n "/Available schemes:/,\$p" "$TMP/output" | tail -n +2 | sed "s/^ *//")" = "Lantern" ] \
  && ! called "xcodebuild .* build"'

# Neither the workspace nor the Xcode project: refused before any build, naming both
configure ''
mv "$REPO/Lantern.xcodeproj" "$TMP/Lantern.xcodeproj"
run build.sh
expect "build.sh refuses a checkout with neither the workspace nor the Xcode project, before any build" \
  '[ "$status" -eq 1 ] && grep -qF "Neither Lantern.xcworkspace nor Lantern.xcodeproj is in this checkout" "$TMP/output" \
  && ! grep -q "^xcodebuild" "$TMP/calls.log"'
mv "$TMP/Lantern.xcodeproj" "$REPO/Lantern.xcodeproj"

# The names a project on the defaults before 3.0.0 sets keep its command lines, the workspace's when it has one,
# without the language and region. Last, since it adds the workspace, which goes with the names when it's done
configure ', "scheme": "Lantern Dev", "configuration": "Dev-Debug", "testScheme": "AllTests", "devBundleID": "com.example.lantern.dev"'
mkdir "$REPO/Lantern.xcworkspace"
schemes "Lantern Dev" AllTests
run build.sh
expect "build.sh builds the workspace in the scheme and configuration the config sets" '[ "$status" -eq 0 ] \
  && called "xcodebuild -workspace Lantern\.xcworkspace -scheme Lantern Dev -configuration Dev-Debug -destination platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111 -resultBundlePath [^ ]+\.xcresult build"'
run test.sh
expect "test.sh runs the test scheme the config sets, in its configuration, with no language or region" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -workspace Lantern\.xcworkspace -scheme AllTests -configuration Dev-Debug -destination platform=iOS Simulator,id=22222222-2222-4222-8222-222222222222 -parallel-testing-enabled YES"'
rmdir "$REPO/Lantern.xcworkspace"
configure ''
schemes Lantern

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All Xcode project tests passed"
else
  echo "$failures Xcode project test(s) failed"
  exit 1
fi
