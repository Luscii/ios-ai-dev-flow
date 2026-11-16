#!/bin/bash
# Regression tests for simulators.sh: each checkout's iPhone, Watch and iPad simulators, created on first use,
# the Watch paired once, and deleted with the worktree, and the wait for a free slot of the Mac's limit on booted
# simulators
#
# Usage: ./Scripts/tests/test-simulators.sh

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

# A stand-in main checkout with its own copy of the scripts, since the tool runs every script from the
# root of its own checkout, and a worktree, which gets them from the commit
MAIN="$TMP/summit-ios"
git init --quiet -b main "$MAIN"
mkdir -p "$MAIN/Scripts"
cp "$SCRIPTS/dev" "$SCRIPTS/simulators.sh" "$MAIN/Scripts/"
mkdir -p "$MAIN/.dev" && cp "$SCRIPTS/tests/config.json" "$MAIN/.dev/config.json"
git -C "$MAIN" add -A
git -C "$MAIN" -c user.name=test -c user.email=test@example.com commit -q -m "base"
git -C "$MAIN" worktree add --quiet -b feat/race "$MAIN/.worktrees/race"
WORKTREE="$MAIN/.worktrees/race"

# A simctl stand-in. Its devices are name|udid|type|runtime lines in $TMP/devices, the booted ones' UDIDs the
# lines of $TMP/booted, its pairs watch|phone lines in $TMP/pairs, and its runtimes the JSON in $TMP/runtimes. It
# records every call. The testing and the previews set list the lines of $TMP/set-<name>, and fail without the
# file, as simctl does for a set whose folder is missing, and in JSON the file $TMP/set-<name>.json, failing
# without it. With $TMP/list-hangs, the listing the slots are counted
# from, the one without "available", never answers. The one the lookups read, with "available", fails with
# $TMP/list-fails and never answers with $TMP/available-hangs, the pairs' listing fails with $TMP/pairs-fails, and
# with $TMP/boot-slow a boot takes 2 seconds, touching $TMP/booting as it starts
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
D="$TMP/devices"
P="$TMP/pairs"
B="$TMP/booted"
if [ "\$2" = "--set" ]; then
  [ -e "$TMP/set-\$3" ] || exit 1
  # A set's shutdown marks its simulator shut down in the set's listing, and fails with \$TMP/set-shutdown-fails
  if [ "\$4" = "shutdown" ]; then
    [ ! -e "$TMP/set-shutdown-fails" ] || exit 1
    sed -i '' "/(\$5)/s/(Boot[a-z]*)/(Shutdown)/" "$TMP/set-\$3"
    exit 0
  fi
  [[ " \$* " != *" --json "* ]] || exec cat "$TMP/set-\$3.json"
  echo "Using the \$3 Device Set"
  cat "$TMP/set-\$3"
  exit 0
fi
[ "\$*" != "simctl list devices" ] || [ ! -e "$TMP/list-hangs" ] || exec "$TMP/list-sleep" 60
if [ "\$*" = "simctl list devices available" ]; then
  [ ! -e "$TMP/list-fails" ] || { echo "simctl: CoreSimulatorService couldn't be reached" >&2; exit 1; }
  [ ! -e "$TMP/available-hangs" ] || exec "$TMP/list-sleep" 60
fi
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
    fi
    ;;
  "list runtimes") cat "$TMP/runtimes" ;;
  "list pairs")
    [ ! -e "$TMP/pairs-fails" ] || exit 1
    jq -R -s 'split("\n") | map(select(. != "") | split("|"))
      | {pairs: (map({key: "pair-\(.[0])", value: {watch: {udid: .[0]}, phone: {udid: .[1]}, state: "(active, connected)"}}) | from_entries)}' "\$P"
    ;;
  "create "*)
    udid="\$(printf '%08d-0000-0000-0000-000000000000' "\$(( \$(wc -l < "\$D") + 1 ))")"
    echo "\$3|\$udid|\$4|\$5" >> "\$D"
    echo "\$udid"
    ;;
  "pair "*)
    echo "\$3|\$4" >> "\$P"
    echo "pair-\$3"
    ;;
  "delete "*)
    grep -v "|\$3|" "\$D" > "\$D.next"; mv "\$D.next" "\$D"
    grep -v "\$3" "\$P" > "\$P.next"; mv "\$P.next" "\$P"
    ;;
  "shutdown "*)
    # stuck leaves it booted and fails; raced fails too, as simctl does for one another run just shut down
    mode="\$(cat "$TMP/shutdown-mode" 2> /dev/null)"
    [ "\$mode" != "stuck" ] || exit 1
    grep -v "^\$3\$" "\$B" > "\$B.next"; mv "\$B.next" "\$B"
    [ "\$mode" != "raced" ] || exit 149
    ;;
  "boot "*)
    if [ -e "$TMP/boot-slow" ]; then touch "$TMP/booting"; sleep 2; fi
    echo "\$3" >> "\$B"
    ;;
  "bootstatus "*) ;;
  "spawn "*) ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/xcrun"
# The Mac's memory, in $TMP/memory, as sysctl prints it
printf '#!/bin/bash\ncat "%s/memory"\n' "$TMP" > "$TMP/bin/sysctl"
chmod +x "$TMP/bin/sysctl"
ln -s /bin/sleep "$TMP/list-sleep"
# A ps stand-in, which prints $TMP/ps-output, the processes' elapsed times and commands, and fails with $TMP/ps-fails
printf '#!/bin/bash\n[ ! -e "%s/ps-fails" ] || exit 1\ncat "%s/ps-output" 2> /dev/null\nexit 0\n' "$TMP" "$TMP" > "$TMP/bin/ps"
chmod +x "$TMP/bin/ps"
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
  rm -f "$TMP/shutdown-mode"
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

