#!/bin/bash
# Regression tests for simulators.sh: each checkout's iPhone, Watch and iPad simulators, created on first use,
# the Watch paired once, booted at once, and deleted with the worktree
#
# Usage: ./Scripts/tests/test-simulators.sh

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

# A stand-in main checkout with its own copy of the scripts, since the tool runs every script from the
# root of its own checkout, and a worktree, which gets them from the commit
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/simulators.sh" "$MAIN/Scripts/"
mkdir -p "$MAIN/.dev" && cp "$SCRIPTS/tests/config.json" "$MAIN/.dev/config.json"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$MAIN" worktree add --quiet -b feat/hike "$MAIN/.worktrees/hike"
WORKTREE="$MAIN/.worktrees/hike"

# A simctl stand-in. Its devices are name|udid|type|runtime lines in $TMP/devices, the booted ones' UDIDs the
# lines of $TMP/booted, its pairs watch|phone lines in $TMP/pairs, and its runtimes the JSON in $TMP/runtimes. It
# records every call, and knows no other set of simulators. The listing the lookups read, with "available", fails
# with $TMP/list-fails, as the one without it does, and never answers with $TMP/available-hangs, and the pairs'
# listing fails with $TMP/pairs-fails, and the one right after a pair with $TMP/pairs-fail-after-pair. The
# listing without "available" lists the name|udid| lines of $TMP/unavailable too, as simulators whose runtime is
# gone. The simctl command $TMP/hangs names never answers, a create takes half a second with $TMP/create-slow, and
# a pair of a Watch that has one fails, as simctl's does
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
D="$TMP/devices"
P="$TMP/pairs"
B="$TMP/booted"
case "\$*" in
  "simctl list devices" | "simctl list devices available")
    [ ! -e "$TMP/list-fails" ] || { echo "simctl: CoreSimulatorService couldn't be reached" >&2; exit 1; }
    ;;
esac
[ "\$*" != "simctl list devices available" ] || [ ! -e "$TMP/available-hangs" ] || exec "$TMP/list-sleep" 60
[ "\$(cat "$TMP/hangs" 2> /dev/null)" != "\$2" ] || exec "$TMP/list-sleep" 60
case "\$2 \$3" in
  "list devices")
    if [[ " \$* " == *" --json "* ]]; then
      jq -R -s 'split("\n") | map(select(. != "") | split("|")
          | {name: .[0], udid: .[1], deviceTypeIdentifier: .[2], runtime: .[3], state: "Shutdown", isAvailable: true})
        | group_by(.runtime) | map({key: .[0].runtime, value: map(del(.runtime))}) | {devices: from_entries}' "\$D"
    else
      echo "== Devices =="
      echo "-- iOS 27.0 --"
      awk -F'|' -v booted="\$B" 'BEGIN { while ((getline udid < booted) > 0) on[udid] = 1 }
        { print "    " \$1 " (" \$2 ") (" ((\$2 in on) ? "Booted" : "Shutdown") ")" }' "\$D"
      if [[ " \$* " != *" available "* ]] && [ -s "$TMP/unavailable" ]; then
        echo "-- Unavailable: com.apple.CoreSimulator.SimRuntime.iOS-26-0 --"
        awk -F'|' '{ print "    " \$1 " (" \$2 ") (Shutdown) (unavailable, runtime profile not found)" }' "$TMP/unavailable"
      fi
    fi
    ;;
  "list runtimes") cat "$TMP/runtimes" ;;
  "list pairs")
    [ ! -e "$TMP/pairs-fails" ] || exit 1
    [ ! -e "$TMP/pairs-fail-after-pair" ] || ! tail -2 "$TMP/calls.log" | head -1 | grep -q "^xcrun simctl pair " || exit 1
    jq -R -s 'split("\n") | map(select(. != "") | split("|"))
      | {pairs: (map({key: "pair-\(.[0])", value: {watch: {udid: .[0]}, phone: {udid: .[1]}, state: "(active, connected)"}}) | from_entries)}' "\$P"
    ;;
  "create "*)
    [ ! -e "$TMP/create-slow" ] || sleep 0.5
    udid="\$(printf '%08d-0000-0000-0000-000000000000' "\$(( \$(wc -l < "\$D") + 1 ))")"
    echo "\$3|\$udid|\$4|\$5" >> "\$D"
    echo "\$udid"
    ;;
  "pair "*)
    ! grep -q "^\$3|" "\$P" || { echo "simctl: the watch is paired already" >&2; exit 1; }
    echo "\$3|\$4" >> "\$P"
    echo "pair-\$3"
    ;;
  "delete "*)
    grep -v "|\$3|" "\$D" > "\$D.next"; mv "\$D.next" "\$D"
    grep -v "\$3" "\$P" > "\$P.next"; mv "\$P.next" "\$P"
    [ ! -e "$TMP/unavailable" ] || sed -i '' "/|\$3|/d" "$TMP/unavailable"
    ;;
  "shutdown "*)
    # The simulator $TMP/shutdown-stalls names never shuts down, nor does a listing answer from then on
    if [ "\$(cat "$TMP/shutdown-stalls" 2> /dev/null)" = "\$3" ]; then
      touch "$TMP/available-hangs"
      exec "$TMP/list-sleep" 60
    fi
    # stuck leaves it booted and fails; raced fails too, as simctl does for one another run just shut down
    mode="\$(cat "$TMP/shutdown-mode" 2> /dev/null)"
    [ "\$mode" != "stuck" ] || exit 1
    # One at a time on the file, since a checkout's simulators are shut down at once
    until mkdir "\$B.lock" 2> /dev/null; do sleep 0.01; done
    grep -v "^\$3\$" "\$B" > "\$B.next"; mv "\$B.next" "\$B"
    rmdir "\$B.lock"
    [ "\$mode" != "raced" ] || exit 149
    ;;
  "boot "*)
    echo "\$3" >> "\$B"
    ;;
  "bootstatus "*) ;;
  "spawn "*) ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/xcrun"
ln -s /bin/sleep "$TMP/list-sleep"
# A log stand-in, so logs.sh streams nothing real, and an open one, so boot opens no Simulator app
for tool in log open; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/calls.log"\n' "$tool" "$TMP" > "$TMP/bin/$tool"
  chmod +x "$TMP/bin/$tool"
done

