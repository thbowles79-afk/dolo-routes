#!/usr/bin/env bash
# Use the committed ski network if present; otherwise build it from OpenStreetMap once.
set -euo pipefail
file="App/Resources/SkiData/dolomites.json"
if [[ -f "${file}" ]]; then
  echo "Using committed ski data: ${file} ($(du -h "${file}" | cut -f1))"
  exit 0
fi
echo "No ski data committed yet; building it now. Run the 'Refresh ski data' workflow to commit it."
python3 tools/skidata/build_dataset.py
