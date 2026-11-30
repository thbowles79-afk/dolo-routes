#!/usr/bin/env bash
# Build the app for the newest available iPhone simulator, and (with "test") run the UI smoke test
# and export its screenshots to build/screenshots (uploaded as a CI artifact).
#   ./scripts/ui-test.sh build   # compile app + UI tests only
#   ./scripts/ui-test.sh test    # run the already-built UI tests
#   ./scripts/ui-test.sh         # both
set -euo pipefail
mode="${1:-all}"
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    return [int(n) for n in re.findall(r"\d+", runtime.split("iOS")[-1])]
candidates = [(version(rt), d["name"], d["udid"]) for rt, ds in devices.items() if "iOS" in rt
              for d in ds if d["name"].startswith("iPhone") and "Pro Max" not in d["name"]]
if not candidates:
    sys.exit("No iPhone simulator available")
print(max(candidates)[2])
')"
echo "Using simulator ${udid}"
common=(-project DoloRoutes.xcodeproj -scheme DoloRoutes -destination "id=${udid}" -derivedDataPath build/DerivedData)

if [[ "${mode}" == "build" || "${mode}" == "all" ]]; then
  xcodebuild build-for-testing "${common[@]}" CODE_SIGNING_ALLOWED=NO
fi

if [[ "${mode}" == "test" || "${mode}" == "all" ]]; then
  rm -rf build/TestResults.xcresult build/screenshots
  mkdir -p build/screenshots
  set +e
  xcodebuild test-without-building "${common[@]}" -resultBundlePath build/TestResults.xcresult
  status=$?
  set -e
  xcrun xcresulttool export attachments --path build/TestResults.xcresult --output-path build/screenshots || true
  exit ${status}
fi