# simulators <checkout> <args...>: runs that checkout's copy of the script with the stand-in
simulators() {
  local checkout="$1"
  shift
  (cd "$checkout" && PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="" ./Scripts/simulators.sh "$@" 2>&1)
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
  -a "$(tail -1 <<< "$output")" = "Summit race" \
  -a -n "$(grep -xF "xcrun simctl create Summit race $PHONE_TYPE $IOS" "$TMP/calls.log")"
output="$(simulators "$WORKTREE" phone)"
status=$?
expect "The next run finds it" test "$status" -eq 0 -a "$output" = "Summit race" -a "$(calls create)" = "1"

output="$(simulators "$WORKTREE" watch)"
status=$?
W="$(udid_of "Summit race Watch")"
P="$(udid_of "Summit race")"
expect "The worktree's Watch is created with the newest Series of the newest watchOS runtime, and paired with its phone" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit race Watch" \
  -a -n "$(grep -xF "xcrun simctl create Summit race Watch com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm com.apple.CoreSimulator.SimRuntime.watchOS-27-0" "$TMP/calls.log")" \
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
  -a "$(grep -F "Deleted the" <<< "$output" | paste -sd ' ' -)" = "✅ Deleted the Summit race Watch simulator ✅ Deleted the Summit race simulator"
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
  test "$status" -eq 1 -a -n "$(udid_of "Summit race Watch")" -a "$(calls pair)" = "0" \
  -a -n "$(grep -F "xcrun simctl list pairs --json failed: exit 1" <<< "$output")"
output="$(simulators "$WORKTREE" watch)"
status=$?
expect "The next run pairs that Watch, and makes no second one" test "$status" -eq 0 -a "$(calls pair)" = "1" \
  -a "$(grep -c "^Summit race Watch|" "$TMP/devices")" = "1" -a "$(tail -1 <<< "$output")" = "Summit race Watch"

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
race="$(simulators "$WORKTREE" phone)"
climb="$(simulators "$MAIN/.worktrees/climb" phone)"
output="$race $climb"
expect "Each worktree gets a simulator of its own, like the stock iPhone" test "$(tail -1 <<< "$race")" = "Summit race" \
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
expect "And a worktree gets one of its own, like it" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit race" \
  -a -n "$(grep -xF "xcrun simctl create Summit race $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"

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
expect "And a worktree creates its own the same way" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit race" \
  -a "$(calls create)" = "1" -a -n "$(grep -xF "xcrun simctl create Summit race $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"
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
expect "A worktree's iPad is its own" test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit race iPad" \
  -a -n "$(grep -xF "xcrun simctl create Summit race iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")"
simulators "$WORKTREE" phone > /dev/null
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes the worktree's iPad with its phone, and the main checkout's stay" test "$status" -eq 0 \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,Summit iPad" \
  -a "$(grep -F "Deleted the" <<< "$output" | paste -sd ' ' -)" = "✅ Deleted the Summit race iPad simulator ✅ Deleted the Summit race simulator"
echo '{"runtimes": []}' > "$TMP/runtimes"
output="$(simulators "$WORKTREE" ipad)"
status=$?
expect "Without an iOS runtime with an iPad Pro, the iPad can't be created" test "$status" -eq 1 -a "$(calls create)" = "3" \
  -a -n "$(grep -F "No iOS runtime with an iPad Pro" <<< "$output")"

# logs.sh streams the log of the checkout's simulator, where the app logs, and the Mac's with --mac
cp "$SCRIPTS/logs.sh" "$WORKTREE/Scripts/"
reset
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="" ./Scripts/logs.sh 2>&1)"
status=$?
R="$(udid_of "Summit race")"
expect "logs.sh streams the worktree's simulator's log" test "$status" -eq 0 -a -n "$R" \
  -a -n "$(grep -F "xcrun simctl spawn $R log stream --predicate process == \"Summit\"" "$TMP/calls.log")"
: > "$TMP/calls.log"
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="" ./Scripts/logs.sh --mac 2>&1)"
status=$?
expect "logs.sh --mac streams the Mac's log" test "$status" -eq 0 -a "$(calls spawn)" = "0" \
  -a -n "$(grep -F "log stream --predicate process == \"Summit\"" "$TMP/calls.log")"

# Another project's worktree simulator, and one whose name only starts with this worktree's, listed after it, are
# never taken for it: --udid prints its own, and delete deletes only it, or nothing when it doesn't exist
RACE="5C3A1F0E-0000-4000-8000-0000000000AA"
WILD="5C3A1F0E-0000-4000-8000-0000000000BB"
ARCHIVE="5C3A1F0E-0000-4000-8000-0000000000CC"
reset
printf '%s\n' "Summit race|$RACE|$PHONE_TYPE|$IOS" "WildSummit race|$WILD|$PHONE_TYPE|$IOS" \
  "Summit race (archive)|$ARCHIVE|$PHONE_TYPE|$IOS" >> "$TMP/devices"
