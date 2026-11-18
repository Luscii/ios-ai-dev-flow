#!/bin/bash
# Regression tests for simulators.sh: each checkout's iPhone, Watch and iPad simulators, created on first use,
# the Watch paired once, booted whatever else is booted, and deleted with the worktree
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
# without it. With $TMP/list-hangs, the listing without "available" never answers. The one the lookups read, with "available", fails with
# $TMP/list-fails and never answers with $TMP/available-hangs, the pairs' listing fails with $TMP/pairs-fails, and
# with $TMP/boot-slow a boot takes 2 seconds, touching $TMP/booting as it starts. With $TMP/create-slow a create
# takes a second, with $TMP/hangs-<command> that simctl command never answers, ignoring SIGTERM with
# $TMP/ignores-term, with $TMP/available-hangs-after-shutdown the listing with "available" never answers once a
# shutdown was called, and takes a second before that with $TMP/available-slow, and with $TMP/delete-fails-<udid>
# that simulator's delete fails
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
[ ! -e "$TMP/hangs-\$2" ] || { [ ! -e "$TMP/ignores-term" ] || trap '' TERM; exec "$TMP/list-sleep" 60; }
if [ "\$*" = "simctl list devices available" ]; then
  [ ! -e "$TMP/available-hangs-after-shutdown" ] || ! grep -q "^xcrun simctl shutdown" "$TMP/calls.log" \
    || exec "$TMP/list-sleep" 60
  [ ! -e "$TMP/available-slow" ] || sleep 1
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
    [ ! -e "$TMP/create-slow" ] || sleep 1
    udid="\$(printf '%08d-0000-0000-0000-000000000000' "\$(( \$(wc -l < "\$D") + 1 ))")"
    echo "\$3|\$udid|\$4|\$5" >> "\$D"
    echo "\$udid"
    ;;
  "pair "*)
    echo "\$3|\$4" >> "\$P"
    echo "pair-\$3"
    ;;
  "delete "*)
    [ ! -e "$TMP/delete-fails-\$3" ] || exit 1
    grep -v "|\$3|" "\$D" > "\$D.next"; mv "\$D.next" "\$D"
    grep -v "\$3" "\$P" > "\$P.next"; mv "\$P.next" "\$P"
    ;;
  "shutdown "*)
    # stuck leaves it booted and fails; raced fails too, as simctl does for one another run just shut down
    mode="\$(cat "$TMP/shutdown-mode" 2> /dev/null)"
    [ "\$mode" != "stuck" ] || exit 1
    # One edit of the booted list at a time, since shutdown runs its simulators' at once
    until mkdir "$TMP/booted.lock" 2> /dev/null; do sleep 0.05; done
    grep -v "^\$3\$" "\$B" > "\$B.next"; mv "\$B.next" "\$B"
    rmdir "$TMP/booted.lock"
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

# simulators <checkout> <args...>: runs that checkout's copy of the script with the stand-in, and a HOME of its own,
# which holds the simulators' locks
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

# Without a Summit simulator, the main checkout makes it like the newest runtime's iPhone, never taking another's,
# and each worktree one of its own like it, so parallel tickets never install over each other
git -C "$MAIN" worktree add --quiet -b feat/climb "$MAIN/.worktrees/climb"
reset
echo "iPhone 17 Pro Max|$SUMMIT_UDID|$PHONE_TYPE|$IOS" > "$TMP/devices"
output="$(simulators "$MAIN" phone)"
status=$?
expect "Without a Summit simulator, the main checkout makes it like the stock iPhone" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit" -a "$(calls create)" = "1" \
  -a -n "$(grep -xF "xcrun simctl create Summit $PHONE_TYPE $IOS" "$TMP/calls.log")"
race="$(simulators "$WORKTREE" phone)"
climb="$(simulators "$MAIN/.worktrees/climb" phone)"
output="$race $climb"
expect "Each worktree gets a simulator of its own, like it" test "$(tail -1 <<< "$race")" = "Summit race" \
  -a "$(tail -1 <<< "$climb")" = "Summit climb" -a "$(calls create)" = "3" \
  -a -n "$(grep -xF "xcrun simctl create Summit climb $PHONE_TYPE $IOS" "$TMP/calls.log")"
