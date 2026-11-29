#!/usr/bin/env bash
# Pick the newest installed Xcode of a major version (default 26) on GitHub's macOS runners.
set -euo pipefail
major="${XCODE_MAJOR:-26}"
candidate="$(ls -d /Applications/Xcode_"${major}"*.app 2>/dev/null | sort -V | tail -1 || true)"
if [[ -n "${candidate}" ]]; then
  sudo xcode-select -s "${candidate}"
else
  echo "No Xcode ${major}.x found, using the runner default." >&2
fi
xcodebuild -version
