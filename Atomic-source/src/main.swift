// Atomic — a macro recorder for macOS.
//
// Record your mouse and keyboard once, then replay it at any speed, as many
// times as you like. A dark dashboard window holds the two big buttons, speed
// and repeat options, and your saved macros; a menu-bar icon mirrors what is
// running and stops it with one click.
//
//   ⌃⌥⇧R   start / stop recording
//   ⌃⌥⇧P   start / stop playback
//   Esc    stops playback (so does moving the mouse or clicking, by default)
//
// Each event is stored as macOS's own serialized CGEvent, so playback reproduces
// clicks, double-clicks, drags, scrolling, modifier keys and typing faithfully.
// Events Atomic posts are tagged, so they are never re-recorded and never trip
// the stop-on-mouse-move guard. Hotkeys and clicks on Atomic itself are left out.
//
// Files: .atomic (binary plist). The last recording is kept automatically in
// ~/Library/Application Support/Atomic/last.atomic and reloaded at launch.
// Saved macros live in ~/Library/Application Support/Atomic/Macros.
// Needs one permission: Accessibility.
import Cocoa
import Carbon.HIToolbox
import IOKit.pwr_mgt

let TAG: Int64 = 0x4154_4F4D_4943                // "ATOMIC": marks events we post
let SUPPORT = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("Atomic")
let LAST = SUPPORT.appendingPathComponent("last.atomic")
let LIBRARY = SUPPORT.appendingPathComponent("Macros")
let LOGFILE = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Atomic.log")
let kit = ToolKit()
let HOTKEY_MODS: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]
let MODMASK: UInt64 = CGEventFlags([.maskShift, .maskControl, .maskAlternate, .maskCommand]).rawValue
let LOOP_GAP = 0.15                               // seconds between repeats

// Theme: Vorssaint-style dark glass panel — neutral greys, blue accent.
let BG = NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1)
let CARD = NSColor(white: 1, alpha: 0.075)
let INK = NSColor.white
let MUTED = NSColor(white: 1, alpha: 0.55)
let HAIR = NSColor(white: 1, alpha: 0.11)
let HOVER = NSColor(white: 1, alpha: 0.10)
let ACCENT = NSColor.systemBlue
let DANGER = NSColor.systemRed

func mono(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
  .monospacedDigitSystemFont(ofSize: size, weight: weight)
}

/// SF Symbol image; falls back to a simple glyph on macOS 10.15 (no SF Symbols).
func sfImage(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSImage? {
  if #available(macOS 11.0, *) {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
  }
  return fallbackGlyph(size)
}
@_silgen_name("CGEventCreateData")
private func _cgEventCreateData(_ allocator: CFAllocator?, _ event: CGEvent?) -> Unmanaged<CFData>?
/// Serialized CGEvent bytes, available back to macOS 10.15.
func eventData(_ e: CGEvent) -> Data? {
  if #available(macOS 12.0, *) { return e.data as Data? }
  return _cgEventCreateData(nil, e)?.takeRetainedValue() as Data?
}

func setLarge(_ b: NSButton) {
  if #available(macOS 11.0, *) { b.controlSize = .large } else { b.controlSize = .regular }
}
func fallbackGlyph(_ size: CGFloat) -> NSImage {
  let s = NSSize(width: max(12, size + 4), height: max(12, size + 4))
  let img = NSImage(size: s)
  img.lockFocus()
  NSColor.labelColor.setFill()
  NSBezierPath(ovalIn: NSRect(x: s.width * 0.3, y: s.height * 0.3, width: s.width * 0.4, height: s.height * 0.4)).fill()
  img.unlockFocus()
  img.isTemplate = true
  return img
}

func trace(_ s: String) {
  let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
  let line = "\(f.string(from: Date())) \(s)\n"
  if let h = try? FileHandle(forWritingTo: LOGFILE) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
  else { try? line.write(to: LOGFILE, atomically: true, encoding: .utf8) }
}

func clock(_ s: Double) -> String { let n = max(0, Int(s.rounded())); return String(format: "%d:%02d", n / 60, n % 60) }

// MARK: - Model

struct Step {
  var t: Double                                   // seconds from the start
  var data: Data                                  // the serialized CGEvent
  private(set) var type: CGEventType = .null
  private(set) var mods: UInt64 = 0               // modifier keys held, after this event
  private(set) var at: CGPoint = .zero

  init(t: Double, data: Data) {
    self.t = t; self.data = data
    if let e = CGEvent(withDataAllocator: nil, data: data as CFData) {
      type = e.type; mods = e.flags.rawValue & MODMASK; at = e.location
    }
  }
  func retimed(_ t: Double) -> Step { var s = self; s.t = t; return s }

  var isClick: Bool { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(type) }
  var isAction: Bool {
    isClick || [.leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel, .keyDown, .keyUp].contains(type)
  }
}

struct Macro {
  var steps: [Step] = []                          // the full recording, never trimmed
  var screens: [CGRect]? = nil                    // display layout it was recorded on

  /// From the first click/key to the last one, keeping modifiers that belong to them.
  var trimmed: [Step] {
    guard let a = steps.firstIndex(where: { $0.isAction }),
          let z = steps.lastIndex(where: { $0.isAction }) else { return steps }
    let t0 = steps[a].t, tz = steps[z].t
    var out = steps[..<a].filter { $0.type == .flagsChanged }.map { $0.retimed(t0) }
    out += steps[a...z]
    out += steps[(z + 1)...].filter { $0.type == .flagsChanged }.map { $0.retimed(min($0.t, tz + 0.05)) }
    return out.map { $0.retimed($0.t - t0) }
  }
}

enum MacroFile {
  static func write(_ m: Macro, to url: URL) throws {
    var p: [String: Any] = ["format": "atomic", "version": 3,
                            "steps": m.steps.map { ["t": $0.t, "d": $0.data] as [String: Any] }]
    if let s = m.screens { p["screens"] = s.map { [$0.minX, $0.minY, $0.width, $0.height] } }
    let d = try PropertyListSerialization.data(fromPropertyList: p, format: .binary, options: 0)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try d.write(to: url, options: .atomic)
  }
  static func read(_ url: URL) throws -> Macro {
    let d = try Data(contentsOf: url)
    guard let p = try PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
          let arr = p["steps"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
    var m = Macro()
    m.steps = arr.compactMap { s in
      guard let t = s["t"] as? Double, let d = s["d"] as? Data else { return nil }
      return Step(t: t, data: d)
    }
    m.screens = (p["screens"] as? [[Double]])?.compactMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    return m
  }
}

/// The active displays, in global coordinates, in a stable order.
func currentScreens() -> [CGRect] {
  var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
  CGGetActiveDisplayList(16, &ids, &n)
  return ids.prefix(Int(n)).map { CGDisplayBounds($0).integral }.sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
}
func describe(_ screens: [CGRect]) -> String {
  "\(screens.count) screen\(screens.count == 1 ? "" : "s") (" +
  screens.map { "\(Int($0.width))×\(Int($0.height))" }.joined(separator: " + ") + ")"
}

struct SavedMacro {
  let url: URL
  let name: String
  let steps: Int
  let length: Double
}

/// Every .atomic macro in the library folder and in Documents, A–Z.
func libraryMacros() -> [SavedMacro] {
  let fm = FileManager.default
  try? fm.createDirectory(at: LIBRARY, withIntermediateDirectories: true)
  let dirs = [LIBRARY, fm.urls(for: .documentDirectory, in: .userDomainMask)[0]]
  var seen = Set<String>(), out: [SavedMacro] = []
  for dir in dirs {
    for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    where u.pathExtension.lowercased() == "atomic" && !seen.contains(u.path) {
      seen.insert(u.path)
      guard let m = try? MacroFile.read(u), !m.steps.isEmpty else { continue }
      out.append(SavedMacro(url: u, name: u.deletingPathExtension().lastPathComponent,
                            steps: m.steps.count, length: m.steps.last?.t ?? 0))
    }
  }
  return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

// MARK: - Recording

final class Recorder {
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var start: UInt64 = 0
  private var down = Set<Int64>()               // key codes pressed during the recording
  private var steps: [Step] = []
  var ignore: () -> [CGRect] = { [] }           // Atomic's own window and menu-bar icon, CG coordinates
  var isHotkey: (CGEvent) -> Bool = { _ in false } // global shortcuts must not be recorded

  var isRecording: Bool { tap != nil }
  var elapsed: Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 }

  func begin() -> Bool {
    let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown,
      .rightMouseUp, .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
      .otherMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged]
    let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    steps = []; down = []
    start = DispatchTime.now().uptimeNanoseconds
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
          Unmanaged<Recorder>.fromOpaque(me!).takeUnretainedValue().saw(type, event)
          return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
    return true
  }

  private func saw(_ type: CGEventType, _ e: CGEvent) {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return
    }
    if e.getIntegerValueField(.eventSourceUserData) == TAG { return }      // our own playback
    let code = e.getIntegerValueField(.keyboardEventKeycode)
    switch type {
    case .keyDown, .keyUp:
      if isHotkey(e) { return }
      if (code == Int64(kVK_ANSI_R) || code == Int64(kVK_ANSI_P)) && e.flags.isSuperset(of: HOTKEY_MODS) { return }
      if type == .keyDown { down.insert(code) }
      else if !down.contains(code) { return }   // a key already held when recording began
      else { down.remove(code) }
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
      if ignore().contains(where: { $0.contains(e.location) }) { return }
    default: break
    }
    guard let d = eventData(e) else { return }
    steps.append(Step(t: elapsed, data: d))
  }

  /// Stop, and return the recording with the hotkeys' own modifier presses removed.
  func end() -> [Step] {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil; source = nil
    var s = steps
    while let f = s.first, f.type == .flagsChanged, f.t < 1.0 { s.removeFirst() }
    guard let last = s.lastIndex(where: { $0.type != .flagsChanged }) else { return [] }
    var keep = Array(s[...last]); var held = s[last].mods
    for st in s[(last + 1)...] {
      if st.mods & ~held != 0 { break }
      keep.append(st); held = st.mods
    }
    let t0 = keep.first?.t ?? 0
    return keep.map { $0.retimed($0.t - t0) }
  }
}

// MARK: - Playback

final class Player {
  private let lock = NSLock()
  private var _stop = false, _round = 0, _loopStart: UInt64 = 0
  private var _paused = false, _pausedTotal: UInt64 = 0, _pauseStarted: UInt64 = 0
  private(set) var stoppedBy: String?
  private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
  private var stop: Bool { locked { _stop } }
  var round: Int { locked { _round } }
  var loopStart: UInt64 { locked { _loopStart } }
  var isPaused: Bool { locked { _paused } }
  /// Seconds elapsed in this round, not counting paused time.
  var elapsed: Double {
    locked {
      let now = DispatchTime.now().uptimeNanoseconds
      let ref = _paused && _pauseStarted > 0 ? _pauseStarted : now
      let used = _loopStart &+ _pausedTotal
      return ref > used ? Double(ref - used) / 1e9 : 0
    }
  }
  func setPaused(_ p: Bool) {
    lock.lock(); defer { lock.unlock() }
    if p && !_paused { _paused = true; _pauseStarted = DispatchTime.now().uptimeNanoseconds }
    else if !p && _paused {
      if _pauseStarted > 0 { _pausedTotal &+= DispatchTime.now().uptimeNanoseconds &- _pauseStarted }
      _pauseStarted = 0; _paused = false
    }
  }
  private(set) var isPlaying = false

  var stopOnMouse = true
  private var guardTap: CFMachPort?, guardSource: CFRunLoopSource?
  private var moved = 0.0, lastMove: UInt64 = 0

  /// repeats: 0 = until stopped.
  func play(_ steps: [Step], speed: Double, repeats: Int, done: @escaping (String?) -> Void) {
    guard !steps.isEmpty, !isPlaying else { return }
    isPlaying = true; stoppedBy = nil
    locked { _stop = false; _round = 0; _paused = false; _pausedTotal = 0; _pauseStarted = 0 }
    startGuard()
    let events = steps.compactMap { s in CGEvent(withDataAllocator: nil, data: s.data as CFData).map { (s.t, $0) } }
    Thread.detachNewThread { [self] in
      var round = 0
      while !stop && (repeats == 0 || round < repeats) {
        round += 1
        let base = DispatchTime.now().uptimeNanoseconds
        var shift: UInt64 = 0, holdStart: UInt64 = 0
        locked { _round = round; _loopStart = base; _pausedTotal = 0; _pauseStarted = 0 }
        for (t, e) in events {
          while !stop {
            if locked({ _paused }) {
              if holdStart == 0 { holdStart = DispatchTime.now().uptimeNanoseconds }
              usleep(10_000)
              continue
            } else if holdStart != 0 {
              shift &+= DispatchTime.now().uptimeNanoseconds &- holdStart
              holdStart = 0
            }
            let target = base &+ UInt64(t / speed * 1e9) &+ shift
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= target { break }
            usleep(UInt32(min(target - now, 20_000_000) / 1000))
          }
          if stop { break }
          e.setIntegerValueField(.eventSourceUserData, value: TAG)
          e.timestamp = mach_absolute_time()
          e.post(tap: .cghidEventTap)
        }
        if !stop && (repeats == 0 || round < repeats) { usleep(UInt32(LOOP_GAP * 1e6)) }
      }
      releaseModifiers()
      DispatchQueue.main.async {
        self.stopGuard(); self.isPlaying = false
        done(self.stoppedBy)
      }
    }
  }

  func cancel(_ why: String? = nil) {
    lock.lock()
    if !_stop { _stop = true; _paused = false; if stoppedBy == nil { stoppedBy = why } }
    lock.unlock()
  }

  private func startGuard() {
    let types: [CGEventType] = [.keyDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                .leftMouseDown, .rightMouseDown, .otherMouseDown]
    let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    moved = 0; lastMove = 0
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
          let p = Unmanaged<Player>.fromOpaque(me!).takeUnretainedValue()
          return p.watch(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return }
    guardTap = t
    guardSource = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), guardSource, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
  }

  private func stopGuard() {
    if let guardTap { CGEvent.tapEnable(tap: guardTap, enable: false); CFMachPortInvalidate(guardTap) }
    if let guardSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), guardSource, .commonModes) }
    guardTap = nil; guardSource = nil
  }

  /// true = swallow the event (only the Esc that stops playback).
  private func watch(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let guardTap { CGEvent.tapEnable(tap: guardTap, enable: true) }
      return false
    }
    if e.getIntegerValueField(.eventSourceUserData) == TAG { return false }
    switch type {
    case .keyDown where e.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape):
      cancel("Esc"); return true
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
      guard stopOnMouse else { return false }
      let now = DispatchTime.now().uptimeNanoseconds
      if now - lastMove > 500_000_000 { moved = 0 }
      lastMove = now
      moved += abs(Double(e.getIntegerValueField(.mouseEventDeltaX))) + abs(Double(e.getIntegerValueField(.mouseEventDeltaY)))
      if moved > 12 { cancel("you moved the mouse") }
    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
      if stopOnMouse { cancel("you clicked") }
    default: break
    }
    return false
  }

  /// If playback stopped mid-shortcut, let go of any modifier it was holding.
  private func releaseModifiers() {
    let src = CGEventSource(stateID: .hidSystemState)
    for code in [kVK_Shift, kVK_Control, kVK_Option, kVK_Command, kVK_RightShift,
                 kVK_RightControl, kVK_RightOption, kVK_RightCommand] {
      guard CGEventSource.keyState(.hidSystemState, key: CGKeyCode(code)) else { continue }
      let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: false)
      e?.type = .flagsChanged; e?.flags = []
      e?.setIntegerValueField(.eventSourceUserData, value: TAG)
      e?.post(tap: .cghidEventTap)
    }
  }
}

// MARK: - Auto Clicker engine

final class AutoClicker {
  private let lock = NSLock()
  private var _running = false, _count = 0
  private var tap: CFMachPort?, source: CFRunLoopSource?
  var onChange: () -> Void = {}

  var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }
  var count: Int { lock.lock(); defer { lock.unlock() }; return _count }

  func start(lockPosition: Bool, right: Bool, delayMs: Int) {
    guard !isRunning else { return }
    lock.lock(); _running = true; _count = 0; lock.unlock()
    let fixed: CGPoint? = lockPosition ? (CGEvent(source: nil)?.location ?? .zero) : nil
    startGuard()
    Thread.detachNewThread { [weak self] in
      guard let self else { return }
      let src = CGEventSource(stateID: .hidSystemState)
      let downT: CGEventType = right ? .rightMouseDown : .leftMouseDown
      let upT: CGEventType = right ? .rightMouseUp : .leftMouseUp
      let btn: CGMouseButton = right ? .right : .left
      let wait = UInt32(max(10, delayMs)) * 1000
      DispatchQueue.main.async { self.onChange() }
      while self.isRunning {
        let p = fixed ?? (CGEvent(source: nil)?.location ?? .zero)
        for t in [downT, upT] {
          let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: btn)
          e?.setIntegerValueField(.eventSourceUserData, value: TAG)
          e?.post(tap: .cghidEventTap)
        }
        self.lock.lock(); self._count += 1; self.lock.unlock()
        DispatchQueue.main.async { self.onChange() }
        usleep(wait)
      }
      DispatchQueue.main.async { self.stopGuard(); self.onChange() }
    }
  }

  func stop() {
    lock.lock(); _running = false; lock.unlock()
  }

  private func startGuard() {
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
          let p = Unmanaged<AutoClicker>.fromOpaque(me!).takeUnretainedValue()
          return p.watch(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
  }

  private func stopGuard() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil; source = nil
  }

  /// true = swallow the Esc that stops the auto clicker.
  private func watch(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    if e.getIntegerValueField(.eventSourceUserData) == TAG { return false }
    if type == .keyDown && e.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) {
      stop()
      DispatchQueue.main.async { [weak self] in self?.onChange() }
      return true
    }
    return false
  }
}

