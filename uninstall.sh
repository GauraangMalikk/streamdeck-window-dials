#!/bin/bash
# Removes the Window Dials plugin and window-dials.lua. The line in your Hammerspoon init.lua is taken out too
# (a copy of init.lua is kept as init.lua.before-removing-window-dials).
set -euo pipefail
ID=com.gauraangmalik.windowdials
PLUGIN="$HOME/Library/Application Support/com.elgato.StreamDeck/Plugins/$ID.sdPlugin"
HS="$HOME/.hammerspoon"
if [ -d "$PLUGIN" ]; then
  running=false; pgrep -xq "Stream Deck" && running=true
  if $running; then osascript -e 'quit app "Elgato Stream Deck"' >/dev/null 2>&1 || true; sleep 2; fi
  rm -rf "$PLUGIN"
  if $running; then open -g -a "Elgato Stream Deck"; fi
fi
rm -f "$HS/window-dials.lua"
if grep -qs "require(['\"]window-dials['\"])" "$HS/init.lua"; then
  cp "$HS/init.lua" "$HS/init.lua.before-removing-window-dials"
  grep -v "require(['\"]window-dials['\"])" "$HS/init.lua.before-removing-window-dials" > "$HS/init.lua" || true
fi
rm -rf "$HOME/Library/Application Support/WindowDials" "$HOME/Library/Logs/WindowDials"
echo "Removed. Reload Hammerspoon's config (menu bar icon → Reload Config)."