PHONE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"
IOS="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
SUMMIT_UDID="B81C59EE-A8F0-44F0-B1CC-1023FEAC68C6"
NEW_IOS="com.apple.CoreSimulator.SimRuntime.iOS-27-2"
NEW_PHONE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"
IPAD_TYPE="com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-16GB"
# A runtime made for one device, a foldable, with 27.2's version, which simctl lists after it
FOLDABLE="com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"
WATCH_TYPE="com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm"

# reset: the Mac has the Summit simulator, no pairs, and iOS 27.0, iOS 27.2 with the foldable's, watchOS 26 and
# watchOS 27 runtimes, each with its device types newest first
reset() {
  echo "Summit|$SUMMIT_UDID|$PHONE_TYPE|$IOS" > "$TMP/devices"
  : > "$TMP/pairs"
  : > "$TMP/booted"
  rm -f "$TMP/shutdown-mode" "$TMP/unavailable" "$TMP/hangs" "$TMP/create-slow" "$TMP/shutdown-stalls" \
    "$TMP/available-hangs"
  : > "$TMP/calls.log"
  cat > "$TMP/runtimes" <<EOF
{"runtimes": [
  {"identifier": "$IOS", "platform": "iOS", "isAvailable": true, "version": "27.0",
   "supportedDeviceTypes": [{"identifier": "$PHONE_TYPE", "name": "iPhone 17 Pro Max"}]},
  {"identifier": "$NEW_IOS", "platform": "iOS", "isAvailable": true, "version": "27.2",
   "supportedDeviceTypes": [{"identifier": "$NEW_PHONE_TYPE", "name": "iPhone 18 Pro"},
     {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPad-mini-A20-Pro", "name": "iPad mini (A20 Pro)"},
     {"identifier": "$IPAD_TYPE", "name": "iPad Pro 13-inch (M5) (16GB)"}]},
  {"identifier": "$FOLDABLE", "platform": "iOS", "isAvailable": true, "version": "27.2",
   "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo", "name": "iPhone Duo"}]},
  {"identifier": "com.apple.CoreSimulator.SimRuntime.watchOS-27-0", "platform": "watchOS", "isAvailable": true, "version": "27.0",
   "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-42mm", "name": "Apple Watch Series 12 (42mm)"},
     {"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm", "name": "Apple Watch Series 12 (46mm)"},
     {"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Ultra-3-49mm", "name": "Apple Watch Ultra 3 (49mm)"}]},
  {"identifier": "com.apple.CoreSimulator.SimRuntime.watchOS-26-0", "platform": "watchOS", "isAvailable": true, "version": "26.0",
   "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm", "name": "Apple Watch Series 11 (46mm)"}]}
]}
EOF
}

# simulators <checkout> <args...>: runs that checkout's copy of the script with the stand-in, and a HOME of its
# own, for the locks
simulators() {
  local checkout="$1"
  shift
  (cd "$checkout" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/simulators.sh "$@" 2>&1)
}

# calls <simctl command>: how many times the stand-in ran it
calls() {
  grep -c "^xcrun simctl $1" "$TMP/calls.log" 2> /dev/null || true
}

# udid_of <name>: the stand-in's UDID of that device
udid_of() {
  grep "^$1|" "$TMP/devices" | cut -d '|' -f 2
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
$output
calls:
$(cat "$TMP/calls.log" 2> /dev/null)
devices:
$(cat "$TMP/devices")"
  fi
}

reset
output="$(simulators "$MAIN" phone)"
status=$?
expect "The main checkout runs on Summit, which exists" test "$status" -eq 0 -a "$output" = "Summit" -a "$(calls create)" = "0"
output="$(simulators "$MAIN" phone --udid)"
status=$?
expect "--udid prints the simulator's UDID" test "$status" -eq 0 -a "$output" = "$SUMMIT_UDID"

output="$(simulators "$WORKTREE" phone)"
status=$?
expect "A worktree gets its own simulator, created with Summit's device type and runtime" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit hike" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike $PHONE_TYPE $IOS" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" phone)"
status=$?
expect "The next run finds it" test "$status" -eq 0 -a "$output" = "Summit hike" -a "$(calls create)" = "1"