output="$(simulators "$WORKTREE" phone --udid)"
status=$?
expect "--udid prints the worktree's own simulator, not a longer name listed after it" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "$RACE" -a "$(calls create)" = "0"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes only the worktree's own simulator" test "$status" -eq 0 -a "$(calls delete)" = "1" \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,WildSummit race,Summit race (archive)"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "Without its own simulator, delete deletes nothing, however alike the others' names are" test "$status" -eq 0 \
  -a "$(calls delete)" = "1" -a -n "$(grep -F "no simulators to delete" <<< "$output")" \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,WildSummit race,Summit race (archive)"

# shutdown: this checkout's simulators that are booted, its tests' too, none created, and no other checkout's
reset
RACE="AAAAAAAA-0000-4000-8000-000000000001"
RACE_IPAD="AAAAAAAA-0000-4000-8000-000000000002"
RACE_TESTS="AAAAAAAA-0000-4000-8000-000000000003"
TESTS="AAAAAAAA-0000-4000-8000-000000000004"
CLIMB="AAAAAAAA-0000-4000-8000-000000000005"
printf '%s\n' "Summit race|$RACE|$PHONE_TYPE|$IOS" "Summit race iPad|$RACE_IPAD|$IPAD_TYPE|$NEW_IOS" \
  "Summit race Tests|$RACE_TESTS|$PHONE_TYPE|$IOS" "Summit Tests|$TESTS|$PHONE_TYPE|$IOS" \
  "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" >> "$TMP/devices"
# booted <udid>...: the stand-in's booted simulators
booted() {
  printf '%s\n' "$@" > "$TMP/booted"
}
booted "$SUMMIT_UDID" "$RACE" "$RACE_TESTS" "$TESTS" "$CLIMB"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown shuts down the worktree's booted simulators, its tests' too, and leaves the others' booted" \
  test "$status" -eq 0 -a "$(calls shutdown)" = "2" -a "$(calls create)" = "0" \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$SUMMIT_UDID,$TESTS,$CLIMB" \
  -a "$(grep -c -F "Shut down the" <<< "$output")" = "2" -a -n "$(grep -F "Shut down the Summit race Tests simulator" <<< "$output")"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "With none booted, shutdown says so and calls nothing" test "$status" -eq 0 -a "$(calls shutdown)" = "2" \
  -a -n "$(grep -F "None of this checkout's simulators is booted" <<< "$output")"
output="$(simulators "$MAIN" shutdown)"
status=$?
expect "By hand in the main checkout, it shuts down the main checkout's, with Summit Tests" test "$status" -eq 0 \
  -a "$(paste -sd ',' - < "$TMP/booted")" = "$CLIMB"
booted "$RACE" "$RACE_IPAD"
echo stuck > "$TMP/shutdown-mode"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "A simulator that stays booted fails the command, after the others are tried, and is named" test "$status" -eq 1 \
  -a "$(calls shutdown)" = "6" \
  -a -n "$(grep -F "Couldn't shut down Summit race iPad, Summit race: still booted" <<< "$output")"
echo raced > "$TMP/shutdown-mode"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "A shutdown that fails for a simulator another run just shut down counts as done" test "$status" -eq 0 \
  -a ! -s "$TMP/booted" -a "$(grep -c -F "Shut down the" <<< "$output")" = "2"
rm "$TMP/shutdown-mode"
# A listing that fails or doesn't answer fails shutdown and delete before they change anything, so the idle step
# records a failure, and the next run does it all
booted "$RACE" "$RACE_IPAD"
touch "$TMP/list-fails"
: > "$TMP/calls.log"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown fails when simctl can't list, naming the listing, before it shuts any down" test "$status" -eq 1 \
  -a "$(calls shutdown)" = "0" -a "$(paste -sd ',' - < "$TMP/booted")" = "$RACE,$RACE_IPAD" \
  -a -n "$(grep -F "xcrun simctl list devices available failed: simctl: CoreSimulatorService couldn't be reached" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
rm "$TMP/list-fails"
expect "and so does delete, before it deletes any" test "$status" -eq 1 -a "$(calls delete)" = "0" \
  -a -n "$(grep -F "Summit race iPad|" "$TMP/devices")" -a -n "$(grep -F "xcrun simctl list devices available failed" <<< "$output")"
touch "$TMP/available-hangs"
started=$SECONDS
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" DEV_FLOW_ROOT="" DEV_FLOW_SIMCTL_TIMEOUT=1 ./Scripts/simulators.sh shutdown 2>&1)"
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
RACE_TESTS_WATCH="AAAAAAAA-0000-4000-8000-000000000006"
echo "Summit race Tests Watch|$RACE_TESTS_WATCH|$WATCH_TYPE|com.apple.CoreSimulator.SimRuntime.watchOS-27-0" \
  >> "$TMP/devices"
booted "$RACE_TESTS_WATCH"
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "shutdown shuts down the worktree's test Watch simulator" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a -n "$(grep -F "Shut down the Summit race Tests Watch simulator" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "and delete deletes it" test "$status" -eq 0 -a -z "$(grep -F "Summit race Tests Watch" "$TMP/devices")" \
  -a -n "$(grep -F "Deleted the Summit race Tests Watch simulator" <<< "$output")"

# wait: a free slot of the Mac's limit on booted simulators, its memory in GB over 8 or the settings' number, with
# every booted and booting simulator of simctl's three sets counted. Each case has a HOME of its own, for the
# settings and the Mac's lock, a wait of 2 seconds, and a report every 0.6
reset
GB=$((1024 * 1024 * 1024))
SETTINGS="$TMP/home/.config/dev-flow/settings"
LOCK="$TMP/home/Library/Developer/Xcode/DerivedData/dev-flow-gate/simulators.lock"
mkdir -p "$TMP/home/.config/dev-flow"
echo $((32 * GB)) > "$TMP/memory"
printf '%s\n' "Summit race|$RACE|$PHONE_TYPE|$IOS" "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" \
  "Summit Tests|$TESTS|$PHONE_TYPE|$IOS" >> "$TMP/devices"