output="$(simulators "$MAIN" watch)"
status=$?
expect "The main checkout's Watch is its own, paired with Summit, never the stock iPhone" test "$status" -eq 0 \
  -a "$(tail -1 <<< "$output")" = "Summit Watch" \
  -a -n "$(grep -xF "xcrun simctl pair $(udid_of "Summit Watch") $(udid_of Summit)" "$TMP/calls.log")"
printf '%s\n' "$(udid_of Summit)" "$(udid_of "Summit Watch")" > "$TMP/booted"
output="$(simulators "$MAIN" shutdown)"
status=$?
expect "and shutdown finds it, and shuts it down with Summit" test "$status" -eq 0 -a ! -s "$TMP/booted" \
  -a -n "$(grep -F "Shut down the Summit Watch simulator" <<< "$output")"

# On a Mac whose iPhones are all named after projects, the main checkout makes Summit like the newest runtime's, found
# by its device type, past an iPad of that runtime and before the foldable's runtime of its version, and a worktree
# gets one of its own like it
reset
printf '%s\n' "Harbor|5C3A1F0E-0000-4000-8000-000000000001|$PHONE_TYPE|$IOS" \
  "Quill iPad|5C3A1F0E-0000-4000-8000-000000000002|$IPAD_TYPE|$NEW_IOS" \
  "Quill|5C3A1F0E-0000-4000-8000-000000000003|$NEW_PHONE_TYPE|$NEW_IOS" \
  "Fold|5C3A1F0E-0000-4000-8000-000000000004|com.apple.CoreSimulator.SimDeviceType.iPhone-Duo|$FOLDABLE" > "$TMP/devices"
output="$(simulators "$MAIN" phone)"
status=$?
expect "With only iPhones named after projects, the main checkout makes Summit like the newest runtime's, by its device type" \
  test "$status" -eq 0 -a "$(tail -1 <<< "$output")" = "Summit" \
  -a -n "$(grep -xF "xcrun simctl create Summit $NEW_PHONE_TYPE $NEW_IOS" "$TMP/calls.log")"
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

# Two scripts at once find or make each simulator under its lock, so they make one of each, and pair the Watch once,
# however slow a create is. The one that waits says so on stderr, so each prints only the UDID on stdout
reset
touch "$TMP/create-slow"
# udid_now <kind> <file>: the worktree's simulators.sh <kind> --udid, its stdout alone in the file, its stderr beside it
udid_now() {
  (cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/simulators.sh "$1" --udid \
    > "$2" 2>> "$TMP/waits")
}
: > "$TMP/waits"
for kind in phone ipad watch; do
  udid_now "$kind" "$TMP/first-$kind" &
  udid_now "$kind" "$TMP/second-$kind"
  wait $!
done
rm "$TMP/create-slow"
output="$(cat "$TMP/waits")"
status=0
expect "Two scripts at once make one phone, one iPad and one Watch, and pair the Watch once" \
  test "$(calls create)" = "3" -a "$(calls pair)" = "1" -a "$(grep -c "^Summit race|" "$TMP/devices")" = "1" \
  -a "$(grep -c "^Summit race iPad|" "$TMP/devices")" = "1" -a "$(grep -c "^Summit race Watch|" "$TMP/devices")" = "1"
expect "and each prints only the UDID, the one that waited saying so on stderr" \
  test "$(cat "$TMP/first-phone" "$TMP/second-phone" | sort -u)" = "$(udid_of "Summit race")" \
  -a "$(cat "$TMP/first-ipad" "$TMP/second-ipad" | sort -u)" = "$(udid_of "Summit race iPad")" \
  -a "$(cat "$TMP/first-watch" "$TMP/second-watch" | sort -u)" = "$(udid_of "Summit race Watch")" \
  -a -n "$(grep -F "Waiting for another script on the Summit race simulator to finish" <<< "$output")"

