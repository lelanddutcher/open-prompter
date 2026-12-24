#!/bin/bash
# Proves, with nobody at the desk, that an iPhone finds, pairs with and controls
# the Mac app: the iPhone app in a fresh simulator, the Mac app on this Mac in
# its App Sandbox, real Bonjour, the real six-digit code.
#
#   scripts/remote-pairing/run.sh                    the whole check
#   scripts/remote-pairing/run.sh --without-server   the same check on a copy signed
#                                                    without network.server: must FAIL
#
# One line per step, PASS or FAIL, with what the Mac app itself showed. The last
# line is the verdict; exit 0 = PASS, 1 = FAIL, 3 = not tested.
#
# Needs: a Mac on macOS 14 or later, Xcode, xcodegen, an "Apple Development"
# certificate, and Accessibility permission for the terminal (the script reads
# and presses the Mac app through it). It waits until nobody has used the Mac for
# 3 minutes, never moves the pointer and never types.
# The Mac app runs under its own bundle id, so a real copy and its data stay
# untouched. macOS asks once whether that id may use the local network.
#
# Settings: OP_PAIR_DIR (build folder), OP_PAIR_WAIT (minutes to wait for a quiet
# Mac, default 60), OP_PAIR_HEAVY (a command to run the builds through).
set -u
cd "$(dirname "$0")/../.." || exit 3
HERE=scripts/remote-pairing
WORK="${OP_PAIR_DIR:-$HOME/Library/Developer/Xcode/DerivedData/op-remote-pairing}"
BUNDLE=app.openprompter.macqa
TEST_NAME="Open Prompter TEST"   # what macOS calls the test copy
MAC_NAME="Demo Mac"
SWITCH="allow control from my other devices"
SHIPPED=OpenPrompter/OpenPrompter-macOS.entitlements
VARIANT=shipped; [ "${1:-}" = "--without-server" ] && VARIANT=without-server
NOTES="$WORK/run-$VARIANT"; LOGS="$WORK/logs"; TOOL="$WORK/mac-tool"
APP="$WORK/$VARIANT/OpenPrompter.app"
PID=""; SIM=""; TEST=""; BAD=0; T0=$SECONDS

not_tested() { echo "NOT TESTED: $*"; exit 3; }
pass() { echo "PASS  $1${2:+  [$2]}"; }
miss() { echo "FAIL  $1${2:+  [$2]}"; BAD=1; }
finish() { # a step that later steps build on failed, or all are done
  echo "REMOTE PAIRING ($VARIANT): $([ $BAD = 0 ] && echo PASS || echo FAIL), $((SECONDS - T0)) s, pictures in $NOTES"; exit $BAD
}

mac() { "$TOOL" state "$PID" | sed -n "s/^$1=//p" | head -1; }
says() { "$TOOL" state "$PID" | sed -n 's/^says=//p' | tr '\n' '|' | sed 's/|$//; s/|/ | /g'; }
is() { [ "$(mac "$1")" = "$2" ]; }
shows() { [ -n "$(mac "$1")" ]; }
says_has() { says | grep -qF "$1"; }
until_mac() { # until_mac <seconds> <command...>: wait for something the Mac shows
  local end=$((SECONDS + $1)); shift
  until "$@"; do [ $SECONDS -ge $end ] && return 1; sleep .3; done
}
judge() { # judge <step> <what the Mac showed> <test...>
  local step=$1 seen=$2; shift 2
  if "$@"; then pass "$step" "$seen"; else miss "$step" "$seen"; return 1; fi
}
listeners() { lsof -nP -a -p "$PID" -iTCP -sTCP:LISTEN 2>/dev/null | grep -c LISTEN; }
flip() { "$TOOL" switch "$PID" "$SWITCH"; }
picture() { # only the app's own windows
  local id title
  "$TOOL" windows "$PID" | while read -r id title; do screencapture -x -o -l"$id" "$NOTES/mac-$1-$id.png"; done
}
tell() { printf '%s' "${2:-ok}" > "$NOTES/.note"; mv "$NOTES/.note" "$NOTES/mac-$1"; }
phone() { # phone <step> <what it means> [seconds]: wait until the iPhone app got there
  local end=$((SECONDS + ${3:-90}))
  until [ -e "$NOTES/phone-$1" ]; do
    if ! kill -0 "$TEST" 2>/dev/null || [ $SECONDS -ge $end ]; then
      miss "$2" "iPhone: $(grep -E 'error:' "$LOGS/phone.log" | head -1 | sed 's/.*error: //' | cut -c1-200); Mac: $(says), $(listeners) listeners"
      picture failed; finish
    fi
    sleep .2
  done
}