# waiting [<variable>=<value>...]: simulators.sh wait in the main checkout, or in $CHECKOUT
waiting() {
  (cd "${CHECKOUT:-$MAIN}" && env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SLOT_TIMEOUT=2 \
    DEV_FLOW_SLOT_REPORT=0.6 "$@" ./Scripts/simulators.sh wait 2>&1)
}
booted "$SUMMIT_UDID" "$RACE" "$CLIMB"
output="$(waiting)"
status=$?
expect "wait exits at once with a slot free: a Mac with 32 GB takes 4 booted simulators" test "$status" -eq 0 \
  -a -n "$(grep -F "A simulator slot is free: 3 of 4 booted" <<< "$output")" \
  -a -z "$(grep -F "Waiting for" <<< "$output")" -a "$(calls "--set testing list devices")" = "1" \
  -a "$(calls "--set previews list devices")" = "1" -a "$(calls boot)" = "0"
booted "$SUMMIT_UDID" "$RACE" "$CLIMB" "$TESTS"
started=$SECONDS
output="$(waiting)"
status=$?
HELD="this Mac takes 4 booted simulators, and these hold them: Summit, Summit race, Summit climb, Summit Tests"
OWN="./Scripts/simulators.sh shutdown frees this checkout's own among them, once no check here is using them"
ASK="Note it on the task (./Scripts/task.sh note) and ask the developer: never boot one with simctl boot around the limit."
expect "With every slot taken it says at once, and again, which simulators hold them, and fails at its limit" \
  test "$status" -eq 1 -a "$(grep -c -F "Waiting for a free simulator slot: $HELD" <<< "$output")" -ge 2 \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: $HELD." <<< "$output")" -a "$((SECONDS - started))" -lt 20
expect "In the main checkout it names none of them its own, since they're the developer's, and its failure asks" \
  test -z "$(grep -F "simulators.sh shutdown" <<< "$output")" -a -n "$(grep -F "No simulator slot freed in 2 seconds: $HELD. $ASK" <<< "$output")"
output="$(CHECKOUT="$WORKTREE" waiting)"
status=$?
expect "A worktree's wait names its own among them, with the command that frees them, and its failure says to run it" \
  test "$(grep -c -x -F "ℹ️  Waiting for a free simulator slot: $HELD. $OWN: Summit race" <<< "$output")" -ge 2 \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: $HELD. $OWN: Summit race. Shut those down and run this again: never boot one with simctl boot around the limit." <<< "$output")" \
  -a "$(calls shutdown)" = "0"
# Inside an S5 check, whose output only its log shows, a wait its own simulators hold fails at once
started=$SECONDS
output="$(CHECKOUT="$WORKTREE" waiting DEV_FLOW_CHECK=test DEV_FLOW_SLOT_TIMEOUT=20)"
status=$?
expect "Inside an S5 check, a worktree's wait its own simulators hold fails at once, naming them and the command" \
  test "$status" -eq 1 -a "$((SECONDS - started))" -lt 10 -a -z "$(grep -F "Waiting for" <<< "$output")" \
  -a "$(calls shutdown)" = "0" \
  -a -n "$(grep -F "No simulator slot is free, and the test check doesn't wait for this checkout's own, since only its log would show the wait: $HELD. $OWN: Summit race. Shut those down and run the checks again: never boot one with simctl boot around the limit." <<< "$output")"
output="$(waiting DEV_FLOW_CHECK=test)"
status=$?
expect "while the main checkout's check waits to its limit, since its simulators are the developer's" \
  test "$status" -eq 1 -a -n "$(grep -F "No simulator slot freed in 2 seconds: $HELD. $ASK" <<< "$output")"
(sleep 1; booted "$SUMMIT_UDID" "$RACE" "$TESTS") &
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=20)"
status=$?
wait
expect "It goes on once a simulator shuts down, and says how long it waited" test "$status" -eq 0 \
  -a -n "$(grep -F "Waiting for a free simulator slot: $HELD" <<< "$output")" \
  -a -n "$(grep -F "The wait for a simulator slot completed in" <<< "$output")" \
  -a -n "$(grep -F "A simulator slot is free: 3 of 4 booted" <<< "$output")"

# The parallel testing clones and the previews' simulators count, booted or booting, with what each is
booted "$SUMMIT_UDID" "$RACE"
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' \
  '    Clone 1 of Summit Tests (CCCCCCCC-0000-4000-8000-000000000001) (Booted) ' \
  '    Clone 2 of Summit Tests (CCCCCCCC-0000-4000-8000-000000000002) (Shutdown) ' > "$TMP/set-testing"
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' \
  '    iPhone 18 Pro (DDDDDDDD-0000-4000-8000-000000000001) (Booting) ' > "$TMP/set-previews"
output="$(waiting)"
status=$?
expect "A booted test clone and a booting preview each hold a slot" test "$status" -eq 1 \
  -a -n "$(grep -F "these hold them: Summit, Summit race, Clone 1 of Summit Tests (a test clone), iPhone 18 Pro (a preview)" <<< "$output")"
