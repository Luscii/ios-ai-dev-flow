#!/bin/bash
# Regression tests for build.sh, test.sh, analyze.sh and check.sh on a project as Xcode makes it, unlike the sample
# app the other suites carry: an iPhone app with no Kits, no workspace, no Tuist manifest and no lint or format
# config, on Xcode's default scheme and configuration. Then clean.sh, clean-packages.sh, format.sh and
# local-pipeline.sh, which stay in their checkout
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
# view and a model named Project.swift, a thin package with no tests, as the template starts, and the shims. It's
# committed as origin/main, with a branch off it checked out, as a ticket's worktree is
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
echo 'struct Project {}' > "$REPO/Lantern/Project.swift"
echo '// swift-tools-version: 6.0' > "$REPO/Scripts/Tool/Package.swift"
cp "$SCRIPTS/dev" "$SCRIPTS/build.sh" "$SCRIPTS/test.sh" "$SCRIPTS/analyze.sh" "$SCRIPTS/check.sh" "$SCRIPTS/clean.sh" \
  "$SCRIPTS/clean-packages.sh" "$SCRIPTS/format.sh" "$SCRIPTS/local-pipeline.sh" "$REPO/Scripts/"
configure ''
git init --quiet -b main "$REPO"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b feat/plain

# The stand-ins, first on the PATH, each recording its call in calls.log. xcodebuild lists a project as Xcode
# 27.2 does, with its targets and configurations before the schemes in $TMP/schemes, and builds nothing. A test
# run boots its simulator, and with $TMP/test-waits sleeps through this suite's own sleep. With $TMP/test-fails,
# it fails as one with a failed test does, leaving the result bundle the file names, if any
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
if [ "\$1" = test ]; then
  udid="\$(sed -n 's/.*id=\\([0-9A-F-]*\\).*/\\1/p' <<< "\$*")"
  [ -z "\$udid" ] || sed -i '' "s/(\$udid) (Shutdown)/(\$udid) (Booted)/" "$TMP/devices"
  [ ! -e "$TMP/test-waits" ] || exec "$TMP/test-sleep" 60
fi
if [ "\$1" = test ] && [ -e "$TMP/test-fails" ]; then
  [ -s "$TMP/test-fails" ] && rm -rf "\$(cat "$TMP/test-fails")" && mkdir -p "\$(cat "$TMP/test-fails")"
  exit 65
fi
EOF
# xcrun finds every tool, lists the app's simulator and its test simulator, creates one, shuts one down, or with
# $TMP/shutdown-hangs never does, and with $TMP/shutdown-hangs-once not the first time, reads a build with no
# warning, and its
# swift-format marks each file it's given once, so a formatted file shows
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
case "\$1" in
  --find) echo "/usr/bin/\$2" ;;
  simctl)
    case "\$2 \$3" in
      "list devices")
        if [[ " \$* " == *" --json "* ]]; then
          awk 'BEGIN { printf "{\"devices\": {\"com.apple.CoreSimulator.SimRuntime.iOS-27-0\": [" }
            match(\$0, /\([0-9A-F-]+\) \(/) {
              printf "%s{\"name\": \"%s\", \"udid\": \"%s\", \"isAvailable\": true, ", sep, substr(\$0, 5, RSTART - 6), substr(\$0, RSTART + 1, 36)
              printf "\"deviceTypeIdentifier\": \"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro\"}"; sep = ", " }
            END { print "]}}" }' "$TMP/devices"
        else
          cat "$TMP/devices"
        fi
        ;;
      "create "*)
        # Slow enough for two runs started together to both find no simulator, were nothing to keep them apart
        sleep 0.5
        udid="\$(printf '77777777-7777-4777-8777-%012d' "\$(wc -l < "$TMP/devices")")"
        echo "    \$3 (\$udid) (Shutdown)" >> "$TMP/devices"
        echo "\$udid"
        ;;
      "shutdown "*)
        [ ! -e "$TMP/shutdown-hangs" ] || exec "$TMP/test-sleep" 60
        if [ -e "$TMP/shutdown-hangs-once" ]; then
          rm "$TMP/shutdown-hangs-once"
          exec "$TMP/test-sleep" 60
        fi
        sed -i '' "s/(\$3) (Booted)/(\$3) (Shutdown)/" "$TMP/devices"
        ;;
      *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
    esac
    ;;
  xcresulttool)
    if [ "\$3" = test-results ]; then
      cat "$TMP/failures.json"
    else
      cat "$TMP/warnings.json" 2> /dev/null || echo '{"warnings": []}'
    fi
    ;;
  swift-format)
    for file in "\$@"; do
      case "\$file" in *.swift) grep -qx '// formatted' "\$file" || echo '// formatted' >> "\$file" ;; esac
    done
    ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
