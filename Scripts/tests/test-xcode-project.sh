#!/bin/bash
# Regression tests for build.sh, test.sh, run.sh, analyze.sh and check.sh on a project as Xcode makes it, unlike the sample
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
# The tool the stand-in's copies of the scripts run, built once here, and exported on its own line, so a build that
# fails stops the suite here
DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1
export DEV_FLOW_TOOL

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
cp "$SCRIPTS/dev" "$SCRIPTS/build.sh" "$SCRIPTS/test.sh" "$SCRIPTS/run.sh" "$SCRIPTS/analyze.sh" "$SCRIPTS/check.sh" "$SCRIPTS/clean.sh" \
  "$SCRIPTS/clean-packages.sh" "$SCRIPTS/format.sh" "$SCRIPTS/local-pipeline.sh" "$REPO/Scripts/"
configure ''
git init --quiet -b main "$REPO"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b feat/plain

# The stand-ins, first on the PATH, each recording its call in calls.log. xcodebuild lists a project as Xcode
# 27.2 does, with its targets and configurations before the schemes in $TMP/schemes, and builds nothing, failing
# a build as a failed compile does with $TMP/build-fails. A test
# run boots its simulator, and with $TMP/test-waits sleeps through this suite's own sleep. With $TMP/test-fails,
# it fails as one with a failed test does, leaving the result bundle the file names, if any. A run given a
# -resultBundlePath makes the bundle there, with the tree and the summary $TMP/ui/<scheme>.tests.json and
# .summary.json hold, and fails as a failed test does with $TMP/ui/<scheme>.fails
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
[ "\${!#}" != build ] || [ ! -e "$TMP/build-fails" ] || exit 65
if [ "\$1" = test ]; then
  udid="\$(sed -n 's/.*id=\\([0-9A-F-]*\\).*/\\1/p' <<< "\$*")"
  [ -z "\$udid" ] || sed -i '' "s/(\$udid) (Shutdown)/(\$udid) (Booted)/" "$TMP/devices"
  [ ! -e "$TMP/test-waits" ] || exec "$TMP/test-sleep" 60
fi
bundle=""
scheme=""
previous=""
for argument in "\$@"; do
  [ "\$previous" != -resultBundlePath ] || bundle="\$argument"
  [ "\$previous" != -scheme ] || scheme="\$argument"
  previous="\$argument"
done
if [ "\$1" = test ] && [ -n "\$bundle" ]; then
  mkdir -p "\$bundle"
  for part in tests summary; do
    [ ! -e "$TMP/ui/\$scheme.\$part.json" ] || cp "$TMP/ui/\$scheme.\$part.json" "\$bundle/\$part.json"
  done
  # A listing that fails from now on, as one after the run might
  [ ! -e "$TMP/list-fails-after-test" ] || touch "$TMP/list-fails"
  [ ! -e "$TMP/ui/\$scheme.fails" ] || exit 65
fi
if [ "\$1" = test ] && [ -e "$TMP/test-fails" ]; then
  [ -s "$TMP/test-fails" ] && rm -rf "\$(cat "$TMP/test-fails")" && mkdir -p "\$(cat "$TMP/test-fails")"
  exit 65