output="$(simulators "$WORKTREE" watch)"
status=$?
W="$(udid_of "Summit hike Watch")"
P="$(udid_of "Summit hike")"
expect "The worktree's Watch is created with the newest Series of the newest watchOS runtime, and paired with its phone" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit hike Watch" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike Watch com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm com.apple.CoreSimulator.SimRuntime.watchOS-27-0" "$TMP/calls.log")" \
  -a -n "$(grep -xF "xcrun simctl pair $W $P" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" watch --udid)"
status=$?
expect "A paired Watch is neither created nor paired again" test "$status" -eq 0 -a "$output" = "$W" \
  -a "$(calls create)" = "2" -a "$(calls pair)" = "1"

output="$(simulators "$MAIN" delete)"
status=$?
expect "The main checkout's simulators are never deleted" test "$status" -eq 1 -a "$(calls delete)" = "0" \
  -a -n "$(grep -F "This is the main checkout" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "A worktree's two simulators are deleted, the Watch first" test "$status" -eq 0 -a "$(calls delete)" = "2" \
  -a "$(cut -d '|' -f 1 "$TMP/devices")" = "Summit" -a -z "$(cat "$TMP/pairs")" \
  -a "$(grep -F "Deleted the" <<< "$output" | paste -sd ' ' -)" = "✅ Deleted the Summit hike Watch simulator ✅ Deleted the Summit hike simulator"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "A worktree without simulators deletes nothing" test "$status" -eq 0 -a "$(calls delete)" = "2" \
  -a -n "$(grep -F "no simulators to delete" <<< "$output")"

# A pairs listing that fails once the Watch is made fails watch, naming it, and leaves the Watch unpaired, which the
# next run finds and pairs, making no second one
reset
touch "$TMP/pairs-fails"
output="$(simulators "$WORKTREE" watch)"
status=$?
rm "$TMP/pairs-fails"
expect "A pairs listing that fails after the Watch is made fails watch, naming it, with the Watch made and unpaired" \
  test "$status" -eq 1 -a -n "$(udid_of "Summit hike Watch")" -a "$(calls pair)" = "0" \
  -a -n "$(grep -F "xcrun simctl list pairs --json failed: exit 1" <<< "$output")"
output="$(simulators "$WORKTREE" watch)"
status=$?
expect "The next run pairs that Watch, and makes no second one" test "$status" -eq 0 -a "$(calls pair)" = "1" \
  -a "$(grep -c "^Summit hike Watch|" "$TMP/devices")" = "1" -a "$(tail -1 <<< "$output")" = "Summit hike Watch"
# A Watch paired with another iPhone, one the checkout ran on before, which simctl doesn't pair again: watch and
# boot --watch name it, after simctl's error, and how to delete it, so the next run makes and pairs a new one
W="$(udid_of "Summit hike Watch")"
echo "$W|00000000-0000-4000-8000-000000000000" > "$TMP/pairs"
output="$(simulators "$WORKTREE" watch; simulators "$WORKTREE" boot --watch)"
expect "A Watch paired with another iPhone fails watch and boot --watch, naming it and how to delete it" \
  test "$(grep -c -F "simctl: the watch is paired already" <<< "$output")" = "2" \
  -a "$(grep -c -F "Summit hike Watch didn't pair with Summit hike: simctl's error above says why" <<< "$output")" = "2" \
  -a "$(grep -c -F "delete it, xcrun simctl delete $W, and the next run makes a new one and pairs it" <<< "$output")" = "2" \
  -a "$(calls "boot ")" = "0"
# The listing that follows that failed pair may fail too: its error stays beside simctl's, and so does the remedy
touch "$TMP/pairs-fail-after-pair"
output="$(simulators "$WORKTREE" watch; simulators "$WORKTREE" boot --watch)"
rm "$TMP/pairs-fail-after-pair"
expect "and when the pairs' listing after that pair fails too, both errors stay, with the Watch and how to delete it" \
  test "$(grep -c -F "simctl: the watch is paired already" <<< "$output")" = "2" \
  -a "$(grep -c -F "xcrun simctl list pairs --json failed: exit 1" <<< "$output")" = "2" \
  -a "$(grep -c -F "Summit hike Watch didn't pair with Summit hike: simctl's error above says why" <<< "$output")" = "2" \
  -a "$(grep -c -F "delete it, xcrun simctl delete $W, and the next run makes a new one and pairs it" <<< "$output")" = "2" \
  -a "$(calls "boot ")" = "0"

reset
echo '{"runtimes": []}' > "$TMP/runtimes"
output="$(simulators "$WORKTREE" watch)"
status=$?
expect "Without a watchOS runtime the Watch can't be created" test "$status" -eq 1 -a "$(calls pair)" = "0" \
  -a -n "$(grep -F "No watchOS runtime" <<< "$output")"

# Without a Summit simulator, the main checkout runs on the newest runtime's iPhone, and each worktree on one of
# its own like it, so parallel tickets never install over each other
git -C "$MAIN" worktree add --quiet -b feat/climb "$MAIN/.worktrees/climb"
reset
echo "iPhone 17 Pro Max|$SUMMIT_UDID|$PHONE_TYPE|$IOS" > "$TMP/devices"
output="$(simulators "$MAIN" phone)"
status=$?
expect "Without a Summit simulator, the main checkout runs on the stock iPhone" test "$status" -eq 0 \
  -a "$output" = "iPhone 17 Pro Max" -a "$(calls create)" = "0"
hike="$(simulators "$WORKTREE" phone)"
climb="$(simulators "$MAIN/.worktrees/climb" phone)"
output="$hike $climb"
expect "Each worktree gets a simulator of its own, like the stock iPhone" test "$(tail -1 <<< "$hike")" = "Summit hike" \
  -a "$(tail -1 <<< "$climb")" = "Summit climb" -a "$(calls create)" = "2" \
  -a -n "$(grep -xF "xcrun simctl create Summit climb $PHONE_TYPE $IOS" "$TMP/calls.log")"

# On a Mac whose iPhones are all named after projects, the main checkout runs on the newest runtime's, found by its
# device type, past an iPad of that runtime and before the foldable's runtime of its version, and a worktree gets
# one of its own like it
reset
printf '%s\n' "Harbor|5C3A1F0E-0000-4000-8000-000000000001|$PHONE_TYPE|$IOS" \
  "Quill iPad|5C3A1F0E-0000-4000-8000-000000000002|$IPAD_TYPE|$NEW_IOS" \
  "Quill|5C3A1F0E-0000-4000-8000-000000000003|$NEW_PHONE_TYPE|$NEW_IOS" \
  "Fold|5C3A1F0E-0000-4000-8000-000000000004|com.apple.CoreSimulator.SimDeviceType.iPhone-Duo|$FOLDABLE" > "$TMP/devices"
output="$(simulators "$MAIN" phone)"
status=$?
expect "With only iPhones named after projects, the main checkout runs on the newest runtime's, by its device type" \
  test "$status" -eq 0 -a "$output" = "Quill" -a "$(calls create)" = "0"
output="$(simulators "$WORKTREE" phone)"
status=$?
expect "And a worktree gets one of its own, like it" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit hike" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"

# On a Mac with no iPhone simulator, the main checkout creates Summit, and a worktree its own, as the newest iOS
# runtime's newest iPhone type, not the foldable's listed after it
reset
echo "Quill Watch|5C3A1F0E-0000-4000-8000-000000000001|$WATCH_TYPE|com.apple.CoreSimulator.SimRuntime.watchOS-27-0" > "$TMP/devices"
output="$(simulators "$MAIN" phone)"
status=$?
expect "With no iPhone on the Mac, the main checkout creates Summit as the newest runtime's newest iPhone" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit" -a "$(calls create)" = "1" \
  -a -n "$(grep -xF "xcrun simctl create Summit $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"
output="$(simulators "$MAIN" phone)"
status=$?
expect "And the next run finds it" test "$status" -eq 0 -a "$output" = "Summit" -a "$(calls create)" = "1"
reset
echo "Quill Watch|5C3A1F0E-0000-4000-8000-000000000001|$WATCH_TYPE|com.apple.CoreSimulator.SimRuntime.watchOS-27-0" > "$TMP/devices"
output="$(simulators "$WORKTREE" phone)"
status=$?
expect "And a worktree creates its own the same way" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit hike" \
  -a "$(calls create)" = "1" -a -n "$(grep -xF "xcrun simctl create Summit hike $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"
reset
: > "$TMP/devices"
echo '{"runtimes": []}' > "$TMP/runtimes"
output="$(simulators "$MAIN" phone)"
status=$?
expect "With no iPhone and no iOS runtime to create one from, there's no simulator" test "$status" -eq 1 \
  -a "$(calls create)" = "0" -a -n "$(grep -F "No iPhone simulator" <<< "$output")"

# The iPad, each checkout's own, created on first use as the newest runtime's newest iPad Pro, and deleted with the
# worktree
reset
output="$(simulators "$MAIN" ipad)"
status=$?
expect "The main checkout's iPad is created on first use, as the newest runtime's newest iPad Pro" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit iPad" \
  -a -n "$(grep -xF "xcrun simctl create Summit iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")"
output="$(simulators "$MAIN" ipad --udid)"
status=$?
expect "The next run finds it, and --udid prints its UDID" test "$status" -eq 0 -a "$output" = "$(udid_of "Summit iPad")" \
  -a "$(calls create)" = "1"
output="$(simulators "$WORKTREE" ipad)"
status=$?
expect "A worktree's iPad is its own" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit hike iPad" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")"
simulators "$WORKTREE" phone > /dev/null
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes the worktree's iPad with its phone, and the main checkout's stay" test "$status" -eq 0 \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,Summit iPad" \
  -a "$(grep -F "Deleted the" <<< "$output" | paste -sd ' ' -)" = "✅ Deleted the Summit hike iPad simulator ✅ Deleted the Summit hike simulator"
echo '{"runtimes": []}' > "$TMP/runtimes"
output="$(simulators "$WORKTREE" ipad)"
status=$?
expect "Without an iOS runtime with an iPad Pro, the iPad can't be created" test "$status" -eq 1 -a "$(calls create)" = "3" \
  -a -n "$(grep -F "No iOS runtime with an iPad Pro" <<< "$output")"

# The iPad a ticket names: --device gives the checkout's simulator for that iPad, named after the device type simctl
# has for it, and made on first use on the newest iOS runtime that has one. Here iOS 27.2 has two generations of the
# 11-inch iPad Pro, the newest first with its two memories, and only iOS 27.0 has the iPad Air
reset
T="com.apple.CoreSimulator.SimDeviceType"
MINI_TYPE="$T.iPad-mini-A20-Pro"
cat > "$TMP/runtimes" <<EOF
{"runtimes": [
  {"identifier": "$IOS", "platform": "iOS", "isAvailable": true, "version": "27.0",
   "supportedDeviceTypes": [{"identifier": "$PHONE_TYPE", "name": "iPhone 17 Pro Max"},
     {"identifier": "$T.iPad-Air-11-inch-M3", "name": "iPad Air 11-inch (M3)"},
     {"identifier": "$T.iPad-Pro-11-inch-M4-8GB", "name": "iPad Pro 11-inch (M4)"}]},
  {"identifier": "$NEW_IOS", "platform": "iOS", "isAvailable": true, "version": "27.2",
   "supportedDeviceTypes": [{"identifier": "$NEW_PHONE_TYPE", "name": "iPhone 18 Pro"},
     {"identifier": "$MINI_TYPE", "name": "iPad mini (A20 Pro)"},
     {"identifier": "$IPAD_TYPE", "name": "iPad Pro 13-inch (M5) (16GB)"},
     {"identifier": "$T.iPad-Pro-11-inch-M5-16GB", "name": "iPad Pro 11-inch (M5) (16GB)"},
     {"identifier": "$T.iPad-Pro-11-inch-M5-12GB", "name": "iPad Pro 11-inch (M5)"},
     {"identifier": "$T.iPad-Pro-11-inch-M4-8GB", "name": "iPad Pro 11-inch (M4)"}]}
]}
EOF
output="$(simulators "$WORKTREE" ipad --device "iPad Pro 11-inch")"
status=$?
expect "ipad --device makes the worktree's simulator for the iPad named: the newest runtime's first of that name before a parenthesis" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit hike iPad Pro 11-inch (M5) (16GB)" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad Pro 11-inch (M5) (16GB) $T.iPad-Pro-11-inch-M5-16GB $NEW_IOS" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" ipad --udid --device "ipad pro 11-INCH (m5) (16gb)")"
status=$?
expect "The next run finds it by its whole name, whatever the case, and --udid prints its UDID" test "$status" -eq 0 \
  -a "$output" = "$(udid_of "Summit hike iPad Pro 11-inch (M5) (16GB)")" -a "$(calls create)" = "1"
output="$(simulators "$WORKTREE" ipad --device "iPad Pro 11-inch (M5)")"
status=$?
expect "A whole name is that device, not one that goes on from it" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit hike iPad Pro 11-inch (M5)" -a "$(calls create)" = "2"
output="$(simulators "$WORKTREE" ipad --device "iPad Air 11-inch")"
status=$?
expect "An iPad only an older runtime has is made on that one, the newest that has it" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit hike iPad Air 11-inch (M3)" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad Air 11-inch (M3) $T.iPad-Air-11-inch-M3 $IOS" "$TMP/calls.log")"
IPADS="iPad mini (A20 Pro), iPad Pro 13-inch (M5) (16GB), iPad Pro 11-inch (M5) (16GB), iPad Pro 11-inch (M5), iPad Pro 11-inch (M4), iPad Air 11-inch (M3)"
output="$(simulators "$WORKTREE" ipad --device "iPad Pro")"
status=$?
expect "A name that goes on with more than a parenthesis is no device: it's refused, with the iPads to name, each once" \
  test "$status" -eq 1 -a "$(calls create)" = "3" \
  -a -n "$(grep -F "No iOS runtime here has an iPad named \"iPad Pro\". The iPads to name: $IPADS" <<< "$output")"