# Another app's simulators, whose names end with this one's, listed after them, so a build or a test that took a
# longer name for its own runs on the wrong UDID
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' '    Lantern (11111111-1111-4111-8111-111111111111) (Shutdown)' \
  '    Lantern Tests (22222222-2222-4222-8222-222222222222) (Shutdown)' \
  '    MiniLantern (33333333-3333-4333-8333-333333333333) (Shutdown)' \
  '    MiniLantern Tests (44444444-4444-4444-8444-444444444444) (Shutdown)' > "$TMP/devices"
# xcbeautify passes the output through, so the developer's own never reads the stand-ins'
printf '#!/bin/bash\necho "xcbeautify $*" >> "%s/calls.log"\nexec cat\n' "$TMP" > "$TMP/bin/xcbeautify"
# mise runs the pinned tool from the PATH, so the tools are these stand-ins, not the computer's, in the folder it
# records. Like SwiftFormat and SwiftLint, it refuses a --config naming no file, with SwiftFormat's status and
# message, and the tool $FAILING names fails
cat > "$TMP/bin/mise" <<EOF
#!/bin/bash
echo "mise \$* (in \${PWD##*/})" >> "$TMP/calls.log"
case "\$1" in
  exec)
    shift 2
    [ "\$1" = "\${FAILING:-}" ] && exit 1
    previous=""
    for argument in "\$@"; do
      if [ "\$previous" = "--config" ] && [ ! -e "\$argument" ]; then
        echo "Specified config file does not exist" >&2
        exit 70
      fi
      previous="\$argument"
    done
    exec "\$@"
    ;;
  install) ;;
  *) echo "unexpected mise \$*" >&2; exit 1 ;;
esac
EOF
# SwiftLint records its call, and fails with the error $SWIFTLINT_ERROR gives, on stderr with its status
printf '#!/bin/bash\necho "swiftlint $*" >> "%s/calls.log"\n[ -z "${SWIFTLINT_ERROR:-}" ] || { echo "$SWIFTLINT_ERROR" >&2; exit 1; }\n' \
  "$TMP" > "$TMP/bin/swiftlint"
