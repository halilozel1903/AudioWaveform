#!/usr/bin/env bash
# Runs the package tests on a simulator (AudioWaveform-Package is the scheme Xcode generates for a
# package with more than one product).
# Usage: scripts/test.sh iOS|watchOS
set -euo pipefail

# A simulator call can hang on a fresh runner. Every simctl call gets a time limit, and a boot that never finishes is
# retried once from a clean shutdown.
limit() { perl -e 'alarm shift; exec @ARGV or die "$!"' "$@"; }
xcrun() {
  if [ "${1:-}" != simctl ]; then command xcrun "$@"; return; fi
  if [ "${2:-}" != bootstatus ]; then limit 300 /usr/bin/xcrun "$@"; return; fi
  echo "$(date +%T) waiting for the simulator to boot" >&2
  limit 420 /usr/bin/xcrun "$@" && return
  echo "$(date +%T) the simulator did not boot in time, starting it again" >&2
  limit 60 /usr/bin/xcrun simctl shutdown "$3" || true
  limit 420 /usr/bin/xcrun "$@"
}

PLATFORM="$1"
case "$PLATFORM" in
  iOS) FAMILY="^iPhone" ;;
  watchOS) FAMILY="^Apple Watch" ;;
  *) echo "Unknown platform $PLATFORM (use iOS or watchOS)" >&2; exit 1 ;;
esac

newest_runtime() {
  xcrun simctl list runtimes available -j | jq -r --arg platform "$PLATFORM" '
    [.runtimes[] | select(.identifier | test($platform))]
    | sort_by(.version | split(".") | map(tonumber)) | last | .identifier // empty'
}

if [ -z "$(newest_runtime)" ]; then
  echo "No $PLATFORM simulator runtime installed, downloading one"
  xcodebuild -downloadPlatform "$PLATFORM"
fi

UDID=$(xcrun simctl list devices available -j | jq -r --arg platform "$PLATFORM" --arg family "$FAMILY" '
  [.devices | to_entries | sort_by(.key) | reverse | .[]
   | select(.key | test($platform)) | .value[] | select(.name | test($family))]
  | .[0].udid // empty')
if [ -z "$UDID" ]; then
  RUNTIME=$(newest_runtime)
  TYPE=$(xcrun simctl list devicetypes -j | jq -r --arg family "$FAMILY" '
    [.devicetypes[] | select(.name | test($family))] | last | .identifier // empty')
  echo "Creating a $PLATFORM simulator ($TYPE, $RUNTIME)"
  UDID=$(xcrun simctl create "Tests $PLATFORM" "$TYPE" "$RUNTIME")
fi
# Boot first: xcodebuild gives up on the test runner when it has to wait for a cold simulator.
xcrun simctl bootstatus "$UDID" -b
echo "Testing on $PLATFORM simulator $UDID"

xcodebuild test \
  -scheme AudioWaveform-Package \
  -destination "id=$UDID" \
  -derivedDataPath build/test-$PLATFORM \
  CODE_SIGNING_ALLOWED=NO