# Every simctl call stops at its limit, DEV_FLOW_SIMCTL_TIMEOUT's in the suites: a create, a pair, a boot or a delete
# that doesn't answer fails the script, naming it, and a shutdown that doesn't is left for the next step, with
# nothing left running
# hung <simctl command> <checkout> <args...>: the script, with that simctl command never answering and a limit of 1 s
hung() {
  touch "$TMP/hangs-$1"
  started=$SECONDS
  output="$(DEV_FLOW_SIMCTL_TIMEOUT=1 DEV_FLOW_BOOT_MARGIN=0 simulators "${@:2}")"
  status=$?
  rm "$TMP/hangs-$1"
}
# stopped <text>: the run ended at the call's limit, with nothing left running, and said the text
stopped() {
  [ "$((SECONDS - started))" -lt 20 ] && [ -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" ] && grep -qF "$1" <<< "$output"
}
reset
hung create "$WORKTREE" phone
expect "A create that doesn't answer fails phone at its limit, naming it" test "$status" -eq 1 -a -z "$(udid_of "Summit race")"
expect "with nothing left running" stopped "xcrun simctl create Summit race $PHONE_TYPE $IOS didn't answer in 1 seconds"
hung pair "$WORKTREE" watch
expect "A pair that doesn't answer fails watch at its limit, naming it" test "$status" -eq 1
expect "with nothing left running" \
  stopped "xcrun simctl pair $(udid_of "Summit race Watch") $(udid_of "Summit race") didn't answer in 1 seconds"
hung boot "$WORKTREE" boot
expect "A boot that doesn't answer fails boot at its limit, naming it" test "$status" -eq 1 -a ! -s "$TMP/booted"
expect "with nothing left running" stopped "xcrun simctl boot $(udid_of "Summit race") didn't answer in 1 seconds"
hung bootstatus "$WORKTREE" boot
expect "A bootstatus that doesn't answer fails boot at its limit, naming it" test "$status" -eq 1
expect "with nothing left running" \
  stopped "The Summit race simulator didn't finish booting in 1 seconds: xcrun simctl bootstatus $(udid_of "Summit race")"
hung delete "$WORKTREE" delete
expect "A delete that doesn't answer fails delete at its limit, naming it" test "$status" -eq 1 -a -n "$(udid_of "Summit race Watch")"
expect "with nothing left running" stopped "xcrun simctl delete $(udid_of "Summit race Watch") didn't answer in 1 seconds"
printf '%s\n' "$(udid_of "Summit race")" "$(udid_of "Summit race Watch")" > "$TMP/booted"
: > "$TMP/calls.log"
hung shutdown "$WORKTREE" shutdown
expect "Shutdowns that don't answer each stop at their limit, so every simulator is tried, and fail shutdown, naming them" \
  test "$status" -eq 1 -a "$(calls shutdown)" = "2" \
  -a -n "$(grep -F "Couldn't shut down Summit race Watch, Summit race: still booted" <<< "$output")"
expect "with nothing left running" stopped "still booted"
hung shutdown "$WORKTREE" delete
expect "and delete deletes them all the same" test "$status" -eq 0 -a -z "$(udid_of "Summit race")" \
  -a -z "$(udid_of "Summit race Watch")" -a -n "$(grep -F "Deleted the Summit race simulator" <<< "$output")"
expect "with nothing left running" stopped "Deleted the Summit race Watch simulator"
# The checkout's simulators are shut down at once, each within one limit shared by its shutdown and the listing that
# checks it: with all five stuck, ignoring SIGTERM for the ten seconds before their SIGKILL, each check's listing
# stalled, and a slow first listing, every one is tried in about one limit and its stop, not five
: > "$TMP/booted"
for name in "Summit race Watch" "Summit race iPad" "Summit race" "Summit race Tests Watch" "Summit race Tests"; do
  udid="CCCCCCCC-0000-4000-8000-00000000000$(wc -l < "$TMP/booted" | tr -d ' ')"
  echo "$name|$udid|$PHONE_TYPE|$IOS" >> "$TMP/devices"
  echo "$udid" >> "$TMP/booted"
done
: > "$TMP/calls.log"
touch "$TMP/hangs-shutdown" "$TMP/ignores-term" "$TMP/available-hangs-after-shutdown" "$TMP/available-slow"
started=$SECONDS
output="$(DEV_FLOW_SIMCTL_TIMEOUT=2 simulators "$WORKTREE" shutdown)"
status=$?
rm "$TMP/hangs-shutdown" "$TMP/ignores-term" "$TMP/available-hangs-after-shutdown" "$TMP/available-slow"
expect "Five stuck simulators whose checks stall are each tried at once, and named" test "$status" -eq 1 \
  -a "$(calls shutdown)" = "5" -a "$((SECONDS - started))" -lt 25 -a -z "$(/usr/bin/pgrep -f "$TMP/list-sleep")" \
  -a -n "$(grep -F "Couldn't shut down Summit race Watch, Summit race iPad, Summit race, Summit race Tests Watch, Summit race Tests: still booted" <<< "$output")"

# logs.sh streams the log of the checkout's simulator, where the app logs, and the Mac's with --mac
cp "$SCRIPTS/logs.sh" "$WORKTREE/Scripts/"
reset
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/logs.sh 2>&1)"
status=$?
R="$(udid_of "Summit race")"
expect "logs.sh streams the worktree's simulator's log" test "$status" -eq 0 -a -n "$R" \
  -a -n "$(grep -F "xcrun simctl spawn $R log stream --predicate process == \"Summit\"" "$TMP/calls.log")"