# The other tools record their calls and pass, and pgrep finds Xcode running, so a command that quit it would call
# killall, which only records its call
for tool in swiftformat swiftgen sourcery tuist killall; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/calls.log"\n' "$tool" "$TMP" > "$TMP/bin/$tool"
done
printf '#!/bin/bash\nexit 0\n' > "$TMP/bin/pgrep"
chmod +x "$TMP"/bin/*

# run <script> [<argument>...]: that script of the stand-in, or of the checkout CHECKOUT names, from its root, with
# the stand-ins first on the PATH, a HOME of its own, and calls.log emptied first
run() {
  local script="$1"
  shift
  : > "$TMP/calls.log"
  (cd "${CHECKOUT:-$REPO}" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" "./Scripts/$script" "$@") \
    > "$TMP/output" 2>&1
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
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111 -resultBundlePath [^ ]+\.xcresult -derivedDataPath [^ ]+/dev-flow-gate/Lantern-[0-9a-f]{12} COMPILER_INDEX_STORE_ENABLE=NO build"'
# The zero-warnings gate builds into its own DerivedData, which it keeps only while its last build left no
# warning, since an incremental build lists only the warnings of the files it recompiles
GATE="$(ls -d "$TMP/home/Library/Developer/Xcode/DerivedData/dev-flow-gate/Lantern-"* 2> /dev/null | head -n 1)"
# A tool that made no gate folder leaves the cases a path in the stand-in's folder, so none writes elsewhere
GATE="${GATE:-$TMP/no-gate}"
expect "build.sh builds into the gate's own DerivedData, and keeps it once its build is verified clean" \
  '[ -n "$GATE" ] && [ -d "$GATE" ] && [ ! -e "$GATE/.dev-flow-gate-unverified" ]'
echo '{"warnings": [{"message": "Variable was never used"}]}' > "$TMP/warnings.json"
run build.sh
rm "$TMP/warnings.json"
expect "A gate build that warns fails, and deletes the gate's folder, so the next one starts clean" \
  '[ "$status" -eq 1 ] && grep -qF "Variable was never used" "$TMP/output" && [ ! -e "$GATE" ]'
mkdir -p "$GATE" && touch "$GATE/.dev-flow-gate-unverified" "$GATE/stale"
run build.sh
expect "A folder an unverified build left, interrupted, is deleted before the next gate build" '[ "$status" -eq 0 ] \
  && grep -qF "wasn'"'"'t verified clean, so this one starts from scratch" "$TMP/output" && [ ! -e "$GATE/stale" ] \
  && [ -d "$GATE" ] && [ ! -e "$GATE/.dev-flow-gate-unverified" ]'
# --products prints where build.sh builds, for validate-ui's simctl install, and builds nothing. The stand-in's
# xcodebuild makes no products, so they're made here
run build.sh --products
expect "build.sh --products fails while the gate holds no products" \
  '[ "$status" -eq 1 ] && grep -qF "build.sh has no verified build in $GATE yet" "$TMP/output"'
mkdir -p "$GATE/Build/Products"
run build.sh --products
expect "build.sh --products prints the gate's Build/Products alone, and builds nothing" \
  '[ "$status" -eq 0 ] && [ "$(cat "$TMP/output")" = "$GATE/Build/Products" ] && [ ! -s "$TMP/calls.log" ]'
touch "$GATE/.dev-flow-gate-unverified"
run build.sh --products
expect "and fails while the gate's last build isn't verified clean" \
  '[ "$status" -eq 1 ] && grep -qF "has no verified build" "$TMP/output"'
rm "$GATE/.dev-flow-gate-unverified"
run build.sh --products --mac
expect "and takes no other option" '[ "$status" -eq 1 ] && grep -qF "takes no other option" "$TMP/output"'
python3 -c 'import fcntl, sys, time; f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(2)' \
  "$GATE.lock" "$TMP/held" &
holder=$!
while [ ! -e "$TMP/held" ]; do sleep 0.1; done
run build.sh
wait "$holder"
rm "$TMP/held"
expect "A gate build waits for another one in the same checkout" \
  '[ "$status" -eq 0 ] && grep -qF "Waiting for this checkout" "$TMP/output"'

run test.sh
expect "test.sh runs the app's scheme in Debug on its test simulator, in the scheme's language and region" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS Simulator,id=22222222-2222-4222-8222-222222222222 -parallel-testing-enabled NO" \
  && ! grep -q "^xcrun xcresulttool" "$TMP/calls.log" && ! grep -qF "Why the tests failed" "$TMP/output"'

# A failing run says why each test failed, from the result bundle xcodebuild left in the checkout's DerivedData,
# which stays where its log names it. An earlier run's bundle is never read
LOGS="$TMP/home/Library/Developer/Xcode/DerivedData/Lantern-tests/Logs/Test"
mkdir -p "$LOGS/Test-earlier.xcresult"
touch -t 202601010000 "$LOGS/Test-earlier.xcresult"
/usr/libexec/PlistBuddy -c "Add :WorkspacePath string $REPO/Lantern.xcodeproj" "$(dirname "$(dirname "$LOGS")")/info.plist" \
  > /dev/null
cat > "$TMP/failures.json" <<'EOF'
{"failedTests": 2, "testFailures": [
  {"testName": "The lamp lights", "testIdentifierString": "LampTests/`The lamp lights`()",
   "failureText": "Expectation failed: problems.isEmpty\nproblems → [\"The wick is wet\"]"},
  {"testName": "testOld()", "testIdentifierString": "OldTests/testOld()", "failureText": "Issue recorded: No oil"}]}
EOF
why_failed() {
  grep -A4 -xF "Why the tests failed:" "$TMP/output"
}
WHY='Why the tests failed:
  LampTests/`The lamp lights`(): Expectation failed: problems.isEmpty
    problems → ["The wick is wet"]
  OldTests/testOld(): Issue recorded: No oil'
echo "$LOGS/Test-this-run.xcresult" > "$TMP/test-fails"
run test.sh
expect "A failing test.sh prints each failed test with its failure text, before its last line" \
  '[ "$status" -eq 65 ] && [ "$(why_failed | head -n 4)" = "$WHY" ] \
  && why_failed | tail -n 1 | grep -qF "Tests failed (exit code: 65)" \
  && called "xcrun xcresulttool get test-results summary --path $LOGS/Test-this-run\.xcresult" \
  && [ "$(grep -c "^xcrun xcresulttool" "$TMP/calls.log")" -eq 1 ] && [ -d "$LOGS/Test-this-run.xcresult" ]'
mv "$TMP/bin/xcbeautify" "$TMP/xcbeautify"
PATH="/usr/bin:/bin:/usr/sbin:/sbin" run test.sh
mv "$TMP/xcbeautify" "$TMP/bin/xcbeautify"
expect "It prints them without xcbeautify too" \
  '[ "$status" -eq 65 ] && grep -qF "xcbeautify not found" "$TMP/output" && [ "$(why_failed | head -n 4)" = "$WHY" ]'
rm -rf "$LOGS/Test-this-run.xcresult"
: > "$TMP/test-fails"
run test.sh
expect "A failing run that left no result bundle, as one that didn't compile, lists no failure and exits as xcodebuild did" \
  '[ "$status" -eq 65 ] && ! grep -q "^xcrun xcresulttool" "$TMP/calls.log" \
  && ! grep -qF "Why the tests failed" "$TMP/output" && grep -qF "Tests failed (exit code: 65)" "$TMP/output"'
rm -rf "$TMP/test-fails" "$TMP/home/Library/Developer/Xcode/DerivedData/Lantern-tests"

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
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS -resultBundlePath [^ ]+\.xcresult -derivedDataPath [^ ]+/dev-flow-gate/Lantern-[0-9a-f]{12} COMPILER_INDEX_STORE_ENABLE=NO build" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
run test.sh
expect "test.sh tests a Mac-only app on the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS -parallel-testing-enabled NO" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
run analyze.sh
expect "analyze.sh analyzes a Mac-only app on the Mac, with no simulator" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS clean build" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
rm "$REPO/.swiftlint.yml"

# analyze.sh --changed, with .swiftlint.yml on origin/main for these cases, since a change to it means a full pass.
# A full pass names no file. analyze.sh's stays quiet, and the one --changed falls back to says how many it analyzed
quiet_pass="swiftlint analyze --config \.swiftlint\.yml --strict --quiet --compiler-log-path [^ ]+"
full_pass="swiftlint analyze --config \.swiftlint\.yml --strict --compiler-log-path [^ ]+"
base="$(git -C "$REPO" rev-parse HEAD)"
echo 'analyzer_rules: [unused_import]' > "$REPO/.swiftlint.yml"
git -C "$REPO" add .swiftlint.yml
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q -m "lint config"
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
run analyze.sh
expect "analyze.sh with no option stays the quiet full pass" '[ "$status" -eq 0 ] && called "$quiet_pass"'
run analyze.sh --changed
expect "analyze.sh --changed passes before any build on a branch that changed no Swift file" '[ "$status" -eq 0 ] \
  && grep -qF "No Swift file changed, so analyze is skipped" "$TMP/output" && ! grep -q "^xcodebuild" "$TMP/calls.log" \
  && ! grep -q "swiftlint" "$TMP/calls.log"'
echo '// changed' >> "$REPO/Lantern/ContentView.swift"
run analyze.sh --changed
expect "analyze.sh --changed clean-builds, then names the changed file by its absolute path, and isn't quiet" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=macOS clean build" \
  && called "swiftlint analyze --config \.swiftlint\.yml --strict --force-exclude --compiler-log-path [^ ]+ /[^ ]*/lantern/Lantern/ContentView\.swift"'