output="$(simulators "$WORKTREE" ipad --device "iPhone 18 Pro")"
status=$?
expect "An iPhone's name is refused the same way" test "$status" -eq 1 -a "$(calls create)" = "3" \
  -a -n "$(grep -F "No iOS runtime here has an iPad named \"iPhone 18 Pro\"" <<< "$output")"
output="$(simulators "$WORKTREE" ipad --device)"
status=$?
expect "--device with no name is refused" test "$status" -eq 1 -a -n "$(grep -F -- "--device needs an iPad" <<< "$output")"
output="$(simulators "$WORKTREE" phone --device "iPad mini"; simulators "$WORKTREE" boot --watch --device "iPad mini")"
expect "and only ipad and boot --ipad take it" test "$(grep -c -F "Unknown option: --device" <<< "$output")" = "2" \
  -a "$(calls create)" = "3"
output="$(simulators "$WORKTREE" ipad)"
status=$?
expect "Without --device, the iPad is still the newest runtime's newest iPad Pro" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit hike iPad" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" boot --ipad --device "iPad mini")"
status=$?
MINI_IPAD="$(udid_of "Summit hike iPad mini (A20 Pro)")"
expect "boot --ipad --device makes the iPad named on first use, and boots it" test "$status" -eq 0 \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad mini (A20 Pro) $MINI_TYPE $NEW_IOS" "$TMP/calls.log")" \
  -a -n "$(grep -xF "xcrun simctl boot $MINI_IPAD" "$TMP/calls.log")" \
  -a -n "$(grep -F "Booted the Summit hike iPad mini (A20 Pro) simulator" <<< "$output")"