fi
EOF
# xcrun finds every tool, lists the app's simulator and its test simulator, creates one, shuts one down, or with
# $TMP/shutdown-hangs never does, and with $TMP/shutdown-hangs-once not the first time, reads a build with no
# warning, and its
# swift-format marks each file it's given once, so a formatted file shows. It boots a simulator, after half a
# second with $TMP/boot-slow, or fails to with $TMP/boot-fails, leaving it booting when the file says so. Its
# bootstatus returns once the simulator is booted, fails with $TMP/bootstatus-fails, and with
# $TMP/bootstatus-hangs never answers, and it and each install record when, in $TMP/times. The
# testing and the previews set list the lines of $TMP/set-<name>, and fail without the file, as simctl does for a
# set whose folder is missing, and with $TMP/list-hangs the listing the slots are counted from, the one without
# "available", never answers. It installs and launches nothing: an install never answers with $TMP/install-hangs, a
# launch fails with $TMP/launch-fails, an uninstall fails with $TMP/uninstall-fails, and listapps lists the app with
# $TMP/app-installed, as simctl's property list does, and fails with $TMP/listapps-fails. It prints the simulator
# SDK's path, $TMP/sdk, and xctrace lists one connected iPhone
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
case "\$1" in
  --find) echo "/usr/bin/\$2" ;;
  --sdk) echo "$TMP/sdk" ;;
  xctrace) printf '%s\\n' "== Devices ==" "Test iPhone (27.2) (00008140-000204A82290801E)" "== Simulators ==" ;;
  simctl)
    if [ "\$2" = "--set" ]; then
      [ -e "$TMP/set-\$3" ] || exit 1
      cat "$TMP/set-\$3"
      exit 0
    fi
    [ "\$*" != "simctl list devices" ] || [ ! -e "$TMP/list-hangs" ] || exec "$TMP/test-sleep" 60
    [ "\$*" != "simctl list devices available" ] || [ ! -e "$TMP/list-fails" ] || exit 1
    case "\$2 \$3" in
      "list runtimes") cat "$TMP/runtimes" ;;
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
        [ ! -e "$TMP/shutdown-fails" ] || exit 1
        [ ! -e "$TMP/shutdown-hangs" ] || exec "$TMP/test-sleep" 60
        if [ -e "$TMP/shutdown-hangs-once" ]; then
          rm "$TMP/shutdown-hangs-once"
          exec "$TMP/test-sleep" 60
        fi
        sed -i '' "s/(\$3) (Boot[a-z]*)/(\$3) (Shutdown)/" "$TMP/devices"
        ;;
      "boot "*)
        [ ! -e "$TMP/boot-slow" ] || sleep 0.5
        if [ -e "$TMP/boot-fails" ]; then
          [ "\$(cat "$TMP/boot-fails")" != booting ] || sed -i '' "s/(\$3) (Shutdown)/(\$3) (Booting)/" "$TMP/devices"
          exit 1
        fi
        sed -i '' "s/(\$3) (Shutdown)/(\$3) (Booted)/" "$TMP/devices"
        ;;
      "bootstatus "*)
        [ ! -e "$TMP/bootstatus-fails" ] || exit 1
        [ ! -e "$TMP/bootstatus-hangs" ] || exec "$TMP/test-sleep" 60
        until grep -qF "(\$3) (Booted)" "$TMP/devices"; do sleep 0.1; done
        python3 -I -c 'import time; print("bootstatus", time.time())' >> "$TMP/times"
        ;;
      "install "*)
        [ ! -e "$TMP/install-hangs" ] || exec "$TMP/test-sleep" 60
        python3 -I -c 'import time; print("install", time.time())' >> "$TMP/times"
        ;;
      "uninstall "*) [ ! -e "$TMP/uninstall-fails" ] || exit 1 ;;
      "launch "*) [ ! -e "$TMP/launch-fails" ] || exit 1 ;;
      "listapps "*)
        [ ! -e "$TMP/listapps-fails" ] || exit 1
        echo "{"
        [ ! -e "$TMP/app-installed" ] || printf '%s\\n' '    "com.example.lantern" =     {' '        CFBundleIdentifier = "com.example.lantern";' '    };'
        echo "}"
        ;;
      *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
    esac
    ;;
  xcresulttool)
    # A UI run's own bundle holds its JSON, and one without it can't be read
    if [ "\$3" = test-results ] && [[ "\$6" == */dev-flow-gate/*-tests/*.xcresult ]]; then
      cat "\$6/\$4.json" 2> /dev/null || exit 1
    elif [ "\$3 \$4" = "test-results tests" ]; then
      cat "$TMP/tests.json"
    elif [ "\$3" = test-results ]; then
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
# A watchOS runtime with an Apple Watch Series, which a test Watch simulator is created from
cat > "$TMP/runtimes" <<'EOF'
{"runtimes": [{"platform": "watchOS", "isAvailable": true, "version": "27.0",
  "identifier": "com.apple.CoreSimulator.SimRuntime.watchOS-27-0",
  "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm"}]}]}
EOF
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
for tool in swiftformat swiftgen sourcery tuist killall open; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/calls.log"\n' "$tool" "$TMP" > "$TMP/bin/$tool"
done
printf '#!/bin/bash\nexit 0\n' > "$TMP/bin/pgrep"
# A Mac with 32 GB, which takes 4 booted simulators
printf '#!/bin/bash\necho %s\n' "$((32 * 1024 * 1024 * 1024))" > "$TMP/bin/sysctl"
chmod +x "$TMP"/bin/*

# run <script> [<argument>...]: that script of the stand-in, or of the checkout CHECKOUT names, from its root, with
# the stand-ins first on the PATH, a HOME of its own, no margin after a fresh boot unless DEV_FLOW_BOOT_MARGIN
# gives one, and calls.log emptied first
run() {
  local script="$1"
  shift
  : > "$TMP/calls.log"
  (cd "${CHECKOUT:-$REPO}" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" \
    DEV_FLOW_BOOT_MARGIN="${DEV_FLOW_BOOT_MARGIN:-0}" "./Scripts/$script" "$@") > "$TMP/output" 2>&1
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
DEBUG=1 run build.sh
expect "DEBUG=1 prints the xcodebuild line the build runs, to paste: a word with a space goes in quotes" \
  'grep -qE "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination '"'"'platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111'"'"' -resultBundlePath [^ ]+\.xcresult .* build\$" "$TMP/output"'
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

# --configuration builds another configuration, such as Release, into a DerivedData of its own beside the gate's,
# with the gate's marker, so the build run.sh installs and --products prints stays as it was, passing or failing
gate_kept() {
  [ -d "$GATE/Build/Products" ] && [ ! -e "$GATE/.dev-flow-gate-unverified" ]
}
run build.sh --configuration Release
expect "build.sh --configuration builds that configuration into its own folder beside the gate's" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Release -destination platform=iOS Simulator,id=11111111-1111-4111-8111-111111111111 -resultBundlePath [^ ]+\.xcresult -derivedDataPath $GATE-configurations COMPILER_INDEX_STORE_ENABLE=NO build" \
  && [ -d "$GATE-configurations" ] && [ ! -e "$GATE-configurations/.dev-flow-gate-unverified" ] && gate_kept \
  && grep -qF "Built Release into $GATE-configurations" "$TMP/output"'
touch "$TMP/build-fails"
run build.sh --configuration Release --simulator MiniLantern
rm "$TMP/build-fails"
expect "One that fails, for another destination too, deletes its own folder and leaves the gate's build verified" \
  '[ "$status" -eq 65 ] && called "xcodebuild .* -configuration Release -destination platform=iOS Simulator,id=33333333-3333-4333-8333-333333333333 .*" \
  && [ ! -e "$GATE-configurations" ] && gate_kept'
run build.sh --products
expect "so --products still prints the gate's" '[ "$status" -eq 0 ] && [ "$(cat "$TMP/output")" = "$GATE/Build/Products" ]'
echo '{"warnings": [{"message": "Variable was never used"}]}' > "$TMP/warnings.json"
run build.sh --configuration Release
rm "$TMP/warnings.json"
expect "A warning fails it, as it fails any build.sh, and the gate's build stays as it was" '[ "$status" -eq 1 ] \
  && grep -qF "Variable was never used" "$TMP/output" && [ ! -e "$GATE-configurations" ] && gate_kept'
run build.sh --configuration
expect "--configuration needs a name" '[ "$status" -eq 1 ] && grep -qF -- "--configuration needs one, such as Release" "$TMP/output"'
run build.sh --kit LampKit --configuration Release
expect "and goes with no --kit" \
  '[ "$status" -eq 1 ] && grep -qF -- "--kit builds a Kit alone, with no destination: --configuration Release" "$TMP/output"'

# A device's build, and an iPhone app's Mac build, go into gate folders of their own beside the gate's, so one that
# fails leaves the simulator's verified, which run.sh installs and --products prints
run build.sh --device
expect "build.sh --device builds into the device's own gate folder, beside the gate's" '[ "$status" -eq 0 ] \
  && called "xcodebuild -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS,id=00008140-000204A82290801E -resultBundlePath [^ ]+\.xcresult -derivedDataPath $GATE-iphoneos COMPILER_INDEX_STORE_ENABLE=NO build" \
  && [ -d "$GATE-iphoneos" ] && gate_kept'
touch "$TMP/build-fails"
run build.sh --device
expect "One that fails deletes its own folder, and leaves the simulator's build verified" \
  '[ "$status" -eq 65 ] && [ ! -e "$GATE-iphoneos" ] && gate_kept'
run build.sh --mac
rm "$TMP/build-fails"
expect "and so does a Mac build that fails, from a folder of its own" '[ "$status" -eq 65 ] \
  && called "xcodebuild .* -destination platform=macOS .* -derivedDataPath $GATE-macosx .*" && [ ! -e "$GATE-macosx" ] && gate_kept'
run build.sh --products
expect "so --products still prints the simulator's" '[ "$status" -eq 0 ] && [ "$(cat "$TMP/output")" = "$GATE/Build/Products" ]'

# --kit compiles the Kit with swift build for the iOS Simulator at its own platforms: minimum, with no version in the
# triple, and removes a Package.resolved it made that git doesn't keep. The stand-in swift records its call, writes
# the package's Package.resolved with $TMP/kit-resolves, as SwiftPM does when it resolves a URL dependency before it
# compiles, and fails as a compile does with $TMP/kit-fails
mkdir -p "$REPO/LampKit"
echo '// swift-tools-version: 6.0' > "$REPO/LampKit/Package.swift"
cat > "$TMP/bin/swift" <<EOF
#!/bin/bash
echo "swift \$*" >> "$TMP/calls.log"
[ ! -e "$TMP/kit-resolves" ] || echo '{"pins": []}' > "\$3/Package.resolved"
[ ! -e "$TMP/kit-fails" ] || exit 1
EOF
chmod +x "$TMP/bin/swift"
run build.sh --kit LampKit
expect "build.sh --kit builds the Kit for the iOS Simulator with no version in the triple, so its own minimum applies" \
  '[ "$status" -eq 0 ] && called "swift build --package-path $REPO/LampKit --triple $(uname -m)-apple-ios-simulator --sdk $TMP/sdk"'
touch "$TMP/kit-resolves"
run build.sh --kit LampKit
expect "A Package.resolved the build made, which git neither tracks nor ignores, is removed, saying so" '[ "$status" -eq 0 ] \
  && [ ! -e "$REPO/LampKit/Package.resolved" ] \
  && grep -qF "Removed LampKit/Package.resolved, which the build resolved and git doesn" "$TMP/output"'
touch "$TMP/kit-fails"
run build.sh --kit LampKit
rm "$TMP/kit-fails"
expect "and so is one a build that failed made" '[ "$status" -eq 1 ] && [ ! -e "$REPO/LampKit/Package.resolved" ]'
echo '{"pins": ["kept"]}' > "$REPO/LampKit/Package.resolved"
run build.sh --kit LampKit
expect "One that was there before the build stays" '[ "$status" -eq 0 ] && [ -e "$REPO/LampKit/Package.resolved" ] \
  && ! grep -qF "Removed" "$TMP/output"'
rm "$REPO/LampKit/Package.resolved"
echo "Package.resolved" > "$REPO/LampKit/.gitignore"
run build.sh --kit LampKit
expect "and so does one git ignores" '[ "$status" -eq 0 ] && [ -e "$REPO/LampKit/Package.resolved" ] \
  && ! grep -qF "Removed" "$TMP/output"'
rm -rf "$REPO/LampKit" "$TMP/bin/swift" "$TMP/kit-resolves"

run test.sh
expect "test.sh runs the app's scheme in Debug on its test simulator, in the scheme's language and region" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme Lantern -configuration Debug -destination platform=iOS Simulator,id=22222222-2222-4222-8222-222222222222 -parallel-testing-enabled NO" \
  && ! grep -q "^xcrun xcresulttool" "$TMP/calls.log" && ! grep -qF "Why the tests failed" "$TMP/output"'

# A failing run says why each test failed, from the result bundle xcodebuild left in the checkout's DerivedData,
# which stays where its log names it. An earlier run's bundle is never read. The bundle's tree of tests has every
# issue of a test, and its summary the first one only, which is all there is for a test the tree has no message for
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
cat > "$TMP/tests.json" <<'EOF'
{"testNodes": [{"nodeType": "Test Plan", "name": "Lantern", "result": "Failed", "children": [
  {"nodeType": "Test Suite", "name": "LampTests", "result": "Failed", "children": [
    {"nodeType": "Test Case", "name": "The lamp lights", "nodeIdentifier": "LampTests/`The lamp lights`()",
     "result": "Failed", "children": [
      {"nodeType": "Failure Message", "name": "Expectation failed: problems.isEmpty\nproblems → [\"The wick is wet\"]"},
      {"nodeType": "Failure Message", "name": "Issue recorded: The glass is black"}]}]},
  {"nodeType": "Test Suite", "name": "OldTests", "result": "Failed", "children": [
    {"nodeType": "Test Case", "name": "testOld()", "nodeIdentifier": "OldTests/testOld()", "result": "Failed"}]}]}]}
EOF
why_failed() {
  grep -A5 -xF "Why the tests failed:" "$TMP/output"
}
WHY='Why the tests failed:
  LampTests/`The lamp lights`(): Expectation failed: problems.isEmpty
    problems → ["The wick is wet"]
  LampTests/`The lamp lights`(): Issue recorded: The glass is black
  OldTests/testOld(): Issue recorded: No oil'
echo "$LOGS/Test-this-run.xcresult" > "$TMP/test-fails"
run test.sh
expect "A failing test.sh prints each failed test with every issue's text, before its last line" \
  '[ "$status" -eq 65 ] && [ "$(why_failed | head -n 5)" = "$WHY" ] \
  && why_failed | tail -n 1 | grep -qF "Tests failed (exit code: 65)" \
  && called "xcrun xcresulttool get test-results tests --path $LOGS/Test-this-run\.xcresult" \
  && called "xcrun xcresulttool get test-results summary --path $LOGS/Test-this-run\.xcresult" \
  && [ "$(grep -c "^xcrun xcresulttool" "$TMP/calls.log")" -eq 2 ] && [ -d "$LOGS/Test-this-run.xcresult" ]'
mv "$TMP/bin/xcbeautify" "$TMP/xcbeautify"
PATH="/usr/bin:/bin:/usr/sbin:/sbin" run test.sh
mv "$TMP/xcbeautify" "$TMP/bin/xcbeautify"
expect "It prints them without xcbeautify too" \
  '[ "$status" -eq 65 ] && grep -qF "xcbeautify not found" "$TMP/output" && [ "$(why_failed | head -n 5)" = "$WHY" ]'
rm -rf "$LOGS/Test-this-run.xcresult"
: > "$TMP/test-fails"
run test.sh
expect "A failing run that left no result bundle, as one that didn't compile, lists no failure and exits as xcodebuild did" \
  '[ "$status" -eq 65 ] && ! grep -q "^xcrun xcresulttool" "$TMP/calls.log" \
  && ! grep -qF "Why the tests failed" "$TMP/output" && grep -qF "Tests failed (exit code: 65)" "$TMP/output"'
rm -rf "$TMP/test-fails" "$TMP/home/Library/Developer/Xcode/DerivedData/Lantern-tests"

# test.sh --ui: the UI tests' scheme, project.uiTestScheme's, on the test simulator, retrying a failed test once,
# each run reading the result bundle at the path it gives, beside the build gate's folder
TESTS="22222222-2222-4222-8222-222222222222"
UI_BUNDLE="$GATE-tests/[0-9A-F-]{36}\.xcresult"
run test.sh --ui
expect "test.sh --ui refuses a config without project.uiTestScheme, naming it, before any tool runs" '[ "$status" -eq 1 ] \
  && grep -qF "of the scheme project.uiTestScheme names in .dev/config.json, and it names none" "$TMP/output" \
  && [ ! -s "$TMP/calls.log" ]'
configure ', "uiTestScheme": "LanternUITests"'
schemes Lantern LanternUITests
mkdir -p "$TMP/ui"
# ui_tree <scheme> <test cases' JSON>: the tree that scheme's run leaves in its bundle
ui_tree() {
  printf '{"testNodes": [{"nodeType": "Test Suite", "name": "LampUITests", "result": "Passed", "children": [%s]}]}\n' \
    "$2" > "$TMP/ui/$1.tests.json"
}
PASSED='{"nodeType": "Test Case", "name": "testLights()", "nodeIdentifier": "LampUITests/testLights()", "result": "Passed"}'
RETRIED='{"nodeType": "Test Case", "name": "testDims()", "nodeIdentifier": "LampUITests/testDims()", "result": "Passed",
  "children": [{"nodeType": "Repetition", "name": "First Run", "result": "Failed",
    "children": [{"nodeType": "Failure Message", "name": "No glow"}]},
  {"nodeType": "Repetition", "name": "Retry 1", "result": "Passed"}]}'
TWICE='{"nodeType": "Test Case", "name": "testOil()", "nodeIdentifier": "LampUITests/testOil()", "result": "Failed",
  "children": [{"nodeType": "Repetition", "name": "First Run", "result": "Failed",
    "children": [{"nodeType": "Failure Message", "name": "Dry"}]},
  {"nodeType": "Repetition", "name": "Retry 1", "result": "Failed",
    "children": [{"nodeType": "Failure Message", "name": "Still dry"}]}]}'
ui_tree LanternUITests "$PASSED"
run test.sh --ui
expect "test.sh --ui runs that scheme on the test simulator, retrying a failed test once, into a bundle of its own" \
  '[ "$status" -eq 0 ] \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme LanternUITests -configuration Debug -destination platform=iOS Simulator,id=$TESTS -parallel-testing-enabled NO -resultBundlePath $UI_BUNDLE -retry-tests-on-failure -test-iterations 2" \
  && called "xcrun xcresulttool get test-results tests --path $UI_BUNDLE" && called "xcrun simctl shutdown $TESTS" \
  && grep -qF "The UI tests passed" "$TMP/output" && ! grep -qF "Passed only on its retry" "$TMP/output"'
ui_tree LanternUITests "$PASSED, $RETRIED"
run test.sh --ui
expect "A run whose only failure passed on its retry passes and names that test, noting nothing with no task started" \
  '[ "$status" -eq 0 ] && grep -qF "Passed only on its retry, so it may be flaky: LampUITests/testDims()" "$TMP/output" \
  && ! grep -qF "testLights" "$TMP/output" && ! grep -qF "Noted at" "$TMP/output" && [ ! -e "$REPO/.dev/tasks" ]'
ui_tree LanternUITests "$RETRIED, $TWICE"
echo '{"testFailures": [{"testIdentifierString": "LampUITests/testOil()", "failureText": "Dry"}]}' \
  > "$TMP/ui/LanternUITests.summary.json"
touch "$TMP/ui/LanternUITests.fails"
run test.sh --ui
expect "A test that fails twice fails the run with each repetition's line, after one that passed on its retry is named" \
  '[ "$status" -eq 65 ] && grep -qF "Passed only on its retry, so it may be flaky: LampUITests/testDims()" "$TMP/output" \
  && grep -qxF "  LampUITests/testOil(), First Run: Dry" "$TMP/output" \
  && grep -qxF "  LampUITests/testOil(), Retry 1: Still dry" "$TMP/output" \
  && grep -qE "result bundle: $UI_BUNDLE" "$TMP/output" && grep -qF "Tests failed (exit code: 65)" "$TMP/output"'
CONFIGURED='{"nodeType": "Test Case", "name": "testGlows()", "nodeIdentifier": "LampUITests/testGlows()", "result": "Passed",
  "children": [{"nodeType": "Test Plan Configuration", "name": "Dark", "result": "Passed", "children": [
    {"nodeType": "Repetition", "name": "First Run", "result": "Failed", "children": [{"nodeType": "Failure Message", "name": "Dim"}]},
    {"nodeType": "Repetition", "name": "Retry 1", "result": "Passed"}]}]}'
CONFIGURED_TWICE='{"nodeType": "Test Case", "name": "testWick()", "nodeIdentifier": "LampUITests/testWick()", "result": "Failed",
  "children": [{"nodeType": "Test Plan Configuration", "name": "Light", "result": "Failed", "children": [
    {"nodeType": "Repetition", "name": "First Run", "result": "Failed", "children": [{"nodeType": "Failure Message", "name": "Wet"}]},
    {"nodeType": "Repetition", "name": "Retry 1", "result": "Failed", "children": [{"nodeType": "Failure Message", "name": "Still wet"}]}]}]}'
ui_tree LanternUITests "$CONFIGURED, $CONFIGURED_TWICE"
run test.sh --ui
expect "Under a test plan's configuration, a test that passed on its retry is named, and each failure names its configuration" \
  '[ "$status" -eq 65 ] && grep -qF "Passed only on its retry, so it may be flaky: LampUITests/testGlows()" "$TMP/output" \
  && grep -qxF "  LampUITests/testWick(), Light, First Run: Wet" "$TMP/output" \
  && grep -qxF "  LampUITests/testWick(), Light, Retry 1: Still wet" "$TMP/output"'
rm "$TMP/ui/LanternUITests.fails" "$TMP/ui/LanternUITests.summary.json" "$TMP/ui/LanternUITests.tests.json"
run test.sh --ui
expect "A passing run whose tree can't be read fails, naming its bundle" '[ "$status" -eq 1 ] \
  && grep -qE "read the tests of this run.s result bundle, $UI_BUNDLE, so a test that passed only on its retry" "$TMP/output"'

# With project.watchUITestScheme, --ui then runs the Watch's UI tests on a test Watch simulator it creates unpaired,
# booted only once the iPhone's is shut down. --only and another destination run the first alone, --watch the Watch's
configure ', "uiTestScheme": "LanternUITests", "watchUITestScheme": "LanternWatchUITests"'
schemes Lantern LanternUITests LanternWatchUITests
ui_tree LanternUITests "$PASSED"
ui_tree LanternWatchUITests "$PASSED"
run test.sh --ui --skip LampUITests/testOil
WATCH="$(sed -n 's/^    Lantern Tests Watch (\([0-9A-F-]*\)) .*/\1/p' "$TMP/devices")"
expect "--ui then runs the Watch's scheme on a test Watch simulator it creates, once the iPhone's is shut down" \
  '[ "$status" -eq 0 ] && [ -n "$WATCH" ] && grep -qF "The Watch'"'"'s UI tests passed" "$TMP/output" \
  && called "xcrun simctl create Lantern Tests Watch com\.apple\.CoreSimulator\.SimDeviceType\.Apple-Watch-Series-11-46mm com\.apple\.CoreSimulator\.SimRuntime\.watchOS-27-0" \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme LanternUITests .* -skip-testing:LampUITests/testOil" \
  && called "xcodebuild test -project Lantern\.xcodeproj -scheme LanternWatchUITests -configuration Debug -destination platform=watchOS Simulator,id=$WATCH -parallel-testing-enabled NO -resultBundlePath $UI_BUNDLE -retry-tests-on-failure -test-iterations 2 -skip-testing:LampUITests/testOil" \
  && [ "$(grep -E "^xcrun simctl (shutdown $TESTS|boot $WATCH)\$" "$TMP/calls.log" | tr "\n" ";")" = "xcrun simctl shutdown $TESTS;xcrun simctl boot $WATCH;" ] \
  && grep -qF "($WATCH) (Shutdown)" "$TMP/devices" && ! grep -q "^xcrun simctl pair" "$TMP/calls.log"'
run test.sh --ui --only LampUITests/testLights
expect "--ui --only runs the UI tests' scheme alone" '[ "$status" -eq 0 ] \
  && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] \
  && called "xcodebuild test .* -scheme LanternUITests .* -only-testing:LampUITests/testLights"'
run test.sh --ui --simulator MiniLantern
expect "--ui --simulator runs it alone on that simulator" '[ "$status" -eq 0 ] \
  && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] \
  && called "xcodebuild test .* -scheme LanternUITests .*,id=33333333-3333-4333-8333-333333333333 .*"'
run test.sh --ui --watch --only LampUITests/testLights
expect "--ui --watch runs the Watch's UI tests alone, on the test Watch simulator, made once" '[ "$status" -eq 0 ] \
  && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] && ! grep -q "^xcrun simctl create" "$TMP/calls.log" \
  && called "xcodebuild test .* -scheme LanternWatchUITests .*,id=$WATCH .* -only-testing:LampUITests/testLights"'
# The iPhone's test simulator still booted after its run, booted before it or left by a shutdown that failed: the
# run stops before the Watch's, naming the remedy, and shuts down no simulator it didn't boot
sed -i '' "s/($TESTS) (Shutdown)/($TESTS) (Booted)/" "$TMP/devices"
run test.sh --ui
expect "With the test simulator booted before the run, the Watch's UI tests don't run, and the remedy is named" \
  '[ "$status" -eq 1 ] && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] \
  && ! grep -qE "^xcrun simctl (boot|shutdown)" "$TMP/calls.log" && grep -qF "($TESTS) (Booted)" "$TMP/devices" \
  && grep -qF "Lantern Tests is still booted, so the Watch'"'"'s UI tests didn'"'"'t run" "$TMP/output" \
  && grep -qF "Shut it down with ./Scripts/simulators.sh shutdown once no check here is using it, then run ./Scripts/test.sh --ui --watch." "$TMP/output"'
touch "$TMP/list-fails-after-test"
run test.sh --ui
rm "$TMP/list-fails-after-test" "$TMP/list-fails"
expect "So with a listing after the run that fails, which can't say the test simulator is shut down" \
  '[ "$status" -eq 1 ] && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] \
  && ! grep -q "^xcrun simctl boot" "$TMP/calls.log" \
  && grep -qF "simctl couldn'"'"'t say whether Lantern Tests is shut down, so the Watch'"'"'s UI tests didn'"'"'t run: check it with xcrun simctl list devices, then run ./Scripts/test.sh --ui --watch." "$TMP/output"'
sed -i '' "s/($TESTS) (Booted)/($TESTS) (Shutdown)/" "$TMP/devices"
touch "$TMP/shutdown-fails"
run test.sh --ui
rm "$TMP/shutdown-fails"
expect "So with a shutdown that fails" '[ "$status" -eq 1 ] && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = 1 ] \
  && ! grep -q "^xcrun simctl boot $WATCH" "$TMP/calls.log" \
  && grep -qF "Couldn'"'"'t shut down the simulator this run booted" "$TMP/output" \
  && grep -qF "Lantern Tests is still booted, so the Watch'"'"'s UI tests didn'"'"'t run" "$TMP/output"'
sed -i '' "s/($TESTS) (Booted)/($TESTS) (Shutdown)/" "$TMP/devices"
rm -rf "$TMP/ui"
configure ''
schemes Lantern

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
run build.sh --products
expect "and keeps its build in the gate's own folder, its default destination's, which --products prints" \
  '[ "$status" -eq 0 ] && [ "$(cat "$TMP/output")" = "$GATE/Build/Products" ] && [ ! -e "$GATE-macosx" ]'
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

configure ', "testScheme": "LanternTests"'
run test.sh
expect "test.sh refuses a test scheme that names a target, which the Xcode project lists before its schemes" \
  '[ "$status" -eq 1 ] && grep -qF "Scheme '"'"'LanternTests'"'"' not found in Lantern.xcodeproj" "$TMP/output" \
  && ! grep -q "^xcodebuild test" "$TMP/calls.log"'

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
# Another configuration's build, which clean.sh deletes with the gate's
mkdir -p "$GATE-configurations/Build"
# The gate's folder is there before clean.sh, and checked right after it, since the teardown below deletes the
# stand-in's whole DerivedData
gate_before="$([ -d "$GATE" ] && echo there)"
run clean.sh
expect "clean.sh deletes the main checkout's DerivedData and untracked Package.resolved, and nothing of the worktree's" \
  '[ "$status" -eq 0 ] && [ "$(other_state)" = "$before" ] && [ ! -e "$DERIVED/Lantern-main" ] \
  && [ ! -e "$GATE-configurations" ] \
  && [ ! -e "$REPO/$RESOLVED" ] && [ -f "$REPO/Lantern.xcodeproj/project.pbxproj" ] && [ -f "$REPO/Package.resolved" ]'
expect "clean.sh deletes the main checkout's build gate folder too" \
  '[ "$gate_before" = there ] && [ -n "$GATE" ] && [ ! -e "$GATE" ]'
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
  (cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SHUTDOWN_TIMEOUT=2 \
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
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/test.sh > /dev/null 2>&1) &
FIRST=$!
for _ in $(seq 300); do
  [ "$(state_of "$TESTS")" = "Booted" ] && break
  sleep 0.1
done
(sleep 2; rm "$TMP/test-waits"; /usr/bin/pkill -f "$TMP/test-sleep") &
: > "$TMP/calls.log"
(cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/test.sh) > "$TMP/output" 2>&1
status=$?
wait "$FIRST"
expect "A second run on the simulator waits for the first, naming it, then runs and shuts it down" '[ "$status" -eq 0 ] \
  && grep -qE "Waiting for another test run on this simulator to finish, held by process [0-9]+, test\.sh, in .*, since " "$TMP/output" \
  && called "xcrun simctl shutdown $TESTS" && [ "$(state_of "$TESTS")" = "Shutdown" ]'

# A run interrupted while it shuts its simulator down, after xcodebuild, still shuts it down
touch "$TMP/shutdown-hangs-once"
: > "$TMP/calls.log"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/test.sh > "$TMP/output" 2>&1) &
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
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/test.sh > "$TMP/first" 2>&1) &
FIRST=$!
(cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/test.sh) > "$TMP/output" 2>&1
status=$?
wait "$FIRST"
first=$?
cat "$TMP/first" >> "$TMP/output"
expect "Two first runs started together create one test simulator, and both run on it" \
  '[ "$status" -eq 0 ] && [ "$first" -eq 0 ] && [ "$(grep -c "^xcrun simctl create Lantern Tests " "$TMP/calls.log")" = "1" ] \
  && [ "$(grep -c "^    Lantern Tests (" "$TMP/devices")" = "1" ] \
  && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = "2" ] \
  && [ "$(grep "^xcodebuild test " "$TMP/calls.log" | sort -u | wc -l | tr -d " ")" = "1" ]'