# Each preview among them says when it booted, from its lastUsedAt, which simctl sets at the boot and no render
# moves. Without it, or with a listing that fails, as above, it reads as it did
preview_json() {
  printf '{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [{"udid": "DDDDDDDD-0000-4000-8000-000000000001", "name": "iPhone 18 Pro", "state": "Booting"%s}]}}\n' \
    "$1" > "$TMP/set-previews.json"
}
# booted_ago <minutes>: the preview's lastUsedAt, that many minutes back
booted_ago() {
  preview_json ", \"lastUsedAt\": \"$(date -u -v-"$1"M +%Y-%m-%dT%H:%M:%SZ)\""
}
booted_ago 5
output="$(waiting)"
status=$?
HELD_PREVIEW="these hold them: Summit, Summit race, Clone 1 of Summit Tests (a test clone), iPhone 18 Pro (a preview, booted 5 minutes ago)"
expect "A preview among them says when it booted, in the wait's line and its failure" test "$status" -eq 1 \
  -a -n "$(grep -F "Waiting for a free simulator slot: this Mac takes 4 booted simulators, and $HELD_PREVIEW" <<< "$output")" \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: this Mac takes 4 booted simulators, and $HELD_PREVIEW" <<< "$output")" \
  -a "$(calls "--set previews list devices --json")" -ge 1 -a "$(calls "--set previews shutdown")" = "0"
preview_json ""
output="$(waiting)"
status=$?
expect "One without lastUsedAt reads as it did, and isn't shut down" test "$status" -eq 1 \
  -a -n "$(grep -F "Clone 1 of Summit Tests (a test clone), iPhone 18 Pro (a preview)" <<< "$output")" \
  -a -z "$(grep -F "(a preview, booted" <<< "$output")" -a "$(calls "--set previews shutdown")" = "0"

# The wait shuts down a preview no session has rendered changed code on for an hour: its newest process under its
# app containers, XCPreviewAgent or an app target's own, which Xcode starts again at such a render, started over an
# hour ago, or none runs and it booted over an hour ago
PREVIEW_UDID="DDDDDDDD-0000-4000-8000-000000000001"
PREVIEW_DATA="$TMP/home/Library/Developer/Xcode/UserData/Previews/Simulator Devices/$PREVIEW_UDID/data"
AGENT="$PREVIEW_DATA/Containers/Bundle/Application/A1/XCPreviewAgent.app/XCPreviewAgent"
# preview_booting: the preview booting again in its set's listing, as a shutdown leaves it shut down
preview_booting() {
  printf '%s\n' '== Devices ==' '-- iOS 27.0 --' "    iPhone 18 Pro ($PREVIEW_UDID) (Booting) " > "$TMP/set-previews"
}
shutdowns() {
  grep -c "^xcrun simctl --set previews shutdown $PREVIEW_UDID\$" "$TMP/calls.log" || true
}
booted_ago 180
printf '%s\n' "02:00:00 $AGENT" "1-01:00:00 $AGENT" "   10:00 /usr/libexec/other" > "$TMP/ps-output"
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "A preview whose newest agent started over an hour ago is shut down, and the wait goes on in its slot" \
  test "$status" -eq 0 -a "$(shutdowns)" -eq $((before + 1)) \
  -a -n "$(grep -F "Shut down iPhone 18 Pro (a preview, booted 3 hours ago), which no session has rendered changed code on for an hour: its newest preview process started 2 hours ago" <<< "$output")" \
  -a -n "$(grep -F "A simulator slot is free: 3 of 4 booted" <<< "$output")"
preview_booting
printf '%s\n' "   05:00 $AGENT" "02:00:00 $AGENT" > "$TMP/ps-output"
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "One whose newest agent started 5 minutes ago is left, though it booted 3 hours ago" test "$status" -eq 1 \
  -a "$(shutdowns)" -eq "$before" -a -z "$(grep -F "Shut down" <<< "$output")"
printf '%s\n' "   05:00 $PREVIEW_DATA/Containers/Bundle/Application/B2/Lantern.app/Lantern" "02:00:00 $AGENT" > "$TMP/ps-output"
output="$(waiting)"
status=$?
expect "So is one whose app's own process started 5 minutes ago, an app target's render" test "$status" -eq 1 \
  -a "$(shutdowns)" -eq "$before" -a -z "$(grep -F "Shut down" <<< "$output")"
printf '%s\n' "   05:00 launchd_sim $PREVIEW_DATA/var/run/launchd_bootstrap.plist" "02:00:00 $AGENT" > "$TMP/ps-output"
output="$(waiting)"
status=$?
expect "but not for a process of its own outside the app containers, which no render starts" test "$status" -eq 0 \
  -a "$(shutdowns)" -eq $((before + 1)) -a -n "$(grep -F "its newest preview process started 2 hours ago" <<< "$output")"
preview_booting
before="$(shutdowns)"
rm "$TMP/ps-output"
booted_ago 120
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "One that runs no agent and booted over an hour ago is shut down" test "$status" -eq 0 \
  -a "$(shutdowns)" -eq $((before + 1)) \
  -a -n "$(grep -F "Shut down iPhone 18 Pro (a preview, booted 2 hours ago), which no session has rendered changed code on for an hour: it booted 2 hours ago and runs no preview process" <<< "$output")"
preview_booting
booted_ago 50
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "and one that booted within the hour is left" test "$status" -eq 1 -a "$(shutdowns)" -eq "$before"
booted_ago 120
touch "$TMP/ps-fails"
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "A ps that fails leaves every preview, since an idle one can't be told from one in use" test "$status" -eq 1 \
  -a "$(shutdowns)" -eq "$before" -a -n "$(grep -F "iPhone 18 Pro (a preview, booted 2 hours ago)" <<< "$output")"
rm "$TMP/ps-fails"
touch "$TMP/set-shutdown-fails"
before="$(shutdowns)"
output="$(waiting)"
status=$?
expect "A shutdown that fails warns once, and the wait goes on to its limit" test "$status" -eq 1 \
  -a "$(shutdowns)" -eq $((before + 1)) \
  -a "$(grep -c -F "Couldn't shut down iPhone 18 Pro (a preview, booted 2 hours ago): xcrun simctl --set previews shutdown $PREVIEW_UDID failed, so it still holds a slot" <<< "$output")" -eq 1 \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds" <<< "$output")"
rm "$TMP/set-shutdown-fails"
rm "$TMP/set-previews" "$TMP/set-previews.json"
output="$(waiting)"
status=$?
expect "A set simctl can't list counts none while its folder isn't there" test "$status" -eq 0 \
  -a -n "$(grep -F "A simulator slot is free: 3 of 4 booted" <<< "$output")"
mkdir -p "$TMP/home/Library/Developer/Xcode/UserData/Previews/Simulator Devices"
output="$(waiting)"
status=$?
UNLISTED="simctl doesn't list every booted one, only Summit, Summit race, Clone 1 of Summit Tests (a test clone)"
expect "With its folder there, the previews set it can't list leaves the count unknown, which is no free slot" \
  test "$status" -eq 1 -a -n "$(grep -F "Waiting for a free simulator slot: this Mac takes 4 booted simulators, and $UNLISTED" <<< "$output")" \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: this Mac takes 4 booted simulators, and $UNLISTED." <<< "$output")"
output="$(CHECKOUT="$WORKTREE" waiting)"
status=$?
expect "A worktree's still names its own of those it lists, and its failure still says to ask the developer" \
  test -n "$(grep -x -F "ℹ️  Waiting for a free simulator slot: this Mac takes 4 booted simulators, and $UNLISTED. $OWN: Summit race" <<< "$output")" \
  -a -n "$(grep -F "and $UNLISTED. $OWN: Summit race. $ASK" <<< "$output")"
output="$(CHECKOUT="$WORKTREE" waiting DEV_FLOW_CHECK=test)"
status=$?
expect "and an S5 check's wait waits to its limit too, since what else holds a slot is unknown" test "$status" -eq 1 \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: this Mac takes 4 booted simulators, and $UNLISTED. $OWN: Summit race. $ASK" <<< "$output")"
rm -r "$TMP/home/Library/Developer/Xcode" "$TMP/set-testing"
mkdir -p "$TMP/home/Library/Developer/XCTestDevices"
output="$(waiting)"
status=$?
expect "and so does the testing set" test "$status" -eq 1 \
  -a -n "$(grep -F "simctl doesn't list every booted one, only Summit, Summit race." <<< "$output")"
rm -r "$TMP/home/Library/Developer/XCTestDevices"
touch "$TMP/list-hangs"
started=$SECONDS
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=1)"
status=$?
rm "$TMP/list-hangs"
expect "A listing that never answers ends at the wait's limit, with no slot called free" test "$status" -eq 1 \
  -a -n "$(grep -F "No simulator slot freed in 1 seconds: this Mac takes 4 booted simulators, and simctl doesn't list every booted one." <<< "$output")" \
  -a "$((SECONDS - started))" -lt 20 -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")"