mv "$TMP/runtimes" "$TMP/runtimes.kept"
output="$(simulators "$WORKTREE" ipad --device "iPad Pro 13-inch")"
status=$?
mv "$TMP/runtimes.kept" "$TMP/runtimes"
expect "A runtimes listing that fails fails ipad --device, naming it, and makes no simulator" test "$status" -eq 1 \
  -a "$(calls create)" = "5" -a -n "$(grep -F "xcrun simctl list runtimes --json failed" <<< "$output")"
# shutdown and delete take the iPads made with --device, by their names, which go on from "<checkout> iPad "
output="$(simulators "$MAIN" shutdown)"
status=$?
expect "The main checkout's shutdown leaves a worktree's named iPad booted" test "$status" -eq 0 \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$MINI_IPAD" -a "$(calls shutdown)" = "0"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "The worktree's shutdown shuts down its named iPad" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a -n "$(grep -F "Shut down the Summit hike iPad mini (A20 Pro) simulator" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete removes every iPad of the worktree, those made with --device too" test "$status" -eq 0 \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit" -a "$(grep -c -F "Deleted the" <<< "$output")" = "5"

# logs.sh streams the log of the checkout's simulator, where the app logs, and the Mac's with --mac
cp "$SCRIPTS/logs.sh" "$WORKTREE/Scripts/"
reset
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/logs.sh 2>&1)"
status=$?
R="$(udid_of "Summit hike")"
expect "logs.sh streams the worktree's simulator's log" test "$status" -eq 0 -a -n "$R" \
  -a -n "$(grep -F "xcrun simctl spawn $R log stream --predicate process == \"Summit\"" "$TMP/calls.log")"
: > "$TMP/calls.log"
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/logs.sh --mac 2>&1)"
status=$?
expect "logs.sh --mac streams the Mac's log" test "$status" -eq 0 -a "$(calls spawn)" = "0" \
  -a -n "$(grep -F "log stream --predicate process == \"Summit\"" "$TMP/calls.log")"

# Another project's worktree simulator, and one whose name only starts with this worktree's, listed after it, are
# never taken for it: --udid prints its own, and delete deletes only it, or nothing when it doesn't exist
HIKE="5C3A1F0E-0000-4000-8000-0000000000AA"
WILD="5C3A1F0E-0000-4000-8000-0000000000BB"
ARCHIVE="5C3A1F0E-0000-4000-8000-0000000000CC"
reset
printf '%s\n' "Summit hike|$HIKE|$PHONE_TYPE|$IOS" "WildSummit hike|$WILD|$PHONE_TYPE|$IOS" \
  "Summit hike (archive)|$ARCHIVE|$PHONE_TYPE|$IOS" >> "$TMP/devices"
output="$(simulators "$WORKTREE" phone --udid)"
status=$?
expect "--udid prints the worktree's own simulator, not a longer name listed after it" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "$HIKE" -a "$(calls create)" = "0"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes only the worktree's own simulator" test "$status" -eq 0 -a "$(calls delete)" = "1" \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,WildSummit hike,Summit hike (archive)"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "Without its own simulator, delete deletes nothing, however alike the others' names are" test "$status" -eq 0 \
  -a "$(calls delete)" = "1" -a -n "$(grep -F "no simulators to delete" <<< "$output")" \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,WildSummit hike,Summit hike (archive)"

# shutdown: this checkout's simulators that are booted, its tests' too, none created, and no other checkout's
reset
HIKE="AAAAAAAA-0000-4000-8000-000000000001"
HIKE_IPAD="AAAAAAAA-0000-4000-8000-000000000002"
HIKE_TESTS="AAAAAAAA-0000-4000-8000-000000000003"
TESTS="AAAAAAAA-0000-4000-8000-000000000004"
CLIMB="AAAAAAAA-0000-4000-8000-000000000005"
printf '%s\n' "Summit hike|$HIKE|$PHONE_TYPE|$IOS" "Summit hike iPad|$HIKE_IPAD|$IPAD_TYPE|$NEW_IOS" \
  "Summit hike Tests|$HIKE_TESTS|$PHONE_TYPE|$IOS" "Summit Tests|$TESTS|$PHONE_TYPE|$IOS" \
  "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" >> "$TMP/devices"
# booted <udid>...: the stand-in's booted simulators
booted() {
  printf '%s\n' "$@" > "$TMP/booted"
}
booted "$SUMMIT_UDID" "$HIKE" "$HIKE_TESTS" "$TESTS" "$CLIMB"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown shuts down the worktree's booted simulators, its tests' too, and leaves the others' booted" \
  test "$status" -eq 0 -a "$(calls shutdown)" = "2" -a "$(calls create)" = "0" \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$SUMMIT_UDID,$TESTS,$CLIMB" \
  -a "$(grep -c -F "Shut down the" <<< "$output")" = "2" -a -n "$(grep -F "Shut down the Summit hike Tests simulator" <<< "$output")"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "With none booted, shutdown says so and calls nothing" test "$status" -eq 0 -a "$(calls shutdown)" = "2" \
  -a -n "$(grep -F "None of this checkout's simulators is booted" <<< "$output")"
