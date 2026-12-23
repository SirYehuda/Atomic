# Show HN post — Atomic

## Title (pick one, all under HN's 80-char limit)

1. Show HN: Atomic – 46 Mac tools and a macro recorder in one panel  (64)
2. Show HN: Atomic – A macro recorder plus 40 Mac utilities, one panel  (67)
3. Show HN: Atomic – Record and replay actions, plus 40 macOS tools  (64)
4. Show HN: Atomic – Tiny Mac utility panel with a macro recorder and 40 tools  (75)

URL: https://github.com/SirYehuda/Atomic
Download: https://github.com/SirYehuda/Atomic/releases

---

## First comment (post right after submitting)

Hi HN,

I built Atomic, a native macOS app that started as a TinyTask-style macro
recorder and grew into a small toolbox: 46 tools in one panel.

The core is still the recorder. Hit ⌃⌥⇧R, do something once, hit it again, then
⌃⌥⇧P replays your clicks, drags, scrolling and typing at any speed (0.01× to
1000×), repeating as many times as you like. It trims idle time, warns you if a
macro was recorded on a different screen layout, and stops instantly on Esc,
mouse movement or a click. Events it posts are tagged so playback is never
recorded back into itself.

Then the "while I'm here" tools kept piling up, all in the same dark panel:

- Auto Clicker, Text Typer, Auto Scroller, Keep Awake, Color Picker
- Clipboard history, text snippets, a scratchpad
- Case converter, Base64, URL cleaner, JSON formatter, password/UUID/hash
  generators, calculator, unit converter
- Stopwatch, countdown timer, pomodoro
- CPU/memory, disk, battery, network, open ports, uptime, top processes
- Mouse jiggler, window snapping, QR code generator, HEX ↔ RGB

Every shortcut is choose-your-own (click the key field, press any ⌘/⌥/⌃ combo),
and the first nine saved macros get ⌃⌥⇧1–9.

Built with Swift and AppKit (one window, two source files, ~3 MB app, no
frameworks beyond system ones). No account, no telemetry, no network calls.
It needs Accessibility, because it posts real CGEvent mouse/keyboard events and
uses the AX APIs for window snapping.

Feedback very welcome — especially which tools are noise and should be cut,
what's missing, and anything that breaks on your display setup.

---

## Notes before posting

- HN shows the GitHub URL as the link; if you attach the release/DMG link use
  the GitHub Releases URL.
- Ask for feedback in the first comment; don't editorialize in the title.
- Repo is WIP — mention that if asked.