# The Mac's limit on booted simulators: test.sh and run.sh boot a simulator that isn't booted themselves, once the
# Mac has a free slot, which they wait for. These cases give the Mac one slot, a wait of a second and a report
# every 0.3
LANTERN="11111111-1111-4111-8111-111111111111"
MINI="33333333-3333-4333-8333-333333333333"
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' "    Lantern ($LANTERN) (Shutdown)" "    Lantern Tests ($TESTS) (Shutdown)" \
  "    MiniLantern ($MINI) (Shutdown)" > "$TMP/devices"
mkdir -p "$TMP/home/.config/dev-flow"
echo "DEV_FLOW_SIMULATORS=1" > "$TMP/home/.config/dev-flow/settings"
export DEV_FLOW_SLOT_TIMEOUT=1 DEV_FLOW_SLOT_REPORT=0.3
# mark <udid> <state>: the stand-in's state of that simulator
mark() {
  sed -i '' "s/($1) ([A-Za-z]*)/($1) ($2)/" "$TMP/devices"
}
run test.sh
expect "test.sh boots its simulator itself, before xcodebuild, and shuts it down after" '[ "$status" -eq 0 ] \
  && [ "$(grep -E "^xcrun simctl boot |^xcodebuild test " "$TMP/calls.log" | head -n 1)" = "xcrun simctl boot $TESTS" ] \
  && called "xcrun simctl shutdown $TESTS" && ! grep -qF "Waiting for a free simulator slot" "$TMP/output"'