// MARK: - Text Typer engine

final class TextTyper {
  private let lock = NSLock()
  private var _running = false, _typed = 0, _total = 0
  private var tap: CFMachPort?, source: CFRunLoopSource?
  var onChange: () -> Void = {}

  var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }
  var typed: Int { lock.lock(); defer { lock.unlock() }; return _typed }
  var total: Int { lock.lock(); defer { lock.unlock() }; return _total }

  func start(_ text: String, delayMs: Int) {
    guard !isRunning, !text.isEmpty else { return }
    lock.lock(); _running = true; _typed = 0; _total = text.count; lock.unlock()
    startGuard()
    Thread.detachNewThread { [weak self] in
      guard let self else { return }
      let src = CGEventSource(stateID: .hidSystemState)
      let wait = UInt32(max(2, delayMs)) * 1000
      DispatchQueue.main.async { self.onChange() }
      for ch in text {
        if self.isRunning == false { break }
        let utf16 = Array(String(ch).utf16)
        for down in [true, false] {
          if let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) {
            utf16.withUnsafeBufferPointer { buf in
              if let base = buf.baseAddress { e.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base) }
            }
            e.setIntegerValueField(.eventSourceUserData, value: TAG)
            e.post(tap: .cghidEventTap)
          }
        }
        self.lock.lock(); self._typed += 1; self.lock.unlock()
        DispatchQueue.main.async { self.onChange() }
        usleep(wait)
      }
      self.lock.lock(); self._running = false; self.lock.unlock()
      DispatchQueue.main.async { self.stopGuard(); self.onChange() }
    }
  }

  func stop() {
    lock.lock(); _running = false; lock.unlock()
  }

  private func startGuard() {
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
          let p = Unmanaged<TextTyper>.fromOpaque(me!).takeUnretainedValue()
          return p.watch(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
  }

  private func stopGuard() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil; source = nil
  }

  private func watch(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    if e.getIntegerValueField(.eventSourceUserData) == TAG { return false }
    if type == .keyDown && e.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) {
      stop()
      DispatchQueue.main.async { [weak self] in self?.onChange() }
      return true
    }
    return false
  }
}

// MARK: - Auto Scroller engine

final class AutoScroller {
  private let lock = NSLock()
  private var _running = false, _ticks = 0
  private var tap: CFMachPort?, source: CFRunLoopSource?
  var onChange: () -> Void = {}

  var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }
  var ticks: Int { lock.lock(); defer { lock.unlock() }; return _ticks }

  func start(up: Bool, intervalMs: Int, amount: Int32) {
    guard !isRunning else { return }
    lock.lock(); _running = true; _ticks = 0; lock.unlock()
    startGuard()
    Thread.detachNewThread { [weak self] in
      guard let self else { return }
      let src = CGEventSource(stateID: .hidSystemState)
      let wait = UInt32(max(4, intervalMs)) * 1000
      DispatchQueue.main.async { self.onChange() }
      while self.isRunning {
        let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1,
                        wheel1: up ? amount : -amount, wheel2: 0, wheel3: 0)
        e?.setIntegerValueField(.eventSourceUserData, value: TAG)
        e?.post(tap: .cghidEventTap)
        self.lock.lock(); self._ticks += 1; self.lock.unlock()
        DispatchQueue.main.async { self.onChange() }
        usleep(wait)
      }
      DispatchQueue.main.async { self.stopGuard(); self.onChange() }
    }
  }

  func stop() {
    lock.lock(); _running = false; lock.unlock()
  }

  private func startGuard() {
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
          let p = Unmanaged<AutoScroller>.fromOpaque(me!).takeUnretainedValue()
          return p.watch(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
  }

  private func stopGuard() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil; source = nil
  }

  private func watch(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    if e.getIntegerValueField(.eventSourceUserData) == TAG { return false }
    if type == .keyDown && e.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) {
      stop()
      DispatchQueue.main.async { [weak self] in self?.onChange() }
      return true
    }
    return false
  }
}

// MARK: - Keep Awake

final class KeepAwake {
  private var assertion: IOPMAssertionID = 0
  private var timer: Timer?
  private var endDate: Date?
  private(set) var isActive = false
  var onChange: () -> Void = {}

  var remaining: TimeInterval? { endDate.map { max(0, $0.timeIntervalSinceNow) } }

  func start(minutes: Int) {
    stop()
    let reason = "Atomic Keep Awake" as CFString
    let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &assertion)
    guard r == kIOReturnSuccess else { NSSound.beep(); return }
    isActive = true
    endDate = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self else { return }
      if let e = self.endDate, e <= Date() { self.stop() } else { self.onChange() }
    }
    onChange()
  }

  func stop() {
    if isActive {
      IOPMAssertionRelease(assertion)
      isActive = false
    }
    endDate = nil
    timer?.invalidate(); timer = nil
    onChange()
  }
}

// MARK: - Hotkeys (Carbon: global, no extra permission, never leak into apps)

/// Convert Carbon modifier bits to CGEventFlags for matching recorded key events.
func cgFlags(_ mods: UInt32) -> CGEventFlags {
  var f: CGEventFlags = []
  if mods & UInt32(cmdKey) != 0 { f.insert(.maskCommand) }
  if mods & UInt32(shiftKey) != 0 { f.insert(.maskShift) }
  if mods & UInt32(optionKey) != 0 { f.insert(.maskAlternate) }
  if mods & UInt32(controlKey) != 0 { f.insert(.maskControl) }
  return f
}

final class Hotkeys {
  private static var handlerInstalled = false
  static var actions: [UInt32: () -> Void] = [:]

  /// Install the Carbon hotkey event handler once. Without this no global
  /// shortcut ever fires — the handler is what dispatches to `actions`.
  static func ensureHandler() {
    guard !handlerInstalled else { return }
    handlerInstalled = true
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
      var hk = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
      Hotkeys.actions[hk.id]?()
      return noErr
    }, 1, &spec, nil, nil)
  }

  func register(_ key: Int, id: UInt32, _ action: @escaping () -> Void) {
    Hotkeys.actions[id] = action
    Hotkeys.ensureHandler()
    var ref: EventHotKeyRef?
    RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | shiftKey),
                        EventHotKeyID(signature: OSType(0x41544D43), id: id), GetApplicationEventTarget(), 0, &ref)
  }

  /// Register a ⌃⌥⇧ hotkey without keeping it in `refs` (caller unregisters it).
  static func direct(_ key: Int, id: UInt32, _ action: @escaping () -> Void) -> EventHotKeyRef? {
    ensureHandler()
    actions[id] = action
    var ref: EventHotKeyRef?
    RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | shiftKey),
                        EventHotKeyID(signature: OSType(0x41544D43), id: id), GetApplicationEventTarget(), 0, &ref)
    return ref
  }
}

// MARK: - Views

/// Flat surface panel with a hairline border.
final class Card: NSView {
  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = CARD.cgColor
    layer?.cornerRadius = 12
    layer?.borderWidth = 0.75
    layer?.borderColor = HAIR.cgColor
  }
  required init?(coder: NSCoder) { fatalError() }
}

/// A big round button with a hover highlight.
final class RoundButton: NSButton {
  var fill: NSColor = ACCENT { didSet { apply() } }
  private var hovering = false
  private var tracking: NSTrackingArea?
  init() {
    super.init(frame: .zero)
    isBordered = false
    setButtonType(.momentaryChange)
    imagePosition = .imageOnly
    imageScaling = .scaleProportionallyDown
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  override func mouseEntered(with e: NSEvent) { hovering = true; apply() }
  override func mouseExited(with e: NSEvent) { hovering = false; apply() }
  override func layout() { super.layout(); apply() }
  func apply() {
    wantsLayer = true
    layer?.cornerRadius = bounds.height / 2
    let base = isEnabled ? fill : fill.withAlphaComponent(0.4)
    layer?.backgroundColor = (hovering && isEnabled ? (base.blended(withFraction: 0.14, of: .white) ?? base) : base).cgColor
  }
}

/// Rounded rect button with hover and optional hairline border.
final class CardButton: NSButton {
  var fill: NSColor = .clear { didSet { apply() } }
  var hoverFill: NSColor = HOVER
  var radius: CGFloat = 8
  var border: NSColor? = nil { didSet { apply() } }
  private var hovering = false
  private var tracking: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  override func mouseEntered(with e: NSEvent) { hovering = true; apply() }
  override func mouseExited(with e: NSEvent) { hovering = false; apply() }
  override func layout() { super.layout(); apply() }
  func apply() {
    wantsLayer = true
    layer?.cornerRadius = radius
    layer?.backgroundColor = (hovering ? hoverFill : fill).cgColor
    layer?.borderWidth = border == nil ? 0 : 1
    layer?.borderColor = border?.cgColor
  }
}

/// Flat progress bar.
final class BarView: NSView {
  var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
  var color: NSColor = ACCENT { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    let h = bounds.height
    HAIR.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: h / 2, yRadius: h / 2).fill()
    let w = bounds.width * max(0, min(1, fraction))
    if w > 0.5 {
      color.setFill()
      NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(h, w), height: h), xRadius: h / 2, yRadius: h / 2).fill()
    }
  }
  override var isFlipped: Bool { true }
}

/// Top-anchored stack, so a short macro list starts at the top of its scroll view.
final class FlippedStack: NSStackView { override var isFlipped: Bool { true } }

/// The window's root view: accepts dropped .atomic files.
final class DropView: NSView {
  var onDrop: (URL) -> Void = { _ in }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = BG.cgColor
    registerForDraggedTypes([.fileURL])
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    url(from: sender) != nil ? .copy : []
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let u = url(from: sender) else { return false }
    onDrop(u); return true
  }
  private func url(from info: NSDraggingInfo) -> URL? {
    guard let s = info.draggingPasteboard.string(forType: .fileURL), let u = URL(string: s),
          u.pathExtension.lowercased() == "atomic" else { return nil }
    return u
  }
}

/// A button that records a key combination: click it, then press the keys.
final class KeyRecorderButton: NSButton {
  var onCapture: ((UInt32, UInt32, String) -> Void)?
  var onClear: (() -> Void)?
  private var recording = false
  private var savedTitle = ""

  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool { true }
  override func mouseDown(with e: NSEvent) { startRecording() }
  override func performClick(_ sender: Any?) { startRecording() }

  private func startRecording() {
    recording = true
    savedTitle = title
    title = "Press keys…"
    window?.makeFirstResponder(self)
  }

  override func keyDown(with e: NSEvent) {
    guard recording else { super.keyDown(with: e); return }
    let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
    let cmdMods: UInt32 = carbonMods(f)
    let keyCode = UInt32(e.keyCode)
    // Plain Esc cancels, plain Delete clears the shortcut.
    if cmdMods == 0 && keyCode == UInt32(kVK_Escape) { recording = false; title = savedTitle; return }
    if cmdMods == 0 && keyCode == UInt32(kVK_Delete) { recording = false; title = "None"; onClear?(); return }
    guard cmdMods & UInt32(cmdKey | optionKey | controlKey) != 0 else { NSSound.beep(); return }
    recording = false
    let chars = e.charactersIgnoringModifiers?.uppercased() ?? "?"
    var label = ""
    if f.contains(.control) { label += "⌃" }
    if f.contains(.option) { label += "⌥" }
    if f.contains(.shift) { label += "⇧" }
    if f.contains(.command) { label += "⌘" }
    label += chars
    title = label
    onCapture?(keyCode, cmdMods, label)
  }
  override func resignFirstResponder() -> Bool { recording = false; return true }

  private func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
    (f.contains(.command) ? UInt32(cmdKey) : 0) |
    (f.contains(.option) ? UInt32(optionKey) : 0) |
    (f.contains(.control) ? UInt32(controlKey) : 0) |
    (f.contains(.shift) ? UInt32(shiftKey) : 0)
  }
}