output="$(simulators "$MAIN" shutdown)"
status=$?
expect "By hand in the main checkout, it shuts down the main checkout's, with Summit Tests" test "$status" -eq 0 \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$CLIMB"
booted "$HIKE" "$HIKE_IPAD"
echo stuck > "$TMP/shutdown-mode"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "A simulator that stays booted fails the command, after the others are tried, and is named" test "$status" -eq 1 \
  -a "$(calls shutdown)" = "6" \
  -a -n "$(grep -F "Couldn't shut down Summit hike iPad, Summit hike: still booted" <<< "$output")"
echo raced > "$TMP/shutdown-mode"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "A shutdown that fails for a simulator another run just shut down counts as done" test "$status" -eq 0 \
  -a ! -s "$TMP/booted" -a "$(grep -c -F "Shut down the" <<< "$output")" = "2"
rm "$TMP/shutdown-mode"
# A listing that fails or doesn't answer fails shutdown and delete before they change anything, so the idle step
# records a failure, and the next run does it all
booted "$HIKE" "$HIKE_IPAD"
touch "$TMP/list-fails"
: > "$TMP/calls.log"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown fails when simctl can't list, naming the listing, before it shuts any down" test "$status" -eq 1 \
  -a "$(calls shutdown)" = "0" -a "$(paste -sd ',' - < "$TMP/booted")" = "$HIKE,$HIKE_IPAD" \
  -a -n "$(grep -F "xcrun simctl list devices available failed: simctl: CoreSimulatorService couldn't be reached" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
rm "$TMP/list-fails"
expect "and so does delete, before it deletes any" test "$status" -eq 1 -a "$(calls delete)" = "0" \
  -a -n "$(grep -F "Summit hike iPad|" "$TMP/devices")" \
  -a -n "$(grep -F "xcrun simctl list devices failed: simctl: CoreSimulatorService couldn't be reached" <<< "$output")"
touch "$TMP/available-hangs"
started=$SECONDS
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SIMCTL_TIMEOUT=1 ./Scripts/simulators.sh shutdown 2>&1)"
status=$?
rm "$TMP/available-hangs"
expect "A listing that doesn't answer fails shutdown at its limit, naming it, with none shut down" test "$status" -eq 1 \
  -a "$((SECONDS - started))" -lt 20 -a "$(calls shutdown)" = "0" -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "xcrun simctl list devices available didn't answer in 1 seconds" <<< "$output")"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "With the listing back, the next run shuts them all down" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a "$(grep -c -F "Shut down the" <<< "$output")" = "2"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes the worktree's test simulator with its others, and never the main checkout's" test "$status" -eq 0 \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,Summit Tests,Summit climb"

# The Watch simulator a worktree's Watch UI tests run on, which test.sh --ui creates unpaired, is its own too
reset
HIKE_TESTS_WATCH="AAAAAAAA-0000-4000-8000-000000000006"
echo "Summit hike Tests Watch|$HIKE_TESTS_WATCH|$WATCH_TYPE|com.apple.CoreSimulator.SimRuntime.watchOS-27-0" \
  >> "$TMP/devices"
booted "$HIKE_TESTS_WATCH"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown shuts down the worktree's test Watch simulator" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a -n "$(grep -F "Shut down the Summit hike Tests Watch simulator" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "and delete deletes it" test "$status" -eq 0 -a -z "$(grep -F "Summit hike Tests Watch" "$TMP/devices")" \
  -a -n "$(grep -F "Deleted the Summit hike Tests Watch simulator" <<< "$output")"

# Two first uses at once make one simulator of a name, each under its name's lock: two watch, which make the phone
# too, and two ipad, started together in a worktree with none, with a create slow enough for each pair to overlap
reset
touch "$TMP/create-slow"
for run in "watch" "watch --udid" "ipad" "ipad --udid"; do
  # shellcheck disable=SC2086
  (simulators "$WORKTREE" $run > "$TMP/at-once-${run// /}" 2>&1; echo "$?" > "$TMP/at-once-${run// /}.status") &
done
wait
rm "$TMP/create-slow"
status="$(cat "$TMP"/at-once-*.status | paste -sd ' ' -)"
output="$(cat "$TMP"/at-once-watch "$TMP"/at-once-watch--udid "$TMP"/at-once-ipad "$TMP"/at-once-ipad--udid)"
expect "Two first uses at once make one phone, one Watch and one iPad, and pair the Watch once" \
  test "$status" = "0 0 0 0" -a "$(calls create)" = "3" -a "$(grep -c "^Summit hike|" "$TMP/devices")" = "1" \
  -a "$(grep -c "^Summit hike Watch|" "$TMP/devices")" = "1" -a "$(grep -c "^Summit hike iPad|" "$TMP/devices")" = "1" \
  -a "$(wc -l < "$TMP/pairs" | tr -d ' ')" = "1"

# Two simulators of one name, as two first uses made before the name had a lock, and one whose runtime is gone:
# shutdown shuts down every booted one of a name, and delete deletes them all, with their locks, each simulator's by
# its name and a boot's by its UDID, and no other checkout's
GATES="$TMP/home/Library/Developer/Xcode/DerivedData/dev-flow-gate"
# lock_of <name or UDID>: the digest a simulator's lock file is named by
lock_of() {
  printf '%s' "$1" | shasum -a 256 | cut -c 1-12
}
reset
DOUBLE="AAAAAAAA-0000-4000-8000-000000000007"
GONE="AAAAAAAA-0000-4000-8000-000000000008"
printf '%s\n' "Summit hike|$HIKE|$PHONE_TYPE|$IOS" "Summit hike|$DOUBLE|$PHONE_TYPE|$IOS" \
  "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" >> "$TMP/devices"
echo "Summit hike Tests|$GONE|" > "$TMP/unavailable"
booted "$HIKE" "$DOUBLE" "$CLIMB"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown shuts down every booted simulator of a name" test "$status" -eq 0 -a "$(calls shutdown)" = "2" \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$CLIMB" -a "$(grep -c -F "Shut down the Summit hike simulator" <<< "$output")" = "2"
# They're shut down at once: one whose shutdown never answers, and whose check's listing then doesn't either, takes
# none of the others' time, which are down while it still stalls, so each has its time within the idle step's limit
booted "$HIKE" "$DOUBLE" "$HIKE_IPAD" "$CLIMB"
echo "Summit hike iPad|$HIKE_IPAD|$IPAD_TYPE|$NEW_IOS" >> "$TMP/devices"
echo "$HIKE_IPAD" > "$TMP/shutdown-stalls"
started=$SECONDS
(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SHUTDOWN_TIMEOUT=4 \
  DEV_FLOW_SIMCTL_TIMEOUT=4 ./Scripts/simulators.sh shutdown > "$TMP/stalled" 2>&1) &