# The limit: the Mac's memory, or the number the computer's settings give in its place
echo $((16 * GB)) > "$TMP/memory"
output="$(waiting)"
status=$?
expect "A Mac with 16 GB takes 2" test "$status" -eq 1 \
  -a -n "$(grep -F "this Mac takes 2 booted simulators, and these hold them: Summit, Summit race" <<< "$output")"
booted "$RACE" "$CLIMB"
output="$(waiting)"
status=$?
expect "With none of the checkout's own among them, it names no command and its failure says to ask the developer" \
  test "$status" -eq 1 -a -z "$(grep -F "simulators.sh shutdown" <<< "$output")" \
  -a -n "$(grep -F "and these hold them: Summit race, Summit climb. $ASK" <<< "$output")"
booted "$SUMMIT_UDID" "$CLIMB"
output="$(CHECKOUT="$WORKTREE" waiting DEV_FLOW_CHECK=test)"
status=$?
expect "An S5 check's wait in a worktree whose holders are all others' waits to its limit" test "$status" -eq 1 \
  -a -n "$(grep -F "No simulator slot freed in 2 seconds: this Mac takes 2 booted simulators, and these hold them: Summit, Summit climb. $ASK" <<< "$output")"
booted "$SUMMIT_UDID" "$RACE"
echo "DEV_FLOW_SIMULATORS=3" > "$SETTINGS"
output="$(waiting)"
status=$?
expect "The settings' DEV_FLOW_SIMULATORS replaces the number its memory gives" test "$status" -eq 0 \
  -a -n "$(grep -F "A simulator slot is free: 2 of 3 booted" <<< "$output")"
printf '%s\n' "# This Mac" "DEV_FLOW_SIMULATORS=1" > "$SETTINGS"
output="$(waiting)"
status=$?
expect "also down to one" test "$status" -eq 1 \
  -a -n "$(grep -F "this Mac takes 1 booted simulator, and these hold them: Summit, Summit race" <<< "$output")"