clean_up() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    is switch 1 && flip && sleep 1
    kill "$PID"; for _ in $(seq 1 50); do kill -0 "$PID" 2>/dev/null || break; sleep .2; done
    kill -0 "$PID" 2>/dev/null && { kill -9 "$PID"; echo "note: the Mac app had to be killed"; }
  fi
  [ -n "$TEST" ] && kill "$TEST" 2>/dev/null && wait "$TEST" 2>/dev/null
  [ -n "$SIM" ] && { xcrun simctl shutdown "$SIM"; xcrun simctl delete "$SIM"; } >/dev/null 2>&1
}

build() {
  mkdir -p "$LOGS"; rm -f "$LOGS/tool.log" "$LOGS/mac.log" "$LOGS/ios.log"
  xcodegen generate --quiet || return 1
  xcrun swiftc -O "$HERE/mac.swift" -o "$TOOL" > "$LOGS/tool.log" 2>&1 || return 1
  nice xcodebuild build -project OpenPrompter.xcodeproj -scheme OpenPrompter -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$WORK/mac" ONLY_ACTIVE_ARCH=YES PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE CODE_SIGNING_ALLOWED=NO > "$LOGS/mac.log" 2>&1 || return 1
  # Its own name, so that nobody takes it for the real app in System Settings. Only this build, never the project.
  local key; for key in CFBundleName CFBundleDisplayName; do
    plutil -replace $key -string "$TEST_NAME" "$WORK/mac/Build/Products/Debug/OpenPrompter.app/Contents/Info.plist" || return 1
  done
  nice xcodebuild build-for-testing -project OpenPrompter.xcodeproj -scheme OpenPrompter -destination "generic/platform=iOS Simulator" \
    -derivedDataPath "$WORK/ios" "ARCHS=$(uname -m)" > "$LOGS/ios.log" 2>&1
}

sign() { # the shipped entitlements; iCloud's need Apple's profile for the real bundle id, so they go
  local rights="$WORK/$VARIANT.entitlements" key
  cp "$SHIPPED" "$rights"
  for key in $(plutil -convert json -o - "$rights" | grep -oE '"com\.apple\.developer\.[a-z.-]+"' | tr -d '"'); do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$rights" || return 1
  done
  [ $VARIANT = shipped ] || /usr/libexec/PlistBuddy -c "Delete :com.apple.security.network.server" "$rights" || return 1
  rm -rf "${WORK:?}/${VARIANT:?}"; mkdir -p "$WORK/$VARIANT"; ditto "$WORK/mac/Build/Products/Debug/OpenPrompter.app" "$APP"
  find "$APP" -name '*.dylib' -exec codesign -f -s "Apple Development" {} \; 2>/dev/null
  codesign -f -s "Apple Development" --entitlements "$rights" "$APP" 2>/dev/null && codesign --verify --strict "$APP"
}

quiet_mac() { # nobody at the Mac for 3 minutes, and unlocked
  local end=$((SECONDS + ${OP_PAIR_WAIT:-60} * 60)) idle lock
  while :; do
    read -r idle lock <<<"$("$TOOL" away)"
    [ "$idle" -ge 180 ] && [ "$lock" = unlocked ] && return 0
    [ $SECONDS -ge $end ] && return 1
    sleep 10
  done
}

if [ "${1:-}" = "--build-only" ]; then build; exit; fi
${OP_PAIR_HEAVY:-} bash "$HERE/run.sh" --build-only ||
  { grep -hE "error:" "$LOGS"/tool.log "$LOGS"/mac.log "$LOGS"/ios.log 2>/dev/null | sort -u | head; not_tested "the build failed ($LOGS)"; }
sign || not_tested "could not sign the Mac app"
rm -rf "${NOTES:?}"; mkdir -p "$NOTES"

trap clean_up EXIT
trap 'exit 3' INT TERM
# A simulator left by a run that was killed hard: its name ends in that run's process id.
xcrun simctl list devices | sed -nE 's/^ *op-remote-pairing-([0-9]+) \(([0-9A-F-]{36})\).*/\1 \2/p' | while read -r run id; do
  kill -0 "$run" 2>/dev/null || { xcrun simctl shutdown "$id"; xcrun simctl delete "$id"; } >/dev/null 2>&1
done
quiet_mac || not_tested "the Mac was in use or locked"
# Booted only for the run; clean_up deletes it, also when a step fails or the run is stopped.
SIM=$(xcrun simctl create "op-remote-pairing-$$" com.apple.CoreSimulator.SimDeviceType.iPhone-17e 2>/dev/null) || not_tested "no iPhone 17e simulator"
xcrun simctl bootstatus "$SIM" -b >/dev/null 2>&1
quiet_mac || not_tested "the Mac was in use or locked"
T0=$SECONDS