: > "$TMP/calls.log"
output="$(cd "$WORKTREE" && PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" ./Scripts/logs.sh --mac 2>&1)"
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

# boot: the checkout's phone, or its iPad, booted as run.sh boots before it installs, whatever else is booted. Nothing
# limits the Mac's booted simulators, so boot counts none, waits for none to shut down, and takes no lock across the
# Mac. The cases have a HOME of their own, for the settings
reset
SETTINGS="$TMP/home/.config/dev-flow/settings"
LOCK="$TMP/home/Library/Developer/Xcode/DerivedData/dev-flow-gate/simulators.lock"
mkdir -p "$TMP/home/.config/dev-flow"
printf '%s\n' "Summit race|$RACE|$PHONE_TYPE|$IOS" "Summit climb|$CLIMB|$PHONE_TYPE|$IOS" \
  "Summit Tests|$TESTS|$PHONE_TYPE|$IOS" >> "$TMP/devices"
# booting [<argument>...]: simulators.sh boot in the worktree, with $MARGIN seconds after its own boot, none by
# default
booting() {
  (cd "$WORKTREE" && env PATH="$TMP/bin:$PATH" HOME="$TMP/home" DEV_FLOW_ROOT="" DEV_FLOW_BOOT_MARGIN="${MARGIN:-0}" \
    ./Scripts/simulators.sh boot "$@" 2>&1)
}
booted "$SUMMIT_UDID"
: > "$TMP/calls.log"
started=$SECONDS
output="$(MARGIN=1 booting)"
status=$?
expect "boot boots the worktree's phone, opening the Simulator app in the background, as run.sh does" \
  test "$status" -eq 0 -a "$(calls "boot $RACE")" = "1" -a "$(paste -sd ',' - < "$TMP/booted")" = "$SUMMIT_UDID,$RACE" \
  -a -n "$(grep -xF "open -g -a Simulator" "$TMP/calls.log")" -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")" \
  -a "$(grep -oE "^xcrun simctl boot(status)? " "$TMP/calls.log" | paste -sd ',' -)" = "xcrun simctl boot ,xcrun simctl bootstatus "
expect "and returns once bootstatus answers and the margin after its own boot is over" \
  test -n "$(grep -F "Waiting 1 s more for the system to finish starting, past bootstatus" <<< "$output")" \
  -a "$((SECONDS - started))" -ge 1