stalled=$!
sleep 2
meanwhile="$(paste -sd ',' - < "$TMP/booted") $(kill -0 "$stalled" 2> /dev/null && echo running)"
wait "$stalled"
status=$?
output="$(cat "$TMP/stalled")"
rm "$TMP/shutdown-stalls" "$TMP/available-hangs"
expect "A shutdown that stalls, with its check's listing, takes none of the others' time: they're down meanwhile" \
  test "$meanwhile" = "$HIKE_IPAD,$CLIMB running" -a "$status" -eq 1 -a "$((SECONDS - started))" -lt 20 \
  -a "$(grep -c -F "Shut down the Summit hike simulator" <<< "$output")" = "2" \
  -a -n "$(grep -F "Couldn't shut down Summit hike iPad: still booted" <<< "$output")" \
  -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")"
sed -i '' "/|$HIKE_IPAD|/d" "$TMP/devices"
booted "$CLIMB"
rm -rf "$GATES" && mkdir -p "$GATES"
for lock in "simulator-$(lock_of "Summit hike")" "simulator-boot-$(lock_of "$DOUBLE")" "simulator-$(lock_of "Summit climb")"; do
  touch "$GATES/$lock.lock"
  mkdir "$GATES/$lock.lock.holders"
done
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes every simulator of a name, and one whose runtime is gone" test "$status" -eq 0 \
  -a "$(calls delete)" = "3" -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,Summit climb" \
  -a ! -s "$TMP/unavailable" -a "$(grep -c -F "Deleted the Summit hike simulator" <<< "$output")" = "2" \
  -a -n "$(grep -F "Deleted the Summit hike Tests simulator" <<< "$output")"
expect "and their locks, a name's and a boot's, with the holders' folders, and no other checkout's" \
  test "$(ls "$GATES" | paste -sd ' ' -)" = "simulator-$(lock_of "Summit climb").lock simulator-$(lock_of "Summit climb").lock.holders"

# A main checkout that runs on another app's iPhone, with no simulator of its own name, names its Watch after itself,
# as the doc's table and shutdown do
reset
echo "Harbor|$SUMMIT_UDID|$PHONE_TYPE|$IOS" > "$TMP/devices"
output="$(simulators "$MAIN" watch)"
status=$?
SUMMIT_WATCH="$(udid_of "Summit Watch")"
expect "Without a Summit simulator, the main checkout's Watch is Summit Watch, paired with the iPhone it runs on" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit Watch" -a -n "$SUMMIT_WATCH" \
  -a -z "$(grep -F "Harbor Watch" "$TMP/devices")" -a -n "$(grep -xF "xcrun simctl pair $SUMMIT_WATCH $SUMMIT_UDID" "$TMP/calls.log")"
booted "$SUMMIT_WATCH"
output="$(simulators "$MAIN" shutdown)"
status=$?
expect "which shutdown shuts down as the checkout's own" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a -n "$(grep -F "Shut down the Summit Watch simulator" <<< "$output")"

# Every simctl call that changes a simulator has a limit, 5 minutes, or the suite's second: a create, a pair, and
# delete's shutdown and delete that never answer fail the script, naming the call, with nothing left running
# limited <args...>: simulators.sh in the worktree, with a simctl limit of 1 second
limited() {
  (cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SIMCTL_TIMEOUT=1 \
    ./Scripts/simulators.sh "$@" 2>&1)
}
reset
echo create > "$TMP/hangs"
output="$(limited phone)"
status=$?
expect "A create that doesn't answer is stopped at its limit, failing the script, naming it" test "$status" -eq 1 \
  -a -z "$(udid_of "Summit hike")" -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "xcrun simctl create Summit hike $PHONE_TYPE $IOS didn't answer in 1 seconds" <<< "$output")"
printf '%s\n' "Summit hike|$HIKE|$PHONE_TYPE|$IOS" \
  "Summit hike Watch|$HIKE_TESTS_WATCH|$WATCH_TYPE|com.apple.CoreSimulator.SimRuntime.watchOS-27-0" >> "$TMP/devices"
echo pair > "$TMP/hangs"
output="$(limited watch)"
status=$?
expect "and so is a pair" test "$status" -eq 1 -a ! -s "$TMP/pairs" -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "xcrun simctl pair $HIKE_TESTS_WATCH $HIKE didn't answer in 1 seconds" <<< "$output")"
echo shutdown > "$TMP/hangs"
output="$(limited delete)"
status=$?
expect "and delete's shutdown, with nothing deleted" test "$status" -eq 1 -a "$(calls delete)" = "0" \
  -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "xcrun simctl shutdown $HIKE_TESTS_WATCH didn't answer in 1 seconds" <<< "$output")"
echo delete > "$TMP/hangs"
output="$(limited delete)"
status=$?
expect "and its delete" test "$status" -eq 1 -a -n "$(udid_of "Summit hike Watch")" \
  -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "xcrun simctl delete $HIKE_TESTS_WATCH didn't answer in 1 seconds" <<< "$output")"

# boot: the checkout's phone, its iPad, or the phone with its Watch, booted at once as run.sh boots before it
# installs, however many simulators the Mac has booted. No script lists the parallel testing clones' set or the
# previews', which the stand-in doesn't know, and nothing reads the setting an earlier version took a limit from
reset
SETTINGS="$TMP/home/.config/dev-flow/settings"
mkdir -p "$TMP/home/.config/dev-flow"
echo "DEV_FLOW_SIMULATORS=nonsense" > "$SETTINGS"
printf '%s\n' "Summit hike|$HIKE|$PHONE_TYPE|$IOS" "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" \
  "Summit Tests|$TESTS|$PHONE_TYPE|$IOS" >> "$TMP/devices"