mark "$LANTERN" Booted
run test.sh
expect "With the Mac full it waits, says which simulator holds the slot, and fails with no xcodebuild" '[ "$status" -eq 1 ] \
  && grep -qF "Waiting for a free simulator slot: this Mac takes 1 booted simulator, and these hold them: Lantern" "$TMP/output" \
  && grep -qF "No simulator slot freed in 1 seconds" "$TMP/output" && ! grep -q "^xcodebuild test" "$TMP/calls.log" \
  && ! grep -qE "^xcrun simctl (boot|shutdown)" "$TMP/calls.log" && [ "$(state_of "$TESTS")" = "Shutdown" ]'
(sleep 0.5; mark "$LANTERN" Shutdown) &
DEV_FLOW_SLOT_TIMEOUT=20 run test.sh
wait
expect "It runs once the slot frees, and says how long it waited" '[ "$status" -eq 0 ] \
  && grep -qF "The wait for a simulator slot completed in" "$TMP/output" && called "xcrun simctl boot $TESTS" \
  && grep -q "^xcodebuild test" "$TMP/calls.log"'
mark "$LANTERN" Booted
run test.sh --mac
expect "A run on the Mac waits for no slot" '[ "$status" -eq 0 ] && ! grep -qF "simulator slot" "$TMP/output" \
  && ! grep -q "^xcrun simctl" "$TMP/calls.log"'
