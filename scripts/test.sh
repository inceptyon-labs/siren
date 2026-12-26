#!/bin/zsh
# Runs the unit tests of the API, Models and SirenKit packages in the simulator, all at once.
#
# usage: scripts/test.sh [API|Models|SirenKit ...]
#   SIM_MODEL picks the simulator (default: iPhone 17). Logs and build products go in build/tests/.
here=${0:A:h}; repo=${here:h}; out=$repo/build/tests
packages=($@); (( $# )) || packages=(API Models SirenKit)

udid=$(xcrun simctl list devices available -j | jq -r --arg m "${SIM_MODEL:-iPhone 17}" \
  '[.devices | to_entries[] | select(.key | test("iOS")) | .value[] | select(.name == $m)] | last | .udid // empty')
[[ -n $udid ]] || { echo "no ${SIM_MODEL:-iPhone 17} simulator"; exit 1 }
booted=$(xcrun simctl list devices booted | grep -c $udid)
xcrun simctl bootstatus $udid -b > /dev/null

mkdir -p $out
typeset -A pids
for package in $packages; do
  (cd $repo/$package && xcodebuild test -scheme $package -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath $out/$package > $out/$package.log 2>&1) &
  pid=$!; pids[$package]=$pid
done

failed=0
for package in $packages; do
  if wait $pids[$package]; then
    echo "✓ $package: $(grep -oE 'Test run with .* passed' $out/$package.log | tail -1)"
  else
    failed=1
    echo "✗ $package (log: $out/$package.log)"
    grep -E "error:|✘ Test .* recorded an issue" $out/$package.log | sort -u | head -20 | sed 's/^/    /'
  fi
done
(( booted )) || xcrun simctl shutdown $udid
exit $failed
