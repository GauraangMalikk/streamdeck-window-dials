#!/bin/bash
# Every test, without touching a window, tab, app or the clipboard. Used by CI too.
#  - the Stream Deck side, with a stand-in for Hammerspoon that answers like it does
#  - the parts of the Hammerspoon file that don't need Hammerspoon (needs a lua command: brew install lua)
set -euo pipefail
cd "$(dirname "$0")/.."
echo "== plugin"
for f in plugin/*.sdPlugin/bin/*.js; do node --check "$f"; done
node --test tests/dials.test.js
for f in plugin/*.sdPlugin/manifest.json plugin/*.sdPlugin/layouts/*.json; do /usr/bin/python3 -m json.tool "$f" >/dev/null; done
echo "== hammerspoon"
if command -v lua >/dev/null; then lua tests/window-dials_test.lua
else echo "skipped: no lua here (CI runs it)"; fi
bash -n install.sh uninstall.sh
echo "== all passed"