mark "$TESTS" Booted
mkdir -p "$TMP/home/Library/Developer/XCTestDevices"
run test.sh
expect "Nor does one whose simulator is booted, even while a set can't be listed, and it leaves it booted" \
  '[ "$status" -eq 0 ] && ! grep -qF "simulator slot" "$TMP/output" && grep -q "^xcodebuild test" "$TMP/calls.log" \
  && ! grep -qE "^xcrun simctl (boot|shutdown)" "$TMP/calls.log" && [ "$(state_of "$TESTS")" = "Booted" ]'
rm -r "$TMP/home/Library/Developer/XCTestDevices"
mark "$TESTS" Shutdown
mark "$LANTERN" Shutdown
for left in shut booting; do
  echo "$left" > "$TMP/boot-fails"
  run test.sh
  expect "A boot that fails, leaving the simulator $left, fails the run before xcodebuild and leaves it shut down" \
    '[ "$status" -eq 1 ] && grep -qF "Couldn'"'"'t boot the simulator $TESTS" "$TMP/output" \
    && ! grep -q "^xcodebuild test" "$TMP/calls.log" && called "xcrun simctl shutdown $TESTS" \
    && [ "$(state_of "$TESTS")" = "Shutdown" ]'
done
rm "$TMP/boot-fails"
touch "$TMP/list-hangs"
started=$SECONDS
run test.sh
rm "$TMP/list-hangs"
expect "A listing that never answers fails the run at the wait's limit, with nothing booted" '[ "$status" -eq 1 ] \
  && grep -qF "simctl doesn'"'"'t list every booted one" "$TMP/output" && ! grep -q "^xcodebuild test" "$TMP/calls.log" \
  && ! grep -qE "^xcrun simctl (boot|shutdown)" "$TMP/calls.log" && [ "$((SECONDS - started))" -lt 30 ] \
  && ! /usr/bin/pgrep -f "$TMP/test-sleep" > /dev/null'