FAILING=swiftlint run analyze.sh --changed
expect "analyze.sh --changed fails on a violation" '[ "$status" -eq 1 ] && grep -qF "Analyzer found violations" "$TMP/output"'
SWIFTLINT_ERROR="Error: No lintable files found at paths: 'x'" run analyze.sh --changed
expect "analyze.sh --changed passes when the config excludes every changed Swift file, and says so" '[ "$status" -eq 0 ] \
  && grep -qF "The config excludes every changed Swift file" "$TMP/output" && ! grep -qF "No lintable" "$TMP/output"'
SWIFTLINT_ERROR="Error: Could not read the config" run analyze.sh --changed
expect "analyze.sh --changed fails on any other error of SwiftLint, and shows it" '[ "$status" -eq 1 ] \
  && grep -qF "Error: Could not read the config" "$TMP/output"'
echo '# changed' >> "$REPO/.swiftlint.yml"
run analyze.sh --changed
expect "analyze.sh --changed runs the full pass when .swiftlint.yml changed, and says why" '[ "$status" -eq 0 ] \
  && called "$full_pass" && grep -qF "mise.toml or .swiftlint.yml changed, so this is a full pass" "$TMP/output"'
git -C "$REPO" update-ref -d refs/remotes/origin/main
run analyze.sh --changed
expect "analyze.sh --changed runs the full pass with no origin/main, and says why" '[ "$status" -eq 0 ] \
  && called "$full_pass" && grep -qF "origin/main not found, so this is a full pass" "$TMP/output"'