expect "It lists no other set's simulators, and makes no lock across the Mac" \
  test "$(calls "--set testing list devices")" = "0" -a "$(calls "--set previews list devices")" = "0" -a ! -e "$LOCK"
output="$(MARGIN=1 booting)"
status=$?
expect "With the phone booted already, boot leaves it as it is and says so, once bootstatus answers" test "$status" -eq 0 \
  -a -z "$(grep -F "s more for the system to finish starting" <<< "$output")" \
  -a "$(calls "boot ")" = "1" -a "$(calls bootstatus)" = "2" \
  -a -n "$(grep -F "The Summit race simulator was booted already, and is left as it is" <<< "$output")"
# Every other simulator booted, a booting preview among them, and a limit of 1 left in the settings, which nothing
# reads: boot boots at once, and shuts none of them down
booted "$SUMMIT_UDID" "$CLIMB" "$TESTS"
printf '%s\n' '== Devices ==' '-- iOS 27.0 --' \
  '    iPhone 18 Pro (DDDDDDDD-0000-4000-8000-000000000001) (Booting) ' > "$TMP/set-previews"
echo "DEV_FLOW_SIMULATORS=1" > "$SETTINGS"
boots="$(calls "boot $RACE")"
started=$SECONDS
output="$(booting)"
status=$?
rm "$SETTINGS" "$TMP/set-previews"
expect "With every other simulator booted and DEV_FLOW_SIMULATORS=1 left in the settings, boot boots at once" \
  test "$status" -eq 0 -a "$(calls "boot $RACE")" = "$((boots + 1))" -a "$((SECONDS - started))" -lt 10 \
  -a -z "$(grep -i -E "slot|Waiting for a" <<< "$output")" -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")"
expect "and shuts down none of the others, a preview's neither" \
  test "$(grep -c shutdown "$TMP/calls.log" || true)" = "0" -a -n "$(grep -xF "$CLIMB" "$TMP/booted")" -a -n "$(grep -xF "$TESTS" "$TMP/booted")"
output="$(booting --ipad)"
status=$?
IPAD="$(udid_of "Summit race iPad")"
expect "boot --ipad creates the worktree's iPad on first use, as the newest runtime's newest iPad Pro, and boots it" \
  test "$status" -eq 0 -a -n "$IPAD" -a "$(calls "boot $IPAD")" = "1" \
  -a -n "$(grep -xF "xcrun simctl create Summit race iPad $IPAD_TYPE $NEW_IOS" "$TMP/calls.log")" \
  -a -n "$(grep -F "Booted the Summit race iPad simulator" <<< "$output")"
# boot --watch: the worktree's phone and its Watch, made and paired as watch makes them, on any Mac
booted "$SUMMIT_UDID" "$CLIMB"
phone_boots="$(calls "boot $RACE")"
output="$(booting --watch)"
status=$?
RACE_WATCH="$(udid_of "Summit race Watch")"
expect "boot --watch boots the phone and its new paired Watch, with others booted" \
  test "$status" -eq 0 -a -n "$RACE_WATCH" -a "$(calls "boot $RACE")" = "$((phone_boots + 1))" \
  -a -z "$(grep -i -E "slot|Waiting for" <<< "$output")" \
  -a -n "$(grep -xF "xcrun simctl pair $RACE_WATCH $RACE" "$TMP/calls.log")" -a "$(calls "boot $RACE_WATCH")" = "1" \
  -a -n "$(grep -F "Booted the Summit race simulator" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit race Watch simulator" <<< "$output")"
booted "$RACE"
output="$(booting --watch)"
status=$?
expect "With the phone booted, it boots the Watch alone, and pairs it no more" \
  test "$status" -eq 0 -a "$(calls "boot $RACE")" = "$((phone_boots + 1))" -a "$(calls "boot $RACE_WATCH")" = "2" \
  -a "$(calls pair)" = "1" -a -n "$(grep -F "The Summit race simulator was booted already, and is left as it is" <<< "$output")" \
  -a -n "$(grep -F "Booted the Summit race Watch simulator" <<< "$output")"