# Two runs started together with one slot free: one boots its simulator, under the Mac's lock, and the other waits
touch "$TMP/boot-slow" "$TMP/test-waits"
: > "$TMP/calls.log"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SLOT_TIMEOUT=2 \
  ./Scripts/test.sh > "$TMP/first" 2>&1) &
FIRST=$!
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SLOT_TIMEOUT=2 \
  ./Scripts/test.sh --simulator MiniLantern > "$TMP/second" 2>&1) &
SECOND=$!
for _ in $(seq 300); do
  grep -qF "No simulator slot freed" "$TMP/first" "$TMP/second" && break
  sleep 0.1
done
rm "$TMP/test-waits" "$TMP/boot-slow"
/usr/bin/pkill -f "$TMP/test-sleep"
wait "$FIRST" "$SECOND"
cat "$TMP/first" "$TMP/second" > "$TMP/output"
status=0
expect "Two runs started together with one slot free boot one simulator, and the other waits" \
  '[ "$(grep -c "^xcrun simctl boot " "$TMP/calls.log")" = "1" ] && [ "$(grep -c "^xcodebuild test " "$TMP/calls.log")" = "1" ] \
  && [ "$(grep -lF "No simulator slot freed in 2 seconds" "$TMP/first" "$TMP/second" | wc -l | tr -d " ")" = "1" ] \
  && grep -qE "these hold them: (Lantern Tests|MiniLantern)\." "$TMP/output" \
  && [ "$(state_of "$TESTS")" = "Shutdown" ] && [ "$(state_of "$MINI")" = "Shutdown" ]'