git -C "$REPO" reset -q --hard "$base"
git -C "$REPO" update-ref refs/remotes/origin/main "$base"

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
  && called "xcodebuild -workspace Lantern\.xcworkspace -scheme Lantern Dev -configuration Dev-Debug -destination platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111 -resultBundlePath [^ ]+\.xcresult -derivedDataPath [^ ]+/dev-flow-gate/Lantern-[0-9a-f]{12} COMPILER_INDEX_STORE_ENABLE=NO build"'
run test.sh
expect "test.sh runs the test scheme the config sets, in its configuration, with no language or region" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -workspace Lantern\.xcworkspace -scheme AllTests -configuration Dev-Debug -destination platform=iOS Simulator,id=22222222-2222-4222-8222-222222222222 -parallel-testing-enabled NO"'
rmdir "$REPO/Lantern.xcworkspace"
configure ''
schemes Lantern

# check passes a project without Kits, generators, or lint and format configs: each step skips what the project
# lacks, SwiftLint's defaults lint the files format formats, no tool gets a --config, and a Project.swift that isn't
# Tuist's is formatted like any other file
run check.sh --all
exclude='\*\*/SourceryTemplates/\*\*,\*\*/Generated/\*\*,\*\*/\.build/\*\*,\*\*/cli-build/\*\*,\*\*/build/\*\*'
expect "check.sh --all skips what the project lacks, and passes no tool a config it doesn't have" '[ "$status" -eq 0 ] \
  && grep -qF "No swiftgen.yml at the root or in a top-level folder, so SwiftGen is skipped" "$TMP/output" \
  && grep -qF "No .sourcery.yml at the root or in a Kit, so Sourcery is skipped" "$TMP/output" \
  && grep -qF "No *Kit/Package.swift and no .dev/kit-dependencies.txt, so the Kit dependency check is skipped" "$TMP/output" \
  && ! grep -q -- "--config" "$TMP/calls.log" && [ "$(grep -c "^mise exec -- swiftlint " "$TMP/calls.log")" = 1 ] \
  && called "mise exec -- swiftlint --strict --quiet( \./[^ ]+)+ \(in lantern\)" \
  && called "mise exec -- swiftformat \. --quiet --exclude $exclude \(in lantern\)" \
  && grep -q "^xcrun swift-format format --in-place .*\./Lantern/Project\.swift" "$TMP/calls.log"'
git -C "$REPO" checkout --quiet -- .
echo "// An edit" >> "$REPO/Lantern/ContentView.swift"
run check.sh
expect "check.sh formats only the Swift file changed since origin/main" '[ "$status" -eq 0 ] \
  && called "xcrun swift-format format --in-place Lantern/ContentView\.swift" \
  && ! grep -q "^xcrun swift-format format .*Project\.swift" "$TMP/calls.log"'
git -C "$REPO" checkout --quiet -- .
# A swiftgen.yml at the root runs SwiftGen there, and a generator that fails fails check
echo "strings: []" > "$REPO/swiftgen.yml"
run check.sh --all
expect "SwiftGen runs from a root swiftgen.yml" \
  '[ "$status" -eq 0 ] && called "mise exec -- swiftgen --config swiftgen\.yml \(in lantern\)"'
