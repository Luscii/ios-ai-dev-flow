#!/bin/bash
# Regression tests for simulators.sh: each checkout's iPhone, Watch and iPad simulators, created on first use,
# the Watch paired once, and deleted with the worktree
#
# Usage: ./Scripts/tests/test-simulators.sh

set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
failures=0
# The tool the stand-in's copies of the scripts run, built once here
export DEV_FLOW_TOOL="$("$SCRIPTS/dev" engine)" || exit 1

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
# records every call.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<EOF
#!/bin/bash
echo "xcrun \$*" >> "$TMP/calls.log"
D="$TMP/devices"
P="$TMP/pairs"
B="$TMP/booted"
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
  "spawn "*) ;;
  *) echo "unexpected xcrun \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/xcrun"
# A log stand-in, so logs.sh streams nothing real
cat > "$TMP/bin/log" <<EOF
#!/bin/bash
echo "log \$*" >> "$TMP/calls.log"
EOF
chmod +x "$TMP/bin/log"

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
  (cd "$checkout" && PATH="$TMP/bin:$PATH" PROJECT_ROOT="" ./Scripts/simulators.sh "$@" 2>&1)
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
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" PROJECT_ROOT="" ./Scripts/logs.sh 2>&1)"
status=$?
R="$(udid_of "Summit race")"
expect "logs.sh streams the worktree's simulator's log" test "$status" -eq 0 -a -n "$R" \
  -a -n "$(grep -F "xcrun simctl spawn $R log stream --predicate process == \"Summit\"" "$TMP/calls.log")"
: > "$TMP/calls.log"
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" PROJECT_ROOT="" ./Scripts/logs.sh --mac 2>&1)"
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
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "delete deletes the worktree's test simulator with its others, and never the main checkout's" test "$status" -eq 0 \
  -a "$(cut -d '|' -f 1 "$TMP/devices" | paste -sd ',' -)" = "Summit,Summit Tests,Summit climb"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All simulators tests passed"
else
  echo "$failures simulators test(s) failed"
  exit 1
fi
