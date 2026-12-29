<p align="center"><img src="Atomic-source/icns/icon.png" width="128" alt="Atomic app icon: a violet tile with a white atom"></p>

<h1 align="center">Atomic</h1>

<p align="center"><strong>Record, replay, automate—75 Mac tools in one panel.</strong><br>
75 tools · one panel · zero subscriptions</p>

> **WIP** — Atomic is a work in progress. Tools, shortcuts and layouts may change.

Atomic is a native macOS utility panel that records and replays mouse and keyboard macros at any speed (0.01×–1000×) and ships 75 built-in tools — an AI assistant, clipboard history, text and developer utilities, system monitors, timers and more — in one searchable window. No account, no telemetry; network access only when you use the optional AI Assistant.

**Install (Homebrew):**
```sh
brew tap SirYehuda/atomic && brew trust siryehuda/atomic && brew install --cask atomic
```

**Or build from source:**
```sh
./build.sh && open ~/Applications/Atomic.app
```

**Key benefits**
- Record once, replay at any speed from 0.01× to 1000×, with loops, trimming, pause/resume and a 3-2-1 countdown.
- 75 built-in tools across System, Text, Monitors, Timers, Productivity, Input and Utilities, reachable from the Command Bar (⌃⌥⇧K).
- AI Assistant works with any OpenAI-compatible endpoint (default gpt-4o-mini); your API key stays in local settings.
- No telemetry and no account; only the macOS Accessibility permission is required, and events Atomic posts are tagged so they are never re-recorded.

## Install

Pick the download for your Mac:

- **Intel Macs** (macOS 10.15 Catalina or later): **`Atomic-intel.dmg`**
- **Apple Silicon** (M1/M2/M3/M4, macOS 11 Big Sur or later): **`Atomic-silicon.dmg`**

**With Homebrew:**

```sh
brew tap SirYehuda/atomic
brew trust siryehuda/atomic
brew install --cask atomic
```

**From the DMG:** open `Atomic-intel.dmg` or `Atomic-silicon.dmg`, drag **Atomic** into **Applications**, and launch it.

**From source:**

```sh
./build.sh            # builds and installs ~/Applications/Atomic.app
open ~/Applications/Atomic.app
```

`build.sh` compiles `src/main.swift` and `src/tools.swift` with `swiftc`. If a
local signing identity is available it signs with that identity so macOS keeps
Accessibility across rebuilds; otherwise it signs ad hoc (re-enable Accessibility
after each rebuild).

On first launch, allow Atomic under **System Settings › Privacy & Security ›
Accessibility** (needed for recording, playback, typing, clicking and window
snapping). The Home page shows a banner until it is granted.

## Quick start

| Key | Action |
| --- | --- |
| ⌃⌥⇧R | Record / stop recording (macro) |
| ⌃⌥⇧P | Play / stop playback |
| ⌃⌥⇧S | Pause / resume playback |
| ⌃⌥⇧1 … ⌃⌥⇧9 | Play the first nine saved macros directly |
| Esc | Stop whatever is running |

Every shortcut can be changed: click the key-combo button on a tool's page, then
press any ⌘ / ⌥ / ⌃ combo (plain Delete clears it). The record, play and pause
shortcuts live in **Macro → Options → Shortcuts**.

## The panel

- **Top:** the atom badge, the tagline, and a pill icon bar with quick tabs
  (Home, Macro, Auto Clicker, Text Typer, Auto Scroller, Keep Awake, Color Picker).
- **Home ("All tools"):** searchable list of every tool, grouped by category, with
  an **‹ All tools** back button on each tool page.
- **Menu-bar icon:** mirrors what is running, shows live counters, and stops it
  with one click. Its menu lists every tool.
- **Floating HUD:** a small pill in the top-right shows recording time, loop
  countdown, pause state, auto-clicking count, typing progress and scrolling.

## Macro recorder

- **Record once, replay at any speed** — ½× to 100× presets, or any number from
  0.01 to 1000.
- **Repeat** once, 2–100 times, or continuously.
- **Trim idle time** at the start and end (the full recording is kept).
- **Stop on mouse move or click** — Esc always stops. While playing, the panel
  ignores mouse events so recorded clicks land on the app underneath.
- **3-2-1 countdown** before playing, optional sound cues, optional auto-save of
  recordings into the library.
- **Macro library** — saved `.atomic` files with search, Play / Open / Delete
  buttons, right-click Rename, Duplicate, Reveal in Finder, Delete.
- **Screen-layout check** — warns before playing a macro recorded on a different
  display setup.
- Drag a `.atomic` file onto the window to open it. The latest recording is
  autosaved to `~/Library/Application Support/Atomic/last.atomic`.

## All 75 tools

**Featured / recording**
| Tool | What it does |
| --- | --- |
| Macro Recorder | Record clicks and keys, replay at any speed |
| Auto Clicker | Click repeatedly (left/right) at an interval, at the pointer or a locked spot; choose your own shortcut |
| Text Typer | Type any text into the front app at a chosen character delay |
| Auto Scroller | Scroll the window under the pointer continuously, up or down |
| Keep Awake | Keep the display awake for 15 min – 8 hr or until stopped |
| Color Picker | Sample the pixel under the pointer and copy its hex |

**System** — Dark Mode toggle, Mute Audio, Volume slider, Sleep Display, Lock
Screen, Hide Other Apps, Restart Dock, Restart Finder, Quick Folders, System
Settings shortcuts, Dock Auto-Hide toggle.

**Productivity** — Clipboard History (last 25 texts, click to copy), Text
Snippets (saved across launches), Scratchpad (auto-saving notepad).

**Text** — Case Converter, Base64 encode/decode, URL Cleaner (strips utm_* and
friends), JSON Formatter (pretty/minify), Text Stats, Password Generator, UUID
Generator, Hash Generator (SHA-256/384/512, MD5), Lorem Ipsum, Calculator, Unit
Converter, Random & Dice.

**Timers** — Stopwatch, Countdown Timer, Pomodoro (auto work/break cycles).

**Monitors** — CPU & Memory, Disk Usage, Battery, Network Info, Open Ports,
Uptime, Top Processes.

**Input** — Mouse Jiggler, Window Snapper (left/right half, fill, center).

**Utilities** — QR Code (generate + copy image), Color Converter (HEX ↔ RGB).

## Files & data

- Macros: `~/Library/Application Support/Atomic/Macros/*.atomic`
- Last recording / scratchpad: `~/Library/Application Support/Atomic/`
- Log: `~/Library/Logs/Atomic.log`
- Settings: `UserDefaults` domain `io.github.siryehuda.atomic`
- Macro format: binary plist (`format` = `atomic`, `version` = 3) of serialized
  `CGEvent`s with timestamps and the display layout.

## Privacy

Atomic makes no network connections and collects nothing. Events it posts are
tagged and never re-recorded; clicks on Atomic itself are left out of
recordings. The only permission it needs is Accessibility — auto-clicking,
typing, scrolling and macro playback post real system events, and window
snapping uses the Accessibility API.

## Project layout

```
src/main.swift    panel, macro engine, recorder, player, Auto Clicker, Text Typer, ...
src/tools.swift   ToolKit: 40 extra tools + searchable Home
icns/             app icon (.icns, png, make-icon.swift)
Info.plist        bundle metadata and the .atomic document type
build.sh          compile, sign, install
```

**Website:** <https://siryehuda.github.io/Atomic/>  ·  **Source:** <https://github.com/SirYehuda/Atomic>