/// Pill tab button for the panel's top icon bar.
final class TabButton: NSButton {
  var selectedTab = false { didSet { apply() } }
  private var hovering = false
  private var tracking: NSTrackingArea?
  init(symbol: String, tip: String) {
    super.init(frame: .zero)
    isBordered = false
    setButtonType(.momentaryChange)
    image = sfImage(symbol, 14, .medium)
    toolTip = tip
    imagePosition = .imageOnly
    wantsLayer = true
    translatesAutoresizingMaskIntoConstraints = false
    widthAnchor.constraint(equalToConstant: 42).isActive = true
    heightAnchor.constraint(equalToConstant: 28).isActive = true
    apply()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  override func mouseEntered(with e: NSEvent) { hovering = true; apply() }
  override func mouseExited(with e: NSEvent) { hovering = false; apply() }
  override func layout() { super.layout(); apply() }
  func apply() {
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.backgroundColor = (selectedTab ? ACCENT.withAlphaComponent(0.24)
      : hovering ? NSColor(white: 1, alpha: 0.08) : NSColor.clear).cgColor
    contentTintColor = selectedTab ? ACCENT : NSColor(white: 1, alpha: 0.6)
  }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var window: NSWindow!
  var homeWindow: NSWindow?
  var aboutWindow: NSWindow?
  let updateStatus = NSTextField(labelWithString: "")
  let homePerm = Card()
  var clickerWindow: NSWindow?
  let clicker = AutoClicker()
  let clickerStatus = NSTextField(labelWithString: "Idle")
  var clickerStartBtn: NSButton!
  var clickerType = NSPopUpButton()
  var clickerLock: NSButton!
  var clickerDelay = NSTextField()
  var clickerRate = NSTextField(labelWithString: "")
  var clickerHotBtn: KeyRecorderButton!
  var clickerRef: EventHotKeyRef?
  var hkRefs: [String: EventHotKeyRef] = [:]
  var recHot: KeyRecorderButton!, playHot: KeyRecorderButton!, pauseHot: KeyRecorderButton!
  var typerHot: KeyRecorderButton!, scrollerHot: KeyRecorderButton!, awakeHot: KeyRecorderButton!
  var colorHot: KeyRecorderButton!
  var colorSwatch = NSView()
  let colorHex = NSTextField(labelWithString: "#------")
  let colorStatus = NSTextField(labelWithString: "No color picked yet")
  var colorBtn: NSButton!
  // AI assistant
  let aiStatus = NSTextField(labelWithString: "Ready")
  var aiPrompt: NSTextView!
  var aiResult: NSTextView!
  var aiKeyField: NSSecureTextField!
  var aiModelField: NSTextField!
  var aiEndpointField: NSTextField!
  var aiSendBtn: NSButton!
  var aiTask: URLSessionDataTask?
  var commandWindow: NSPanel?
  var commandSearch: NSSearchField?
  var commandList: FlippedStack?
  var commandEntries: [(String, Int)] = []
  let typer = TextTyper(), scroller = AutoScroller(), awake = KeepAwake()
  let typerStatus = NSTextField(labelWithString: "Idle")
  var typerText: NSTextView!
  var typerDelay = NSTextField()
  let typerRate = NSTextField(labelWithString: "")
  var typerStartBtn: NSButton!
  let scrollerStatus = NSTextField(labelWithString: "Idle")
  var scrollerDir = NSPopUpButton()
  var scrollerInterval = NSTextField()
  var scrollerAmount = NSTextField()
  let scrollerRate = NSTextField(labelWithString: "")
  var scrollerStartBtn: NSButton!
  let awakeStatus = NSTextField(labelWithString: "Off")
  var awakePopup = NSPopUpButton()
  var awakeBtn: NSButton!
  var macroRefs: [EventHotKeyRef?] = []
  var hud: NSPanel?
  let hudLabel = NSTextField(labelWithString: "")
  let hudBar = BarView()
  let recorder = Recorder(), player = Player(), hotkeys = Hotkeys()
  var macro = Macro()
  var fileName: String?
  var countdown = 0
  var notice: (String, Date)?
  var ticker: Timer?
  var handBack: NSRunningApplication?
  var statusItem: NSStatusItem!

  // UI
  let statusPill = NSTextField(labelWithString: "")
  let recBtn = RoundButton(), playBtn = RoundButton()
  let recCaption = NSTextField(labelWithString: "Record  ⌃⌥⇧R")
  let playCaption = NSTextField(labelWithString: "Play  ⌃⌥⇧P")
  let bar = BarView()
  let timeLabel = NSTextField(labelWithString: "")
  var speedPopup = NSPopUpButton()
  var repeatPopup = NSPopUpButton()
  var trimCheck: NSButton!, stopCheck: NSButton!, countCheck: NSButton!, autoCheck: NSButton!, soundCheck: NSButton!
  let searchField = NSSearchField()
  let list = FlippedStack()
  let listCount = NSTextField(labelWithString: "")

  let defaults = UserDefaults.standard
  let speedPresets: [(String, Double)] = [("½×", 0.5), ("1×", 1), ("2×", 2), ("4×", 4), ("10×", 10), ("100×", 100)]
  let repeatPresets: [(String, Int)] = [("Once", 1), ("2 times", 2), ("3 times", 3), ("5 times", 5),
                                        ("10 times", 10), ("25 times", 25), ("100 times", 100), ("Continuously", 0)]

  // ---- settings ----
  var speed: Double {
    get { let v = defaults.double(forKey: "speed"); return v > 0 ? v : 1 }
    set { defaults.set(newValue, forKey: "speed") }
  }
  var repeats: Int {
    get { defaults.object(forKey: "repeats") as? Int ?? 1 }
    set { defaults.set(newValue, forKey: "repeats") }
  }
  var trim: Bool { get { defaults.object(forKey: "trim") as? Bool ?? true } set { defaults.set(newValue, forKey: "trim") } }
  var stopOnMouse: Bool { get { defaults.object(forKey: "stopOnMouse") as? Bool ?? true } set { defaults.set(newValue, forKey: "stopOnMouse") } }
  var useCountdown: Bool { get { defaults.bool(forKey: "countdown") } set { defaults.set(newValue, forKey: "countdown") } }
  var autoSave: Bool { get { defaults.object(forKey: "autoSave") as? Bool ?? true } set { defaults.set(newValue, forKey: "autoSave") } }
  var soundCues: Bool { get { defaults.object(forKey: "soundCues") as? Bool ?? false } set { defaults.set(newValue, forKey: "soundCues") } }
  var clickerDelayMs: Int {
    get { let v = defaults.integer(forKey: "acDelay"); return v > 0 ? min(60000, max(10, v)) : 100 }
    set { defaults.set(min(60000, max(10, newValue)), forKey: "acDelay") }
  }
  var clickerRight: Bool { get { defaults.bool(forKey: "acRight") } set { defaults.set(newValue, forKey: "acRight") } }
  var clickerLockPos: Bool { get { defaults.bool(forKey: "acLock") } set { defaults.set(newValue, forKey: "acLock") } }
  var clickerHotKey: UInt32 {
    get { (defaults.object(forKey: "acHotKey") as? Int).map { UInt32($0) } ?? UInt32(kVK_ANSI_C) }
    set { defaults.set(Int(newValue), forKey: "acHotKey") }
  }
  var clickerHotMods: UInt32 {
    get { (defaults.object(forKey: "acHotMods") as? Int).map { UInt32($0) } ?? UInt32(controlKey | optionKey | shiftKey) }
    set { defaults.set(Int(newValue), forKey: "acHotMods") }
  }
  var typerDelayMs: Int {
    get { let v = defaults.integer(forKey: "typerDelay"); return v > 0 ? min(1000, max(2, v)) : 25 }
    set { defaults.set(min(1000, max(2, newValue)), forKey: "typerDelay") }
  }
  var scrollerIntervalMs: Int {
    get { let v = defaults.integer(forKey: "iconInterval"); return v > 0 ? min(500, max(4, v)) : 15 }
    set { defaults.set(min(500, max(4, newValue)), forKey: "iconInterval") }
  }
  var scrollerAmountPx: Int {
    get { let v = defaults.integer(forKey: "scrollerAmount"); return v > 0 ? min(400, max(1, v)) : 40 }
    set { defaults.set(min(400, max(1, newValue)), forKey: "scrollerAmount") }
  }
  var scrollerUp: Bool { get { defaults.bool(forKey: "scrollerUp") } set { defaults.set(newValue, forKey: "scrollerUp") } }
  var awakeMinutes: Int {
    get { let d = defaults.object(forKey: "awakeMinutes") as? Int; return d ?? 30 }
    set { defaults.set(newValue, forKey: "awakeMinutes") }
  }
  func hkKey(_ name: String, _ def: Int) -> UInt32 {
    (defaults.object(forKey: "hk.\(name).k") as? Int).map { UInt32($0) } ?? UInt32(def)
  }
  func hkMods(_ name: String, _ def: UInt32 = UInt32(controlKey | optionKey | shiftKey)) -> UInt32 {
    (defaults.object(forKey: "hk.\(name).m") as? Int).map { UInt32($0) } ?? def
  }
  func setHK(_ name: String, key: UInt32, mods: UInt32) {
    defaults.set(Int(key), forKey: "hk.\(name).k")
    defaults.set(Int(mods), forKey: "hk.\(name).m")
  }

  var playable: [Step] { trim ? macro.trimmed : macro.steps }
  var length: Double { playable.last?.t ?? 0 }

  func applicationDidFinishLaunching(_ n: Notification) {
    kit.setup()
    buildMenu()
    buildWindow()
    buildStatusItem()
    ProcessInfo.processInfo.disableAutomaticTermination("Atomic dashboard")
    ProcessInfo.processInfo.disableSuddenTermination()
    trace("launch trusted=\(AXIsProcessTrusted())")
    macro = (try? MacroFile.read(LAST)) ?? Macro()
    setupHotkey("record", id: 1, defaultKey: kVK_ANSI_R) { [weak self] in self?.toggleRecord() }
    setupHotkey("play", id: 2, defaultKey: kVK_ANSI_P) { [weak self] in self?.togglePlay() }
    setupHotkey("pause", id: 3, defaultKey: kVK_ANSI_S) { [weak self] in self?.togglePause() }
    setupHotkey("typer", id: 5, defaultKey: kVK_ANSI_T) { [weak self] in self?.toggleTyper() }
    setupHotkey("scroller", id: 6, defaultKey: kVK_ANSI_G) { [weak self] in self?.toggleScroller() }
    setupHotkey("awake", id: 7, defaultKey: kVK_ANSI_W) { [weak self] in self?.toggleAwake() }
    setupHotkey("color", id: 9, defaultKey: kVK_ANSI_V) { [weak self] in self?.pickColor() }
    setupHotkey("command", id: 8, defaultKey: kVK_ANSI_K) { [weak self] in self?.toggleCommandBar() }
    setupClickerHotkey()
    // Ignore every configured global shortcut while recording, not just R and P.
    recorder.isHotkey = { [weak self] e in
      guard let self else { return false }
      let code = e.getIntegerValueField(.keyboardEventKeycode)
      if (code == Int64(kVK_ANSI_R) || code == Int64(kVK_ANSI_P)) && e.flags.isSuperset(of: HOTKEY_MODS) { return true }
      let pairs: [(UInt32, UInt32)] = [
        (self.hkKey("record", kVK_ANSI_R), self.hkMods("record")),
        (self.hkKey("play", kVK_ANSI_P), self.hkMods("play")),
        (self.hkKey("pause", kVK_ANSI_S), self.hkMods("pause")),
        (self.hkKey("typer", kVK_ANSI_T), self.hkMods("typer")),
        (self.hkKey("scroller", kVK_ANSI_G), self.hkMods("scroller")),
        (self.hkKey("awake", kVK_ANSI_W), self.hkMods("awake")),
        (self.hkKey("color", kVK_ANSI_V), self.hkMods("color")),
        (self.clickerHotKey, self.clickerHotMods)
      ]
      let mask: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
      for (k, m) in pairs where k != 0 && code == Int64(k) {
        if e.flags.intersection(mask) == cgFlags(m) { return true }
      }
      for d in self.macroDigitKeys where code == Int64(d) && e.flags.isSuperset(of: HOTKEY_MODS) { return true }
      return false
    }
    // Keep /var/folders screenshot temp leftovers in check: clean them now and every 30 minutes.
    let cleanShots = {
      let fm = FileManager.default
      let ti = (NSTemporaryDirectory() as NSString).appendingPathComponent("TemporaryItems")
      for u in (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: ti), includingPropertiesForKeys: nil)) ?? []
      where u.lastPathComponent.hasPrefix("NSIRD_screencaptureui_") {
        try? fm.removeItem(at: u)
      }
    }
    cleanShots()
    Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { _ in cleanShots() }
    typer.onChange = { [weak self] in self?.updateTyperUI() }
    scroller.onChange = { [weak self] in self?.updateScrollerUI() }
    awake.onChange = { [weak self] in self?.updateAwakeUI() }
    // Remember the app you were in, so recording and playback can hand focus back.
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
      object: nil, queue: .main) { [weak self] n in
      guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
      if app.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.handBack = app }
    }
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(opts) {
      Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
        guard AXIsProcessTrusted() else { return }
        t.invalidate(); self?.refresh(); self?.refreshHome()
      }
    }
    recorder.ignore = { [weak self] in
      guard let self, let h = NSScreen.screens.first?.frame.height else { return [] }
      let flip = { (f: NSRect) in CGRect(x: f.minX, y: h - f.maxY, width: f.width, height: f.height) }
      var r: [CGRect] = []
      if self.window.isVisible { r.append(flip(self.window.frame)) }
      if let w = self.statusItem.button?.window { r.append(flip(w.frame)) }
      return r
    }
    refresh()
    refreshList()
    showHome()
    if !defaults.bool(forKey: "hasOnboarded"), ProcessInfo.processInfo.environment["ATOMIC_SNAPSHOT"] == nil {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.showOnboarding() }
    }
    if let shot = ProcessInfo.processInfo.environment["ATOMIC_SNAPSHOT"] {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
        for i in [0, 1, 2, 3, 6, 7, 8, 12, 20, 28, 35, 45] {
          self.showTab(i)
          self.window.display()
          if let v = self.window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot + "-\(i).png"))
          }
        }
        NSApp.terminate(nil)
      }
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
  func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
    showHome(); return true
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    window.orderOut(nil); return false
  }
  func applicationWillTerminate(_ n: Notification) { trace("quit") }
  func application(_ s: NSApplication, openFile path: String) -> Bool { load(URL(fileURLWithPath: path)) }

  // ---- labels & small pieces ----
  func label(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    return l
  }
  func micro(_ s: String) -> NSTextField {
    let l = NSTextField(labelWithString: s.uppercased())
    l.attributedStringValue = NSAttributedString(string: s.uppercased(), attributes: [
      .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: MUTED, .kern: 0.6])
    return l
  }
  func wordmark(_ size: CGFloat) -> NSTextField {
    let l = NSTextField(labelWithString: "Atomic")
    l.font = .systemFont(ofSize: size, weight: .bold)
    l.textColor = INK
    return l
  }
  func icon(_ name: String, _ size: CGFloat) -> NSImage? {
    return sfImage(name, size, .regular)
  }
  func blueIcon(_ name: String, _ size: CGFloat) -> NSImageView {
    let v = NSImageView()
    let img = sfImage(name, size, .medium)
    img?.isTemplate = true
    v.image = img
    v.contentTintColor = ACCENT
    v.translatesAutoresizingMaskIntoConstraints = false
    v.widthAnchor.constraint(equalToConstant: 26).isActive = true
    v.heightAnchor.constraint(equalToConstant: 26).isActive = true
    return v
  }
  func optionRow(_ key: String, _ control: NSView) -> NSStackView {
    let row = NSStackView(views: [label(key, 12.5, .medium, INK), NSView(), control])
    row.orientation = .horizontal; row.alignment = .centerY
    return row
  }
  func checkbox(_ title: String, _ action: Selector, _ on: Bool) -> NSButton {
    let b = NSButton(checkboxWithTitle: title, target: self, action: action)
    b.state = on ? .on : .off
    b.font = .systemFont(ofSize: 12)
    return b
  }
  func smallButton(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded
    setLarge(b)
    b.image = sfImage(symbol, 11, .medium)
    b.imagePosition = .imageLeading
    b.font = .systemFont(ofSize: 12.5)
    return b
  }
  func iconButton(_ symbol: String, _ tip: String, _ action: Selector, tint: NSColor = INK, path: String) -> CardButton {
    let b = CardButton(image: sfImage(symbol, 12, .semibold) ?? fallbackGlyph(12), target: self, action: action)
    b.isBordered = false
    b.setButtonType(.momentaryChange)
    b.toolTip = tip
    b.contentTintColor = tint
    b.fill = .clear
    b.hoverFill = HOVER
    b.identifier = NSUserInterfaceItemIdentifier(path)
    b.widthAnchor.constraint(equalToConstant: 30).isActive = true
    b.heightAnchor.constraint(equalToConstant: 28).isActive = true
    return b
  }
  func card(_ inner: NSStackView, inset: CGFloat = 12) -> Card {
    let c = Card()
    inner.translatesAutoresizingMaskIntoConstraints = false
    c.addSubview(inner)
    NSLayoutConstraint.activate([
      inner.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: inset),
      inner.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -inset),
      inner.topAnchor.constraint(equalTo: c.topAnchor, constant: inset),
      inner.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -inset)])
    return c
  }
  func sectionRow(_ title: String, trailing: NSView? = nil) -> NSStackView {
    let row = NSStackView(views: [micro(title), NSView()] + (trailing.map { [$0] } ?? []))
    row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
    return row
  }
  func pillButton(_ title: String, _ symbol: String, primary: Bool = false, action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded
    setLarge(b)
    b.image = sfImage(symbol, primary ? 13 : 11, .medium)
    b.imagePosition = .imageLeading
    b.font = .systemFont(ofSize: primary ? 14 : 12.5, weight: primary ? .semibold : .regular)
    if primary { b.keyEquivalent = "\r" }
    return b
  }
  func actionCard(_ symbol: String, _ title: String, _ desc: String, button: NSButton) -> Card {
    let txt = NSStackView(views: [label(title, 14.5, .semibold, INK), label(desc, 12, .regular, MUTED)])
    txt.orientation = .vertical; txt.alignment = .leading; txt.spacing = 2
    let row = NSStackView(views: [blueIcon(symbol, 19), txt, NSView(), button])
    row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 10
    return card(row, inset: 12)
  }

  // ---- the Vorssaint-style panel window ----
  var tabButtons: [TabButton] = []
  var pages: [NSStackView] = []
  var pagesHost = NSView()
  var tab = 1
  var backBtn: NSButton!
  var brandRow: NSView!
  var tabBar: NSView!
  var homePermTitle: NSTextField!
  var homePermDesc: NSTextField!
  var homePermBtn: NSButton!

  func buildWindow() {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 468, height: 812),
                     styleMask: [.titled, .closable, .miniaturizable],
                     backing: .buffered, defer: false)
    w.title = "Atomic"
    w.appearance = NSAppearance(named: .darkAqua)
    w.backgroundColor = BG
    w.isReleasedWhenClosed = false
    w.level = .floating
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    w.minSize = NSSize(width: 440, height: 280)
    w.delegate = self
    w.center()
    window = w
    homeWindow = w
    clickerWindow = w

    let root = DropView(frame: .zero)
    root.onDrop = { [weak self] u in self?.load(u); self?.showTab(1) }

    // Brand badge, centered
    let badgeWrap = NSView()
    badgeWrap.wantsLayer = true
    badgeWrap.layer?.cornerRadius = 9
    badgeWrap.layer?.masksToBounds = true
    badgeWrap.translatesAutoresizingMaskIntoConstraints = false
    badgeWrap.widthAnchor.constraint(equalToConstant: 34).isActive = true
    badgeWrap.heightAnchor.constraint(equalToConstant: 34).isActive = true
    let badgeImg = NSImageView()
    badgeImg.image = NSApp.applicationIconImage
    badgeImg.imageScaling = .scaleAxesIndependently
    badgeImg.translatesAutoresizingMaskIntoConstraints = false
    badgeWrap.addSubview(badgeImg)
    NSLayoutConstraint.activate([
      badgeImg.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor),
      badgeImg.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor),
      badgeImg.topAnchor.constraint(equalTo: badgeWrap.topAnchor),
      badgeImg.bottomAnchor.constraint(equalTo: badgeWrap.bottomAnchor)])
    let brandBox = NSView()
    brandBox.translatesAutoresizingMaskIntoConstraints = false
    brandBox.addSubview(badgeWrap)
    let back = smallButton("All tools", "chevron.left", #selector(goHome))
    back.translatesAutoresizingMaskIntoConstraints = false
    backBtn = back
    brandBox.addSubview(back)
    NSLayoutConstraint.activate([
      badgeWrap.centerXAnchor.constraint(equalTo: brandBox.centerXAnchor),
      badgeWrap.topAnchor.constraint(equalTo: brandBox.topAnchor),
      badgeWrap.bottomAnchor.constraint(equalTo: brandBox.bottomAnchor),
      back.leadingAnchor.constraint(equalTo: brandBox.leadingAnchor),
      back.centerYAnchor.constraint(equalTo: brandBox.centerYAnchor),
      backBtn.heightAnchor.constraint(equalToConstant: 26),
      brandBox.heightAnchor.constraint(equalToConstant: 34)])
    brandRow = brandBox

    // Pill icon tab bar: Home, Macro, Auto Clicker
    tabBar = NSView()
    tabBar.wantsLayer = true
    tabBar.layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
    tabBar.layer?.cornerRadius = 14
    tabBar.layer?.borderWidth = 0.75
    tabBar.layer?.borderColor = HAIR.cgColor
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    let specs: [(String, String)] = [("house", "Home"), ("record.circle", "Macro"), ("cursorarrow.click.2", "Auto Clicker"),
                                     ("keyboard", "Text Typer"), ("arrow.up.arrow.down", "Auto Scroller"), ("moon.fill", "Keep Awake"),
                                     ("eyedropper", "Color Picker"), ("sparkles", "AI Assistant")]
    var tbs: [TabButton] = []
    for (i, (sym, tip)) in specs.enumerated() {
      let b = TabButton(symbol: sym, tip: tip)
      b.tag = i
      b.target = self
      b.action = #selector(tabClicked(_:))
      tbs.append(b)
    }
    tabButtons = tbs
    let tabStack = NSStackView(views: tbs)
    tabStack.orientation = .horizontal; tabStack.spacing = 4
    tabStack.translatesAutoresizingMaskIntoConstraints = false
    tabBar.addSubview(tabStack)
    NSLayoutConstraint.activate([
      tabStack.centerXAnchor.constraint(equalTo: tabBar.centerXAnchor),
      tabStack.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
      tabBar.heightAnchor.constraint(equalToConstant: 38)])

    // Pages
    pagesHost.translatesAutoresizingMaskIntoConstraints = false
    pages = []
    backBtn.isHidden = true

    let tag = NSTextField(labelWithString: "Small atom. Big bang.")
    tag.font = .systemFont(ofSize: 11.5, weight: .medium)
    tag.textColor = MUTED
    tag.alignment = .center
    let taglineRow = NSStackView(views: [tag])
    taglineRow.orientation = .horizontal; taglineRow.alignment = .centerY

    let col = NSStackView(views: [brandRow, taglineRow, tabBar, pagesHost])
    col.orientation = .vertical; col.alignment = .leading; col.spacing = 10
    col.setCustomSpacing(5, after: brandRow)
    col.setCustomSpacing(8, after: taglineRow)
    col.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(col)
    NSLayoutConstraint.activate([
      col.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      col.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
      col.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
      col.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
      brandRow.widthAnchor.constraint(equalTo: col.widthAnchor),
      taglineRow.widthAnchor.constraint(equalTo: col.widthAnchor),
      tag.widthAnchor.constraint(equalTo: taglineRow.widthAnchor),
      tabBar.widthAnchor.constraint(equalTo: col.widthAnchor),
      pagesHost.widthAnchor.constraint(equalTo: col.widthAnchor)])
    w.contentView = root
    showTab(tab)
  }

  @objc func tabClicked(_ sender: NSButton) { showTab(sender.tag) }

  var favPages: [Int: NSStackView] = [:]

  /// Tabs 1–6 are the built-in tools from main.swift (macro, clicker, typer,
  /// scroller, awake, color). Tools from ToolKit start at tab 7.
  func favoritePage(_ i: Int) -> NSStackView {
    if let p = favPages[i] { return p }
    let p: NSStackView
    switch i {
    case 1: p = buildMacroPage()
    case 2: p = buildClickerPage()
    case 3: p = buildTyperPage()
    case 4: p = buildScrollerPage()
    case 5: p = buildAwakePage()
    case 6: p = buildColorPage()
    default: p = buildAIPage()
    }
    p.translatesAutoresizingMaskIntoConstraints = false
    favPages[i] = p
    return p
  }

  func pageFor(_ i: Int) -> NSStackView {
    if i == 0 {
      if let p = pages.first { return p }
      let p = kit.homePage()
      p.translatesAutoresizingMaskIntoConstraints = false
      pages = [p]
      return p
    }
    if i <= 7 { return favoritePage(i) }
    let toolIdx = i - 8
    guard toolIdx >= 0, toolIdx < kit.tools.count else { return pageFor(0) }
    let p = kit.page(toolIdx)
    p.translatesAutoresizingMaskIntoConstraints = false
    return p
  }

  func showTab(_ i: Int) {
    let maxIdx = 7 + kit.tools.count
    tab = max(0, min(maxIdx, i))
    let page = pageFor(tab)
    for b in pagesHost.subviews { b.removeFromSuperview() }
    pagesHost.addSubview(page)
    NSLayoutConstraint.activate([
      page.leadingAnchor.constraint(equalTo: pagesHost.leadingAnchor),
      page.trailingAnchor.constraint(equalTo: pagesHost.trailingAnchor),
      page.topAnchor.constraint(equalTo: pagesHost.topAnchor),
      page.bottomAnchor.constraint(equalTo: pagesHost.bottomAnchor)])
    for (j, b) in tabButtons.enumerated() { b.selectedTab = (j == tab) }
    backBtn.isHidden = tab == 0
    refreshHome()
    updateClickerUI()
    updateTyperUI()
    updateScrollerUI()
    updateAwakeUI()
    refresh()
    resizeForTab()
  }

  func resizeForTab() {
    guard let w = window else { return }
    let favHeights: [CGFloat] = [764, 812, 486, 482, 424, 372, 360, 690]
    let contentH: CGFloat
    if tab == 0 { contentH = 764 }
    else if tab < favHeights.count { contentH = favHeights[tab] }
    else { contentH = kit.tools[min(tab - 8, kit.tools.count - 1)].height }
    let top = w.frame.maxY
    w.setContentSize(NSSize(width: 468, height: contentH))
    var f = w.frame
    f.origin.y = top - f.height
    w.setFrame(f, display: true)
  }

  // ---- Home page (built by ToolKit: searchable list of every tool) ----
  func refreshHome() { kit.refreshHome() }
  @objc func goHome() { showTab(0) }

  func showOnboarding() {
    activateSelf()
    let a = NSAlert()
    a.messageText = "Welcome to Atomic"
    a.informativeText = """
    • ⌃⌥⇧R records, ⌃⌥⇧P plays, Esc stops. Every thing is also in the ⌃⌥⇧1–9 macro keys.
    • All 46 tools live under All tools — search or pick from the list.
    • Turn on Accessibility so macros, typing, clicking and window snapping work.
    """
    a.addButton(withTitle: "Open Accessibility Settings")
    a.addButton(withTitle: "Get Started")
    let r = a.runModal()
    if r == .alertFirstButtonReturn { openAccessibilitySettings() }
    defaults.set(true, forKey: "hasOnboarded")
    refreshHome()
  }

  // ---- Macro page ----
  func buildMacroPage() -> NSStackView {
    // status line
    statusPill.alignment = .right
    let statusRow = footerStatusRow()

    // Recording controls card
    recBtn.image = icon("record.circle", 29)
    playBtn.image = icon("play.fill", 25)
    recBtn.fill = DANGER; recBtn.contentTintColor = .white
    playBtn.fill = ACCENT; playBtn.contentTintColor = .white
    recBtn.target = self; recBtn.action = #selector(toggleRecord)
    playBtn.target = self; playBtn.action = #selector(togglePlay)
    for b in [recBtn, playBtn] {
      b.translatesAutoresizingMaskIntoConstraints = false
      b.widthAnchor.constraint(equalToConstant: 74).isActive = true
      b.heightAnchor.constraint(equalToConstant: 74).isActive = true
    }
    for l in [recCaption, playCaption] {
      l.font = .systemFont(ofSize: 11, weight: .medium); l.textColor = MUTED; l.alignment = .center
    }
    let recCol = NSStackView(views: [recBtn, recCaption])
    recCol.orientation = .vertical; recCol.alignment = .centerX; recCol.spacing = 8
    let playCol = NSStackView(views: [playBtn, playCaption])
    playCol.orientation = .vertical; playCol.alignment = .centerX; playCol.spacing = 8
    for c in [recCol, playCol] { c.widthAnchor.constraint(equalToConstant: 140).isActive = true }
    let buttons = NSStackView(views: [recCol, playCol])
    buttons.orientation = .horizontal; buttons.spacing = 24; buttons.alignment = .top
    timeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    timeLabel.textColor = MUTED; timeLabel.alignment = .center
    bar.translatesAutoresizingMaskIntoConstraints = false
    bar.heightAnchor.constraint(equalToConstant: 4).isActive = true
    let ctrlInner = NSStackView(views: [buttons, bar, timeLabel])
    ctrlInner.orientation = .vertical; ctrlInner.alignment = .centerX; ctrlInner.spacing = 12
    bar.widthAnchor.constraint(equalTo: ctrlInner.widthAnchor).isActive = true
    timeLabel.widthAnchor.constraint(equalTo: ctrlInner.widthAnchor).isActive = true
    let ctrlCard = card(ctrlInner, inset: 12)

    // Options card
    speedPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    speedPopup.target = self; speedPopup.action = #selector(speedChanged)
    speedPopup.font = .systemFont(ofSize: 12.5)
    repeatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    repeatPopup.target = self; repeatPopup.action = #selector(repeatChanged)
    repeatPopup.font = .systemFont(ofSize: 12.5)
    trimCheck = checkbox("Trim idle time at the start and end", #selector(toggleTrim), trim)
    stopCheck = checkbox("Stop when I move the mouse or click", #selector(toggleStopOnMouse), stopOnMouse)
    countCheck = checkbox("3-2-1 countdown before playing", #selector(toggleCountdown), useCountdown)
    autoCheck = checkbox("Auto-save recordings to Macros", #selector(toggleAutoSave), autoSave)
    soundCheck = checkbox("Beep when recording or playback starts and stops", #selector(toggleSoundCues), soundCues)
    let spRow = optionRow("Speed", speedPopup)
    let rpRow = optionRow("Repeat", repeatPopup)
    let sep = NSBox(); sep.boxType = .separator
    recHot = hotButton("record", id: 1, defKey: kVK_ANSI_R) { [weak self] in self?.toggleRecord() }
    playHot = hotButton("play", id: 2, defKey: kVK_ANSI_P) { [weak self] in self?.togglePlay() }
    pauseHot = hotButton("pause", id: 3, defKey: kVK_ANSI_S) { [weak self] in self?.togglePause() }
    let hkStack = NSStackView(views: [recHot, playHot, pauseHot])
    hkStack.orientation = .horizontal; hkStack.spacing = 6
    let hotRow = optionRow("Shortcuts", hkStack)
    let optInner = NSStackView(views: [spRow, rpRow, sep, trimCheck, stopCheck, countCheck, autoCheck, soundCheck, hotRow])
    optInner.orientation = .vertical; optInner.alignment = .leading; optInner.spacing = 7
    for v in [spRow, rpRow, sep, trimCheck!, stopCheck!, countCheck!, autoCheck!, soundCheck!, hotRow] as [NSView] {
      v.widthAnchor.constraint(equalTo: optInner.widthAnchor).isActive = true
    }
    let optCard = card(optInner, inset: 12)

    // Macros list
    listCount.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium); listCount.textColor = MUTED
    listCount.alignment = .right
    searchField.placeholderString = "Search"
    searchField.font = .systemFont(ofSize: 11.5)
    searchField.controlSize = .small
    searchField.sendsSearchStringImmediately = true
    searchField.sendsWholeSearchString = false
    searchField.target = self; searchField.action = #selector(searchChanged)
    searchField.translatesAutoresizingMaskIntoConstraints = false
    searchField.widthAnchor.constraint(equalToConstant: 130).isActive = true
    let macroHeader = sectionRow("Macros", trailing: NSStackView(views: [searchField, listCount]))
    (macroHeader.arrangedSubviews.last as? NSStackView)?.orientation = .horizontal
    (macroHeader.arrangedSubviews.last as? NSStackView)?.alignment = .centerY
    (macroHeader.arrangedSubviews.last as? NSStackView)?.spacing = 6

    list.orientation = .vertical; list.alignment = .width; list.spacing = 2
    list.translatesAutoresizingMaskIntoConstraints = false
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = list
    list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true

    let bOpen = smallButton("Open…", "folder", #selector(openDoc))
    let bSave = smallButton("Save…", "square.and.arrow.down", #selector(saveDoc))
    let bFolder = smallButton("Folder", "folder", #selector(openFolder))
    let libButtons = NSStackView(views: [bOpen, bSave, bFolder])
    libButtons.orientation = .horizontal; libButtons.spacing = 8; libButtons.distribution = .fillEqually
    libButtons.heightAnchor.constraint(equalToConstant: 30).isActive = true

    let caution = NSStackView(views: [sectionRow("Options")])
    caution.orientation = .horizontal

    let hint = NSTextField(labelWithString: "⌃⌥⇧R record · ⌃⌥⇧P play · ⌃⌥⇧S pause · ⌃⌥⇧1–9 macros · Esc stops")
    hint.font = .systemFont(ofSize: 10.5); hint.textColor = MUTED; hint.alignment = .center

    let page = NSStackView(views: [statusRow, ctrlCard, sectionRow("Options"), optCard, macroHeader, scroll, libButtons, hint])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    page.setCustomSpacing(8, after: ctrlCard)
    page.setCustomSpacing(10, after: optCard)
    page.setCustomSpacing(6, after: scroll)
    for v in [statusRow, ctrlCard, optCard, macroHeader, scroll, libButtons, hint] as [NSView] {
      v.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
    }
    return page
  }

  func footerStatusRow() -> NSStackView {
    let row = NSStackView(views: [label("Atomic", 15, .semibold, INK), NSView(), statusPill])
    row.orientation = .horizontal; row.alignment = .firstBaseline
    return row
  }

  // ---- Auto Clicker page ----
  func buildClickerPage() -> NSStackView {
    let title = label("Auto Clicker", 15, .semibold, INK)
    clickerStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), clickerStatus])
    header.orientation = .horizontal; header.alignment = .firstBaseline
    let sub = label("Clicks the mouse repeatedly at a fixed interval. Press Esc to stop.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    clickerStartBtn = NSButton(title: "Start", target: self, action: #selector(toggleClicker))
    clickerStartBtn.bezelStyle = .rounded
    setLarge(clickerStartBtn)
    clickerStartBtn.keyEquivalent = "\r"
    clickerStartBtn.font = .systemFont(ofSize: 14, weight: .semibold)
    clickerStartBtn.translatesAutoresizingMaskIntoConstraints = false
    clickerStartBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let topInner = NSStackView(views: [header, sub, clickerStartBtn])
    topInner.orientation = .vertical; topInner.alignment = .leading; topInner.spacing = 10
    for v in [header, sub, clickerStartBtn] as [NSView] { v.widthAnchor.constraint(equalTo: topInner.widthAnchor).isActive = true }
    let topCard = card(topInner, inset: 14)

    clickerType = NSPopUpButton(frame: .zero, pullsDown: false)
    clickerType.addItems(withTitles: ["Left click", "Right click"])
    clickerType.selectItem(at: clickerRight ? 1 : 0)
    clickerType.target = self; clickerType.action = #selector(clickerSettingsChanged)
    let typeRow = optionRow("Button", clickerType)

    clickerDelay = NSTextField(frame: .zero)
    clickerDelay.stringValue = "\(clickerDelayMs)"
    clickerDelay.alignment = .right
    clickerDelay.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    clickerDelay.translatesAutoresizingMaskIntoConstraints = false
    clickerDelay.widthAnchor.constraint(equalToConstant: 60).isActive = true
    clickerDelay.target = self; clickerDelay.action = #selector(clickerSettingsChanged)
    let stepper = NSStepper(frame: .zero)
    stepper.minValue = 10; stepper.maxValue = 60000; stepper.increment = 10
    stepper.doubleValue = Double(clickerDelayMs)
    stepper.target = self; stepper.action = #selector(clickerStepped(_:))
    clickerRate.font = .systemFont(ofSize: 11); clickerRate.textColor = MUTED
    let delayRow = optionRow("Interval", NSStackView(views: [clickerDelay, label("ms", 12, .regular, MUTED), stepper, clickerRate]))
    (delayRow.arrangedSubviews.last as? NSStackView)?.spacing = 6

    clickerLock = NSButton(checkboxWithTitle: "Lock the click position at the pointer when starting", target: self, action: #selector(clickerSettingsChanged))
    clickerLock.state = clickerLockPos ? .on : .off
    clickerLock.font = .systemFont(ofSize: 12)

    clickerHotBtn = KeyRecorderButton(title: hotKeyLabel(clickerHotKey, clickerHotMods), target: nil, action: nil)
    clickerHotBtn.bezelStyle = .rounded
    clickerHotBtn.controlSize = .regular
    clickerHotBtn.font = .systemFont(ofSize: 12.5, weight: .medium)
    clickerHotBtn.toolTip = "Click, then press the keys you want (plain Delete clears it)"
    clickerHotBtn.onCapture = { [weak self] key, mods, _ in
      self?.clickerHotKey = key; self?.clickerHotMods = mods
      self?.setupClickerHotkey()
    }
    clickerHotBtn.onClear = { [weak self] in
      self?.clickerHotKey = 0; self?.clickerHotMods = 0
      self?.setupClickerHotkey()
    }
    let hotRow = optionRow("Shortcut", NSStackView(views: [self.label("click, then press keys", 11, .regular, MUTED), clickerHotBtn]))
    (hotRow.arrangedSubviews.last as? NSStackView)?.spacing = 8

    let optInner = NSStackView(views: [typeRow, delayRow, clickerLock!, hotRow])
    optInner.orientation = .vertical; optInner.alignment = .leading; optInner.spacing = 10
    for v in [typeRow, delayRow, clickerLock!, hotRow] as [NSView] { v.widthAnchor.constraint(equalTo: optInner.widthAnchor).isActive = true }
    let optCard = card(optInner, inset: 12)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)

    let page = NSStackView(views: [topCard, sectionRow("Options"), optCard, spacer])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    page.setCustomSpacing(10, after: topCard)
    page.setCustomSpacing(10, after: optCard)
    for v in [topCard, optCard] as [NSView] { v.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
    return page
  }

  func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
    (f.contains(.command) ? UInt32(cmdKey) : 0) |
    (f.contains(.option) ? UInt32(optionKey) : 0) |
    (f.contains(.control) ? UInt32(controlKey) : 0) |
    (f.contains(.shift) ? UInt32(shiftKey) : 0)
  }

  func hotKeyLabel(_ key: UInt32, _ mods: UInt32) -> String {
    guard key != 0 || mods != 0 else { return "None" }
    var label = ""
    if mods & UInt32(controlKey) != 0 { label += "⌃" }
    if mods & UInt32(optionKey) != 0 { label += "⌥" }
    if mods & UInt32(shiftKey) != 0 { label += "⇧" }
    if mods & UInt32(cmdKey) != 0 { label += "⌘" }
    if let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
       let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
      let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
      var deadKeys: UInt32 = 0, length = 0
      var chars = [UniChar](repeating: 0, count: 4)
      let layout = data.withUnsafeBytes { $0.bindMemory(to: UCKeyboardLayout.self).baseAddress! }
      if UCKeyTranslate(layout, UInt16(truncatingIfNeeded: key), UInt16(kUCKeyActionDisplay), 0,
                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                        &deadKeys, 4, &length, &chars) == noErr, length > 0 {
        label += String(utf16CodeUnits: chars, count: length).uppercased()
        return label
      }
    }
    label += String(format: "Key %d", key)
    return label
  }

  func setupHotkey(_ name: String, id: UInt32, defaultKey: Int, action: @escaping () -> Void) {
    if let r = hkRefs[name] { UnregisterEventHotKey(r); hkRefs[name] = nil }
    Hotkeys.actions[id] = action
    Hotkeys.ensureHandler()
    let key = hkKey(name, defaultKey), mods = hkMods(name)
    guard key != 0 || mods != 0 else { return }
    var ref: EventHotKeyRef?
    RegisterEventHotKey(key, mods, EventHotKeyID(signature: OSType(0x41544D43), id: id), GetApplicationEventTarget(), 0, &ref)
    if let ref { hkRefs[name] = ref }
  }
  func hkLabel(_ name: String, _ defKey: Int) -> String {
    hotKeyLabel(hkKey(name, defKey), hkMods(name))
  }
  func hotButton(_ name: String, id: UInt32, defKey: Int, action: @escaping () -> Void) -> KeyRecorderButton {
    let b = KeyRecorderButton(title: hkLabel(name, defKey), target: nil, action: nil)
    b.bezelStyle = .rounded
    b.controlSize = .regular
    b.font = .systemFont(ofSize: 12, weight: .medium)
    b.toolTip = "Click, then press the keys you want (plain Delete clears it)"
    b.onCapture = { [weak self] key, mods, _ in
      self?.setHK(name, key: key, mods: mods)
      self?.setupHotkey(name, id: id, defaultKey: defKey, action: action)
    }
    b.onClear = { [weak self] in
      self?.setHK(name, key: 0, mods: 0)
      self?.setupHotkey(name, id: id, defaultKey: defKey, action: action)
    }
    b.widthAnchor.constraint(greaterThanOrEqualToConstant: 82).isActive = true
    return b
  }
  func setupClickerHotkey() {
    if let r = clickerRef { UnregisterEventHotKey(r); clickerRef = nil }
    Hotkeys.actions[4] = { [weak self] in self?.toggleClicker() }
    Hotkeys.ensureHandler()
    let key = clickerHotKey, mods = clickerHotMods
    guard key != 0 || mods != 0 else { return }
    var ref: EventHotKeyRef?
    RegisterEventHotKey(key, mods, EventHotKeyID(signature: OSType(0x41544D43), id: 4), GetApplicationEventTarget(), 0, &ref)
    clickerRef = ref
  }

  @objc func clickerStepped(_ s: NSStepper) {
    let v = Int(s.doubleValue)
    clickerDelay.stringValue = "\(v)"
    clickerDelayMs = v
    updateClickerUI()
  }
  @objc func clickerSettingsChanged() {
    if let v = Int(clickerDelay.stringValue.trimmingCharacters(in: .whitespaces)) { clickerDelayMs = v }
    clickerRight = clickerType.indexOfSelectedItem == 1
    clickerLockPos = clickerLock.state == .on
    updateClickerUI()
  }
  @objc func toggleClicker() {
    if clicker.isRunning { clicker.stop(); return }
    if recorder.isRecording || player.isPlaying || countdown > 0 { return }
    if window != nil { clickerSettingsChanged() }
    if !AXIsProcessTrusted() { NSSound.beep(); return }
    clicker.start(lockPosition: clickerLockPos, right: clickerRight, delayMs: clickerDelayMs)
  }

  func updateClickerUI() {
    let running = clicker.isRunning
    if running {
      updateHUD("◉ Auto Clicking  ·  \(clicker.count)", color: ACCENT, fraction: 0)
    } else if !player.isPlaying && !recorder.isRecording && countdown == 0 {
      updateHUD(nil, color: ACCENT, fraction: 0)
    }
    guard clickerStartBtn != nil else { return }
    clickerStatus.attributedStringValue = NSAttributedString(string: running ? "● Clicking — \(clicker.count) clicks" : "Idle", attributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: running ? ACCENT : MUTED])
    clickerStartBtn.title = running ? "Stop" : "Start"
    let ms = clickerDelayMs
    clickerRate.stringValue = String(format: "%.1f/sec", 1000.0 / Double(ms))
    clickerType.isEnabled = !running
    clickerDelay.isEnabled = !running
    clickerLock.isEnabled = !running
    clickerHotBtn.isEnabled = !running
    window?.ignoresMouseEvents = running || player.isPlaying || countdown > 0
  }

  // ---- Text Typer page ----
  func buildTyperPage() -> NSStackView {
    let title = label("Text Typer", 15, .semibold, INK)
    typerStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), typerStatus])
    header.orientation = .horizontal; header.alignment = .lastBaseline
    let sub = label("Types the text below into whatever app is in front when you press Start. Esc stops.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 108))
    tv.isEditable = true
    tv.isRichText = false
    tv.isAutomaticQuoteSubstitutionEnabled = false
    tv.isAutomaticDashSubstitutionEnabled = false
    tv.isAutomaticSpellingCorrectionEnabled = false
    tv.font = .systemFont(ofSize: 12.5)
    tv.textColor = INK
    tv.insertionPointColor = INK
    tv.drawsBackground = true
    tv.backgroundColor = NSColor(white: 1, alpha: 0.09)
    tv.wantsLayer = true
    tv.layer?.cornerRadius = 8
    tv.layer?.borderWidth = 1
    tv.layer?.borderColor = HAIR.cgColor
    tv.layer?.masksToBounds = true
    tv.textContainerInset = NSSize(width: 4, height: 6)
    tv.autoresizingMask = [.width]
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.textContainer?.widthTracksTextView = true
    typerText = tv
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.layer?.backgroundColor = NSColor(white: 1, alpha: 0.04).cgColor
    scroll.layer?.cornerRadius = 8
    scroll.layer?.borderWidth = 0.75
    scroll.layer?.borderColor = HAIR.cgColor
    scroll.documentView = tv
    scroll.heightAnchor.constraint(equalToConstant: 108).isActive = true

    typerDelay = NSTextField(frame: .zero)
    typerDelay.stringValue = "\(typerDelayMs)"
    typerDelay.alignment = .right
    typerDelay.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    typerDelay.translatesAutoresizingMaskIntoConstraints = false
    typerDelay.widthAnchor.constraint(equalToConstant: 56).isActive = true
    typerDelay.target = self; typerDelay.action = #selector(typerSettingsChanged)
    let stepper = NSStepper(frame: .zero)
    stepper.minValue = 2; stepper.maxValue = 1000; stepper.increment = 5
    stepper.doubleValue = Double(typerDelayMs)
    stepper.target = self; stepper.action = #selector(typerStepped(_:))
    typerRate.font = .systemFont(ofSize: 11); typerRate.textColor = MUTED
    let delayRow = optionRow("Character delay", NSStackView(views: [typerDelay, label("ms", 12, .regular, MUTED), stepper, typerRate]))
    (delayRow.arrangedSubviews.last as? NSStackView)?.spacing = 6
    typerHot = hotButton("typer", id: 5, defKey: kVK_ANSI_T) { [weak self] in self?.toggleTyper() }
    let typerHotRow = optionRow("Shortcut", typerHot)

    typerStartBtn = NSButton(title: "Start", target: self, action: #selector(toggleTyper))
    typerStartBtn.bezelStyle = .rounded
    setLarge(typerStartBtn)
    typerStartBtn.keyEquivalent = "\r"
    typerStartBtn.font = .systemFont(ofSize: 14, weight: .semibold)
    typerStartBtn.translatesAutoresizingMaskIntoConstraints = false
    typerStartBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let inner = NSStackView(views: [header, sub, scroll, delayRow, typerHotRow, typerStartBtn])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 10
    for v in [header, sub, scroll, delayRow, typerHotRow, typerStartBtn!] as [NSView] {
      v.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
    }
    let topCard = card(inner, inset: 14)
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    let page = NSStackView(views: [topCard, spacer])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    topCard.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
    return page
  }

  @objc func typerStepped(_ s: NSStepper) {
    let v = Int(s.doubleValue)
    typerDelay.stringValue = "\(v)"
    typerDelayMs = v
    updateTyperUI()
  }
  @objc func typerSettingsChanged() {
    if let v = Int(typerDelay.stringValue.trimmingCharacters(in: .whitespaces)) { typerDelayMs = v }
    updateTyperUI()
  }
  @objc func toggleTyper() {
    if typer.isRunning { typer.stop(); return }
    if recorder.isRecording || player.isPlaying || countdown > 0 { return }
    typerSettingsChanged()
    let text = typerText.string
    guard !text.isEmpty else { NSSound.beep(); return }
    if !AXIsProcessTrusted() { NSSound.beep(); return }
    let delay = typerDelayMs
    NSApp.hide(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
      self?.typer.start(text, delayMs: delay)
    }
  }

  func updateTyperUI() {
    guard typerStartBtn != nil else { return }
    let running = typer.isRunning
    typerStatus.attributedStringValue = NSAttributedString(
      string: running ? "● Typing \(typer.typed)/\(typer.total)" : "Idle",
      attributes: [.font: mono(11.5, .semibold), .foregroundColor: running ? ACCENT : MUTED])
    typerStartBtn.title = running ? "Stop" : "Start"
    typerText?.isEditable = !running
    typerDelay.isEnabled = !running
    typerRate.stringValue = String(format: "%.0f chars/sec", 1000.0 / Double(max(1, typerDelayMs)))
    if running {
      updateHUD("⌨ Typing \(typer.typed)/\(typer.total)", color: ACCENT,
                fraction: typer.total > 0 ? CGFloat(typer.typed) / CGFloat(typer.total) : 0)
    } else if NSApp.isHidden {
      NSApp.unhide(nil)
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // ---- Auto Scroller page ----
  func buildScrollerPage() -> NSStackView {
    let title = label("Auto Scroller", 15, .semibold, INK)
    scrollerStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), scrollerStatus])
    header.orientation = .horizontal; header.alignment = .lastBaseline
    let sub = label("Scrolls the window under the pointer continuously while Start is on. Esc stops.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    scrollerDir = NSPopUpButton(frame: .zero, pullsDown: false)
    scrollerDir.addItems(withTitles: ["Scroll down", "Scroll up"])
    scrollerDir.selectItem(at: scrollerUp ? 1 : 0)
    scrollerDir.target = self; scrollerDir.action = #selector(scrollerSettingsChanged)
    let dirRow = optionRow("Direction", scrollerDir)

    scrollerInterval = NSTextField(frame: .zero)
    scrollerInterval.stringValue = "\(scrollerIntervalMs)"
    scrollerInterval.alignment = .right
    scrollerInterval.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    scrollerInterval.translatesAutoresizingMaskIntoConstraints = false
    scrollerInterval.widthAnchor.constraint(equalToConstant: 56).isActive = true
    scrollerInterval.target = self; scrollerInterval.action = #selector(scrollerSettingsChanged)
    let intStep = NSStepper(frame: .zero)
    intStep.minValue = 4; intStep.maxValue = 500; intStep.increment = 1
    intStep.doubleValue = Double(scrollerIntervalMs)
    intStep.target = self; intStep.action = #selector(scrollerStepped(_:))
    scrollerRate.font = .systemFont(ofSize: 11); scrollerRate.textColor = MUTED
    let rateRow = optionRow("Tick delay", NSStackView(views: [scrollerInterval, label("ms", 12, .regular, MUTED), intStep, scrollerRate]))
    (rateRow.arrangedSubviews.last as? NSStackView)?.spacing = 6

    scrollerAmount = NSTextField(frame: .zero)
    scrollerAmount.stringValue = "\(scrollerAmountPx)"
    scrollerAmount.alignment = .right
    scrollerAmount.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    scrollerAmount.translatesAutoresizingMaskIntoConstraints = false
    scrollerAmount.widthAnchor.constraint(equalToConstant: 56).isActive = true
    scrollerAmount.target = self; scrollerAmount.action = #selector(scrollerSettingsChanged)
    let amtStep = NSStepper(frame: .zero)
    amtStep.minValue = 1; amtStep.maxValue = 400; amtStep.increment = 5
    amtStep.doubleValue = Double(scrollerAmountPx)
    amtStep.target = self; amtStep.action = #selector(scrollerAmountStepped(_:))
    let amtRow = optionRow("Distance per tick", NSStackView(views: [scrollerAmount, label("px", 12, .regular, MUTED), amtStep]))
    (amtRow.arrangedSubviews.last as? NSStackView)?.spacing = 6
    scrollerHot = hotButton("scroller", id: 6, defKey: kVK_ANSI_G) { [weak self] in self?.toggleScroller() }
    let scrollerHotRow = optionRow("Shortcut", scrollerHot)

    scrollerStartBtn = NSButton(title: "Start", target: self, action: #selector(toggleScroller))
    scrollerStartBtn.bezelStyle = .rounded
    setLarge(scrollerStartBtn)
    scrollerStartBtn.keyEquivalent = "\r"
    scrollerStartBtn.font = .systemFont(ofSize: 14, weight: .semibold)
    scrollerStartBtn.translatesAutoresizingMaskIntoConstraints = false
    scrollerStartBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let optInner = NSStackView(views: [dirRow, rateRow, amtRow, scrollerHotRow])
    optInner.orientation = .vertical; optInner.alignment = .leading; optInner.spacing = 10
    for v in [dirRow, rateRow, amtRow, scrollerHotRow] as [NSView] { v.widthAnchor.constraint(equalTo: optInner.widthAnchor).isActive = true }
    let optCard = card(optInner, inset: 12)

    let topInner = NSStackView(views: [header, sub, scrollerStartBtn!])
    topInner.orientation = .vertical; topInner.alignment = .leading; topInner.spacing = 10
    for v in [header, sub, scrollerStartBtn!] as [NSView] { v.widthAnchor.constraint(equalTo: topInner.widthAnchor).isActive = true }
    let topCard = card(topInner, inset: 14)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    let page = NSStackView(views: [topCard, sectionRow("Options"), optCard, spacer])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    page.setCustomSpacing(10, after: topCard)
    page.setCustomSpacing(10, after: optCard)
    for v in [topCard, optCard] as [NSView] { v.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
    return page
  }

  @objc func scrollerStepped(_ s: NSStepper) {
    let v = Int(s.doubleValue)
    scrollerInterval.stringValue = "\(v)"
    scrollerIntervalMs = v
    updateScrollerUI()
  }
  @objc func scrollerAmountStepped(_ s: NSStepper) {
    let v = Int(s.doubleValue)
    scrollerAmount.stringValue = "\(v)"
    scrollerAmountPx = v
    updateScrollerUI()
  }
  @objc func scrollerSettingsChanged() {
    if let v = Int(scrollerInterval.stringValue.trimmingCharacters(in: .whitespaces)) { scrollerIntervalMs = v }
    if let v = Int(scrollerAmount.stringValue.trimmingCharacters(in: .whitespaces)) { scrollerAmountPx = v }
    scrollerUp = scrollerDir.indexOfSelectedItem == 1
    updateScrollerUI()
  }
  @objc func toggleScroller() {
    if scroller.isRunning { scroller.stop(); return }
    if recorder.isRecording || player.isPlaying || countdown > 0 { return }
    scrollerSettingsChanged()
    if !AXIsProcessTrusted() { NSSound.beep(); return }
    let up = scrollerUp, interval = scrollerIntervalMs, amount = Int32(scrollerAmountPx)
    NSApp.hide(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
      self?.scroller.start(up: up, intervalMs: interval, amount: amount)
    }
  }

  func updateScrollerUI() {
    guard scrollerStartBtn != nil else { return }
    let running = scroller.isRunning
    scrollerStatus.attributedStringValue = NSAttributedString(
      string: running ? "● Scrolling — \(scroller.ticks) ticks" : "Idle",
      attributes: [.font: mono(11.5, .semibold), .foregroundColor: running ? ACCENT : MUTED])
    scrollerStartBtn.title = running ? "Stop" : "Start"
    scrollerDir.isEnabled = !running
    scrollerInterval.isEnabled = !running
    scrollerAmount.isEnabled = !running
    let pxPerSec = Double(scrollerAmountPx) / Double(max(1, scrollerIntervalMs)) * 1000.0
    scrollerRate.stringValue = String(format: "%.0f px/sec", pxPerSec)
    if running {
      updateHUD("↕ Scrolling  ·  \(scroller.ticks)", color: ACCENT, fraction: 0)
    } else if NSApp.isHidden {
      NSApp.unhide(nil)
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // ---- Keep Awake page ----
  func buildAwakePage() -> NSStackView {
    let title = label("Keep Awake", 15, .semibold, INK)
    awakeStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), awakeStatus])
    header.orientation = .horizontal; header.alignment = .lastBaseline
    let sub = label("Keeps the display and your Mac awake — for downloads, renders and long reads.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    awakePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let titles = ["15 minutes", "30 minutes", "1 hour", "2 hours", "4 hours", "8 hours", "Until I stop it"]
    let mins = [15, 30, 60, 120, 240, 480, 0]
    awakePopup.addItems(withTitles: titles)
    awakePopup.selectItem(at: mins.firstIndex(of: awakeMinutes) ?? 1)
    awakePopup.target = self; awakePopup.action = #selector(awakeChanged)
    let durRow = optionRow("Keep awake for", awakePopup)
    awakeHot = hotButton("awake", id: 7, defKey: kVK_ANSI_W) { [weak self] in self?.toggleAwake() }
    let awakeHotRow = optionRow("Shortcut", awakeHot)

    awakeBtn = NSButton(title: "Start", target: self, action: #selector(toggleAwake))
    awakeBtn.bezelStyle = .rounded
    setLarge(awakeBtn)
    awakeBtn.keyEquivalent = "\r"
    awakeBtn.font = .systemFont(ofSize: 14, weight: .semibold)
    awakeBtn.translatesAutoresizingMaskIntoConstraints = false
    awakeBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let topInner = NSStackView(views: [header, sub, awakeBtn!])
    topInner.orientation = .vertical; topInner.alignment = .leading; topInner.spacing = 10
    for v in [header, sub, awakeBtn!] as [NSView] { v.widthAnchor.constraint(equalTo: topInner.widthAnchor).isActive = true }
    let topCard = card(topInner, inset: 14)

    let optInner = NSStackView(views: [durRow, awakeHotRow])
    optInner.orientation = .vertical; optInner.alignment = .leading; optInner.spacing = 10
    for v in [durRow, awakeHotRow] as [NSView] { v.widthAnchor.constraint(equalTo: optInner.widthAnchor).isActive = true }
    let optCard = card(optInner, inset: 12)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    let page = NSStackView(views: [topCard, sectionRow("Duration"), optCard, spacer])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    page.setCustomSpacing(10, after: topCard)
    page.setCustomSpacing(10, after: optCard)
    for v in [topCard, optCard] as [NSView] { v.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
    return page
  }

  @objc func awakeChanged() {
    let mins = [15, 30, 60, 120, 240, 480, 0]
    let i = awakePopup.indexOfSelectedItem
    if i >= 0 && i < mins.count { awakeMinutes = mins[i] }
  }
  @objc func toggleAwake() {
    if awake.isActive { awake.stop() } else { awake.start(minutes: awakeMinutes) }
  }
  func updateAwakeUI() {
    guard awakeBtn != nil else { return }
    if awake.isActive {
      var text = "On — until stopped"
      if let r = awake.remaining { text = "On — \(clock(r)) left" }
      awakeStatus.attributedStringValue = NSAttributedString(string: "● " + text, attributes: [
        .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
    } else {
      awakeStatus.attributedStringValue = NSAttributedString(string: "Off", attributes: [
        .font: mono(11.5, .semibold), .foregroundColor: MUTED])
    }
    awakeBtn.title = awake.isActive ? "Stop" : "Start"
    awakePopup.isEnabled = !awake.isActive
  }

  @objc func showTyper() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(3)
  }
  @objc func showScroller() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(4)
  }
  @objc func showAwake() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(5)
  }

  // ---- Color Picker page ----
  func buildColorPage() -> NSStackView {
    let title = label("Color Picker", 15, .semibold, INK)
    colorStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), colorStatus])
    header.orientation = .horizontal; header.alignment = .lastBaseline
    let sub = label("Hides Atomic, waits 3 seconds, samples the pixel under the pointer and copies its hex code to the clipboard.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    colorSwatch = NSView()
    colorSwatch.wantsLayer = true
    colorSwatch.layer?.cornerRadius = 10
    colorSwatch.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
    colorSwatch.layer?.borderWidth = 1
    colorSwatch.layer?.borderColor = HAIR.cgColor
    colorSwatch.translatesAutoresizingMaskIntoConstraints = false
    colorSwatch.widthAnchor.constraint(equalToConstant: 54).isActive = true
    colorSwatch.heightAnchor.constraint(equalToConstant: 54).isActive = true
    colorHex.font = .monospacedSystemFont(ofSize: 18, weight: .semibold)
    colorHex.textColor = INK
    let swatchRow = NSStackView(views: [colorSwatch, colorHex, NSView()])
    swatchRow.orientation = .horizontal; swatchRow.alignment = .centerY; swatchRow.spacing = 12

    colorBtn = NSButton(title: "Pick Color", target: self, action: #selector(pickColor))
    colorBtn.bezelStyle = .rounded
    setLarge(colorBtn)
    colorBtn.keyEquivalent = "\r"
    colorBtn.font = .systemFont(ofSize: 14, weight: .semibold)
    colorBtn.translatesAutoresizingMaskIntoConstraints = false
    colorBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
    colorHot = hotButton("color", id: 9, defKey: kVK_ANSI_V) { [weak self] in self?.pickColor() }
    let hotRow = optionRow("Shortcut", colorHot)

    let inner = NSStackView(views: [swatchRow, hotRow])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 10
    for v in [swatchRow, hotRow] as [NSView] { v.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true }
    let cardView = card(inner, inset: 14)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    let page = NSStackView(views: [header, sub, cardView, colorBtn!, spacer])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 10
    for v in [header, sub, cardView, colorBtn!] as [NSView] { v.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
    return page
  }

  /// Sample the pixel under a global CG point (top-left origin), across displays
  /// and at the display's backing scale (Retina), not in 1x point coordinates.
  func colorAt(_ p: CGPoint) -> NSColor {
    var disp = CGMainDisplayID(), count: UInt32 = 0
    CGGetDisplaysWithPoint(p, 1, &disp, &count)
    if count == 0 { disp = CGMainDisplayID() }
    let bounds = CGDisplayBounds(disp)
    guard let img = CGDisplayCreateImage(disp) else { return .black }
    let scale = bounds.width > 0 ? CGFloat(img.width) / bounds.width : 1
    let px = max(0, min(CGFloat(img.width) - 1, (p.x - bounds.minX) * scale))
    let py = max(0, min(CGFloat(img.height) - 1, (p.y - bounds.minY) * scale))
    guard let crop = img.cropping(to: CGRect(x: floor(px), y: floor(py), width: 1, height: 1)) else { return .black }
    let rep = NSBitmapImageRep(cgImage: crop)
    return rep.colorAt(x: 0, y: 0) ?? .black
  }
  @objc func pickColor() {
    if recorder.isRecording || player.isPlaying || countdown > 0 { return }
    colorStatus.attributedStringValue = NSAttributedString(string: "Picking in 3…", attributes: [
      .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
    if NSApp.isActive { NSApp.hide(nil) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
      guard let self else { return }
      let pt = CGEvent(source: nil)?.location ?? .zero
      let c = self.colorAt(pt).usingColorSpace(.sRGB) ?? .black
      let r = Int(round(c.redComponent * 255)), g = Int(round(c.greenComponent * 255)), b = Int(round(c.blueComponent * 255))
      let hex = String(format: "#%02X%02X%02X", r, g, b)
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(hex, forType: .string)
      self.colorHex.stringValue = hex
      self.colorSwatch.layer?.backgroundColor = c.cgColor
      self.colorStatus.attributedStringValue = NSAttributedString(string: "● Copied \(hex)", attributes: [
        .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
      if NSApp.isHidden { NSApp.unhide(nil) }
      self.window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // ---- AI Assistant page ----
  func buildAIPage() -> NSStackView {
    let title = label("AI Assistant", 15, .semibold, INK)
    aiStatus.alignment = .right
    let header = NSStackView(views: [title, NSView(), aiStatus])
    header.orientation = .horizontal; header.alignment = .lastBaseline
    let sub = label("Ask anything or turn clipboard text into answers. Works with OpenAI-compatible APIs; settings stay on this Mac.", 12, .regular, MUTED)
    sub.maximumNumberOfLines = 2; sub.lineBreakMode = .byWordWrapping

    let prompt = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 96))
    prompt.isEditable = true; prompt.isRichText = false
    prompt.isAutomaticQuoteSubstitutionEnabled = false; prompt.isAutomaticDashSubstitutionEnabled = false
    prompt.isAutomaticSpellingCorrectionEnabled = false
    prompt.font = .systemFont(ofSize: 12.5); prompt.textColor = INK; prompt.insertionPointColor = INK
    prompt.drawsBackground = true; prompt.backgroundColor = NSColor(white: 1, alpha: 0.09)
    prompt.wantsLayer = true; prompt.layer?.cornerRadius = 8; prompt.layer?.borderWidth = 1
    prompt.layer?.borderColor = HAIR.cgColor; prompt.layer?.masksToBounds = true
    prompt.textContainerInset = NSSize(width: 4, height: 6)
    prompt.autoresizingMask = [.width]; prompt.isVerticallyResizable = true; prompt.isHorizontallyResizable = false
    prompt.textContainer?.widthTracksTextView = true
    aiPrompt = prompt
    let promptScroll = NSScrollView()
    promptScroll.translatesAutoresizingMaskIntoConstraints = false
    promptScroll.hasVerticalScroller = true; promptScroll.drawsBackground = false; promptScroll.borderType = .noBorder
    promptScroll.documentView = prompt
    promptScroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

    let q1 = smallButton("Summarize", "doc.text", #selector(aiQuick(_:))); q1.tag = 0
    let q2 = smallButton("Fix writing", "checkmark.seal", #selector(aiQuick(_:))); q2.tag = 1
    let q3 = smallButton("Explain code", "chevron.left.forwardslash.chevron.right", #selector(aiQuick(_:))); q3.tag = 2
    let quickRow = NSStackView(views: [q1, q2, q3])
    quickRow.orientation = .horizontal; quickRow.spacing = 6; quickRow.distribution = .fillEqually

    let result = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 150))
    result.isEditable = false; result.isRichText = false
    result.font = .systemFont(ofSize: 12.5); result.textColor = INK
    result.drawsBackground = true; result.backgroundColor = NSColor(white: 1, alpha: 0.07)
    result.wantsLayer = true; result.layer?.cornerRadius = 8; result.layer?.borderWidth = 1
    result.layer?.borderColor = HAIR.cgColor; result.layer?.masksToBounds = true
    result.textContainerInset = NSSize(width: 4, height: 6)
    result.autoresizingMask = [.width]; result.isVerticallyResizable = true; result.isHorizontallyResizable = false
    result.textContainer?.widthTracksTextView = true
    aiResult = result
    let resultScroll = NSScrollView()
    resultScroll.translatesAutoresizingMaskIntoConstraints = false
    resultScroll.hasVerticalScroller = true; resultScroll.drawsBackground = false; resultScroll.borderType = .noBorder
    resultScroll.documentView = result
    resultScroll.heightAnchor.constraint(equalToConstant: 150).isActive = true

    let send = NSButton(title: "Send", target: self, action: #selector(aiSend))
    send.bezelStyle = .rounded; setLarge(send); send.keyEquivalent = "\r"
    send.font = .systemFont(ofSize: 14, weight: .semibold)
    send.translatesAutoresizingMaskIntoConstraints = false
    send.heightAnchor.constraint(equalToConstant: 34).isActive = true
    aiSendBtn = send
    let copy = btnSmall("Copy Answer", "doc.on.doc", #selector(aiCopy))
    let btnRow = NSStackView(views: [send, copy])
    btnRow.orientation = .horizontal; btnRow.spacing = 8; btnRow.distribution = .fillEqually
    btnRow.heightAnchor.constraint(equalToConstant: 34).isActive = true

    aiKeyField = NSSecureTextField(frame: .zero)
    aiKeyField.placeholderString = "sk-… (saved locally)"
    aiKeyField.font = .systemFont(ofSize: 12)
    aiKeyField.stringValue = defaults.string(forKey: "aiKey") ?? ""
    aiModelField = NSTextField(frame: .zero)
    aiModelField.font = .systemFont(ofSize: 12)
    aiModelField.stringValue = defaults.string(forKey: "aiModel") ?? "gpt-4o-mini"
    aiEndpointField = NSTextField(frame: .zero)
    aiEndpointField.font = .systemFont(ofSize: 12)
    aiEndpointField.stringValue = defaults.string(forKey: "aiEndpoint") ?? "https://api.openai.com/v1/chat/completions"
    func aiFieldRow(_ title: String, _ field: NSTextField) -> NSStackView {
      let r = NSStackView(views: [label(title, 12.5, .medium, INK), NSView(), field])
      r.orientation = .horizontal; r.alignment = .centerY; r.spacing = 8
      return r
    }
    aiKeyField.translatesAutoresizingMaskIntoConstraints = false
    aiKeyField.heightAnchor.constraint(equalToConstant: 24).isActive = true
    aiModelField.translatesAutoresizingMaskIntoConstraints = false
    aiModelField.heightAnchor.constraint(equalToConstant: 24).isActive = true
    aiEndpointField.translatesAutoresizingMaskIntoConstraints = false
    aiEndpointField.heightAnchor.constraint(equalToConstant: 24).isActive = true
    aiKeyField.widthAnchor.constraint(equalToConstant: 220).isActive = true
    aiModelField.widthAnchor.constraint(equalToConstant: 220).isActive = true
    aiEndpointField.widthAnchor.constraint(equalToConstant: 220).isActive = true
    let keyRow = aiFieldRow("API key", aiKeyField)
    let modelRow = aiFieldRow("Model", aiModelField)
    let endRow = aiFieldRow("Endpoint", aiEndpointField)
    let settingsInner = NSStackView(views: [keyRow, modelRow, endRow])
    settingsInner.orientation = .vertical; settingsInner.alignment = .leading; settingsInner.spacing = 8
    for v in [keyRow, modelRow, endRow] as [NSView] { v.widthAnchor.constraint(equalTo: settingsInner.widthAnchor).isActive = true }
    let settingsCard = card(settingsInner, inset: 12)

    let inner = NSStackView(views: [header, sub, promptScroll, quickRow, btnRow, resultScroll, settingsCard])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 10
    for v in [header, sub, promptScroll, quickRow, btnRow, resultScroll, settingsCard] as [NSView] {
      v.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
    }
    let page = NSStackView(views: [inner])
    page.orientation = .vertical; page.alignment = .leading; page.spacing = 8
    inner.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
    return page
  }
  func btnSmall(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded; setLarge(b)
    b.image = sfImage(symbol, 11, .medium); b.imagePosition = .imageLeading
    b.font = .systemFont(ofSize: 12.5)
    return b
  }
  @objc func aiQuick(_ sender: NSButton) {
    let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !clip.isEmpty else {
      aiStatus.attributedStringValue = NSAttributedString(string: "Clipboard has no text", attributes: [
        .font: mono(11.5, .semibold), .foregroundColor: NSColor.systemOrange])
      return
    }
    let prefixes = ["Summarize this clearly:\n\n", "Fix the grammar and spelling, keep the meaning:\n\n", "Explain this code simply:\n\n"]
    let prefix = prefixes[max(0, min(prefixes.count - 1, sender.tag))]
    aiPrompt?.string = prefix + clip
    aiStatus.attributedStringValue = NSAttributedString(string: "Filled — press Send", attributes: [
      .font: mono(11.5, .semibold), .foregroundColor: MUTED])
  }
  @objc func aiCopy() {
    let t = aiResult?.string ?? ""
    guard !t.isEmpty else { NSSound.beep(); return }
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
    aiStatus.attributedStringValue = NSAttributedString(string: "● Copied", attributes: [
      .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
  }
  @objc func aiSend() {
    guard aiTask == nil, let promptView = aiPrompt, let resultView = aiResult else { return }
    let prompt = promptView.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !prompt.isEmpty else { NSSound.beep(); return }
    let key = aiKeyField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let model = (aiModelField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty ? "gpt-4o-mini" : aiModelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let endpoint = (aiEndpointField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty ? "https://api.openai.com/v1/chat/completions" : aiEndpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: endpoint), url.scheme != nil else {
      aiStatus.attributedStringValue = NSAttributedString(string: "Invalid endpoint", attributes: [
        .font: mono(11.5, .semibold), .foregroundColor: DANGER]); return
    }
    defaults.set(key, forKey: "aiKey"); defaults.set(model, forKey: "aiModel"); defaults.set(endpoint, forKey: "aiEndpoint")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.timeoutInterval = 90
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    let body: [String: Any] = ["model": model, "messages": [["role": "user", "content": prompt]]]
    guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
    req.httpBody = data
    aiSendBtn?.isEnabled = false
    aiStatus.attributedStringValue = NSAttributedString(string: "Thinking…", attributes: [
      .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
    aiTask = URLSession.shared.dataTask(with: req) { [weak self] d, resp, err in
      DispatchQueue.main.async {
        guard let self else { return }
        self.aiTask = nil; self.aiSendBtn?.isEnabled = true
        if let err {
          self.aiStatus.attributedStringValue = NSAttributedString(string: "Error: \(err.localizedDescription)", attributes: [
            .font: mono(11.5, .semibold), .foregroundColor: DANGER]); return
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard let d, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
          self.aiStatus.attributedStringValue = NSAttributedString(string: "Bad response", attributes: [
            .font: mono(11.5, .semibold), .foregroundColor: DANGER]); return
        }
        if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
          self.aiStatus.attributedStringValue = NSAttributedString(string: "Error: \(msg)", attributes: [
            .font: mono(11.5, .semibold), .foregroundColor: DANGER]); return
        }
        guard code >= 200 && code < 300,
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else {
          self.aiStatus.attributedStringValue = NSAttributedString(string: "Unexpected reply (HTTP \(code))", attributes: [
            .font: mono(11.5, .semibold), .foregroundColor: DANGER]); return
        }
        self.aiResult?.string = content
        self.aiStatus.attributedStringValue = NSAttributedString(string: "● Answer ready", attributes: [
          .font: mono(11.5, .semibold), .foregroundColor: ACCENT])
      }
    }
    aiTask?.resume()
  }

  @objc func showColor() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(6)
  }

  // ---- navigation ----
  @objc func showHome() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(0)
  }
  @objc func openDashboard() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(1)
  }
  @objc func showClicker() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    showTab(2)
  }
  @objc func showAppsMenu(_ sender: NSButton) {
    let m = NSMenu()
    for (title, sym, sel) in [("Macro", "record.circle", #selector(openDashboard)),
                              ("Auto Clicker", "cursorarrow.click.2", #selector(showClicker))] {
      let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
      item.target = self
      item.image = sfImage(sym, 14, .regular)
      m.addItem(item)
    }
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
  }

  @objc func openGithub() {
    if let u = URL(string: "https://github.com/SirYehuda/Atomic") { NSWorkspace.shared.open(u) }
  }
  @objc func openDownload() {
    if let u = URL(string: "https://github.com/SirYehuda/Atomic/releases") { NSWorkspace.shared.open(u) }
  }

  @objc func showAbout() {
    if let w = aboutWindow { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 388),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
    w.title = "About Atomic"
    w.appearance = NSAppearance(named: .darkAqua)
    w.backgroundColor = BG
    w.isReleasedWhenClosed = false
    aboutWindow = w
    let root = DropView(frame: .zero)

    let badgeWrap = NSView()
    badgeWrap.wantsLayer = true
    badgeWrap.layer?.cornerRadius = 16
    badgeWrap.layer?.masksToBounds = true
    badgeWrap.translatesAutoresizingMaskIntoConstraints = false
    badgeWrap.widthAnchor.constraint(equalToConstant: 64).isActive = true
    badgeWrap.heightAnchor.constraint(equalToConstant: 64).isActive = true
    let badgeImg = NSImageView()
    badgeImg.image = NSApp.applicationIconImage
    badgeImg.imageScaling = .scaleAxesIndependently
    badgeImg.translatesAutoresizingMaskIntoConstraints = false
    badgeWrap.addSubview(badgeImg)
    NSLayoutConstraint.activate([
      badgeImg.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor),
      badgeImg.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor),
      badgeImg.topAnchor.constraint(equalTo: badgeWrap.topAnchor),
      badgeImg.bottomAnchor.constraint(equalTo: badgeWrap.bottomAnchor)])

    let name = wordmark(20); name.alignment = .center
    let shortVer = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
    let ver = label("Version \(shortVer)  ·  Work in progress  ·  macOS", 11.5, .regular, MUTED); ver.alignment = .center
    let desc = label("Record your mouse and keyboard once, then replay at any speed, as many times as you like. Esc, moving the mouse, or clicking stops playback. Save macros as .atomic files. No account, no network.", 12.5, .regular, MUTED)
    desc.maximumNumberOfLines = 6; desc.lineBreakMode = .byWordWrapping; desc.alignment = .center

    let bGithub = pillButton("GitHub", "link", action: #selector(openGithub))
    let bDownload = pillButton("Download more", "arrow.down.circle", action: #selector(openDownload))
    let bPerm = pillButton("Accessibility", "lock.shield", action: #selector(openAccessibilitySettings))
    let row = NSStackView(views: [bGithub, bDownload, bPerm])
    row.orientation = .horizontal; row.spacing = 8; row.distribution = .fillEqually
    row.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let checkBtn = pillButton("Check for Updates", "arrow.triangle.2.circlepath", action: #selector(checkUpdates))
    updateStatus.font = .systemFont(ofSize: 11, weight: .medium)
    updateStatus.textColor = MUTED
    updateStatus.alignment = .center

    let col = NSStackView(views: [badgeWrap, name, ver, desc, row, checkBtn, updateStatus])
    col.orientation = .vertical; col.alignment = .centerX; col.spacing = 8
    col.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(col)
    NSLayoutConstraint.activate([
      col.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
      col.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      col.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
      desc.widthAnchor.constraint(equalTo: col.widthAnchor),
      row.widthAnchor.constraint(equalTo: col.widthAnchor),
      checkBtn.widthAnchor.constraint(equalTo: col.widthAnchor),
      updateStatus.widthAnchor.constraint(equalTo: col.widthAnchor)])
    w.contentView = root
    w.center()
    w.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  @objc func checkUpdates() {
    updateStatus.stringValue = "Checking…"
    updateStatus.textColor = MUTED
    guard let url = URL(string: "https://api.github.com/repos/SirYehuda/Atomic/releases/latest") else { return }
    var req = URLRequest(url: url)
    req.setValue("Atomic", forHTTPHeaderField: "User-Agent")
    req.timeoutInterval = 10
    URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
      DispatchQueue.main.async {
        guard let self else { return }
        guard let d = data,
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let html = obj["html_url"] as? String else {
          self.updateStatus.stringValue = "Couldn't reach GitHub — try again later"
          self.updateStatus.textColor = DANGER
          return
        }
        let remote = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let current = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        if remote.compare(current, options: .numeric) == .orderedDescending {
          self.updateStatus.stringValue = "New version \(tag) available — opening download page…"
          self.updateStatus.textColor = ACCENT
          if let u = URL(string: html) { NSWorkspace.shared.open(u) }
        } else {
          self.updateStatus.stringValue = "You're up to date (v\(current))"
          self.updateStatus.textColor = MUTED
        }
      }
    }.resume()
  }

  @objc func openAccessibilitySettings() {
    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(u)
    }
  }

  // ---- menu-bar icon ----
  func buildStatusItem() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.button?.target = self
    statusItem.button?.action = #selector(statusClicked)
    statusItem.button?.imagePosition = .imageLeading
    statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
  }

  @objc func statusClicked() {
    if recorder.isRecording { toggleRecord(); return }
    if player.isPlaying || countdown > 0 { togglePlay(); return }
    let m = NSMenu()
    m.addItem(withTitle: "Home", action: #selector(showHome), keyEquivalent: "").target = self
    m.addItem(withTitle: "Macro", action: #selector(openDashboard), keyEquivalent: "").target = self
    m.addItem(withTitle: "Auto Clicker", action: #selector(showClicker), keyEquivalent: "").target = self
    m.addItem(withTitle: "Text Typer", action: #selector(showTyper), keyEquivalent: "").target = self
    m.addItem(withTitle: "Auto Scroller", action: #selector(showScroller), keyEquivalent: "").target = self
    m.addItem(withTitle: "Keep Awake", action: #selector(showAwake), keyEquivalent: "").target = self
    m.addItem(withTitle: "Color Picker", action: #selector(showColor), keyEquivalent: "").target = self
    m.addItem(.separator())
    m.addItem(withTitle: "Record  ⌃⌥⇧R", action: #selector(toggleRecord), keyEquivalent: "").target = self
    let p = m.addItem(withTitle: "Play  ⌃⌥⇧P", action: macro.steps.isEmpty ? nil : #selector(togglePlay), keyEquivalent: "")
    p.target = self
    m.addItem(withTitle: "Open…", action: #selector(openDoc), keyEquivalent: "").target = self
    m.addItem(withTitle: "Save…", action: macro.steps.isEmpty ? nil : #selector(saveDoc), keyEquivalent: "").target = self
    m.addItem(.separator())
    m.addItem(withTitle: "About Atomic", action: #selector(showAbout), keyEquivalent: "").target = self
    m.addItem(withTitle: "Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "").target = self
    m.addItem(.separator())
    m.addItem(withTitle: "Quit Atomic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    if let b = statusItem.button { m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 5), in: b) }
  }

  // ---- Command Bar ----
  func commandItemsAll() -> [(String, Int)] {
    var out: [(String, Int)] = [("Home", 0)]
    for (i, f) in kit.favorites.enumerated() { out.append((f.name, i + 1)) }
    for (i, t) in kit.tools.enumerated() { out.append((t.name, i + 8)) }
    return out
  }
  @objc func toggleCommandBar() {
    if let w = commandWindow, w.isVisible { w.orderOut(nil); return }
    let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 440),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    p.title = "Command Bar"
    p.appearance = NSAppearance(named: .darkAqua)
    p.backgroundColor = BG
    p.level = .floating
    p.isReleasedWhenClosed = false
    p.center()
    let root = NSView()
    root.wantsLayer = true
    root.layer?.backgroundColor = BG.cgColor
    let search = NSSearchField()
    search.placeholderString = "Search 75 tools…"
    search.font = .systemFont(ofSize: 14)
    if #available(macOS 11.0, *) { search.controlSize = .large } else { search.controlSize = .regular }
    search.sendsSearchStringImmediately = true
    search.target = self; search.action = #selector(commandSearchChanged)
    search.translatesAutoresizingMaskIntoConstraints = false
    let list = FlippedStack()
    list.orientation = .vertical; list.alignment = .width; list.spacing = 4
    list.translatesAutoresizingMaskIntoConstraints = false
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = list
    list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    root.addSubview(search); root.addSubview(scroll)
    NSLayoutConstraint.activate([
      search.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
      search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
      scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)])
    p.contentView = root
    commandWindow = p; commandSearch = search; commandList = list
    commandEntries = commandItemsAll()
    reloadCommand()
    p.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    p.makeFirstResponder(search)
  }
  @objc func commandSearchChanged() {
    reloadCommand()
  }
  func reloadCommand() {
    guard let list = commandList else { return }
    for v in list.arrangedSubviews { list.removeArrangedSubview(v); v.removeFromSuperview() }
    let q = (commandSearch?.stringValue ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    let matches = commandEntries.filter { q.isEmpty || $0.0.lowercased().contains(q) }
    for (name, tab) in matches.prefix(40) {
      let b = NSButton(title: name, target: self, action: #selector(commandPick(_:)))
      b.bezelStyle = .rounded
      b.alignment = .left
      b.font = .systemFont(ofSize: 13)
      b.tag = tab
      b.heightAnchor.constraint(equalToConstant: 30).isActive = true
      list.addArrangedSubview(b)
    }
    if matches.isEmpty {
      let l = label("No matching tools", 12, .regular, MUTED)
      l.alignment = .center
      list.addArrangedSubview(l)
    }
  }
  @objc func commandPick(_ sender: NSButton) {
    commandWindow?.orderOut(nil)
    showTab(sender.tag)
    NSApp.activate(ignoringOtherApps: true)
  }

  func buildMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem(); main.addItem(appItem)
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "About Atomic", action: #selector(showAbout), keyEquivalent: "")
    appMenu.addItem(withTitle: "Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Quit Atomic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    let fileItem = NSMenuItem(); main.addItem(fileItem)
    let file = NSMenu(title: "File")
    file.addItem(withTitle: "Home", action: #selector(showHome), keyEquivalent: "0")
    file.addItem(withTitle: "Macro", action: #selector(openDashboard), keyEquivalent: "1")
    file.addItem(.separator())
    file.addItem(withTitle: "Command Bar…", action: #selector(toggleCommandBar), keyEquivalent: "k")
    file.addItem(withTitle: "Open…", action: #selector(openDoc), keyEquivalent: "o")
    file.addItem(withTitle: "Save…", action: #selector(saveDoc), keyEquivalent: "s")
    file.addItem(.separator())
    file.addItem(withTitle: "Show Folder", action: #selector(openFolder), keyEquivalent: "")
    fileItem.submenu = file
    NSApp.mainMenu = main
  }

  // ---- per-macro hotkeys: ⌃⌥⇧1 … ⌃⌥⇧9 for the first nine saved macros ----
  let macroDigitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

  func refreshMacroHotkeys(_ macros: [SavedMacro]) {
    for r in macroRefs { if let r { UnregisterEventHotKey(r) } }
    macroRefs = []
    for (i, m) in macros.prefix(9).enumerated() {
      let url = m.url
      let ref = Hotkeys.direct(macroDigitKeys[i], id: UInt32(10 + i)) { [weak self] in self?.playMacro(url) }
      macroRefs.append(ref)
    }
  }

  func playMacro(_ url: URL) {
    if recorder.isRecording || player.isPlaying || countdown > 0 { return }
    guard let m = try? MacroFile.read(url), !m.steps.isEmpty else { NSSound.beep(); return }
    macro = m; fileName = url.deletingPathExtension().lastPathComponent
    try? MacroFile.write(macro, to: LAST)
    window.makeKeyAndOrderFront(nil)
    refresh()
    togglePlay()
  }

  // ---- library list ----
  func refreshList() {
    for v in list.arrangedSubviews { list.removeArrangedSubview(v); v.removeFromSuperview() }
    let all = libraryMacros()
    let q = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
    let macros = q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) }
    listCount.stringValue = all.isEmpty ? "" : (q.isEmpty ? "\(all.count) saved" : "\(macros.count) of \(all.count)")
    refreshMacroHotkeys(all)
    for m in macros {
      let idx = all.firstIndex(where: { $0.url == m.url }) ?? 99
      let hot = idx < 9 ? "⌃⌥⇧\(idx + 1)  ·  " : ""
      list.addArrangedSubview(row(m.name, "\(hot)\(m.steps) steps  ·  \(clock(m.length))  ·  1×", m.url))
    }
    if macros.isEmpty {
      let emptyText = all.isEmpty
        ? "No saved macros yet. Record something, then Save it — your macros show up here."
        : "No macros match “\(searchField.stringValue)”."
      let empty = NSTextField(labelWithString: emptyText)
      empty.font = mono(10.5, .regular); empty.textColor = MUTED; empty.alignment = .center
      empty.maximumNumberOfLines = 2; empty.lineBreakMode = .byWordWrapping; empty.alignment = .center
      let holder = NSView()
      empty.translatesAutoresizingMaskIntoConstraints = false
      holder.addSubview(empty)
      NSLayoutConstraint.activate([
        empty.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
        empty.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        empty.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
        holder.heightAnchor.constraint(equalToConstant: 90)])
      list.addArrangedSubview(holder)
    }
    list.setHuggingPriority(.defaultHigh, for: .vertical)
    refreshHome()
  }

  func row(_ name: String, _ detail: String, _ url: URL) -> NSView {
    let box = NSView()
    let n = label(name, 13, .semibold, INK)
    let d = NSTextField(labelWithString: detail)
    d.font = mono(10.5, .regular); d.textColor = MUTED; d.lineBreakMode = .byTruncatingTail
    let text = NSStackView(views: [n, d])
    text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
    let play = iconButton("play.fill", "Play \(name)", #selector(rowPlay(_:)), tint: ACCENT, path: url.path)
    let open = iconButton("folder", "Open \(name)", #selector(rowOpen(_:)), tint: INK, path: url.path)
    let del = iconButton("trash", "Delete \(name)", #selector(rowDelete(_:)), tint: MUTED, path: url.path)
    let r = NSStackView(views: [text, NSView(), play, open, del])
    r.orientation = .horizontal; r.alignment = .centerY; r.spacing = 2
    r.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 0)
    r.translatesAutoresizingMaskIntoConstraints = false
    let hair = NSView()
    hair.wantsLayer = true; hair.layer?.backgroundColor = HAIR.cgColor
    hair.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(r); box.addSubview(hair)
    NSLayoutConstraint.activate([
      r.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      r.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      r.topAnchor.constraint(equalTo: box.topAnchor),
      r.bottomAnchor.constraint(equalTo: hair.topAnchor, constant: -2),
      hair.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      hair.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      hair.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      hair.heightAnchor.constraint(equalToConstant: 1),
      box.heightAnchor.constraint(equalToConstant: 50)])
    let menu = NSMenu()
    for (t, sel) in [("Play", #selector(ctxPlay(_:))), ("Open", #selector(ctxOpen(_:))),
                     ("Rename…", #selector(ctxRename(_:))), ("Duplicate", #selector(ctxDuplicate(_:))),
                     ("Reveal in Finder", #selector(ctxReveal(_:))), ("Delete", #selector(ctxDelete(_:)))] {
      let item = NSMenuItem(title: t, action: sel, keyEquivalent: "")
      item.target = self; item.representedObject = url.path
      menu.addItem(item)
    }
    box.menu = menu
    return box
  }

  @objc func ctxPlay(_ i: NSMenuItem) {
    guard let path = i.representedObject as? String, load(URL(fileURLWithPath: path)) else { return }
    togglePlay()
  }
  @objc func ctxOpen(_ i: NSMenuItem) {
    if let path = i.representedObject as? String { _ = load(URL(fileURLWithPath: path)) }
    refresh(); refreshList()
  }
  @objc func ctxReveal(_ i: NSMenuItem) {
    if let path = i.representedObject as? String {
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
  }
  @objc func ctxDelete(_ i: NSMenuItem) {
    if let path = i.representedObject as? String {
      try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }
    refreshList(); refresh()
  }
  @objc func ctxDuplicate(_ i: NSMenuItem) {
    guard let path = i.representedObject as? String else { return }
    let src = URL(fileURLWithPath: path)
    let dir = src.deletingLastPathComponent(), stem = src.deletingPathExtension().lastPathComponent
    var dest = dir.appendingPathComponent(stem + " copy.atomic"); var n = 2
    while FileManager.default.fileExists(atPath: dest.path) {
      dest = dir.appendingPathComponent(stem + " copy \(n).atomic"); n += 1
    }
    try? FileManager.default.copyItem(at: src, to: dest)
    refreshList()
  }
  @objc func ctxRename(_ i: NSMenuItem) {
    guard let path = i.representedObject as? String else { return }
    let src = URL(fileURLWithPath: path)
    let old = src.deletingPathExtension().lastPathComponent
    let a = NSAlert()
    a.messageText = "Rename macro"
    a.informativeText = "New name for “\(old)”."
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    field.stringValue = old
    a.accessoryView = field
    a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = field
    activateSelf()
    guard a.runModal() == .alertFirstButtonReturn else { return }
    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != old, !name.contains("/") else { return }
    let dest = src.deletingLastPathComponent().appendingPathComponent(name + ".atomic")
    guard !FileManager.default.fileExists(atPath: dest.path) else { NSSound.beep(); return }
    try? FileManager.default.moveItem(at: src, to: dest)
    if fileName == old { fileName = name }
    refreshList(); refresh()
  }

  @objc func rowPlay(_ sender: NSButton) {
    guard let path = sender.identifier?.rawValue, !path.isEmpty, load(URL(fileURLWithPath: path)) else { NSSound.beep(); return }
    togglePlay()
  }
  @objc func rowOpen(_ sender: NSButton) {
    if let path = sender.identifier?.rawValue, !path.isEmpty { _ = load(URL(fileURLWithPath: path)) }
    refresh(); refreshList()
  }
  @objc func rowDelete(_ sender: NSButton) {
    guard let path = sender.identifier?.rawValue, !path.isEmpty else { return }
    try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    refreshList(); refresh()
  }
  @objc func openFolder() {
    try? FileManager.default.createDirectory(at: LIBRARY, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([LIBRARY])
  }

  // ---- settings actions ----
  @objc func speedChanged() {
    let i = speedPopup.indexOfSelectedItem
    if i >= 0 && i < speedPresets.count { speed = speedPresets[i].1; refresh() }
    else { customSpeed() }
  }
  @objc func repeatChanged() {
    let i = repeatPopup.indexOfSelectedItem
    if i >= 0 && i < repeatPresets.count { repeats = repeatPresets[i].1; refresh() }
  }
  @objc func toggleTrim() { trim.toggle(); refresh() }
  @objc func toggleAutoSave() { autoSave.toggle(); refresh() }
  @objc func toggleSoundCues() { soundCues.toggle(); refresh() }
  @objc func searchChanged() { refreshList() }
  @objc func toggleStopOnMouse() { stopOnMouse.toggle(); refresh() }
  @objc func toggleCountdown() { useCountdown.toggle(); refresh() }

  func fmt(_ v: Double) -> String { v == 0.5 ? "½×" : String(format: "%g×", v) }

  func customSpeed() {
    let a = NSAlert()
    a.messageText = "Playback speed"
    a.informativeText = "Any number from 0.01 to 1000. 1 plays as recorded, 1.34 is 34% faster, 0.75 is slower."
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
    field.stringValue = String(format: "%g", speed)
    a.accessoryView = field
    a.addButton(withTitle: "Set"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = field
    NSApp.activate(ignoringOtherApps: true)
    let ok = a.runModal() == .alertFirstButtonReturn
    if ok {
      let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: "×", with: "").replacingOccurrences(of: "x", with: "")
        .replacingOccurrences(of: ",", with: ".")
      if let v = Double(text), v >= 0.01, v <= 1000 { speed = v } else { NSSound.beep() }
    }
    refresh()
  }

  // ---- refreshing the UI ----
  func syncPopups() {
    guard speedPopup.superview != nil else { return }
    if speedPopup.numberOfItems != speedPresets.count + 1 {
      speedPopup.removeAllItems()
      speedPopup.addItems(withTitles: speedPresets.map { $0.0 } + ["Custom…"])
    }
    if let i = speedPresets.firstIndex(where: { $0.1 == speed }) {
      speedPopup.item(at: speedPresets.count)?.title = "Custom…"
      speedPopup.selectItem(at: i)
    } else {
      speedPopup.item(at: speedPresets.count)?.title = "Custom (\(fmt(speed)))…"
      speedPopup.selectItem(at: speedPresets.count)
    }
    if repeatPopup.numberOfItems != repeatPresets.count {
      repeatPopup.removeAllItems()
      repeatPopup.addItems(withTitles: repeatPresets.map { $0.0 })
    }
    if let i = repeatPresets.firstIndex(where: { $0.1 == repeats }) { repeatPopup.selectItem(at: i) }
    trimCheck.state = trim ? .on : .off
    stopCheck.state = stopOnMouse ? .on : .off
    countCheck.state = useCountdown ? .on : .off
    autoCheck.state = autoSave ? .on : .off
    soundCheck.state = soundCues ? .on : .off
    let idle = !(recorder.isRecording || player.isPlaying || countdown > 0)
    for c in [speedPopup, repeatPopup] as [NSControl] { c.isEnabled = idle }
    for c in [trimCheck!, stopCheck!, countCheck!, autoCheck!, soundCheck!] { c.isEnabled = idle }
  }

  func refresh() {
    let recording = recorder.isRecording, playing = player.isPlaying, counting = countdown > 0
    let busy = recording || playing || counting
    let trusted = AXIsProcessTrusted()
    if let w = window { w.ignoresMouseEvents = playing || counting || clicker.isRunning }

    recBtn.image = icon(recording ? "stop.fill" : "record.circle", recording ? 28 : 34)
    recBtn.fill = DANGER
    playBtn.image = icon(playing || counting ? "stop.fill" : "play.fill", 30)
    playBtn.fill = ACCENT
    recBtn.isEnabled = !playing && !counting
    playBtn.isEnabled = !recording && (!macro.steps.isEmpty || playing || counting)
    recCaption.stringValue = recording ? "STOP  ⌃⌥⇧R" : "RECORD  ⌃⌥⇧R"
    playCaption.stringValue = playing || counting ? "STOP  ⌃⌥⇧P" : "PLAY  ⌃⌥⇧P"
    recCaption.textColor = recording ? DANGER : MUTED
    playCaption.textColor = playing || counting ? ACCENT : MUTED
    recBtn.apply(); playBtn.apply()

    var fraction = 0.0
    if playing, length > 0 { fraction = min(1, max(0, player.elapsed * speed / length)) }
    bar.fraction = CGFloat(fraction)
    bar.color = ACCENT

    let rep = repeats == 0 ? "loop" : repeats == 1 ? "once" : "\(repeats)×"
    var pill = "Ready", pillColor = MUTED
    var detail = macro.steps.isEmpty
      ? "Nothing recorded yet — press Record."
      : "\(fileName ?? "Last recording")  ·  \(clock(length / speed))  ·  \(fmt(speed))  ·  \(rep)"
    var hudText: String? = nil
    if !trusted {
      pill = "Accessibility needed"; pillColor = .systemOrange
      detail = "System Settings › Privacy & Security › turn on Atomic."
    } else if recording {
      pill = "● Recording  \(clock(recorder.elapsed))"; pillColor = DANGER
      detail = "Press ⌃⌥⇧R or the stop button when you're done"
      hudText = "● REC  \(clock(recorder.elapsed))"
    } else if counting {
      pill = "Starting in \(countdown)…"; pillColor = ACCENT
      detail = "Esc cancels"
      hudText = "Starting in \(countdown)…"
    } else if playing {
      let r = player.round
      let leftThis = (1 - fraction) * length / speed
      let left = repeats == 0 ? leftThis : leftThis + Double(max(0, repeats - r)) * (length / speed + LOOP_GAP)
      let loops = repeats == 1 ? "" : repeats == 0 ? "loop \(r)  ·  " : "\(r) of \(repeats)  ·  "
      if player.isPaused {
        pill = "⏸ Paused"; pillColor = .systemOrange
        detail = "⌃⌥⇧S resumes  ·  Esc stops"
        hudText = "⏸ Paused  ·  \(clock(left)) left"
        pillColor = .systemOrange
      } else {
        pill = "▶ Playing  \(loops)"; pillColor = ACCENT
        detail = "\(clock(left)) left  ·  Esc stops\(stopOnMouse ? " (or move the mouse)" : "")"
        hudText = "▶ \(loops.isEmpty ? "" : loops)\(clock(left)) left"
      }
    }
    if let (text, until) = notice, until > Date(), !busy { detail = text }
    statusPill.attributedStringValue = NSAttributedString(string: pill, attributes: [
      .font: mono(11, .semibold), .foregroundColor: pillColor])
    timeLabel.stringValue = detail
    syncPopups()
    updateHUD(hudText, color: pillColor, fraction: fraction)

    if let b = statusItem?.button {
      let (sym, tint, title): (String, NSColor?, String) =
        recording ? ("record.circle.fill", DANGER, " \(clock(recorder.elapsed))")
        : counting ? ("play.circle.fill", ACCENT, " \(countdown)")
        : playing && player.isPaused ? ("pause.circle.fill", .systemOrange, " paused")
        : playing ? ("play.circle.fill", ACCENT, repeats == 1 ? "" : " \(player.round)/\(repeats == 0 ? "∞" : String(repeats))")
        : ("record.circle", nil, "")
      let img = sfImage(sym, 14, .regular)
      img?.isTemplate = tint == nil
      b.image = img; b.contentTintColor = tint; b.title = title
    }
  }

  // ---- floating HUD while recording / playing ----
  func updateHUD(_ text: String?, color: NSColor, fraction: Double) {
    guard let text else { hud?.orderOut(nil); return }
    if hud == nil {
      let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 52),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      p.level = .statusBar
      p.isOpaque = false
      p.backgroundColor = .clear
      p.hasShadow = true
      p.hidesOnDeactivate = false
      p.ignoresMouseEvents = true
      p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      let bg = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 220, height: 52))
      bg.material = .hudWindow
      bg.blendingMode = .behindWindow
      bg.state = .active
      bg.wantsLayer = true
      bg.layer?.cornerRadius = 14
      bg.layer?.masksToBounds = true
      bg.layer?.borderWidth = 1
      bg.layer?.borderColor = HAIR.cgColor
      hudLabel.alignment = .left
      hudBar.translatesAutoresizingMaskIntoConstraints = false
      hudBar.heightAnchor.constraint(equalToConstant: 4).isActive = true
      let col = NSStackView(views: [hudLabel, hudBar])
      col.orientation = .vertical; col.alignment = .leading; col.spacing = 7
      col.translatesAutoresizingMaskIntoConstraints = false
      bg.addSubview(col)
      NSLayoutConstraint.activate([
        col.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
        col.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -16),
        col.topAnchor.constraint(equalTo: bg.topAnchor, constant: 12),
        col.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -12),
        hudLabel.widthAnchor.constraint(equalTo: col.widthAnchor),
        hudBar.widthAnchor.constraint(equalTo: col.widthAnchor)])
      p.contentView = bg
      hud = p
    }
    guard let p = hud else { return }
    hudLabel.attributedStringValue = NSAttributedString(string: text, attributes: [
      .font: mono(12.5, .semibold), .foregroundColor: color])
    hudBar.fraction = CGFloat(fraction)
    hudBar.color = color
    if let scr = NSScreen.main {
      let f = scr.visibleFrame
      p.setFrameOrigin(NSPoint(x: f.maxX - p.frame.width - 16, y: f.maxY - p.frame.height - 10))
    }
    if !p.isVisible { p.orderFrontRegardless() }
  }

  @objc func togglePause() {
    guard player.isPlaying else { return }
    player.setPaused(!player.isPaused)
    refresh()
  }

  func startTicker(_ every: Double) {
    ticker?.invalidate()
    ticker = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in self?.refresh() }
  }
  func stopTicker() { ticker?.invalidate(); ticker = nil }

  func activateSelf() {
    if !NSApp.isActive, let front = NSWorkspace.shared.frontmostApplication,
       front.processIdentifier != ProcessInfo.processInfo.processIdentifier { handBack = front }
    NSApp.activate(ignoringOtherApps: true)
  }

  @discardableResult func returnFocus() -> Bool {
    defer { handBack = nil }
    guard NSApp.isActive, let app = handBack, !app.isTerminated else { return false }
    app.activate()
    return true
  }

  // ---- record / play ----
  @objc func toggleRecord() {
    if player.isPlaying || countdown > 0 { return }
    if recorder.isRecording {
      stopTicker()
      macro = Macro(steps: recorder.end(), screens: currentScreens()); fileName = nil
      try? MacroFile.write(macro, to: LAST)
      if macro.steps.isEmpty {
        notice = ("Nothing recorded", Date().addingTimeInterval(4))
      } else if autoSave {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Macro " + f.string(from: Date())
        try? MacroFile.write(macro, to: LIBRARY.appendingPathComponent(name + ".atomic"))
        fileName = name
      }
      if soundCues { NSSound.beep() }
      refreshList()
    } else {
      guard AXIsProcessTrusted(), recorder.begin() else { NSSound.beep(); refresh(); return }
      if soundCues { NSSound.beep() }
      returnFocus()
      startTicker(1)
    }
    homeWindow?.orderOut(nil)
    window.makeKeyAndOrderFront(nil); refresh()
  }

  @objc func togglePlay() {
    if recorder.isRecording { return }
    if countdown > 0 {
      countdown = 0; stopTicker(); notice = ("Cancelled", Date().addingTimeInterval(3)); refresh(); return
    }
    if player.isPlaying { player.cancel("⌃⌥⇧P"); return }
    guard AXIsProcessTrusted(), !macro.steps.isEmpty else { NSSound.beep(); refresh(); return }
    guard screensOK() else { return }
    if useCountdown {
      returnFocus()
      countdown = 3
      stopTicker()
      ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
        guard let self else { t.invalidate(); return }
        self.countdown -= 1
        if self.countdown <= 0 { t.invalidate(); self.countdown = 0; self.startPlaying() } else { self.refresh() }
      }
      if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
        if e.keyCode == UInt16(kVK_Escape), let self, self.countdown > 0 { self.togglePlay() }
      }) { DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { NSEvent.removeMonitor(m) } }
      refresh()
    } else {
      startPlaying()
    }
  }

  func startPlaying() {
    if returnFocus() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.beginPlayback() }
      return
    }
    beginPlayback()
  }

  func beginPlayback() {
    if soundCues { NSSound.beep() }
    player.stopOnMouse = stopOnMouse
    player.play(playable, speed: speed, repeats: repeats) { [weak self] why in
      guard let self else { return }
      self.stopTicker()
      if self.soundCues { NSSound.beep() }
      if let why { self.notice = ("Stopped: \(why)", Date().addingTimeInterval(4)) }
      self.refresh()
      DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.refresh() }
    }
    startTicker(0.1)
    refresh()
  }

  /// Recorded on a different screen layout? Clicks are absolute positions, so ask first.
  func screensOK() -> Bool {
    let now = currentScreens()
    let clicks = playable.filter { $0.isClick }
    let off = clicks.filter { c in !now.contains { $0.contains(c.at) } }.count
    let sameLayout = macro.screens.map { $0 == now } ?? true
    guard !sameLayout || off > 0 else { return true }
    let a = NSAlert()
    a.messageText = sameLayout ? "Some clicks are off-screen" : "Recorded on a different screen setup"
    var info = ""
    if let then = macro.screens, !sameLayout { info = "Recorded on \(describe(then)); now \(describe(now)). " }
    info += off > 0 ? "\(off) of \(clicks.count) click\(clicks.count == 1 ? "" : "s") would land outside every screen. "
                    : "Clicks may land in different places. "
    info += "Turn the same screens on, or play anyway."
    a.informativeText = info
    a.alertStyle = .warning
    a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Play Anyway")
    activateSelf()
    return a.runModal() == .alertSecondButtonReturn
  }

  // ---- files ----
  @objc func openDoc() {
    let p = NSOpenPanel()
    if #available(macOS 11.0, *) { p.allowedContentTypes = [.init(filenameExtension: "atomic")!] }
    else { p.allowedFileTypes = ["atomic"] }
    try? FileManager.default.createDirectory(at: LIBRARY, withIntermediateDirectories: true)
    p.directoryURL = LIBRARY
    activateSelf()
    if p.runModal() == .OK, let u = p.url { _ = load(u) }
  }

  @discardableResult func load(_ u: URL) -> Bool {
    guard let m = try? MacroFile.read(u), !m.steps.isEmpty else { NSSound.beep(); return false }
    macro = m; fileName = u.deletingPathExtension().lastPathComponent
    try? MacroFile.write(macro, to: LAST)
    refresh(); refreshList(); return true
  }

  @objc func saveDoc() {
    guard !macro.steps.isEmpty else { NSSound.beep(); return }
    let p = NSSavePanel()
    if #available(macOS 11.0, *) { p.allowedContentTypes = [.init(filenameExtension: "atomic")!] }
    else { p.allowedFileTypes = ["atomic"] }
    p.nameFieldStringValue = (fileName ?? "macro") + ".atomic"
    try? FileManager.default.createDirectory(at: LIBRARY, withIntermediateDirectories: true)
    p.directoryURL = LIBRARY
    activateSelf()
    if p.runModal() == .OK, let u = p.url {
      do { try MacroFile.write(macro, to: u); fileName = u.deletingPathExtension().lastPathComponent }
      catch { NSAlert(error: error).runModal() }
      refresh(); refreshList()
    }
  }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