for value in 0 2.5 many; do
  printf '%s\n' "# This Mac" "DEV_FLOW_SIMULATORS=$value" > "$SETTINGS"
  : > "$TMP/calls.log"
  output="$(waiting)"
  status=$?
  expect "A value of $value is refused with the file and the line, before anything is listed" test "$status" -eq 1 \
    -a -n "$(grep -F "$SETTINGS:2: DEV_FLOW_SIMULATORS=$value isn't a whole number from 1 up" <<< "$output")" \
    -a ! -s "$TMP/calls.log"
done
rm "$SETTINGS"

# The Mac's lock: while another script holds it, nothing is counted, and the wait says what the holder is doing
# when it says so in the lock's file, after its process
echo $((32 * GB)) > "$TMP/memory"
# hold_lock [<text>]: another process holds the Mac's lock for 4 seconds, writing the text in its file first, with
# PID for its process, when one is given, until hold_released
hold_lock() {
  rm -f "$TMP/held"
  python3 -c 'import fcntl, os, sys, time
f = open(sys.argv[1], "a+")
fcntl.flock(f, fcntl.LOCK_EX)
if len(sys.argv) > 3:
    f.truncate(0)
    f.write(sys.argv[3].replace("PID", str(os.getpid())))
    f.flush()
open(sys.argv[2], "w").close()
time.sleep(4)' "$LOCK" "$TMP/held" "$@" &
  holder=$!
  while [ ! -e "$TMP/held" ]; do sleep 0.1; done
}
hold_released() {
  kill "$holder" 2> /dev/null
  wait "$holder" 2> /dev/null
}
hold_lock
: > "$TMP/calls.log"
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=1)"
status=$?
hold_released
expect "While another script holds the Mac's lock, wait counts nothing, says so, and fails at its limit" \
  test "$status" -eq 1 -a ! -s "$TMP/calls.log" \
  -a -n "$(grep -F "Waiting for a free simulator slot: this Mac takes 4 booted simulators, and another script holds the Mac's lock" <<< "$output")" \
  -a -n "$(grep -F "and another script holds the Mac's lock. Note it on the task" <<< "$output")"
hold_lock "PID
booting a simulator: process PID, run.sh, in /tmp/race, since 10:41:07"
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=1)"
status=$?
pid=$holder
hold_released
expect "A holder that says what it's doing is named, with its process, script and checkout" test "$status" -eq 1 \
  -a -n "$(grep -F "and another script holds the Mac's lock, booting a simulator: process $pid, run.sh, in /tmp/race, since 10:41:07" <<< "$output")"
hold_lock
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=1)"
status=$?
hold_released
expect "One whose process has ended, as an interrupted holder leaves its file, isn't" test "$status" -eq 1 \
  -a -n "$(grep -F "and another script holds the Mac's lock. Note it on the task" <<< "$output")" \
  -a -z "$(grep -F "booting a simulator: process" <<< "$output")"
output="$(waiting)"
status=$?
expect "Once the holder ends, however it ends, the lock is free" test "$status" -eq 0

# boot: the checkout's phone, or its iPad, booted in a free slot of the Mac's limit as run.sh boots before it
# installs
# booting [<argument>...]: simulators.sh boot in the worktree, waiting up to $TIMEOUT seconds for a slot, 2 by
# default, and $MARGIN seconds after its own boot, none by default
booting() {
  (cd "$WORKTREE" && env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_SLOT_TIMEOUT="${TIMEOUT:-2}" \
    DEV_FLOW_SLOT_REPORT=0.6 DEV_FLOW_BOOT_MARGIN="${MARGIN:-0}" ./Scripts/simulators.sh boot "$@" 2>&1)
}
booted "$SUMMIT_UDID"
: > "$TMP/calls.log"
started=$SECONDS
output="$(MARGIN=1 booting)"
status=$?
expect "boot boots the worktree's phone in a free slot, opening the Simulator app in the background, as run.sh does" \
  test "$status" -eq 0 -a "$(calls "boot $RACE")" = "1" -a "$(paste -sd ',' - < "$TMP/booted")" = "$SUMMIT_UDID,$RACE" \
  -a -n "$(grep -xF "open -g -a Simulator" "$TMP/calls.log")" -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")" \
  -a "$(grep -oE "^xcrun simctl boot(status)? " "$TMP/calls.log" | paste -sd ',' -)" = "xcrun simctl boot ,xcrun simctl bootstatus "
expect "and returns once bootstatus answers and the margin after its own boot is over" \
  test -n "$(grep -F "Waiting 1 s more for the system to finish starting, past bootstatus" <<< "$output")" \
  -a "$((SECONDS - started))" -ge 1
output="$(MARGIN=1 booting)"
status=$?
expect "With the phone booted already, boot leaves it as it is and says so, once bootstatus answers" test "$status" -eq 0 \
  -a -z "$(grep -F "s more for the system to finish starting" <<< "$output")" \
  -a "$(calls "boot ")" = "1" -a "$(calls bootstatus)" = "2" \
  -a -n "$(grep -F "The Summit race simulator was booted already, and is left as it is" <<< "$output")"
hold_lock
output="$(TIMEOUT=1 booting)"
status=$?
hold_released
expect "and takes no turn of the Mac's lock, which another script holds meanwhile" test "$status" -eq 0 \
  -a -z "$(grep -F "Waiting for" <<< "$output")" \
  -a -n "$(grep -F "The Summit race simulator was booted already, and is left as it is" <<< "$output")"
