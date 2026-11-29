#!/usr/bin/env bash
# Build the app for the newest available iPhone simulator, run the UI smoke test and
# export its screenshots to build/screenshots (uploaded as a CI artifact).
set -euo pipefail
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
rm -rf build/TestResults.xcresult build/screenshots
mkdir -p build/screenshots
set +e
xcodebuild test \
  -project DoloRoutes.xcodeproj \
  -scheme DoloRoutes \
  -destination "id=${udid}" \
  -resultBundlePath build/TestResults.xcresult \
  CODE_SIGNING_ALLOWED=NO
status=$?
set -e
xcrun xcresulttool export attachments --path build/TestResults.xcresult --output-path build/screenshots || true
exit ${status}