FAILING=swiftgen run check.sh --all
expect "a SwiftGen that fails fails check" '[ "$status" -eq 1 ] && grep -qF "SwiftGen failed for the root" "$TMP/output"'
rm "$REPO/swiftgen.yml"
echo "sources: [Lantern]" > "$REPO/.sourcery.yml"
FAILING=sourcery run check.sh --all
expect "a Sourcery that fails fails check" '[ "$status" -eq 1 ] && grep -qF "Failed to run Sourcery for ." "$TMP/output"'
rm "$REPO/.sourcery.yml"
mkdir -p "$REPO/VideoRoom"
echo "sources: [Sources]" > "$REPO/VideoRoom/.sourcery.yml"
run check.sh --all
expect "check --all runs Sourcery for a top-level folder with a configuration, whatever its name" \
  '[ "$status" -eq 0 ] && grep -E "sourcery" "$TMP/calls.log" | grep -q "VideoRoom"'
rm -rf "$REPO/VideoRoom"
git -C "$REPO" checkout --quiet -- .

# clean, clean-packages, format and local-pipeline stay in their checkout: run in the main checkout, they leave a
# worktree in .worktrees/ as it was, its DerivedData folder included, and quit no Xcode. Both checkouts have a
# package's build folder, a Package.resolved in the Xcode project that git doesn't track, and their Swift files, and
# the main checkout pins its packages in a Package.resolved it commits
OTHER="$REPO/.worktrees/other"
DERIVED="$TMP/home/Library/Developer/Xcode/DerivedData"
RESOLVED="Lantern.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
echo ".worktrees/" >> "$REPO/.git/info/exclude"
git -C "$REPO" worktree add --quiet -b feat/other "$OTHER" origin/main
echo '{}' > "$REPO/Package.resolved"
git -C "$REPO" add Package.resolved
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q -m "Pin the packages"
for checkout in "$REPO" "$OTHER"; do
  mkdir -p "$checkout/Vendor/.build/debug" "$checkout/$(dirname "$RESOLVED")"
  echo "build" > "$checkout/Vendor/.build/debug/build.db"
  echo '{}' > "$checkout/$RESOLVED"
done
# derived_data <folder> <container>: a DerivedData folder Xcode made for that workspace or Xcode project
derived_data() {
  mkdir -p "$DERIVED/$1"
  /usr/libexec/PlistBuddy -c "Add :WorkspacePath string $2" "$DERIVED/$1/info.plist" > /dev/null
}
derived_data Lantern-main "$REPO/Lantern.xcodeproj"
derived_data Lantern-other "$OTHER/Lantern.xcodeproj"
# other_state: the worktree's files by their checksums, and whether its DerivedData folder is there
other_state() {
  (cd "$OTHER" && find . -path ./.git -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 md5 -r)
  [ -d "$DERIVED/Lantern-other" ] && echo "Lantern-other"
}
before="$(other_state)"
run clean.sh
expect "clean.sh deletes the main checkout's DerivedData and untracked Package.resolved, and nothing of the worktree's" \
  '[ "$status" -eq 0 ] && [ "$(other_state)" = "$before" ] && [ ! -e "$DERIVED/Lantern-main" ] \
  && [ ! -e "$REPO/$RESOLVED" ] && [ -f "$REPO/Lantern.xcodeproj/project.pbxproj" ] && [ -f "$REPO/Package.resolved" ]'
run clean-packages.sh
expect "clean-packages.sh deletes the main checkout's .build folders, and not the worktree's" \
  '[ "$status" -eq 0 ] && [ "$(other_state)" = "$before" ] && [ ! -e "$REPO/Vendor/.build" ]'
run format.sh
expect "format.sh formats the main checkout's files, and none of the worktree's" '[ "$status" -eq 0 ] \
  && [ "$(other_state)" = "$before" ] && grep -qx "// formatted" "$REPO/Lantern/ContentView.swift" \
  && ! grep "^xcrun swift-format" "$TMP/calls.log" | grep -qF ".worktrees/"'
run local-pipeline.sh
expect "local-pipeline.sh runs in the main checkout alone, and quits no Xcode" \
  '[ "$status" -eq 0 ] && [ "$(other_state)" = "$before" ] && ! grep -q "^killall" "$TMP/calls.log"'