# While a boot holds the Mac's lock, another script's wait says so, naming the boot's process, script and checkout
booted "$SUMMIT_UDID"
rm -f "$TMP/booting"
touch "$TMP/boot-slow"
(TIMEOUT=20 booting > "$TMP/boot-output") &
boot=$!
while [ ! -e "$TMP/booting" ]; do sleep 0.1; done
output="$(waiting DEV_FLOW_SLOT_TIMEOUT=1)"
status=$?
wait "$boot"
rm "$TMP/boot-slow"
expect "While a boot holds the Mac's lock, a wait says it's booting a simulator, with its script and checkout" \
  test "$status" -eq 1 -a -n "$(grep -F "and another script holds the Mac's lock, booting a simulator: process " <<< "$output")" \
  -a -n "$(grep -F ", simulators.sh boot, in $WORKTREE, since " <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit race simulator" "$TMP/boot-output")"
output="$(booting --ipad)"
status=$?
IPAD="$(udid_of "Summit race iPad")"
expect "boot --ipad creates the worktree's iPad on first use, as the newest runtime's newest iPad Pro, and boots it" \
  test "$status" -eq 0 -a -n "$IPAD" -a "$(calls "boot $IPAD")" = "1" \
  -a -n "$(grep -xF "xcrun simctl create Summit race iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")" \
  -a -n "$(grep -F "Booted the Summit race iPad simulator" <<< "$output")"
echo $((16 * GB)) > "$TMP/memory"
booted "$SUMMIT_UDID" "$CLIMB"
boots="$(calls "boot $RACE")"
(sleep 1; booted "$SUMMIT_UDID") &
output="$(TIMEOUT=20 booting)"
status=$?
wait
expect "With every slot taken, boot waits, saying what holds them, and boots once one frees" test "$status" -eq 0 \
  -a -n "$(grep -F "Waiting for a free simulator slot: this Mac takes 2 booted simulators, and these hold them: Summit, Summit climb" <<< "$output")" \
  -a "$(calls "boot $RACE")" = "$((boots + 1))" -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")"
# boot --watch: the worktree's phone and its Watch, made and paired as watch makes them, booted in one turn of the
# Mac's lock once two slots are free, and refused at once on a Mac whose limit is 1
booted "$SUMMIT_UDID"
phone_boots="$(calls "boot $RACE")"
(sleep 1; : > "$TMP/booted") &
output="$(TIMEOUT=20 booting --watch)"
status=$?
wait
RACE_WATCH="$(udid_of "Summit race Watch")"
expect "boot --watch waits for two slots, saying so, then boots the phone and its new paired Watch" \
  test "$status" -eq 0 -a -n "$RACE_WATCH" -a "$(calls "boot $RACE")" = "$((phone_boots + 1))" \
  -a -n "$(grep -F "Waiting for 2 free simulator slots: this Mac takes 2 booted simulators, and these hold them: Summit" <<< "$output")" \
  -a -n "$(grep -xF "xcrun simctl pair $RACE_WATCH $RACE" "$TMP/calls.log")" -a "$(calls "boot $RACE_WATCH")" = "1" \
  -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit race Watch simulator" <<< "$output")"
booted "$RACE"
output="$(booting --watch)"
status=$?
expect "With the phone booted, it boots the Watch alone, in the one slot it needs, and pairs it no more" \
  test "$status" -eq 0 -a "$(calls "boot $RACE")" = "$((phone_boots + 1))" -a "$(calls "boot $RACE_WATCH")" = "2" \
  -a "$(calls pair)" = "1" -a -n "$(grep -F "The Summit race simulator was booted already, and is left as it is" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit race Watch simulator" <<< "$output")"
echo "DEV_FLOW_SIMULATORS=1" > "$SETTINGS"
: > "$TMP/calls.log"
output="$(booting --watch)"
status=$?
rm "$SETTINGS"
expect "A Mac whose limit is 1 refuses boot --watch at once, naming DEV_FLOW_SIMULATORS, with nothing made or booted" \
  test "$status" -eq 1 -a ! -s "$TMP/calls.log" \
  -a -n "$(grep -F "which takes 2 simulator slots, and this Mac takes 1: DEV_FLOW_SIMULATORS=<n> in $SETTINGS" <<< "$output")"
echo $((32 * GB)) > "$TMP/memory"
output="$(simulators "$WORKTREE" shutdown --ipad)"
status=$?
expect "--ipad goes with boot alone" test "$status" -eq 1 -a -n "$(grep -F "Unknown option: --ipad" <<< "$output")"

output="$(simulators "$MAIN" --help)"
status=$?
expect "The help says wait is for a project's own scripts, put before them in a check step" test "$status" -eq 0 \
  -a -n "$(grep -F "wait is for a project whose checks are its own scripts, put before" <<< "$output")"
expect "and that boot --watch boots the phone with its Watch, which a Mac whose limit is 1 can't" \
  test -n "$(grep -F "simulators.sh boot [--ipad | --watch]" <<< "$output")" \
  -a -n "$(grep -F "which a Mac whose limit is 1 never has" <<< "$output")"
expect "and that the wait shuts an idle preview simulator down" \
  test -n "$(grep -F "a preview simulator no session has rendered changed code on for an hour" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All simulators tests passed"
else
  echo "$failures simulators test(s) failed"
  exit 1
fi