# booting [<argument>...]: simulators.sh boot in the worktree, with $MARGIN seconds after its own boot, none by default
booting() {
  (cd "$WORKTREE" && env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_BOOT_MARGIN="${MARGIN:-0}" \
    ./Scripts/simulators.sh boot "$@" 2>&1)
}
booted "$SUMMIT_UDID" "$CLIMB" "$TESTS"
: > "$TMP/calls.log"
started=$SECONDS
output="$(MARGIN=1 booting)"
status=$?
expect "boot boots the worktree's phone at once, with three others booted, opening the Simulator app in the background, as run.sh does" \
  test "$status" -eq 0 -a "$(calls "boot $HIKE")" = "1" -a "$(paste -sd ',' - < "$TMP/booted")" = "$SUMMIT_UDID,$CLIMB,$TESTS,$HIKE" \
  -a -n "$(grep -xF "open -g -a Simulator" "$TMP/calls.log")" -a -n "$(grep -F "Booted the Summit hike simulator" <<< "$output")" \
  -a -z "$(grep -iE "slot|Waiting for" <<< "$output")" \
  -a "$(grep -oE "^xcrun simctl boot(status)? " "$TMP/calls.log" | paste -sd ',' -)" = "xcrun simctl boot ,xcrun simctl bootstatus "
expect "and returns once bootstatus answers and the margin after its own boot is over" \
  test -n "$(grep -F "Waiting 1 s more for the system to finish starting, past bootstatus" <<< "$output")" \
  -a "$((SECONDS - started))" -ge 1
output="$(MARGIN=1 booting)"
status=$?
expect "With the phone booted already, boot leaves it as it is and says so, once bootstatus answers" test "$status" -eq 0 \
  -a -z "$(grep -F "s more for the system to finish starting" <<< "$output")" \
  -a "$(calls "boot ")" = "1" -a "$(calls bootstatus)" = "2" \
  -a -n "$(grep -F "The Summit hike simulator was booted already, and is left as it is" <<< "$output")"
output="$(booting --ipad)"
status=$?
IPAD="$(udid_of "Summit hike iPad")"
expect "boot --ipad creates the worktree's iPad on first use, as the newest runtime's newest iPad Pro, and boots it" \
  test "$status" -eq 0 -a -n "$IPAD" -a "$(calls "boot $IPAD")" = "1" \
  -a -n "$(grep -xF "xcrun simctl create Summit hike iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")" \
  -a -n "$(grep -F "Booted the Summit hike iPad simulator" <<< "$output")"
# boot --watch: the worktree's phone and its Watch, made and paired as watch makes them, on any Mac
booted "$SUMMIT_UDID" "$CLIMB" "$TESTS"
phone_boots="$(calls "boot $HIKE")"
output="$(booting --watch)"
status=$?
HIKE_WATCH="$(udid_of "Summit hike Watch")"
expect "boot --watch boots the phone and its new paired Watch at once, whatever else is booted" \
  test "$status" -eq 0 -a -n "$HIKE_WATCH" -a "$(calls "boot $HIKE")" = "$((phone_boots + 1))" \
  -a -z "$(grep -iE "slot|Waiting for" <<< "$output")" \
  -a -n "$(grep -xF "xcrun simctl pair $HIKE_WATCH $HIKE" "$TMP/calls.log")" -a "$(calls "boot $HIKE_WATCH")" = "1" \
  -a -n "$(grep -F "Booted the Summit hike simulator" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit hike Watch simulator" <<< "$output")"
booted "$HIKE"
output="$(booting --watch)"
status=$?
expect "With the phone booted, it boots the Watch alone, and pairs it no more" \
  test "$status" -eq 0 -a "$(calls "boot $HIKE")" = "$((phone_boots + 1))" -a "$(calls "boot $HIKE_WATCH")" = "2" \
  -a "$(calls pair)" = "1" -a -n "$(grep -F "The Summit hike simulator was booted already, and is left as it is" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit hike Watch simulator" <<< "$output")"
# A listing that fails is never read as nothing booted
booted "$SUMMIT_UDID"
boots="$(calls "boot ")"
touch "$TMP/list-fails"
output="$(booting)"
status=$?
rm "$TMP/list-fails"
expect "A listing that fails fails boot, naming it, with nothing booted" test "$status" -eq 1 \
  -a "$(calls "boot ")" = "$boots" -a -n "$(grep -F "xcrun simctl list devices available failed" <<< "$output")"
expect "No boot listed the testing clones' set or the previews', and the old setting changed none" \
  test -z "$(grep -F -- "--set" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" shutdown --ipad)"
status=$?
expect "--ipad goes with boot alone" test "$status" -eq 1 -a -n "$(grep -F "Unknown option: --ipad" <<< "$output")"
called="$(wc -l < "$TMP/calls.log")"
output="$(simulators "$WORKTREE" boot --udid; simulators "$WORKTREE" shutdown --udid; simulators "$WORKTREE" delete --udid)"
expect "and --udid with phone, watch and ipad: boot, shutdown and delete refuse it, calling no simctl" \
  test "$(grep -c -F "Unknown option: --udid. See --help for what it takes" <<< "$output")" = "3" \
  -a "$(wc -l < "$TMP/calls.log")" = "$called"
output="$(simulators "$WORKTREE" boot -h; simulators "$WORKTREE" ipad --udid --help)"
status=$?
expect "A command's -h or --help prints the usage" test "$status" -eq 0 \
  -a "$(grep -c -F "Usage: simulators.sh phone [--udid]" <<< "$output")" = "2" -a "$(wc -l < "$TMP/calls.log")" = "$called"
output="$(simulators "$WORKTREE" wait)"
status=$?
expect "wait is no command any more" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown command: wait. See: simulators.sh --help" <<< "$output")"

output="$(simulators "$MAIN" --help)"
status=$?
expect "The help says boot boots the phone, its iPad or the phone with its Watch at once, and names no wait or slot" \
  test "$status" -eq 0 -a -n "$(grep -F "simulators.sh boot [--ipad [--device <iPad>] | --watch]" <<< "$output")" \
  -a -n "$(grep -F "simulators.sh ipad [--udid] [--device <iPad>]" <<< "$output")" \
  -a -n "$(grep -F "first use as above, at once, as run.sh does" <<< "$output")" \
  -a -z "$(grep -iE "slot|simulators.sh wait|DEV_FLOW_SIMULATORS" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All simulators tests passed"
else
  echo "$failures simulators test(s) failed"
  exit 1
fi