derived_data Lantern-main "$REPO/Lantern.xcodeproj"
CHECKOUT="$OTHER" run clean.sh
expect "clean.sh in the worktree deletes its own DerivedData, and not the main checkout's" \
  '[ "$status" -eq 0 ] && [ -d "$DERIVED/Lantern-main" ] && [ ! -e "$DERIVED/Lantern-other" ]'
git -C "$REPO" worktree remove --force "$OTHER"
git -C "$REPO" branch --quiet -D feat/other
git -C "$REPO" reset --quiet --hard HEAD~1
rm -rf "$REPO/Vendor" "$REPO/Lantern.xcodeproj/project.xcworkspace" "$REPO/.worktrees" "$DERIVED"
expect "clean.sh deletes the main checkout's build gate folder too" '[ -n "$GATE" ] && [ ! -e "$GATE" ]'

# A test run takes one simulator, its checkout's own, and leaves it as it found it: one it booted is shut down
# again, however the run ends
TESTS="22222222-2222-4222-8222-222222222222"
# state_of <udid>: the stand-in's state of that simulator
state_of() {
  sed -n "s/.*($1) (\(.*\))\$/\1/p" "$TMP/devices"
}
run test.sh
expect "test.sh shuts down the test simulator its run booted" '[ "$status" -eq 0 ] \
  && called "xcrun simctl shutdown $TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ]'
touch "$TMP/test-fails"
run test.sh
expect "A failing run shuts it down too, and exits as xcodebuild did" '[ "$status" -eq 65 ] \
  && called "xcrun simctl shutdown $TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ]'
rm "$TMP/test-fails"
sed -i '' "s/($TESTS) (Shutdown)/($TESTS) (Booted)/" "$TMP/devices"
run test.sh
expect "A simulator booted before the run stays booted" '[ "$status" -eq 0 ] \
  && ! grep -q "^xcrun simctl shutdown" "$TMP/calls.log" && [ "$(state_of "$TESTS")" = "Booted" ]'
sed -i '' "s/($TESTS) (Booted)/($TESTS) (Shutdown)/" "$TMP/devices"
run test.sh --simulator Lantern
expect "A simulator named with --simulator follows the same rule" '[ "$status" -eq 0 ] \
  && called "xcrun simctl shutdown 11111111-1111-4111-8111-111111111111"'
run test.sh --mac
expect "A run on the Mac shuts nothing down" '[ "$status" -eq 0 ] && ! grep -q "^xcrun simctl shutdown" "$TMP/calls.log"'

# A worktree's tests run on its own test simulator, so two worktrees' runs never share one
OTHER_TESTS="66666666-6666-4666-8666-666666666666"
git -C "$REPO" worktree add --quiet -b feat/other "$OTHER" origin/main
printf '%s\n' '    Lantern other (55555555-5555-4555-8555-555555555555) (Shutdown)' \
  "    Lantern other Tests ($OTHER_TESTS) (Shutdown)" >> "$TMP/devices"
CHECKOUT="$OTHER" run test.sh
expect "In a worktree, test.sh runs on the worktree's own test simulator, and shuts it down" '[ "$status" -eq 0 ] \
  && grep -q "^xcodebuild test .*id=$OTHER_TESTS -parallel-testing-enabled NO\$" "$TMP/calls.log" \
  && called "xcrun simctl shutdown $OTHER_TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ]'
git -C "$REPO" worktree remove --force "$OTHER"
git -C "$REPO" branch --quiet -D feat/other