output="$(simulators "$WORKTREE" shutdown --ipad)"
status=$?
expect "--ipad goes with boot alone" test "$status" -eq 1 -a -n "$(grep -F "Unknown option: --ipad" <<< "$output")"

# delete leaves no lock file of the worktree's simulators, by their names and their boots' UDIDs, nor of its build
# gate, and keeps the main checkout's. A lock's name has the SHA-256 of what it locks, the gate's of the worktree's
# path as Foundation resolves it, without the /private a temporary folder's real path starts with
GATES="$TMP/home/Library/Developer/Xcode/DerivedData/dev-flow-gate"
digest() { printf '%s' "$1" | shasum -a 256 | cut -c1-12; }
reset
rm -rf "$GATES"
simulators "$MAIN" phone > /dev/null
booting --watch > /dev/null
simulators "$WORKTREE" ipad > /dev/null
GATE_LOCK="$GATES/Summit-$(digest "${WORKTREE#/private}").lock"
mkdir -p "$GATE_LOCK.holders" && touch "$GATE_LOCK"
locks="$(ls "$GATES" | wc -l | tr -d ' ')"
# The phone's delete fails after the booted Watch's went, and the run after it deletes the phone
touch "$TMP/delete-fails-$(udid_of "Summit race")"
output="$(simulators "$WORKTREE" delete)"
status=$?
rm "$TMP/delete-fails-$(udid_of "Summit race")"
expect "A delete that fails partway fails, with the simulators before it deleted" test "$status" -eq 1 \
  -a -z "$(udid_of "Summit race Watch")" -a -n "$(udid_of "Summit race")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "and the run after it leaves no lock file of the worktree's simulators, their boots or its build gate, and keeps the main checkout's" \
  test "$status" -eq 0 -a "$locks" -ge 10 \
  -a "$(ls "$GATES" | paste -sd ' ' -)" = "simulator-$(digest Summit).lock simulator-$(digest Summit).lock.holders"

# A Mac-only app has no simulators: phone, watch, ipad and boot refuse, saying so, and make none, and shutdown and
# delete, its idle and after-merge steps, still run
reset
cp "$WORKTREE/.dev/config.json" "$TMP/config.json"
jq '.project.platforms = ["macos"]' "$TMP/config.json" > "$WORKTREE/.dev/config.json"
for command in phone watch ipad boot; do
  output="$(simulators "$WORKTREE" "$command")"
  status=$?
  expect "A Mac-only app's $command refuses, saying it has no simulators" test "$status" -eq 1 -a "$(calls create)" = "0" \
    -a -n "$(grep -F "Summit ships only on the Mac (project.platforms), so it has no simulators" <<< "$output")"
done
output="$(simulators "$WORKTREE" shutdown)"
status=$?
expect "and its shutdown runs, finding none booted" test "$status" -eq 0 \
  -a -n "$(grep -F "None of this checkout's simulators is booted" <<< "$output")"
output="$(simulators "$WORKTREE" delete)"
status=$?
expect "and so does its delete" test "$status" -eq 0 -a -n "$(grep -F "no simulators to delete" <<< "$output")"
cp "$TMP/config.json" "$WORKTREE/.dev/config.json"

# wait, which waited for a free slot of the limit, is no command
output="$(simulators "$MAIN" wait)"
status=$?
expect "wait is an unknown command" test "$status" -eq 1 \
  -a -n "$(grep -F "Unknown command: wait. See: simulators.sh --help" <<< "$output")"
output="$(simulators "$MAIN" --help)"
status=$?
expect "The help lists boot with its options, and says nothing of a wait, a slot or the settings' limit" test "$status" -eq 0 \
  -a -n "$(grep -F "simulators.sh boot [--ipad | --watch]" <<< "$output")" \
  -a -z "$(grep -i -E "slot|simulators\.sh wait|DEV_FLOW_SIMULATORS|DEV_FLOW_CHECK" <<< "$output")"

echo ""
if [ "$failures" -eq 0 ]; then
  echo "All simulators tests passed"
else
  echo "$failures simulators test(s) failed"
  exit 1
fi
