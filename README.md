<p align="center"><img src="docs/cover.png" alt="Window Dials: turn through windows, tabs and apps; push to move a window across screens" width="100%"></p>

<p align="center">
  <a href="https://github.com/GauraangMalikk/streamdeck-window-dials/actions/workflows/test.yml"><img src="https://github.com/GauraangMalikk/streamdeck-window-dials/actions/workflows/test.yml/badge.svg" alt="Tests"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Stream%20Deck%2B-knobs-black" alt="Stream Deck+ knobs">
  <img src="https://img.shields.io/badge/Hammerspoon-required-black" alt="Hammerspoon required">
  <img src="https://img.shields.io/badge/license-MIT-black" alt="MIT license">
</p>

**Stream Deck+ knobs for your Mac's windows, tabs and apps.** Turn to pick, push to act, and the knob's screen tells you what happened. Plus one key that copies when something new is selected and pastes when it isn't.

| Knob | Turn | Push | Hold the push / tap the screen |
|---|---|---|---|
| **Window** | Pick a window, front to back. Each one comes to the front, from any app. | Send it to the next screen, into a free spot where it overlaps the others but stays clickable | Fill its screen; again: put it back |
| **Tabs** | Switch tabs at once, in any app. Safari and Chrome show the tab's title and site. | Back to the tab you were on before you turned; push again to flip back | Shows which tab you're on |
| **Apps** | Step through your open apps, like holding Command and pressing Tab | Switch to it. Without turning: back to the last app. | Switch to it |

| Key | Tap | Hold |
|---|---|---|
| **Copy / Paste** | Copies if something new is selected, otherwise pastes. The key shows **Copied** or **Pasted**. | Always paste |

The knobs need a Stream Deck+. The Copy / Paste key works on any Stream Deck.

## What it costs your Mac

Measured on a MacBook Pro (Apple silicon) running macOS 27. Memory is the number Activity Monitor shows, read with `footprint`.

| Part | On disk | Memory | CPU |
|---|---|---|---|
| The plugin (Stream Deck runs it with its own Node.js) | 128 KB | 12 MB | 0 % while you aren't turning a knob: it has no timers of its own |
| `window-dials.lua` (runs inside Hammerspoon) | 20 KB | too small to measure on its own | 0 % between turns: it does nothing until a knob asks |
| App icons for the knob's screen | about 20 KB per app you pick | | |

- **[Hammerspoon](https://www.hammerspoon.org)** does the work: it moves windows, switches tabs and presses keys. It's free and open source. It isn't counted above, because you may already run it for other things. On the test Mac, Hammerspoon with a much larger config of its own used 65 MB.
- **Network:** none.
- **Nothing to build:** the installer only copies files.

## Install

1. Install [Hammerspoon](https://www.hammerspoon.org) (or `brew install --cask hammerspoon`), open it, and give it **Accessibility** access when it asks.
2. Then:

```bash
git clone https://github.com/GauraangMalikk/streamdeck-window-dials.git
cd streamdeck-window-dials
./install.sh
```

The installer copies `window-dials.lua` to `~/.hammerspoon`. It then asks before adding one line, `require('window-dials')`, to the end of your Hammerspoon `init.lua`, and keeps a copy of the old file. Reload Hammerspoon's config from its menu bar icon. In Stream Deck, find **Window Dials** in the actions list and drag the knobs and the key onto your deck.

The first time, macOS asks once for each of these:

| macOS asks | For | Why |
|---|---|---|
| **Accessibility** | Hammerspoon | To move windows, press Command-Tab and Command-C / V, and read what's selected in a text field |
| **Automation → Safari / Google Chrome** | Hammerspoon | For the Tabs knob to switch tabs and read their titles. Only the front window's tabs are read. |

## How it works

```mermaid
flowchart LR
  SD[Stream Deck+] <-->|WebSocket| P[plugin.js + dials.js]
  P -->|"hammerspoon://wd-window?action=pick&step=1&token=…"| HS[Hammerspoon<br/>window-dials.lua]
  HS -->|one-line answer in a file| P
  HS --> W[windows, tabs, apps, clipboard]
```

- The plugin opens a `hammerspoon://` link in the background. Hammerspoon does the work and writes a one-line answer, such as the app's name, "Picked 2/7 · Laptop" and the app's icon, to a file in `~/Library/Application Support/WindowDials`. The plugin shows it on the knob's screen for 6 seconds.
- **Fast turns stay smooth.** Turns that arrive while Hammerspoon is answering are added up and sent as one step.
- **Window:** the list of windows is taken at the first turn and kept until 4 seconds after the last, so you can turn back and forth through it. A window sent to a screen keeps its size, but never more than 90 % of that screen, or 60 % of a wide one.
- **Tabs:** Safari and Chrome are switched by AppleScript, so the screen can name the tab. Other apps use their own menu command (Next Tab, Next Session, Next Editor and the like), or else Shift-Command-] and [. The tab you came from is remembered by its address, so the push finds it even if tabs were opened or closed meanwhile.
- **Copy / Paste:** if the text field you're in reports its selection, that decides: nothing selected, or the same text as the clipboard, means paste. Otherwise it presses Command-C and watches the clipboard for a quarter of a second. Something new arrived: copied. Nothing changed: it pastes instead.
- `window-dials.lua` only writes its own three answer files and an app-icon folder. It accepts only its own `wd-` links, and tokens of letters and digits.

## Limits

- Needs Hammerspoon running. If it isn't, the knob's screen says **Is Hammerspoon on?**
- Tabs: apps with neither a Next Tab menu command nor Shift-Command-] won't switch.
- Window: sends to the next screen from left to right. With one screen, it says so.
- Apps: Command is held down while you turn, and let go 3 seconds after the last turn if you don't push.
- Copy / Paste: in apps that don't report their selection, a clipboard manager may see an extra copy.

## Remove

```bash
./uninstall.sh
```

It removes the plugin, `window-dials.lua` and the line in your `init.lua` (keeping a copy of it), then asks you to reload Hammerspoon.

## Develop

```bash
./tests/run.sh
```

This runs the Stream Deck side against a stand-in for Hammerspoon that answers the same way: picks, fast spins, push, hold, tap, no answer, Apps and the Copy / Paste key (10 tests). If you have `lua` (`brew install lua`), it also tests the parts of `window-dials.lua` that don't need Hammerspoon: tab titles, AppleScript quoting, tokens and where a window lands (17 checks). Nothing on your screen is touched. GitHub Actions runs both on every push.

## More from my desk

- [mac-music-and-sound](https://github.com/GauraangMalikk/mac-music-and-sound): your AirPlay speaker and your Mac, playing as one
- [streamdeck-nudges](https://github.com/GauraangMalikk/streamdeck-nudges): your Next Track key shows the song, until it’s time for water
- [streamdeck-mac-brightness](https://github.com/GauraangMalikk/streamdeck-mac-brightness): your MacBook’s real backlight on a Stream Deck+ knob, down to off
- [thrustmaster-app-shifter](https://github.com/GauraangMalikk/thrustmaster-app-shifter): each gear of a Thrustmaster shifter opens an app
- [Capture120](https://github.com/GauraangMalikk/Capture120): play your console on your Mac: sharper, smoother, low lag

## License

MIT.