# run.sh, on the app a gate build left: it boots the checkout's simulator in a slot, and one that's booted needs none
run run.sh
expect "With no app built, run.sh fails before it boots, holding no slot" '[ "$status" -eq 1 ] \
  && grep -qF "not found in this checkout" "$TMP/output" && ! grep -qE "^xcrun simctl boot(status)? " "$TMP/calls.log"'
run run.sh --mac
expect "With no Mac build, run.sh --mac names build.sh --mac" \
  '[ "$status" -eq 1 ] && grep -qF "Build it first: ./Scripts/build.sh --mac" "$TMP/output"'
run run.sh --device
expect "and with no device build, run.sh --device names build.sh --device" \
  '[ "$status" -eq 1 ] && grep -qF "Build it first: ./Scripts/build.sh --device" "$TMP/output"'
touch "$TMP/list-fails"
run run.sh
rm "$TMP/list-fails"
expect "A simctl listing that fails fails run.sh before it boots, naming it" '[ "$status" -eq 1 ] \
  && grep -qF "xcrun simctl list devices available failed: exit 1" "$TMP/output" && ! grep -qE "^xcrun simctl boot " "$TMP/calls.log"'
APP="$GATE/Build/Products/Debug-iphonesimulator/Lantern.app"
mkdir -p "$APP"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
  '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.lantern</string></dict></plist>' \
  > "$APP/Info.plist"
# booting_order: the boot, its bootstatus, the uninstall and the install, in the order the calls were made
booting_order() {
  grep -oE "^xcrun simctl (boot|bootstatus|uninstall|install) " "$TMP/calls.log" | awk '{ print $3 }' | paste -sd ' ' -
}
# after_margin <seconds>: whether every install began that long after the first bootstatus returned
after_margin() {
  awk -v margin="$1" '$1 == "bootstatus" && first == "" { first = $2 } $1 == "install" { n++; if ($2 < first + margin) bad = 1 }
    END { exit (n == 0 || first == "" || bad) }' "$TMP/times"
}
: > "$TMP/times"
DEV_FLOW_BOOT_MARGIN=1 run run.sh
expect "run.sh boots its simulator in a free slot, then installs and launches the app by its UDID" '[ "$status" -eq 0 ] \
  && called "xcrun simctl boot $LANTERN" && called "xcrun simctl install $LANTERN .*/Lantern\.app" \
  && called "xcrun simctl uninstall $LANTERN com\.example\.lantern" && called "xcrun simctl launch $LANTERN com\.example\.lantern" \
  && grep -qF "App launched successfully" "$TMP/output" && [ "$(state_of "$LANTERN")" = "Booted" ]'
expect "It installs only once simctl bootstatus says the boot finished, and the margin after a boot it made" \
  '[ "$(booting_order)" = "boot bootstatus uninstall install" ] && called "xcrun simctl bootstatus $LANTERN" \
  && grep -qF "Waiting 1 s more for the system to finish starting, past bootstatus" "$TMP/output" && after_margin 1'
DEV_FLOW_BOOT_MARGIN=1 run run.sh
expect "With its simulator booted it waits for no slot and boots nothing, on a full Mac" '[ "$status" -eq 0 ] \
  && ! grep -q "^xcrun simctl boot " "$TMP/calls.log" && ! grep -qF "simulator slot" "$TMP/output" \
  && called "xcrun simctl install $LANTERN .*/Lantern\.app"'