# --- The Mac app, switch off
FRONT=$("$TOOL" front)
open -g -n "$APP" --args -skipPermissionPrimer YES -deviceRemoteName "$MAC_NAME" -pref.mac.hideFromCapture NO -pref.onboardingCompleted YES
for _ in $(seq 1 100); do PID=$(pgrep -f "^$APP/Contents/MacOS/" | head -1); [ -n "$PID" ] && break; sleep .2; done
[ -n "$PID" ] || not_tested "the Mac app did not start"
until_mac 30 "$TOOL" menu "$PID" "Settings…" >/dev/null || not_tested "$("$TOOL" menu "$PID" "Settings…")"
until_mac 15 "$TOOL" press "$PID" "other devices" >/dev/null || { miss "Settings has \"other devices\""; finish; }
until_mac 15 shows switch || { miss "\"$SWITCH\" is there"; finish; }
is switch 1 && { flip; sleep 1; }   # left on by a run that was stopped
N=$(listeners)
judge "switch off: nothing listens" "switch $(mac switch), $N listeners" test "$(mac switch) $N" = "0 0"
picture 1-off

env TEST_RUNNER_REMOTE_PAIRING_DIR="$NOTES" TEST_RUNNER_REMOTE_PAIRING_MAC="$MAC_NAME" \
  nice xcodebuild test-without-building -xctestrun "$(ls "$WORK"/ios/Build/Products/*.xctestrun | head -1)" \
  -destination "id=$SIM" -collect-test-diagnostics never \
  -only-testing:OpenPrompterUITests/RemotePairingUITests > "$LOGS/phone.log" 2>&1 & TEST=$!
phone not-listed "switch off: the iPhone does not list the Mac" 300
pass "switch off: the iPhone does not list the Mac"

# --- Switch on
flip; until_mac 10 says_has "Waiting for a device"
[ $VARIANT = shipped ] && sleep 5   # the app needs 4 s to notice that it is not announced
N=$(listeners); CODE=$(mac code)
picture 2-on
says_has "can't find this Mac" && not_tested "macOS does not let the test app use the local network. Once, by a person: System Settings > Privacy & Security > Local Network, turn on \"$TEST_NAME\""
says_has "Waiting for a device"
judge "switch on: the Mac listens, once" "$(says), $N listeners" test "$? $N" = "0 1" || [ $VARIANT != shipped ] || finish
tell codes "$(printf '%06d' $(((10#$CODE + 1) % 1000000))) $CODE"
phone found "the iPhone finds the Mac"
pass "the iPhone finds the Mac"
phone wrong-code-refused "a wrong code is refused"
judge "a wrong code is refused" "$(says)" says_has "Waiting for a device"
tell wrong-code-checked
phone paired "the right code pairs"
until_mac 10 says_has "Connected. | iPhone"
judge "the right code pairs" "$(says)" says_has "Connected. | iPhone"
picture 3-connected

# --- Control
"$TOOL" menu "$PID" "Open the Demo Script"
until_mac 15 is button PLAY || { miss "a script opens on the Mac"; finish; }
sleep 1; TOP=$(mac text); tell script-open
phone play "play: the script moves"
until_mac 5 is button PAUSE; A=$(mac text); sleep 3; B=$(mac text)
judge "play: the script moves" "button $(mac button), text from $A to $B" test "$B" -lt "$A"
picture 4-playing; tell play-checked
phone pause "pause: the script stands still"
until_mac 5 is button PLAY; sleep 1; A=$(mac text); sleep 2; B=$(mac text)
judge "pause: the script stands still" "button $(mac button), text at $A, then $B" test "$B" = "$A"
A=$(mac speed); tell pause-checked
phone faster "faster, twice: the speed goes up"
until_mac 5 is speed $((A + 10)); B=$(mac speed)
judge "faster, twice: the speed goes up" "from $A to $B" test "$B" = $((A + 10))
tell faster-checked
phone back-to-start "back to start: the script is at the top"
until_mac 5 is text "$TOP"; B=$(mac text)
judge "back to start: the script is at the top" "text at $B, opened at $TOP" test "$B" = "$TOP"

# --- New code, then off
"$TOOL" press "$PID" "New code"; sleep 1; until_mac 10 says_has "Waiting for a device"
NEW=$(mac code); tell new-code "$NEW"
phone cut-off "New code cuts the iPhone off"
[ "$NEW" != "$CODE" ] && says_has "Waiting for a device"
judge "New code cuts the iPhone off" "$(says)" test $? = 0
phone old-code-refused "the old code is refused"
judge "the old code is refused" "$(says)" says_has "Waiting for a device"
tell old-code-checked
phone paired-again "the new code pairs"
until_mac 10 says_has "Connected. | iPhone"; N=$(listeners)
judge "the new code pairs, still one listener" "$(says), $N listeners" test "$(says) $N" = "Connected. | iPhone 1"

flip; until_mac 5 is switch 0; tell switched-off
phone gone "switch off ends it: nothing listens"; N=$(listeners)
judge "switch off ends it: nothing listens" "switch $(mac switch), $N listeners" test "$(mac switch) $N" = "0 0"
wait "$TEST" || miss "the iPhone's test ended well" "$LOGS/phone.log"; TEST=""
[ "$("$TOOL" front)" = "$FRONT" ] || echo "note: another app came to the front during the run"
finish
