#!/bin/zsh
# Drives Siren in the simulator with XCUITest: real drags on the player's scrubber, checking that
# playback seeks where the thumb was dropped and the times keep moving (issue #4).
#
# usage: scripts/ui-test/run.sh [testScrub|testHeldDrag|all] [--app <Debug Siren.app for the simulator>]
#   Without --app it builds the working tree first. Each test takes about a minute.
#   Probe of a bare Slider's callback order: scripts/ui-test/run.sh probe [modes, comma-separated]
#
# Needs xcodegen, jq, op, and scripts/ui-test/.uitest.local (gitignored):
#   SIREN_SERVER=<Audiobookshelf URL>   SIREN_KEY_REF=<op:// reference to an API key>
#   SIREN_ITEM=<library item id of a book with chapters>   SIM_MODEL="iPhone 18 Pro" (optional)
# It opens that book through DEBUG screenshot mode, plays it, and puts the account's place back after.
set -e
here=${0:A:h}; repo=${here:h:h}; out=$here/build
source $here/.uitest.local
test=${1:-testScrub}; app=
[[ $2 == --app ]] && app=$3

udid=$(xcrun simctl list devices available -j | jq -r --arg m "${SIM_MODEL:-iPhone 18 Pro}" \
  '[.devices | to_entries[] | select(.key | test("iOS")) | .value[] | select(.name == $m)] | last | .udid // empty')
[[ -n $udid ]] || { echo "no ${SIM_MODEL:-iPhone 18 Pro} simulator"; exit 1; }
booted=$(xcrun simctl list devices booted | grep -c $udid || true)

mkdir -p $out
xcodegen generate --quiet --spec $here/project.yml --project $out
drive() {
  xcodebuild -project $out/ScrubDrive.xcodeproj -scheme ScrubDrive -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath $out/dd-drive -resultBundlePath $out/run.xcresult "$@" > $out/run.log 2>&1 || true
  rm -rf $out/run.xcresult   # it records the launch arguments, API key included
}

if [[ $test == probe ]]; then
  xcrun simctl bootstatus $udid -b > /dev/null
  TEST_RUNNER_PROBE_MODES=$2 drive -only-testing:ScrubUITests/ProbeTests test
  grep -E "^PROBE|\*\* TEST" $out/run.log
else
  if [[ -z $app ]]; then
    xcodebuild -project $repo/Siren/Siren.xcodeproj -scheme Siren -configuration Debug \
      -destination "platform=iOS Simulator,id=$udid" -derivedDataPath $out/dd-siren build > $out/build.log 2>&1 \
      || { grep -E "error:" $out/build.log | head; echo "Siren build failed: $out/build.log"; exit 1; }
    app=$out/dd-siren/Build/Products/Debug-iphonesimulator/Siren.app
  fi
  key=$(op read "$SIREN_KEY_REF")
  progress=$SIREN_SERVER/api/me/progress/$SIREN_ITEM
  saved=$(curl -sf -m 20 -H "Authorization: Bearer $key" $progress | jq -c '{currentTime, progress, isFinished}')
  restore() {
    curl -s -m 20 -o /dev/null -X PATCH -H "Authorization: Bearer $key" -H "Content-Type: application/json" \
      -d $saved $progress && echo "place in the book put back: $saved"
  }
  trap restore EXIT
  xcrun simctl bootstatus $udid -b > /dev/null
  xcrun simctl install $udid $app
  only=-only-testing:ScrubUITests/ScrubTests; [[ $test != all ]] && only=$only/$test
  TEST_RUNNER_SIREN_SERVER=$SIREN_SERVER TEST_RUNNER_SIREN_KEY=$key TEST_RUNNER_SIREN_ITEM=$SIREN_ITEM drive $only test
  grep -E "^SCRUB|error: -\[|Test Case .*(passed|failed)|\*\* TEST" $out/run.log | grep -v "SCRUB skipping" \
    | sed -E 's/^.*ScrubTests.swift:([0-9]+): error: -\[[^]]*\] : /  FAIL line \1: /'
fi
(( booted )) || xcrun simctl shutdown $udid
