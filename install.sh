#!/bin/bash
# Installs Window Dials for your user: the Stream Deck plugin, and window-dials.lua into ~/.hammerspoon.
# Needs: macOS 14 or later, Stream Deck 6.6 or later, Hammerspoon (https://www.hammerspoon.org).
# Nothing is built, and nothing goes outside your home folder. Run it again after an update.
#   ./install.sh          asks before adding one line to your Hammerspoon config
#   ./install.sh --yes    adds it without asking
set -euo pipefail
cd "$(dirname "$0")"
PLUGINS="$HOME/Library/Application Support/com.elgato.StreamDeck/Plugins"
ID=com.gauraangmalik.windowdials
HS="$HOME/.hammerspoon"
LINE="require('window-dials')"
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }

[ "$(uname)" = Darwin ] || { echo "This is for macOS."; exit 1; }
[ -d "$PLUGINS" ] || { echo "Stream Deck isn't installed (no $PLUGINS)."; exit 1; }
[ -d /Applications/Hammerspoon.app ] || [ -d "$HOME/Applications/Hammerspoon.app" ] || { echo "Hammerspoon isn't installed. Get it from https://www.hammerspoon.org (or: brew install --cask hammerspoon), open it once, then run this again."; exit 1; }

say "Hammerspoon"
mkdir -p "$HS"
cp hammerspoon/window-dials.lua "$HS/window-dials.lua"
echo "Copied window-dials.lua to $HS"
if grep -qs "require(['\"]window-dials['\"])" "$HS/init.lua"; then
  echo "Your init.lua already loads it."
else
  answer=n
  if [ "${1:-}" = --yes ]; then answer=y; else read -r -p "Add the line  $LINE  to the end of $HS/init.lua? [y/N] " answer; fi
  if [[ "$answer" =~ ^[Yy] ]]; then
    [ -f "$HS/init.lua" ] && cp "$HS/init.lua" "$HS/init.lua.before-window-dials"
    printf '\n%s -- Stream Deck Window Dials\n' "$LINE" >> "$HS/init.lua"
    echo "Added. (Your old init.lua is saved as init.lua.before-window-dials.)"
  else
    echo "Not added. Add this line to $HS/init.lua yourself:  $LINE"
  fi
fi
echo "Now reload Hammerspoon: its menu bar icon → Reload Config."

say "Stream Deck plugin"
running=false; pgrep -xq "Stream Deck" && running=true
if $running; then osascript -e 'quit app "Elgato Stream Deck"' >/dev/null 2>&1 || true; sleep 2; fi
rm -rf "${PLUGINS:?}/$ID.sdPlugin"; cp -R "plugin/$ID.sdPlugin" "$PLUGINS/"
if $running; then open -g -a "Elgato Stream Deck"; fi
echo "Installed. In Stream Deck, find \"Window Dials\" in the actions list and drag the knobs and the key onto your deck."
echo "Log: ~/Library/Logs/WindowDials/plugin.log     Remove: ./uninstall.sh"