expect "and asks bootstatus, which waits for nothing more, and no margin, before it installs" \
  '! grep -qF "s more for the system to finish starting" "$TMP/output" && [ "$(booting_order)" = "bootstatus uninstall install" ]'
# The uninstall erases the app's data, so one that fails passes only once simctl listapps lists the app gone
touch "$TMP/uninstall-fails" "$TMP/app-installed"
run run.sh
expect "An uninstall that fails with the app still listed fails run.sh before the install, naming simctl" \
  '[ "$status" -eq 1 ] && called "xcrun simctl listapps $LANTERN" && ! grep -q "^xcrun simctl install " "$TMP/calls.log" \
  && grep -qF "xcrun simctl uninstall $LANTERN com.example.lantern failed, and the app is still installed, with its data" "$TMP/output"'
rm "$TMP/app-installed"
run run.sh
expect "One that fails with no such app listed, as for an app never installed, goes on to the install" \
  '[ "$status" -eq 0 ] && called "xcrun simctl install $LANTERN .*/Lantern\.app" && grep -qF "App launched successfully" "$TMP/output"'
touch "$TMP/listapps-fails"
run run.sh
rm "$TMP/listapps-fails" "$TMP/uninstall-fails"
expect "and one whose listapps fails, which can'"'"'t say the app is gone, fails run.sh with no install" '[ "$status" -eq 1 ] \
  && grep -qF "xcrun simctl listapps $LANTERN failed: exit 1" "$TMP/output" && ! grep -q "^xcrun simctl install " "$TMP/calls.log"'
touch "$TMP/install-hangs"
started=$SECONDS
DEV_FLOW_SIMCTL_TIMEOUT=1 run run.sh
rm "$TMP/install-hangs"
expect "An install that doesn'"'"'t answer is stopped at its limit, failing run.sh, naming it, with nothing left running" \
  '[ "$status" -eq 1 ] && [ "$((SECONDS - started))" -lt 20 ] && [ -z "$(/usr/bin/pgrep -f "$TMP/test-sleep")" ] \
  && grep -qE "xcrun simctl install $LANTERN .*/Lantern\.app didn.t answer in 1 seconds" "$TMP/output"'
touch "$TMP/launch-fails"
run run.sh
rm "$TMP/launch-fails"
expect "A launch that fails fails run.sh, naming its simctl call" '[ "$status" -eq 1 ] \
  && grep -qF "Couldn'"'"'t launch the app: xcrun simctl launch $LANTERN com.example.lantern exited with 1" "$TMP/output"'
touch "$TMP/bootstatus-fails"
run run.sh
rm "$TMP/bootstatus-fails"
expect "A bootstatus that fails fails run.sh, naming it, with nothing installed" '[ "$status" -eq 1 ] \
  && grep -qF "Couldn'"'"'t tell whether the Lantern simulator finished booting: xcrun simctl bootstatus $LANTERN exited with 1" "$TMP/output" \
  && ! grep -qE "^xcrun simctl (uninstall|install) " "$TMP/calls.log"'
touch "$TMP/bootstatus-hangs"
started=$SECONDS
DEV_FLOW_BOOT_TIMEOUT=1 run run.sh
rm "$TMP/bootstatus-hangs"
expect "One that never answers is stopped at its limit, with nothing installed and nothing left running" \
  '[ "$status" -eq 1 ] && [ "$((SECONDS - started))" -lt 20 ] \
  && grep -qF "The Lantern simulator didn'"'"'t finish booting in 1 seconds: xcrun simctl bootstatus $LANTERN" "$TMP/output" \
  && ! grep -qE "^xcrun simctl (uninstall|install) " "$TMP/calls.log" && [ -z "$(/usr/bin/pgrep -f "$TMP/test-sleep")" ]'
run run.sh --simulator MiniLantern
expect "For another simulator it waits, says which holds the slot, and fails with nothing installed" '[ "$status" -eq 1 ] \
  && grep -qF "Waiting for a free simulator slot: this Mac takes 1 booted simulator, and these hold them: Lantern" "$TMP/output" \
  && grep -qF "No simulator slot freed in 1 seconds" "$TMP/output" && ! grep -qE "^xcrun simctl (boot|install)" "$TMP/calls.log"'
python3 -c 'import fcntl, sys, time; f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(5)' \
  "$GATE.lock" "$TMP/gate-held" &
holder=$!
while [ ! -e "$TMP/gate-held" ]; do sleep 0.1; done
run run.sh --simulator MiniLantern
kill "$holder" 2> /dev/null
wait "$holder" 2> /dev/null
expect "It waits for the slot without the build gate's lock, which another build holds meanwhile" '[ "$status" -eq 1 ] \
  && grep -qF "No simulator slot freed in 1 seconds" "$TMP/output" && ! grep -qF "build gate run, build or launch" "$TMP/output"'
mark "$LANTERN" Shutdown
touch "$TMP/boot-slow"
: > "$TMP/calls.log"
: > "$TMP/times"
(cd "$REPO" && exec env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_BOOT_MARGIN=1 ./Scripts/run.sh \
  > "$TMP/first" 2>&1) &
FIRST=$!
(cd "$REPO" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_BOOT_MARGIN=1 ./Scripts/run.sh) \
  > "$TMP/output" 2>&1
status=$?
wait "$FIRST"
first=$?
rm "$TMP/boot-slow"
cat "$TMP/first" >> "$TMP/output"
expect "Two run.sh started together on one simulator, with one slot, boot it once and both install" \
  '[ "$status" -eq 0 ] && [ "$first" -eq 0 ] && [ "$(grep -c "^xcrun simctl boot " "$TMP/calls.log")" = "1" ] \
  && [ "$(grep -c "^xcrun simctl install " "$TMP/calls.log")" = "2" ] && ! grep -qF "No simulator slot" "$TMP/output"'
expect "Neither installs before the margin after the boot, which the one that didn't boot waited for" \
  'after_margin 1 && grep -qF "Waiting for another script'"'"'s boot of this simulator to finish" "$TMP/output"'
unset DEV_FLOW_SLOT_TIMEOUT DEV_FLOW_SLOT_REPORT

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All Xcode project tests passed"
else
  echo "$failures Xcode project test(s) failed"
  exit 1
fi