# One run at a time on a simulator, and an interrupted one still shuts it down, exits, and frees the lock
ln -s /bin/sleep "$TMP/test-sleep"
# interrupted <signal>: a test.sh interrupted with that signal once its xcodebuild runs, then how it left things
interrupted() {
  : > "$TMP/calls.log"
  touch "$TMP/test-waits"
  (cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" DEV_FLOW_SHUTDOWN_TIMEOUT=2 \
    ./Scripts/test.sh > "$TMP/output" 2>&1) &
  local runner=$!
  for _ in $(seq 300); do
    grep -q "^xcodebuild test" "$TMP/calls.log" && [ "$(state_of "$TESTS")" = "Booted" ] && break
    sleep 0.1
  done
  kill "-$1" "$runner"
  wait "$runner"
  status=$?
  rm "$TMP/test-waits"
}
for signal in INT TERM; do
  started=$SECONDS
  interrupted "$signal"
  expect "A run interrupted by SIG$signal stops xcodebuild, shuts its simulator down and exits with 130" \
    '[ "$status" -eq 130 ] && called "xcrun simctl shutdown $TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ] \
    && ! /usr/bin/pgrep -f "$TMP/test-sleep" > /dev/null && [ "$((SECONDS - started))" -lt 40 ]'
  run test.sh
  expect "After SIG$signal the next run takes the simulator's lock without waiting" '[ "$status" -eq 0 ] \
    && ! grep -qF "Waiting for another test run" "$TMP/output"'
done
touch "$TMP/shutdown-hangs"
started=$SECONDS
interrupted INT
expect "A shutdown that never returns doesn't keep an interrupted run from exiting" '[ "$status" -eq 130 ] \
  && [ "$((SECONDS - started))" -lt 40 ] && ! /usr/bin/pgrep -f "$TMP/test-sleep" > /dev/null'
rm "$TMP/shutdown-hangs"
sed -i '' "s/($TESTS) (Booted)/($TESTS) (Shutdown)/" "$TMP/devices"
run test.sh
expect "Nor does it hold the lock" '[ "$status" -eq 0 ] && ! grep -qF "Waiting for another test run" "$TMP/output"'
touch "$TMP/test-waits"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" ./Scripts/test.sh > /dev/null 2>&1) &
FIRST=$!
for _ in $(seq 300); do
  [ "$(state_of "$TESTS")" = "Booted" ] && break
  sleep 0.1
done
(sleep 2; rm "$TMP/test-waits"; /usr/bin/pkill -f "$TMP/test-sleep") &
: > "$TMP/calls.log"
(cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" ./Scripts/test.sh) > "$TMP/output" 2>&1
status=$?
wait "$FIRST"
expect "A second run on the simulator waits for the first, then runs and shuts it down" '[ "$status" -eq 0 ] \
  && grep -qF "Waiting for another test run on this simulator to finish" "$TMP/output" \
  && called "xcrun simctl shutdown $TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ]'

# A run interrupted while it shuts its simulator down, after xcodebuild, still shuts it down
touch "$TMP/shutdown-hangs-once"
: > "$TMP/calls.log"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" ./Scripts/test.sh > "$TMP/output" 2>&1) &
RUNNER=$!
for _ in $(seq 300); do
  grep -q "^xcrun simctl shutdown" "$TMP/calls.log" && break
  sleep 0.1
done
kill -INT "$RUNNER"
wait "$RUNNER"
status=$?
expect "A run interrupted during its own shutdown of the simulator shuts it down from the interruption" \
  '[ "$status" -eq 130 ] && [ "$(grep -c "^xcrun simctl shutdown $TESTS" "$TMP/calls.log")" = "2" ] \
  && [ "$(state_of "$TESTS")" = "Shutdown" ] && ! /usr/bin/pgrep -f "$TMP/test-sleep" > /dev/null'

# Two runs started together in a checkout with no test simulator yet make one between them, and run on it in turn
sed -i '' '/^    Lantern Tests (/d' "$TMP/devices"
: > "$TMP/calls.log"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" ./Scripts/test.sh > "$TMP/first" 2>&1) &
FIRST=$!
(cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" PROJECT_ROOT="" ./Scripts/test.sh) > "$TMP/output" 2>&1
status=$?
wait "$FIRST"
first=$?
cat "$TMP/first" >> "$TMP/output"
expect "Two first runs started together create one test simulator, and both run on it" \
  '[ "$status" -eq 0 ] && [ "$first" -eq 0 ] && [ "$(grep -c "^xcrun simctl create Lantern Tests " "$TMP/calls.log")" = "1" ] \
  && [ "$(grep -c "^    Lantern Tests (" "$TMP/devices")" = "1" ] \
  && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = "2" ] \
  && [ "$(grep "^xcodebuild test " "$TMP/calls.log" | sort -u | wc -l | tr -d " ")" = "1" ]'

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All Xcode project tests passed"
else
  echo "$failures Xcode project test(s) failed"
  exit 1
fi
