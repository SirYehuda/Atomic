// tools.swift - the Atomic tool registry: 40 extra utilities behind the Home page.
import Cocoa
import CryptoKit
import CoreImage
import IOKit.ps

struct ToolDef {
  let id: String
  let name: String
  let symbol: String
  let desc: String
  let group: String
  let height: CGFloat
  let build: () -> NSStackView
}

final class ToolKit: NSObject {
  weak var app: App?
  var tools: [ToolDef] = []
  private var homeCache: NSStackView?
  private var pageCache: [String: NSStackView] = [:]
  var ui: [String: Any] = [:]
  var timers: [String: Timer] = [:]
  var observers: [NSObjectProtocol] = []
  var actionMap: [ObjectIdentifier: () -> Void] = [:]

  // Home UI
  let homeSearch = NSSearchField()
  let homeList = FlippedStack()
  let homePermDesc = NSTextField(labelWithString: "")
  var homePermBtn: NSButton!

  // Favorite tools shown as tab icons (index 1...6)
  let favorites: [(id: String, name: String, symbol: String, desc: String, height: CGFloat)] = [
    ("macro", "Macro Recorder", "record.circle", "Record clicks and keys once, replay at any speed.", 812),
    ("clicker", "Auto Clicker", "cursorarrow.click.2", "Click repeatedly at a fixed interval, at the pointer or a locked spot.", 486),
    ("typer", "Text Typer", "keyboard", "Type any text into the app in front of you at a chosen speed.", 482),
    ("scroller", "Auto Scroller", "arrow.up.arrow.down", "Scroll the window under the pointer continuously.", 424),
    ("awake", "Keep Awake", "moon.fill", "Keep the display awake for downloads, renders and reads.", 372),
    ("color", "Color Picker", "eyedropper", "Sample the pixel under the pointer and copy its hex.", 360),
    ("ai", "AI Assistant", "sparkles", "Ask an AI or turn clipboard text into answers and fixes.", 690)
  ]

  // MARK: - helpers

  func lbl(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size, weight: w)
    l.textColor = c
    l.lineBreakMode = .byTruncatingTail
    return l
  }
  func status(_ t: String = "Ready") -> NSTextField {
    let l = lbl(t, 11.5, .semibold, MUTED)
    l.alignment = .right
    return l
  }
  func setStatus(_ l: NSTextField, _ text: String, _ color: NSColor = ACCENT) {
    l.attributedStringValue = NSAttributedString(string: text, attributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: color])
  }
  func iconView(_ name: String, _ size: CGFloat = 19) -> NSImageView {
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
  func cardWrap(_ inner: NSStackView, inset: CGFloat = 12) -> Card {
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
  func row(_ key: String, _ control: NSView) -> NSStackView {
    let r = NSStackView(views: [lbl(key, 12.5, .medium, INK), NSView(), control])
    r.orientation = .horizontal; r.alignment = .centerY
    return r
  }
  func btn(_ title: String, _ symbol: String? = nil, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded
    setLarge(b)
    if let symbol {
      b.image = sfImage(symbol, 11, .medium)
      b.imagePosition = .imageLeading
    }
    b.font = .systemFont(ofSize: 12.5)
    return b
  }
  func btn(_ title: String, _ symbol: String? = nil, action: @escaping () -> Void) -> NSButton {
    let b = NSButton(title: title, target: self, action: #selector(runStoredAction(_:)))
    b.bezelStyle = .rounded
    setLarge(b)
    if let symbol {
      b.image = sfImage(symbol, 11, .medium)
      b.imagePosition = .imageLeading
    }
    b.font = .systemFont(ofSize: 12.5)
    actionMap[ObjectIdentifier(b)] = action
    return b
  }
  @objc func runStoredAction(_ sender: NSButton) {
    actionMap[ObjectIdentifier(sender)]?()
  }
  func primaryBtn(_ title: String, _ symbol: String? = nil, action: @escaping () -> Void) -> NSButton {
    let b = NSButton(title: title, target: self, action: #selector(runStoredAction(_:)))
    b.bezelStyle = .rounded
    setLarge(b)
    b.keyEquivalent = "\r"
    b.font = .systemFont(ofSize: 14, weight: .semibold)
    b.translatesAutoresizingMaskIntoConstraints = false
    b.heightAnchor.constraint(equalToConstant: 34).isActive = true
    actionMap[ObjectIdentifier(b)] = action
    return b
  }
  func field(_ key: String, _ value: String = "", mono: Bool = false, width: CGFloat = 70) -> NSTextField {
    let f = NSTextField(frame: .zero)
    f.stringValue = value
    f.font = mono ? .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular) : .systemFont(ofSize: 12.5)
    f.translatesAutoresizingMaskIntoConstraints = false
    f.widthAnchor.constraint(equalToConstant: width).isActive = true
    f.alignment = .right
    ui[key] = f
    return f
  }
  func textView(_ key: String, height: CGFloat = 84) -> NSScrollView {
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: height))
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
    ui[key] = tv
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.documentView = tv
    scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
    ui[key + ".scroll"] = scroll
    return scroll
  }
  func page(_ title: String, _ desc: String, status st: NSTextField? = nil, _ body: [NSView], hint: String? = nil) -> NSStackView {
    let t = lbl(title, 15, .semibold, INK)
    let header: NSStackView
    if let st {
      header = NSStackView(views: [t, NSView(), st])
      header.orientation = .horizontal; header.alignment = .lastBaseline
    } else {
      header = NSStackView(views: [t])
      header.orientation = .horizontal
    }
    let d = lbl(desc, 12, .regular, MUTED)
    d.maximumNumberOfLines = 3; d.lineBreakMode = .byWordWrapping
    var views: [NSView] = [header, d] + body
    if let hint {
      let h = lbl(hint, 11, .regular, MUTED)
      h.maximumNumberOfLines = 2; h.lineBreakMode = .byWordWrapping
      views.append(h)
    }
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    views.append(spacer)
    let stack = NSStackView(views: views)
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
    for v in views { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    return stack
  }
  func pageOf(_ st: NSTextField?) -> NSStackView { page("", "", status: st, []) }

  // MARK: - shell helpers

  func run(_ path: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    try? p.run()
  }
  func runOut(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run(); p.waitUntilExit() } catch { return "" }
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }
  func osascript(_ s: String) { run("/usr/bin/osascript", ["-e", s]) }
  func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
  }

  // MARK: - setup & registry

  func setup() {
    app = delegate
    registerAll()
  }

  func registerAll() {
    tools = [
      ToolDef(id: "darkmode", name: "Dark Mode", symbol: "moon.stars", desc: "Toggle macOS light / dark appearance.", group: "System", height: 320, build: buildDarkMode),
      ToolDef(id: "mute", name: "Mute Audio", symbol: "speaker.slash", desc: "Mute or unmute the system output volume.", group: "System", height: 320, build: buildMute),
      ToolDef(id: "volume", name: "Volume", symbol: "speaker.wave.2", desc: "Set the system output volume with a slider.", group: "System", height: 340, build: buildVolume),
      ToolDef(id: "sleepdisplay", name: "Sleep Display", symbol: "moon.zzz", desc: "Turn the display off immediately without sleeping the Mac.", group: "System", height: 320, build: buildSleepDisplay),
      ToolDef(id: "lock", name: "Lock Screen", symbol: "lock", desc: "Lock your Mac right away.", group: "System", height: 320, build: buildLock),
      ToolDef(id: "hideapps", name: "Hide Other Apps", symbol: "rectangle.on.rectangle.slash", desc: "Hide every other application instantly.", group: "System", height: 320, build: buildHideApps),
      ToolDef(id: "restartdock", name: "Restart Dock", symbol: "arrow.clockwise", desc: "Restart the Dock process — useful after a glitch.", group: "System", height: 320, build: buildRestartDock),
      ToolDef(id: "restartfinder", name: "Restart Finder", symbol: "face.smiling", desc: "Restart Finder so its menu and windows refresh.", group: "System", height: 320, build: buildRestartFinder),
      ToolDef(id: "folders", name: "Quick Folders", symbol: "folder", desc: "Open Desktop, Downloads, Documents, Pictures and more in Finder.", group: "System", height: 430, build: buildFolders),
      ToolDef(id: "settings", name: "System Settings", symbol: "gearshape.2", desc: "Jump straight to macOS settings panes.", group: "System", height: 520, build: buildSettingsShortcuts),
      ToolDef(id: "dockhide", name: "Dock Auto-Hide", symbol: "dock.rectangle", desc: "Turn Dock auto-hiding on or off.", group: "System", height: 340, build: buildDockHide),
      ToolDef(id: "clipboard", name: "Clipboard History", symbol: "doc.on.clipboard", desc: "Keeps recent copied text so you can paste it again.", group: "Productivity", height: 560, build: buildClipboard),
      ToolDef(id: "snippets", name: "Text Snippets", symbol: "text.badge.plus", desc: "Save reusable text snippets and copy them in one click.", group: "Productivity", height: 560, build: buildSnippets),
      ToolDef(id: "scratchpad", name: "Scratchpad", symbol: "note.text", desc: "A persistent notepad that saves itself.", group: "Productivity", height: 520, build: buildScratchpad),
      ToolDef(id: "plainpaste", name: "Plain Text Paste", symbol: "scissors", desc: "Strip rich formatting from the clipboard so pasting is plain text.", group: "Productivity", height: 420, build: buildPlainPaste),
      ToolDef(id: "caseconv", name: "Case Converter", symbol: "textformat", desc: "Change text to UPPER, lower, Title, snake_case or camelCase.", group: "Text", height: 560, build: buildCaseConverter),
      ToolDef(id: "base64", name: "Base64", symbol: "chevron.left.forwardslash.chevron.right", desc: "Encode or decode Base64 text.", group: "Text", height: 460, build: buildBase64),
      ToolDef(id: "urlclean", name: "URL Cleaner", symbol: "link.badge.plus", desc: "Strip tracking parameters from a link.", group: "Text", height: 430, build: buildURLCleaner),
      ToolDef(id: "json", name: "JSON Formatter", symbol: "curlybraces", desc: "Pretty-print messy JSON.", group: "Text", height: 520, build: buildJSON),
      ToolDef(id: "stats", name: "Text Stats", symbol: "number", desc: "Count characters, words and lines as you type.", group: "Text", height: 480, build: buildTextStats),
      ToolDef(id: "password", name: "Password Generator", symbol: "key", desc: "Generate strong random passwords.", group: "Text", height: 500, build: buildPassword),
      ToolDef(id: "uuid", name: "UUID Generator", symbol: "number.circle", desc: "Generate random UUIDs and copy them.", group: "Text", height: 480, build: buildUUID),
      ToolDef(id: "hash", name: "Hash Generator", symbol: "lock.doc", desc: "SHA-256, SHA-384, SHA-512 or MD5 of any text.", group: "Text", height: 460, build: buildHash),
      ToolDef(id: "lorem", name: "Lorem Ipsum", symbol: "doc.plaintext", desc: "Generate placeholder paragraphs.", group: "Text", height: 500, build: buildLorem),
      ToolDef(id: "calc", name: "Calculator", symbol: "plus.forwardslash.minus", desc: "A quick expression calculator (2+2, 10*3.5, sqrt(9)…).", group: "Text", height: 440, build: buildCalculator),
      ToolDef(id: "units", name: "Unit Converter", symbol: "arrow.left.arrow.right", desc: "Convert length, weight, temperature and data sizes.", group: "Text", height: 480, build: buildUnits),
      ToolDef(id: "random", name: "Random & Dice", symbol: "dice", desc: "Pick a random number or roll dice.", group: "Text", height: 460, build: buildRandom),
      ToolDef(id: "stopwatch", name: "Stopwatch", symbol: "stopwatch", desc: "Time anything with start, stop and reset.", group: "Timers", height: 380, build: buildStopwatch),
      ToolDef(id: "countdown", name: "Countdown Timer", symbol: "timer", desc: "Count down and beep when time is up.", group: "Timers", height: 430, build: buildCountdown),
      ToolDef(id: "pomodoro", name: "Pomodoro", symbol: "circle.dashed", desc: "25-minute focus sessions with 5-minute breaks.", group: "Timers", height: 430, build: buildPomodoro),
      ToolDef(id: "cpumem", name: "CPU & Memory", symbol: "cpu", desc: "Live CPU load and memory usage.", group: "Monitors", height: 420, build: buildCPUMem),
      ToolDef(id: "disk", name: "Disk Usage", symbol: "internaldrive", desc: "Free and used space on your startup disk.", group: "Monitors", height: 400, build: buildDisk),
      ToolDef(id: "battery", name: "Battery", symbol: "battery.75", desc: "Battery level and charging state.", group: "Monitors", height: 400, build: buildBattery),
      ToolDef(id: "network", name: "Network Info", symbol: "wifi", desc: "Local IP address, hostname and interfaces.", group: "Monitors", height: 420, build: buildNetwork),
      ToolDef(id: "ports", name: "Open Ports", symbol: "network", desc: "List TCP ports currently listening on this Mac.", group: "Monitors", height: 500, build: buildPorts),
      ToolDef(id: "uptime", name: "Uptime", symbol: "clock", desc: "How long your Mac has been awake and since when.", group: "Monitors", height: 370, build: buildUptime),
      ToolDef(id: "topproc", name: "Top Processes", symbol: "list.number", desc: "The processes using the most CPU right now.", group: "Monitors", height: 520, build: buildTopProc),
      ToolDef(id: "jiggler", name: "Mouse Jiggler", symbol: "cursorarrow.motionlines", desc: "Nudge the pointer periodically to look active.", group: "Input", height: 420, build: buildJiggler),
      ToolDef(id: "snap", name: "Window Snapper", symbol: "macwindow", desc: "Snap the front window to the left, right or fill the screen.", group: "Input", height: 450, build: buildSnap),
      ToolDef(id: "screenshot", name: "Screenshot", symbol: "camera.viewfinder", desc: "Capture a region, window or the whole screen to clipboard or Desktop.", group: "Utilities", height: 430, build: buildScreenshot),
      ToolDef(id: "imagetool", name: "Image Compress", symbol: "photo.on.rectangle.angled", desc: "Compress or resize an image to JPEG with sips.", group: "Utilities", height: 450, build: buildImageTool),
      ToolDef(id: "qr", name: "QR Code", symbol: "qrcode", desc: "Turn text or a link into a QR code.", group: "Utilities", height: 540, build: buildQR),
      ToolDef(id: "colorconv", name: "Color Converter", symbol: "paintpalette", desc: "Convert between HEX and RGB values.", group: "Utilities", height: 440, build: buildColorConv),
      ToolDef(id: "sysinfo", name: "System Info", symbol: "desktopcomputer", desc: "macOS version, chip, memory and host name.", group: "System", height: 430, build: buildSysInfo),
      ToolDef(id: "displayinfo", name: "Display Info", symbol: "display.2", desc: "Connected displays and resolutions.", group: "Monitors", height: 400, build: buildDisplayInfo),
      ToolDef(id: "bhealth", name: "Battery Health", symbol: "battery.100.bolt", desc: "Cycle count, condition and capacity.", group: "Monitors", height: 420, build: buildBatteryHealth),
      ToolDef(id: "wifi", name: "Wi-Fi Details", symbol: "wifi.circle", desc: "Current Wi-Fi network and IP.", group: "Monitors", height: 400, build: buildWiFi),
      ToolDef(id: "dns", name: "DNS Lookup", symbol: "magnifyingglass.circle", desc: "Resolve a domain with dig.", group: "Monitors", height: 470, build: buildDNS),
      ToolDef(id: "ping", name: "Ping", symbol: "waveform.path.ecg", desc: "Ping a host four times.", group: "Monitors", height: 470, build: buildPing),
      ToolDef(id: "emptytrash", name: "Empty Trash", symbol: "trash", desc: "Permanently remove everything in the Trash.", group: "System", height: 350, build: buildEmptyTrash),
      ToolDef(id: "hiddenfiles", name: "Hidden Files", symbol: "eye.slash", desc: "Show or hide macOS dotfiles in Finder.", group: "System", height: 350, build: buildHiddenFiles),
      ToolDef(id: "ejectdisks", name: "Eject Disks", symbol: "eject", desc: "Eject every ejectable volume.", group: "System", height: 350, build: buildEjectDisks),
      ToolDef(id: "worldclock", name: "World Clock", symbol: "globe", desc: "Local time in major cities.", group: "Timers", height: 450, build: buildWorldClock),
      ToolDef(id: "trimtext", name: "Trim Text", symbol: "scissors", desc: "Trim spaces on every line.", group: "Text", height: 520, build: buildTrimText),
      ToolDef(id: "sortlines", name: "Sort Lines", symbol: "arrow.up.arrow.down.circle", desc: "Sort lines alphabetically.", group: "Text", height: 520, build: buildSortLines),
      ToolDef(id: "dedupe", name: "Remove Duplicate Lines", symbol: "minus.circle", desc: "Delete repeated lines.", group: "Text", height: 520, build: buildDedupe),
      ToolDef(id: "numlines", name: "Number Lines", symbol: "list.number", desc: "Prefix every line with a number.", group: "Text", height: 520, build: buildNumberLines),
      ToolDef(id: "findreplace", name: "Find & Replace", symbol: "arrow.left.arrow.right.circle", desc: "Replace text in a box.", group: "Text", height: 540, build: buildFindReplace),
      ToolDef(id: "urlcodec", name: "URL Encode / Decode", symbol: "link.circle", desc: "Percent-encode or decode text.", group: "Text", height: 480, build: buildURLCodec),
      ToolDef(id: "entities", name: "HTML Entities", symbol: "chevron.left.forwardslash.chevron.right", desc: "Escape or unescape HTML entities.", group: "Text", height: 480, build: buildEntities),
      ToolDef(id: "slugify", name: "Slugify", symbol: "link", desc: "Make a URL-friendly slug.", group: "Text", height: 480, build: buildSlugify),
      ToolDef(id: "md2html", name: "Markdown to HTML", symbol: "chevron.left.forwardslash.chevron.right.circle", desc: "Convert basic Markdown to HTML.", group: "Text", height: 580, build: buildMD2HTML),
      ToolDef(id: "csvjson", name: "CSV to JSON", symbol: "tablecells", desc: "Convert simple CSV to JSON.", group: "Text", height: 560, build: buildCSVJSON),
      ToolDef(id: "regex", name: "Regex Tester", symbol: "asterisk.circle", desc: "Test a regular expression.", group: "Text", height: 520, build: buildRegex),
      ToolDef(id: "timestamp", name: "Timestamp Converter", symbol: "clock.arrow.circlepath", desc: "Convert Unix timestamps to dates.", group: "Utilities", height: 420, build: buildTimestamp),
      ToolDef(id: "contrast", name: "Contrast Checker", symbol: "circle.lefthalf.filled", desc: "WCAG contrast ratio between two colours.", group: "Utilities", height: 430, build: buildContrast),
      ToolDef(id: "aspect", name: "Aspect Ratio", symbol: "aspectratio", desc: "Simplify width × height to a ratio.", group: "Utilities", height: 430, build: buildAspect),
      ToolDef(id: "checksum", name: "File Checksum", symbol: "number.circle", desc: "SHA-256 and MD5 of any file.", group: "Utilities", height: 520, build: buildChecksum)
    ]
  }

  func page(_ toolIndex: Int) -> NSStackView {
    pageFor(toolIndex + 1)
  }
  func pageFor(_ navIndex: Int) -> NSStackView {
    if navIndex == 0 { return homePage() }
    let toolIdx = navIndex - 1
    let def = tools[toolIdx]
    if let cached = pageCache[def.id] { return cached }
    let p = def.build()
    pageCache[def.id] = p
    return p
  }
  func navIndex(forToolIndex i: Int) -> Int { i + 8 }

  private let unitDefs: [String: [String: Double]] = [
  "Length": ["m": 1, "km": 1000, "cm": 0.01, "mm": 0.001, "mile": 1609.344, "foot": 0.3048, "inch": 0.0254],
  "Weight": ["kg": 1, "g": 0.001, "lb": 0.45359237, "oz": 0.0283495, "tonne": 1000],
  "Data": ["byte": 1, "KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824, "TB": 1_099_511_627_776]
]

// MARK: - Home

  func homePage() -> NSStackView {
    if let h = homeCache { return h }
    let title = lbl("All tools", 15, .semibold, INK)
    let wipBadge = NSView()
    wipBadge.wantsLayer = true
    wipBadge.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.22).cgColor
    wipBadge.layer?.cornerRadius = 5
    wipBadge.layer?.borderWidth = 0.75
    wipBadge.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.6).cgColor
    wipBadge.translatesAutoresizingMaskIntoConstraints = false
    let wipText = lbl("WIP", 9.5, .bold, .systemOrange)
    wipText.translatesAutoresizingMaskIntoConstraints = false
    wipBadge.addSubview(wipText)
    NSLayoutConstraint.activate([
      wipText.leadingAnchor.constraint(equalTo: wipBadge.leadingAnchor, constant: 5),
      wipText.trailingAnchor.constraint(equalTo: wipBadge.trailingAnchor, constant: -5),
      wipText.topAnchor.constraint(equalTo: wipBadge.topAnchor, constant: 1),
      wipText.bottomAnchor.constraint(equalTo: wipBadge.bottomAnchor, constant: -1)])
    homeSearch.placeholderString = "Search tools"
    homeSearch.font = .systemFont(ofSize: 11.5)
    homeSearch.controlSize = .small
    homeSearch.sendsSearchStringImmediately = true
    homeSearch.target = self; homeSearch.action = #selector(homeSearchChanged)
    homeSearch.translatesAutoresizingMaskIntoConstraints = false
    homeSearch.widthAnchor.constraint(equalToConstant: 140).isActive = true
    let headerRow = NSStackView(views: [title, wipBadge, NSView(), homeSearch])
    headerRow.orientation = .horizontal; headerRow.alignment = .centerY
    let tagline = lbl("\(favorites.count + tools.count) tools · one atom · zero subscriptions", 11.5, .medium, MUTED)
    let header = NSStackView(views: [headerRow, tagline])
    header.orientation = .vertical; header.alignment = .leading; header.spacing = 3
    headerRow.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true

    // permission card
    homePermDesc.maximumNumberOfLines = 2; homePermDesc.lineBreakMode = .byWordWrapping
    homePermDesc.font = .systemFont(ofSize: 12); homePermDesc.textColor = MUTED
    let permTxt = NSStackView(views: [lbl("Accessibility", 14, .semibold, INK), homePermDesc])
    permTxt.orientation = .vertical; permTxt.alignment = .leading; permTxt.spacing = 2
    homePermBtn = btn("Open Settings", "gearshape", #selector(openAccess))
    let permRow = NSStackView(views: [iconView("lock.shield"), permTxt, NSView(), homePermBtn])
    permRow.orientation = .horizontal; permRow.alignment = .centerY; permRow.spacing = 10
    let permCard = cardWrap(permRow)
    ui["home.perm"] = permCard

    homeList.orientation = .vertical; homeList.alignment = .width; homeList.spacing = 8
    homeList.translatesAutoresizingMaskIntoConstraints = false
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.documentView = homeList
    homeList.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

    let stack = NSStackView(views: [header, permCard, scroll])
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    permCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    homeCache = stack
    rebuildHomeList()
    refreshHome()
    return stack
  }

  @objc func openAccess() { app?.openAccessibilitySettings() }
  @objc func homeSearchChanged() { rebuildHomeList() }

  func refreshHome() {
    guard homeCache != nil else { return }
    let trusted = AXIsProcessTrusted()
    homePermDesc.stringValue = trusted
      ? "Granted. Atomic can record, play macros, auto-click and snap windows."
      : "Needed. Allow Atomic in System Settings › Privacy & Security › Accessibility."
    homePermBtn?.isHidden = trusted
    if let c = ui["home.perm"] as? Card { c.isHidden = trusted }
  }

  func homeEntry(_ name: String, _ symbol: String, _ desc: String, _ open: Selector, tag: Int) -> NSView {
    let txt = NSStackView(views: [lbl(name, 13.5, .semibold, INK), lbl(desc, 11.5, .regular, MUTED)])
    txt.orientation = .vertical; txt.alignment = .leading; txt.spacing = 2
    txt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let b = btn("Open", "chevron.right", open)
    b.tag = tag
    let rowV = NSStackView(views: [iconView(symbol, 17), txt, NSView(), b])
    rowV.orientation = .horizontal; rowV.alignment = .centerY; rowV.spacing = 10
    return cardWrap(rowV, inset: 11)
  }

  @objc func openToolFromHome(_ sender: NSButton) { app?.showTab(sender.tag) }

  func rebuildHomeList() {
    for v in homeList.arrangedSubviews { homeList.removeArrangedSubview(v); v.removeFromSuperview() }
    let q = homeSearch.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
    func match(_ name: String, _ desc: String) -> Bool {
      q.isEmpty || name.lowercased().contains(q) || desc.lowercased().contains(q)
    }
    // favorites
    let favMatches = favorites.enumerated().filter { match($0.element.name, $0.element.desc) }
    if !favMatches.isEmpty {
      let h = lbl("FEATURED", 10, .semibold, MUTED)
      homeList.addArrangedSubview(h)
      for (i, f) in favMatches {
        homeList.addArrangedSubview(homeEntry(f.name, f.symbol, f.desc, #selector(openToolFromHome), tag: i + 1))
      }
    }
    let groups = ["Recording", "System", "Productivity", "Text", "Timers", "Monitors", "Input", "Utilities"]
    for g in groups {
      let items = tools.enumerated().filter { $0.element.group == g && match($0.element.name, $0.element.desc) }
      if items.isEmpty { continue }
      homeList.addArrangedSubview(lbl(g.uppercased(), 10, .semibold, MUTED))
      for (i, t) in items {
        homeList.addArrangedSubview(homeEntry(t.name, t.symbol, t.desc, #selector(openToolFromHome), tag: navIndex(forToolIndex: i)))
      }
    }
    if homeList.arrangedSubviews.isEmpty {
      let none = lbl("No tools match “\(homeSearch.stringValue)”", 11.5, .regular, MUTED)
      none.alignment = .center
      homeList.addArrangedSubview(none)
    }
    homeList.setHuggingPriority(.defaultHigh, for: .vertical)
  }

  // MARK: - System tools

  func buildDarkMode() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Toggle Dark Mode") { [unowned self] in self.doToggleDark(st) }
    return page("Dark Mode", "Switch macOS between light and dark appearance.", status: st, [cardWrap(NSStackView(views: [b]))])
  }
  func doToggleDark(_ st: NSTextField) {
    osascript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      let mode = self?.runOut("/usr/bin/defaults", ["read", "-g", "AppleInterfaceStyle"]) ?? ""
      self?.setStatus(st, mode.contains("Dark") ? "● Dark mode on" : "● Light mode")
    }
  }

  func buildMute() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Toggle Mute") { [unowned self] in self.doToggleMute(st) }
    let b2 = btn("Refresh", "arrow.clockwise") { [unowned self] in self.doToggleMute(st, toggle: false) }
    let row = NSStackView(views: [b, b2])
    row.orientation = .horizontal; row.spacing = 8; row.distribution = .fillEqually
    row.heightAnchor.constraint(equalToConstant: 34).isActive = true
    doToggleMute(st, toggle: false)
    return page("Mute Audio", "Mute or unmute the system output volume.", status: st, [cardWrap(row)])
  }
  func doToggleMute(_ st: NSTextField, toggle: Bool = true) {
    if toggle { osascript("set volume output muted not (output muted of (get volume settings))") }
    DispatchQueue.main.asyncAfter(deadline: .now() + (toggle ? 0.25 : 0)) { [weak self] in
      let out = self?.runOut("/usr/bin/osascript", ["-e", "get volume settings"]) ?? ""
      let muted = out.contains("output muted:true")
      let vol = out.components(separatedBy: "output volume:").dropFirst().first?.components(separatedBy: ",").first ?? "?"
      self?.setStatus(st, muted ? "● Muted" : "● Volume \(vol)%", muted ? DANGER : ACCENT)
    }
  }

  func buildVolume() -> NSStackView {
    let st = status("Ready")
    ui["vol.status"] = st
    let slider = NSSlider(value: 50, minValue: 0, maxValue: 100, target: self, action: #selector(volumeChanged(_:)))
    let out = runOut("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"])
    if let v = Double(out) { slider.doubleValue = v }
    setStatus(st, "● Volume \(Int(slider.doubleValue))%")
    let card = cardWrap(NSStackView(views: [row("Output volume", slider)]), inset: 14)
    return page("Volume", "Set the system output volume.", status: st, [card])
  }
  @objc func volumeChanged(_ s: NSSlider) {
    let v = Int(s.doubleValue.rounded())
    osascript("set volume output volume \(v)")
    if let l = ui["vol.status"] as? NSTextField { setStatus(l, "● Volume \(v)%") }
  }

  func buildSleepDisplay() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Sleep Display") { [unowned self] in
      self.run("/usr/bin/pmset", ["displaysleepnow"])
      self.setStatus(st, "● Display asleep")
    }
    return page("Sleep Display", "Turn off the display right away; the Mac keeps running.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  func buildLock() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Lock Screen") { [unowned self] in
      let cg = "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession"
      if FileManager.default.fileExists(atPath: cg) { self.run(cg, ["-suspend"]) }
      else { self.osascript("tell application \"System Events\" to keystroke \"q\" using {command down, control down}") }
      self.setStatus(st, "● Locked")
    }
    return page("Lock Screen", "Lock your Mac immediately.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  func buildHideApps() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Hide Other Apps") { [unowned self] in
      NSApp.hideOtherApplications(nil)
      self.setStatus(st, "● Hidden")
    }
    return page("Hide Other Apps", "Hide every app except Atomic.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  func buildRestartDock() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Restart Dock") { [unowned self] in
      self.run("/usr/bin/killall", ["Dock"]); self.setStatus(st, "● Dock restarted")
    }
    return page("Restart Dock", "Restart the Dock process.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  func buildRestartFinder() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Restart Finder") { [unowned self] in
      self.run("/usr/bin/killall", ["Finder"]); self.setStatus(st, "● Finder restarted")
    }
    return page("Restart Finder", "Restart Finder.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  func buildFolders() -> NSStackView {
    let fm = FileManager.default
    let dirs: [(String, String, FileManager.SearchPathDirectory)] = [
      ("Desktop", "menubar.dock.rectangle", .desktopDirectory),
      ("Downloads", "arrow.down.circle", .downloadsDirectory),
      ("Documents", "doc", .documentDirectory),
      ("Applications", "square.grid.2x2", .applicationDirectory),
      ("Pictures", "photo", .picturesDirectory)
    ]
    var rows: [NSView] = []
    for (name, sym, d) in dirs {
      let b = btn(name, sym, #selector(openFolderFromTag(_:)))
      b.tag = Int(d.rawValue)
      b.bezelStyle = .rounded
      rows.append(b)
    }
    let last = btn("Home Folder", "house", #selector(openHomeFolder))
    rows.append(last)
    let stack = NSStackView(views: rows)
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
    for v in rows { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    return page("Quick Folders", "Open common folders in Finder.", [cardWrap(stack)])
  }
  @objc func openFolderFromTag(_ s: NSButton) {
    if let d = FileManager.SearchPathDirectory(rawValue: UInt(s.tag)) {
      if let u = FileManager.default.urls(for: d, in: .userDomainMask).first { NSWorkspace.shared.open(u) }
    }
  }
  @objc func openHomeFolder() { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser) }

  func buildSettingsShortcuts() -> NSStackView {
    let panes: [(String, String, String)] = [
      ("Wi-Fi", "wifi", "x-apple.systempreferences:com.apple.wifi-settings-extension"),
      ("Bluetooth", "antenna.radiowaves.left.and.right", "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension"),
      ("Displays", "display", "x-apple.systempreferences:com.apple.Displays-Settings.extension"),
      ("Sound", "speaker.wave.2", "x-apple.systempreferences:com.apple.Sound-Settings.extension"),
      ("Keyboard", "keyboard", "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"),
      ("Accessibility", "figure.stand", "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
      ("Notifications", "bell", "x-apple.systempreferences:com.apple.Notifications-Settings.extension"),
      ("Dock & Menu Bar", "dock.rectangle", "x-apple.systempreferences:com.apple.Desktop-Settings.extension")
    ]
    let stack = NSStackView()
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
    for (name, sym, url) in panes {
      let b = btn(name, sym, #selector(openPaneURL(_:)))
      b.identifier = NSUserInterfaceItemIdentifier(url)
      stack.addArrangedSubview(b)
    }
    return page("System Settings", "Open macOS settings panes directly.", [cardWrap(stack)])
  }
  @objc func openPaneURL(_ s: NSButton) {
    if let u = URL(string: s.identifier?.rawValue ?? "") {
      NSWorkspace.shared.open(u)
    }
  }

  func buildDockHide() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Toggle Auto-Hide") { [unowned self] in self.toggleDockHide(st) }
    refreshDockStatus(st)
    return page("Dock Auto-Hide", "Turn Dock auto-hiding on or off.", status: st, [cardWrap(NSStackView(views: [b]))])
  }
  func refreshDockStatus(_ st: NSTextField) {
    let v = runOut("/usr/bin/defaults", ["read", "com.apple.dock", "autohide"])
    setStatus(st, v == "1" ? "● Auto-hide on" : "● Auto-hide off")
  }
  func toggleDockHide(_ st: NSTextField) {
    let cur = runOut("/usr/bin/defaults", ["read", "com.apple.dock", "autohide"])
    let next = cur == "1" ? "false" : "true"
    run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", next])
    run("/usr/bin/killall", ["Dock"])
    setStatus(st, next == "true" ? "● Auto-hide on" : "● Auto-hide off")
  }
}

// MARK: - Productivity, Text, Timers, Monitors, Input, Utilities

extension ToolKit {

  // ---- Clipboard History ----
  func buildClipboard() -> NSStackView {
    let st = status("Capturing")
    ui["clip.on"] = true
    ui["clip.items"] = [String]()
    ui["clip.last"] = NSPasteboard.general.changeCount
    let toggle = btn("Pause", "pause", #selector(clipToggle(_:)))
    let clear = btn("Clear", "trash", #selector(clipClear))
    let rowB = NSStackView(views: [toggle, clear])
    rowB.orientation = .horizontal; rowB.spacing = 8; rowB.distribution = .fillEqually
    rowB.heightAnchor.constraint(equalToConstant: 30).isActive = true
    let card = cardWrap(rowB, inset: 10)

    let list = FlippedStack()
    list.orientation = .vertical; list.alignment = .width; list.spacing = 6
    list.translatesAutoresizingMaskIntoConstraints = false
    ui["clip.list"] = list
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = list
    list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    let body = NSStackView(views: [card, scroll])
    body.orientation = .vertical; body.alignment = .leading; body.spacing = 8
    card.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    scroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

    let t = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [unowned self] _ in self.clipboardPoll() }
    timers["clip"] = t
    return page("Clipboard History", "Keeps the last 25 pieces of text you copy. Click Copy to put one back.", status: st, [body])
  }
  func clipboardPoll() {
    guard (ui["clip.on"] as? Bool) == true else { return }
    let pb = NSPasteboard.general
    let last = ui["clip.last"] as? Int ?? 0
    guard pb.changeCount != last else { return }
    ui["clip.last"] = pb.changeCount
    guard let s = pb.string(forType: .string), !s.isEmpty else { return }
    var items = ui["clip.items"] as? [String] ?? []
    items.removeAll { $0 == s }
    items.insert(s, at: 0)
    if items.count > 25 { items = Array(items.prefix(25)) }
    ui["clip.items"] = items
    rebuildClipRows()
  }
  func rebuildClipRows() {
    guard let list = ui["clip.list"] as? FlippedStack else { return }
    for v in list.arrangedSubviews { list.removeArrangedSubview(v); v.removeFromSuperview() }
    let items = ui["clip.items"] as? [String] ?? []
    if items.isEmpty {
      let l = lbl("Copy some text and it will show up here.", 11.5, .regular, MUTED)
      l.alignment = .center
      let holder = NSView()
      l.translatesAutoresizingMaskIntoConstraints = false
      holder.addSubview(l)
      NSLayoutConstraint.activate([l.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                                   l.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                                   holder.heightAnchor.constraint(equalToConstant: 60)])
      list.addArrangedSubview(holder)
      return
    }
    for (i, s) in items.enumerated() {
      let box = Card()
      let line = lbl(s.replacingOccurrences(of: "\n", with: " ⏎ "), 12, .regular, INK)
      line.maximumNumberOfLines = 1
      line.lineBreakMode = .byTruncatingTail
      let copy = btn("Copy", "doc.on.doc", #selector(clipCopy(_:)))
      copy.tag = i
      copy.controlSize = .regular
      let rowV = NSStackView(views: [line, NSView(), copy])
      rowV.orientation = .horizontal; rowV.alignment = .centerY; rowV.spacing = 8
      rowV.translatesAutoresizingMaskIntoConstraints = false
      box.addSubview(rowV)
      NSLayoutConstraint.activate([
        rowV.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
        rowV.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
        rowV.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
        rowV.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6)])
      list.addArrangedSubview(box)
    }
    list.setHuggingPriority(.defaultHigh, for: .vertical)
  }
  @objc func clipToggle(_ s: NSButton) {
    let on = !((ui["clip.on"] as? Bool) ?? true)
    ui["clip.on"] = on
    s.title = on ? "Pause" : "Resume"
  }
  @objc func clipClear() { ui["clip.items"] = [String](); rebuildClipRows() }
  @objc func clipCopy(_ s: NSButton) {
    let items = ui["clip.items"] as? [String] ?? []
    guard s.tag < items.count else { return }
    copyToPasteboard(items[s.tag])
  }

  // ---- Text Snippets ----
  func snippets() -> [[String]] { (UserDefaults.standard.array(forKey: "snippets") as? [[String]]) ?? [] }
  func saveSnippets(_ a: [[String]]) { UserDefaults.standard.set(a, forKey: "snippets") }
  func buildSnippets() -> NSStackView {
    let name = NSTextField(); name.placeholderString = "Name"
    let text = NSTextField(); text.placeholderString = "Snippet text"
    let add = btn("Add", "plus", #selector(snipAdd))
    ui["snip.name"] = name; ui["snip.text"] = text
    let addRow = NSStackView(views: [name, text, add])
    addRow.orientation = .horizontal; addRow.spacing = 6
    let card = cardWrap(addRow, inset: 10)

    let list = FlippedStack(); list.orientation = .vertical; list.alignment = .width; list.spacing = 6
    list.translatesAutoresizingMaskIntoConstraints = false
    ui["snip.list"] = list
    let scroll = NSScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = list
    list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    let body = NSStackView(views: [card, scroll])
    body.orientation = .vertical; body.alignment = .leading; body.spacing = 8
    card.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    scroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    rebuildSnips()
    return page("Text Snippets", "Save reusable text and copy it in one click.", [body])
  }
  func rebuildSnips() {
    guard let list = ui["snip.list"] as? FlippedStack else { return }
    for v in list.arrangedSubviews { list.removeArrangedSubview(v); v.removeFromSuperview() }
    let items = snippets()
    if items.isEmpty {
      let l = lbl("No snippets yet — add one above.", 11.5, .regular, MUTED)
      l.alignment = .center
      let h = NSView(); l.translatesAutoresizingMaskIntoConstraints = false; h.addSubview(l)
      NSLayoutConstraint.activate([l.centerXAnchor.constraint(equalTo: h.centerXAnchor), l.centerYAnchor.constraint(equalTo: h.centerYAnchor), h.heightAnchor.constraint(equalToConstant: 50)])
      list.addArrangedSubview(h); return
    }
    for (i, pair) in items.enumerated() {
      let box = Card()
      let n = lbl(pair[0], 12.5, .semibold, INK)
      let t = lbl(pair.count > 1 ? pair[1].replacingOccurrences(of: "\n", with: " ⏎ ") : "", 11, .regular, MUTED)
      t.lineBreakMode = .byTruncatingTail
      let copy = btn("Copy", "doc.on.doc", #selector(snipCopy(_:)))
      copy.tag = i; copy.controlSize = .regular
      let del = btn("Delete", "trash", #selector(snipDelete(_:)))
      del.tag = i; del.controlSize = .regular
      let txt = NSStackView(views: [n, t]); txt.orientation = .vertical; txt.alignment = .leading; txt.spacing = 1
      let r = NSStackView(views: [txt, NSView(), copy, del])
      r.orientation = .horizontal; r.alignment = .centerY; r.spacing = 6
      r.translatesAutoresizingMaskIntoConstraints = false
      box.addSubview(r)
      NSLayoutConstraint.activate([
        r.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
        r.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
        r.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
        r.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6)])
      list.addArrangedSubview(box)
    }
    list.setHuggingPriority(.defaultHigh, for: .vertical)
  }
  @objc func snipAdd() {
    guard let n = ui["snip.name"] as? NSTextField, let t = ui["snip.text"] as? NSTextField else { return }
    let nm = n.stringValue.trimmingCharacters(in: .whitespaces)
    let tx = t.stringValue
    guard !nm.isEmpty || !tx.isEmpty else { return }
    var items = snippets()
    items.insert([nm.isEmpty ? "Snippet \(items.count + 1)" : nm, tx], at: 0)
    saveSnippets(items)
    n.stringValue = ""; t.stringValue = ""
    rebuildSnips()
  }
  @objc func snipCopy(_ s: NSButton) {
    let items = snippets()
    guard s.tag < items.count else { return }
    copyToPasteboard(items[s.tag].count > 1 ? items[s.tag][1] : "")
  }
  @objc func snipDelete(_ s: NSButton) {
    var items = snippets()
    guard s.tag < items.count else { return }
    items.remove(at: s.tag)
    saveSnippets(items)
    rebuildSnips()
  }

  // ---- Scratchpad ----
  func buildScratchpad() -> NSStackView {
    let tv = textView("scratch.tv", height: 300).documentView as! NSTextView
    let url = SUPPORT.appendingPathComponent("scratchpad.txt")
    if let s = try? String(contentsOf: url, encoding: .utf8) { tv.string = s }
    let st = status("Saved")
    let save = btn("Save", "square.and.arrow.down") { [unowned self] in self.saveScratch(st) }
    let obs = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: tv, queue: .main) { [unowned self] _ in self.saveScratch(st) }
    observers.append(obs)
    let scroll = ui["scratch.tv.scroll"] as! NSScrollView
    return page("Scratchpad", "A notepad that saves every keystroke to ~/Library/Application Support/Atomic/scratchpad.txt.", status: st, [scroll, save])
  }
  func saveScratch(_ st: NSTextField) {
    guard let tv = ui["scratch.tv"] as? NSTextView else { return }
    try? FileManager.default.createDirectory(at: SUPPORT, withIntermediateDirectories: true)
    try? tv.string.write(to: SUPPORT.appendingPathComponent("scratchpad.txt"), atomically: true, encoding: .utf8)
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    setStatus(st, "● Saved \(f.string(from: Date()))")
  }

  // ---- Case Converter ----
  func buildCaseConverter() -> NSStackView {
    let scroll = textView("case.tv", height: 170)
    let st = status("Ready")
    let b1 = btn("UPPER") { [unowned self] in self.caseApply(st, 0) }
    let b2 = btn("lower") { [unowned self] in self.caseApply(st, 1) }
    let b3 = btn("Title") { [unowned self] in self.caseApply(st, 2) }
    let b4 = btn("snake_case") { [unowned self] in self.caseApply(st, 3) }
    let b5 = btn("camelCase") { [unowned self] in self.caseApply(st, 4) }
    let b6 = btn("Copy", "doc.on.doc") { [unowned self] in
      if let tv = self.ui["case.tv"] as? NSTextView { self.copyToPasteboard(tv.string); self.setStatus(st, "● Copied") }
    }
    let r1 = NSStackView(views: [b1, b2, b3]); r1.orientation = .horizontal; r1.spacing = 6; r1.distribution = .fillEqually
    let r2 = NSStackView(views: [b4, b5, b6]); r2.orientation = .horizontal; r2.spacing = 6; r2.distribution = .fillEqually
    return page("Case Converter", "Paste text, hit a style, and it is replaced in place.", status: st, [scroll, r1, r2])
  }
  func caseApply(_ st: NSTextField, _ mode: Int) {
    guard let tv = ui["case.tv"] as? NSTextView else { return }
    let s = tv.string
    let out: String
    switch mode {
    case 0: out = s.uppercased()
    case 1: out = s.lowercased()
    case 2: out = s.capitalized
    case 3:
      let parts = s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
      out = parts.joined(separator: "_")
    case 4:
      let parts = s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
      out = parts.enumerated().map { i, w in i == 0 ? w : w.capitalized }.joined()
    default: out = s
    }
    tv.string = out
    copyToPasteboard(out)
    setStatus(st, "● Converted & copied")
  }

  // ---- Base64 ----
  func buildBase64() -> NSStackView {
    let input = textView("b64.in", height: 110)
    let output = textView("b64.out", height: 110)
    let st = status("Ready")
    let enc = btn("Encode") { [unowned self] in self.base64Do(st, encode: true) }
    let dec = btn("Decode") { [unowned self] in self.base64Do(st, encode: false) }
    let copy = btn("Copy result", "doc.on.doc") { [unowned self] in
      if let tv = self.ui["b64.out"] as? NSTextView { self.copyToPasteboard(tv.string); self.setStatus(st, "● Copied") }
    }
    let r = NSStackView(views: [enc, dec, copy]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    return page("Base64", "Encode text to Base64 or decode it back.", status: st, [lbl("Input", 11.5, .medium, MUTED), input, r, lbl("Output", 11.5, .medium, MUTED), output])
  }
  func base64Do(_ st: NSTextField, encode: Bool) {
    guard let inp = ui["b64.in"] as? NSTextView, let outp = ui["b64.out"] as? NSTextView else { return }
    if encode {
      outp.string = Data(inp.string.utf8).base64EncodedString()
      setStatus(st, "● Encoded")
    } else {
      let cleaned = inp.string.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: " ", with: "")
      if let d = Data(base64Encoded: cleaned), let s = String(data: d, encoding: .utf8) {
        outp.string = s; setStatus(st, "● Decoded")
      } else { setStatus(st, "Not valid Base64", DANGER) }
    }
  }

  // ---- URL Cleaner ----
  func buildURLCleaner() -> NSStackView {
    let st = status("Ready")
    let input = NSTextField(); input.placeholderString = "https://example.com/page?utm_source=x&id=2"
    let out = NSTextField(); out.placeholderString = "Cleaned URL"
    ui["url.in"] = input; ui["url.out"] = out
    let clean = btn("Clean", "sparkles") { [unowned self] in self.urlClean(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let o = self.ui["url.out"] as? NSTextField { self.copyToPasteboard(o.stringValue); self.setStatus(st, "● Copied") }
    }
    let open = btn("Open", "safari") { [unowned self] in
      if let o = self.ui["url.out"] as? NSTextField, let u = URL(string: o.stringValue) { NSWorkspace.shared.open(u) }
    }
    let r = NSStackView(views: [clean, copy, open]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    let card = cardWrap(NSStackView(views: [row("Link", input), row("Clean link", out)]), inset: 12)
    return page("URL Cleaner", "Removes utm_*, fbclid, gclid and other tracking parameters.", status: st, [card, r])
  }
  func urlClean(_ st: NSTextField) {
    guard let inp = ui["url.in"] as? NSTextField, let out = ui["url.out"] as? NSTextField else { return }
    guard var comps = URLComponents(string: inp.stringValue.trimmingCharacters(in: .whitespaces)), comps.scheme != nil else {
      setStatus(st, "Enter a full URL", DANGER); return
    }
    let junk: Set<String> = ["fbclid", "gclid", "igshid", "mc_eid", "mc_cid", "ref", "ref_src", "yclid", "_hsenc", "_hsmi", "si", "feature"]
    comps.queryItems = comps.queryItems?.filter { item in
      let n = item.name.lowercased()
      return !n.hasPrefix("utm_") && !junk.contains(n)
    }
    if comps.queryItems?.isEmpty == true { comps.queryItems = nil }
    out.stringValue = comps.url?.absoluteString ?? ""
    setStatus(st, "● Cleaned")
  }

  // ---- JSON Formatter ----
  func buildJSON() -> NSStackView {
    let scroll = textView("json.tv", height: 210)
    let st = status("Ready")
    let fmt = btn("Pretty-print") { [unowned self] in self.jsonFormat(st) }
    let min = btn("Minify") { [unowned self] in self.jsonMinify(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let tv = self.ui["json.tv"] as? NSTextView { self.copyToPasteboard(tv.string); self.setStatus(st, "● Copied") }
    }
    let r = NSStackView(views: [fmt, min, copy]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    return page("JSON Formatter", "Pretty-print or minify JSON in place.", status: st, [scroll, r])
  }
  func jsonFormat(_ st: NSTextField) {
    guard let tv = ui["json.tv"] as? NSTextView, let d = tv.string.data(using: .utf8) else { return }
    do {
      let obj = try JSONSerialization.jsonObject(with: d)
      let out = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      tv.string = String(data: out, encoding: .utf8) ?? tv.string
      setStatus(st, "● Formatted")
    } catch { setStatus(st, "Invalid JSON", DANGER) }
  }
  func jsonMinify(_ st: NSTextField) {
    guard let tv = ui["json.tv"] as? NSTextView, let d = tv.string.data(using: .utf8) else { return }
    do {
      let obj = try JSONSerialization.jsonObject(with: d)
      let out = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
      tv.string = String(data: out, encoding: .utf8) ?? tv.string
      setStatus(st, "● Minified")
    } catch { setStatus(st, "Invalid JSON", DANGER) }
  }

  // ---- Text Stats ----
  func buildTextStats() -> NSStackView {
    let scroll = textView("stats.tv", height: 200)
    let tv = ui["stats.tv"] as! NSTextView
    let st = status("0 characters")
    let obs = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: tv, queue: .main) { [unowned self] _ in
      self.updateStats(st)
    }
    observers.append(obs)
    return page("Text Stats", "Counts characters, words and lines as you type.", status: st, [scroll])
  }
  func updateStats(_ st: NSTextField) {
    guard let tv = ui["stats.tv"] as? NSTextView else { return }
    let s = tv.string
    let chars = s.count
    let words = s.split { $0.isWhitespace || $0.isNewline }.count
    let lines = s.isEmpty ? 0 : s.components(separatedBy: .newlines).count
    setStatus(st, "\(chars) chars · \(words) words · \(lines) lines")
  }

  // ---- Password Generator ----
  func buildPassword() -> NSStackView {
    let st = status("Ready")
    let len = field("pw.len", "20", mono: true)
    let stepper = NSStepper()
    stepper.minValue = 6; stepper.maxValue = 64; stepper.doubleValue = 20
    stepper.target = self; stepper.action = #selector(pwLengthStep(_:))
    let sym = NSButton(checkboxWithTitle: "Include symbols", target: nil, action: nil)
    sym.state = .on; sym.font = .systemFont(ofSize: 12)
    ui["pw.sym"] = sym
    let out = NSTextField(); out.font = .monospacedSystemFont(ofSize: 14, weight: .medium); out.isEditable = false
    out.alignment = .center
    ui["pw.out"] = out
    let gen = primaryBtn("Generate") { [unowned self] in self.pwGenerate(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let o = self.ui["pw.out"] as? NSTextField, !o.stringValue.isEmpty { self.copyToPasteboard(o.stringValue); self.setStatus(st, "● Copied") }
    }
    let rowCard = cardWrap(NSStackView(views: [row("Length", NSStackView(views: [len, stepper])), sym, out]), inset: 12)
    return page("Password Generator", "Creates random passwords with letters, digits and optional symbols.", status: st, [rowCard, gen, copy])
  }
  @objc func pwLengthStep(_ s: NSStepper) {
    if let f = ui["pw.len"] as? NSTextField { f.stringValue = "\(Int(s.doubleValue))" }
  }
  func pwGenerate(_ st: NSTextField) {
    guard let f = ui["pw.len"] as? NSTextField, let symC = ui["pw.sym"] as? NSButton, let out = ui["pw.out"] as? NSTextField else { return }
    let n = max(6, min(64, Int(f.stringValue) ?? 20))
    let letters = "abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ"
    let digits = "23456789"
    let symbols = "!@#$%^&*-_=+?"
    let pool = letters + digits + (symC.state == .on ? symbols : "")
    var rng = SystemRandomNumberGenerator()
    out.stringValue = String((0..<n).map { _ in pool.randomElement(using: &rng)! })
    setStatus(st, "● Generated \(n) chars")
  }

  // ---- UUID Generator ----
  func buildUUID() -> NSStackView {
    let st = status("Ready")
    let count = NSPopUpButton(frame: .zero, pullsDown: false)
    count.addItems(withTitles: ["1 UUID", "5 UUIDs", "10 UUIDs"])
    ui["uuid.count"] = count
    let upper = NSButton(checkboxWithTitle: "Uppercase", target: nil, action: nil)
    upper.font = .systemFont(ofSize: 12)
    ui["uuid.upper"] = upper
    let scroll = textView("uuid.tv", height: 160)
    let gen = btn("Generate", "sparkles") { [unowned self] in self.uuidGenerate(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let tv = self.ui["uuid.tv"] as? NSTextView { self.copyToPasteboard(tv.string); self.setStatus(st, "● Copied") }
    }
    let r = NSStackView(views: [gen, copy]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    let card = cardWrap(NSStackView(views: [row("Count", count), upper]), inset: 12)
    return page("UUID Generator", "Generate random UUIDs.", status: st, [card, scroll, r])
  }
  func uuidGenerate(_ st: NSTextField) {
    guard let c = ui["uuid.count"] as? NSPopUpButton, let up = ui["uuid.upper"] as? NSButton, let tv = ui["uuid.tv"] as? NSTextView else { return }
    let n = [1, 5, 10][max(0, min(2, c.indexOfSelectedItem))]
    var lines: [String] = []
    for _ in 0..<n {
      let s = UUID().uuidString
      lines.append(up.state == .on ? s : s.lowercased())
    }
    tv.string = lines.joined(separator: "\n")
    setStatus(st, "● \(n) generated")
  }

  // ---- Hash Generator ----
  func buildHash() -> NSStackView {
    let st = status("Ready")
    let input = NSTextField(); input.placeholderString = "Text to hash"
    ui["hash.in"] = input
    let algo = NSPopUpButton(frame: .zero, pullsDown: false)
    algo.addItems(withTitles: ["SHA-256", "SHA-384", "SHA-512", "MD5"])
    ui["hash.algo"] = algo
    let out = NSTextField(); out.isEditable = false; out.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
    out.placeholderString = "Hash"
    ui["hash.out"] = out
    let go = btn("Hash", "lock.doc") { [unowned self] in self.hashDo(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let o = self.ui["hash.out"] as? NSTextField, !o.stringValue.isEmpty { self.copyToPasteboard(o.stringValue); self.setStatus(st, "● Copied") }
    }
    let r = NSStackView(views: [go, copy]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    let card = cardWrap(NSStackView(views: [row("Algorithm", algo), row("Text", input), row("Hash", out)]), inset: 12)
    return page("Hash Generator", "Hash text with SHA-256/384/512 or MD5.", status: st, [card, r])
  }
  func hashDo(_ st: NSTextField) {
    guard let input = ui["hash.in"] as? NSTextField, let algo = ui["hash.algo"] as? NSPopUpButton, let out = ui["hash.out"] as? NSTextField else { return }
    let d = Data(input.stringValue.utf8)
    switch algo.indexOfSelectedItem {
    case 1: out.stringValue = SHA384.hash(data: d).map { String(format: "%02x", $0) }.joined()
    case 2: out.stringValue = SHA512.hash(data: d).map { String(format: "%02x", $0) }.joined()
    case 3: out.stringValue = Insecure.MD5.hash(data: d).map { String(format: "%02x", $0) }.joined()
    default: out.stringValue = SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }
    setStatus(st, "● Hashed")
  }

  // ---- Lorem Ipsum ----
  func buildLorem() -> NSStackView {
    let st = status("Ready")
    let n = field("lorem.n", "2", mono: true)
    let stepper = NSStepper(); stepper.minValue = 1; stepper.maxValue = 8; stepper.doubleValue = 2
    stepper.target = self; stepper.action = #selector(loremStep(_:))
    let scroll = textView("lorem.tv", height: 190)
    let gen = btn("Generate", "doc.plaintext") { [unowned self] in self.loremDo(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let tv = self.ui["lorem.tv"] as? NSTextView { self.copyToPasteboard(tv.string); self.setStatus(st, "● Copied") }
    }
    let r = NSStackView(views: [gen, copy]); r.orientation = .horizontal; r.spacing = 6; r.distribution = .fillEqually
    let card = cardWrap(row("Paragraphs", NSStackView(views: [n, stepper])), inset: 12)
    loremDo(st)
    return page("Lorem Ipsum", "Generate placeholder text for mockups.", status: st, [card, scroll, r])
  }
  @objc func loremStep(_ s: NSStepper) { if let f = ui["lorem.n"] as? NSTextField { f.stringValue = "\(Int(s.doubleValue))" } }
  func loremDo(_ st: NSTextField) {
    guard let f = ui["lorem.n"] as? NSTextField, let tv = ui["lorem.tv"] as? NSTextView else { return }
    let n = max(1, min(8, Int(f.stringValue) ?? 2))
    let sentences = [
      "Lorem ipsum dolor sit amet, consectetur adipiscing elit.",
      "Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.",
      "Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris.",
      "Duis aute irure dolor in reprehenderit in voluptate velit esse cillum.",
      "Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia.",
      "Integer posuere erat a ante venenatis dapibus posuere velit aliquet."]
    var out: [String] = []
    for _ in 0..<n {
      out.append((0..<4).map { _ in sentences.randomElement()! }.joined(separator: " "))
    }
    tv.string = out.joined(separator: "\n\n")
    setStatus(st, "● \(n) paragraph\(n == 1 ? "" : "s")")
  }

  // ---- Calculator ----
  func buildCalculator() -> NSStackView {
    let st = status("Ready")
    let expr = NSTextField(); expr.placeholderString = "e.g. (12 + 8) * 3 / 4"
    expr.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    ui["calc.expr"] = expr
    let result = lbl("—", 28, .bold, INK)
    result.font = .monospacedDigitSystemFont(ofSize: 28, weight: .bold)
    ui["calc.res"] = result
    let go = primaryBtn("Calculate") { [unowned self] in self.calcDo(st) }
    let copy = btn("Copy", "doc.on.doc") { [unowned self] in
      if let r = self.ui["calc.res"] as? NSTextField, r.stringValue != "—" { self.copyToPasteboard(r.stringValue); self.setStatus(st, "● Copied") }
    }
    let card = cardWrap(NSStackView(views: [row("Expression", expr), result]), inset: 14)
    return page("Calculator", "Evaluate arithmetic expressions with NSExpression.", status: st, [card, go, copy])
  }
  func calcDo(_ st: NSTextField) {
    guard let e = ui["calc.expr"] as? NSTextField, let r = ui["calc.res"] as? NSTextField else { return }
    let s = e.stringValue.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return }
    if let v = calcEval(s) {
      r.stringValue = String(format: "%g", v)
      setStatus(st, "● Result")
    } else { setStatus(st, "Could not evaluate", DANGER) }
  }
  /// Safe recursive-descent evaluator (NSExpression(format:) raises on bad input).
  final class CalcEval {
    let s: [Character]
    var i = 0
    init(_ input: String) { s = Array(input.lowercased().filter { !$0.isWhitespace }) }
    func peek() -> Character? { i < s.count ? s[i] : nil }
    func expr() -> Double? {
      guard var v = term() else { return nil }
      while let c = peek(), c == "+" || c == "-" {
        i += 1; guard let r = term() else { return nil }
        v = c == "+" ? v + r : v - r
      }
      return v
    }
    func term() -> Double? {
      guard var v = unary() else { return nil }
      while let c = peek(), c == "*" || c == "/" || c == "%" {
        i += 1; guard let r = unary() else { return nil }
        if c == "*" { v *= r }
        else if c == "/" { if r == 0 { return nil }; v /= r }
        else { if r == 0 { return nil }; v = v.truncatingRemainder(dividingBy: r) }
      }
      return v
    }
    func unary() -> Double? {
      if let c = peek(), c == "-" { i += 1; guard let v = unary() else { return nil }; return -v }
      if let c = peek(), c == "+" { i += 1; return unary() }
      return power()
    }
    func power() -> Double? {
      guard let base = primary() else { return nil }
      if peek() == "^" { i += 1; guard let e = unary() else { return nil }; return pow(base, e) }
      return base
    }
    func primary() -> Double? {
      guard let c = peek() else { return nil }
      if c == "(" {
        i += 1; guard let v = expr() else { return nil }
        guard peek() == ")" else { return nil }; i += 1; return v
      }
      if c.isLetter {
        var name = ""
        while let ch = peek(), ch.isLetter { name.append(ch); i += 1 }
        if peek() == "(" {
          i += 1; guard let arg = expr() else { return nil }
          guard peek() == ")" else { return nil }; i += 1
          switch name {
          case "sqrt": return arg >= 0 ? arg.squareRoot() : nil
          case "abs": return abs(arg)
          case "sin": return sin(arg)
          case "cos": return cos(arg)
          case "tan": return tan(arg)
          case "log": return arg > 0 ? log10(arg) : nil
          case "ln": return arg > 0 ? log(arg) : nil
          case "exp": return exp(arg)
          default: return nil
          }
        }
        if name == "pi" { return Double.pi }
        return nil
      }
      var num = ""
      while let ch = peek(), ch.isNumber || ch == "." { num.append(ch); i += 1 }
      return Double(num)
    }
  }
  func calcEval(_ input: String) -> Double? {
    let e = CalcEval(input)
    guard let v = e.expr(), e.i == e.s.count, v.isFinite else { return nil }
    return v
  }

  // ---- Unit Converter ----

  func buildUnits() -> NSStackView {
    let cat = NSPopUpButton(frame: .zero, pullsDown: false)
    cat.addItems(withTitles: ["Length", "Weight", "Temperature", "Data"])
    cat.target = self; cat.action = #selector(unitCatChanged)
    let from = NSPopUpButton(frame: .zero, pullsDown: false)
    let to = NSPopUpButton(frame: .zero, pullsDown: false)
    from.target = self; from.action = #selector(unitCalc)
    to.target = self; to.action = #selector(unitCalc)
    let val = field("unit.val", "1", mono: true, width: 100)
    val.alignment = .left; val.target = self; val.action = #selector(unitCalc)
    let res = lbl("—", 22, .bold, INK)
    res.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
    ui["unit.cat"] = cat; ui["unit.from"] = from; ui["unit.to"] = to; ui["unit.val"] = val; ui["unit.res"] = res
    let st = status("Ready")
    unitCatChanged()
    let card = cardWrap(NSStackView(views: [row("Category", cat), row("From", from), row("To", to), row("Value", val), res]), inset: 12)
    return page("Unit Converter", "Convert length, weight, temperature and data sizes.", status: st, [card])
  }
  @objc func unitCatChanged() {
    guard let cat = ui["unit.cat"] as? NSPopUpButton, let from = ui["unit.from"] as? NSPopUpButton, let to = ui["unit.to"] as? NSPopUpButton else { return }
    let names: [String]
    switch cat.indexOfSelectedItem {
    case 1: names = ["kg", "g", "lb", "oz", "tonne"]
    case 2: names = ["°C", "°F", "K"]
    case 3: names = ["byte", "KB", "MB", "GB", "TB"]
    default: names = ["m", "km", "cm", "mm", "mile", "foot", "inch"]
    }
    from.removeAllItems(); from.addItems(withTitles: names)
    to.removeAllItems(); to.addItems(withTitles: names)
    if names.count > 1 { to.selectItem(at: 1) }
    unitCalc()
  }
  @objc func unitCalc() {
    guard let cat = ui["unit.cat"] as? NSPopUpButton, let from = ui["unit.from"] as? NSPopUpButton,
          let to = ui["unit.to"] as? NSPopUpButton, let val = ui["unit.val"] as? NSTextField,
          let res = ui["unit.res"] as? NSTextField else { return }
    let v = Double(val.stringValue) ?? 0
    let f = from.titleOfSelectedItem ?? "", t = to.titleOfSelectedItem ?? ""
    var out: Double
    if cat.indexOfSelectedItem == 2 {
      let c: Double
      switch f { case "°F": c = (v - 32) * 5 / 9; case "K": c = v - 273.15; default: c = v }
      switch t { case "°F": out = c * 9 / 5 + 32; case "K": out = c + 273.15; default: out = c }
    } else {
      let map = unitDefs[cat.titleOfSelectedItem ?? ""] ?? [:]
      let fv = map[f] ?? 1, tv = map[t] ?? 1
      out = v * fv / tv
    }
    res.stringValue = String(format: "%g %@ = %g %@", v, f, out, t)
  }

  // ---- Random & Dice ----
  func buildRandom() -> NSStackView {
    let st = status("Ready")
    let lo = field("rnd.lo", "1", mono: true), hi = field("rnd.hi", "100", mono: true)
    let dice = NSPopUpButton(frame: .zero, pullsDown: false)
    dice.addItems(withTitles: ["d6", "d20", "2d6", "d100"])
    ui["rnd.dice"] = dice
    let res = lbl("—", 26, .bold, INK)
    res.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
    ui["rnd.res"] = res
    let rollN = primaryBtn("Random Number") { [unowned self] in self.rollNumber(st) }
    let rollD = btn("Roll Dice", "dice") { [unowned self] in self.rollDice(st) }
    let card = cardWrap(NSStackView(views: [row("Minimum", lo), row("Maximum", hi), row("Dice", dice), res]), inset: 12)
    return page("Random & Dice", "Pick a random number in a range or roll dice.", status: st, [card, rollN, rollD])
  }
  func rollNumber(_ st: NSTextField) {
    guard let lo = ui["rnd.lo"] as? NSTextField, let hi = ui["rnd.hi"] as? NSTextField, let res = ui["rnd.res"] as? NSTextField else { return }
    let a = Int(lo.stringValue) ?? 1, b = Int(hi.stringValue) ?? 100
    guard a <= b else { setStatus(st, "Min must be ≤ max", DANGER); return }
    res.stringValue = "\(Int.random(in: a...b))"
    setStatus(st, "● Rolled")
  }
  func rollDice(_ st: NSTextField) {
    guard let dice = ui["rnd.dice"] as? NSPopUpButton, let res = ui["rnd.res"] as? NSTextField else { return }
    let v: Int
    switch dice.indexOfSelectedItem {
    case 1: v = Int.random(in: 1...20)
    case 2: v = Int.random(in: 1...6) + Int.random(in: 1...6)
    case 3: v = Int.random(in: 1...100)
    default: v = Int.random(in: 1...6)
    }
    res.stringValue = "\(v)"
    setStatus(st, "● \(dice.titleOfSelectedItem ?? "d6") → \(v)")
  }
}

// MARK: - Timers, Monitors, Input, Utilities

extension ToolKit {

  // ---- Stopwatch ----
  func buildStopwatch() -> NSStackView {
    let st = status("Stopped")
    let display = lbl("00:00.00", 34, .bold, INK)
    display.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
    display.alignment = .center
    ui["sw.label"] = display
    ui["sw.running"] = false
    ui["sw.acc"] = 0.0
    ui["sw.start"] = Date()
    let start = primaryBtn("Start") { [unowned self] in self.swToggle(st) }
    let reset = btn("Reset", "arrow.counterclockwise") { [unowned self] in self.swReset(st) }
    ui["sw.btn"] = start
    let r = NSStackView(views: [start, reset]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    r.heightAnchor.constraint(equalToConstant: 34).isActive = true
    let dispStack = NSStackView(views: [display])
    dispStack.orientation = .vertical; dispStack.alignment = .centerX
    display.widthAnchor.constraint(equalTo: dispStack.widthAnchor).isActive = true
    let card = cardWrap(dispStack, inset: 16)
    let t = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [unowned self] _ in self.swTick() }
    timers["sw"] = t
    return page("Stopwatch", "Time anything — start, stop and reset.", status: st, [card, r])
  }
  func swTick() {
    guard (ui["sw.running"] as? Bool) == true, let d = ui["sw.label"] as? NSTextField else { return }
    let acc = ui["sw.acc"] as? Double ?? 0
    let start = ui["sw.start"] as? Date ?? Date()
    d.stringValue = fmtTime(acc + Date().timeIntervalSince(start))
  }
  func fmtTime(_ t: TimeInterval) -> String {
    let m = Int(t) / 60, s = Int(t) % 60, c = Int((t - floor(t)) * 100)
    return String(format: "%02d:%02d.%02d", m, s, c)
  }
  func swToggle(_ st: NSTextField) {
    let running = (ui["sw.running"] as? Bool) ?? false
    if running {
      let acc = ui["sw.acc"] as? Double ?? 0
      let start = ui["sw.start"] as? Date ?? Date()
      ui["sw.acc"] = acc + Date().timeIntervalSince(start)
      ui["sw.running"] = false
      (ui["sw.btn"] as? NSButton)?.title = "Start"
      setStatus(st, "Stopped")
    } else {
      ui["sw.start"] = Date()
      ui["sw.running"] = true
      (ui["sw.btn"] as? NSButton)?.title = "Stop"
      setStatus(st, "● Running")
    }
  }
  func swReset(_ st: NSTextField) {
    ui["sw.running"] = false
    ui["sw.acc"] = 0.0
    (ui["sw.label"] as? NSTextField)?.stringValue = "00:00.00"
    (ui["sw.btn"] as? NSButton)?.title = "Start"
    setStatus(st, "Reset")
  }

  // ---- Countdown Timer ----
  func buildCountdown() -> NSStackView {
    let st = status("Ready")
    let mins = field("cd.m", "5", mono: true)
    let secs = field("cd.s", "0", mono: true)
    let display = lbl("05:00", 34, .bold, INK)
    display.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
    display.alignment = .center
    ui["cd.label"] = display
    ui["cd.running"] = false
    let start = primaryBtn("Start") { [unowned self] in self.cdToggle(st) }
    ui["cd.btn"] = start
    let reset = btn("Reset", "arrow.counterclockwise") { [unowned self] in self.cdReset(st) }
    let r = NSStackView(views: [start, reset]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    r.heightAnchor.constraint(equalToConstant: 34).isActive = true
    let card = cardWrap(NSStackView(views: [row("Minutes", mins), row("Seconds", secs), display]), inset: 14)
    let t = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [unowned self] _ in self.cdTick(st) }
    timers["cd"] = t
    return page("Countdown Timer", "Counts down and beeps when the time is up.", status: st, [card, r])
  }
  func cdToggle(_ st: NSTextField) {
    let running = (ui["cd.running"] as? Bool) ?? false
    if running {
      let left = max(0, (ui["cd.end"] as? Date ?? Date()).timeIntervalSinceNow)
      ui["cd.pausedLeft"] = left
      ui["cd.running"] = false
      (ui["cd.btn"] as? NSButton)?.title = "Start"
      setStatus(st, "Paused")
      return
    }
    var left = 0.0
    if let p = ui["cd.pausedLeft"] as? Double, p > 0 {
      left = p
    } else {
      let m = Int((ui["cd.m"] as? NSTextField)?.stringValue ?? "0") ?? 0
      let s = Int((ui["cd.s"] as? NSTextField)?.stringValue ?? "0") ?? 0
      left = Double(max(0, m * 60 + s))
    }
    guard left > 0 else { NSSound.beep(); return }
    ui["cd.end"] = Date().addingTimeInterval(left)
    ui["cd.pausedLeft"] = nil
    ui["cd.running"] = true
    (ui["cd.btn"] as? NSButton)?.title = "Stop"
    setStatus(st, "● Running")
  }
  func cdReset(_ st: NSTextField) {
    ui["cd.running"] = false
    ui["cd.end"] = nil
    ui["cd.pausedLeft"] = nil
    let m = Int((ui["cd.m"] as? NSTextField)?.stringValue ?? "0") ?? 0
    let s = Int((ui["cd.s"] as? NSTextField)?.stringValue ?? "0") ?? 0
    (ui["cd.label"] as? NSTextField)?.stringValue = String(format: "%02d:%02d", m, s)
    (ui["cd.btn"] as? NSButton)?.title = "Start"
    setStatus(st, "Ready")
  }
  func cdTick(_ st: NSTextField) {
    guard (ui["cd.running"] as? Bool) == true, let label = ui["cd.label"] as? NSTextField,
          let end = ui["cd.end"] as? Date else { return }
    let left = end.timeIntervalSinceNow
    if left <= 0 {
      ui["cd.running"] = false
      ui["cd.end"] = nil
      label.stringValue = "00:00"
      (ui["cd.btn"] as? NSButton)?.title = "Start"
      setStatus(st, "● Time's up!", DANGER)
      NSSound.beep(); NSSound.beep()
      return
    }
    label.stringValue = String(format: "%02d:%02d", Int(left) / 60, Int(left) % 60)
    setStatus(st, "● \(Int(left))s left")
  }

  // ---- Pomodoro ----
  func buildPomodoro() -> NSStackView {
    let st = status("Ready")
    let work = NSPopUpButton(frame: .zero, pullsDown: false)
    work.addItems(withTitles: ["15 minutes", "25 minutes", "45 minutes", "50 minutes"]); work.selectItem(at: 1)
    let brk = NSPopUpButton(frame: .zero, pullsDown: false)
    brk.addItems(withTitles: ["5 minutes", "10 minutes"])
    ui["pom.work"] = work; ui["pom.brk"] = brk
    let phase = lbl("Focus", 13, .semibold, ACCENT)
    phase.alignment = .center
    let display = lbl("25:00", 34, .bold, INK)
    display.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
    display.alignment = .center
    ui["pom.phase"] = phase; ui["pom.label"] = display
    ui["pom.running"] = false; ui["pom.isBreak"] = false; ui["pom.cycles"] = 0
    let start = primaryBtn("Start") { [unowned self] in self.pomToggle(st) }
    let reset = btn("Reset", "arrow.counterclockwise") { [unowned self] in self.pomReset() }
    ui["pom.btn"] = start
    let r = NSStackView(views: [start, reset]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    r.heightAnchor.constraint(equalToConstant: 34).isActive = true
    let card = cardWrap(NSStackView(views: [row("Focus length", work), row("Break length", brk), phase, display]), inset: 14)
    let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [unowned self] _ in self.pomTick(st) }
    timers["pom"] = t
    return page("Pomodoro", "Focus sessions with short breaks in between.", status: st, [card, r])
  }
  func pomToggle(_ st: NSTextField) {
    let running = (ui["pom.running"] as? Bool) ?? false
    if running {
      ui["pom.running"] = false
      (ui["pom.btn"] as? NSButton)?.title = "Start"
      setStatus(st, "Paused")
      return
    }
    if ui["pom.end"] == nil {
      let mins = [15, 25, 45, 50][max(0, min(3, (ui["pom.work"] as? NSPopUpButton)?.indexOfSelectedItem ?? 1))]
      ui["pom.end"] = Date().addingTimeInterval(Double(mins) * 60)
    }
    ui["pom.running"] = true
    (ui["pom.btn"] as? NSButton)?.title = "Stop"
    setStatus(st, "● Running")
  }
  func pomReset() {
    ui["pom.running"] = false; ui["pom.isBreak"] = false; ui["pom.end"] = nil; ui["pom.cycles"] = 0
    (ui["pom.btn"] as? NSButton)?.title = "Start"
    let mins = [15, 25, 45, 50][max(0, min(3, (ui["pom.work"] as? NSPopUpButton)?.indexOfSelectedItem ?? 1))]
    (ui["pom.phase"] as? NSTextField)?.stringValue = "Focus"
    (ui["pom.phase"] as? NSTextField)?.textColor = ACCENT
    (ui["pom.label"] as? NSTextField)?.stringValue = String(format: "%02d:00", mins)
  }
  func pomTick(_ st: NSTextField) {
    guard let label = ui["pom.label"] as? NSTextField else { return }
    if (ui["pom.running"] as? Bool) != true { return }
    let end = ui["pom.end"] as? Date ?? Date()
    let left = end.timeIntervalSinceNow
    if left <= 0 {
      NSSound.beep()
      let isBreak = (ui["pom.isBreak"] as? Bool) ?? false
      if isBreak {
        ui["pom.isBreak"] = false
        let mins = [15, 25, 45, 50][max(0, min(3, (ui["pom.work"] as? NSPopUpButton)?.indexOfSelectedItem ?? 1))]
        ui["pom.end"] = Date().addingTimeInterval(Double(mins) * 60)
        (ui["pom.phase"] as? NSTextField)?.stringValue = "Focus"
        (ui["pom.phase"] as? NSTextField)?.textColor = ACCENT
      } else {
        ui["pom.isBreak"] = true
        ui["pom.cycles"] = ((ui["pom.cycles"] as? Int) ?? 0) + 1
        let mins = [5, 10][max(0, min(1, (ui["pom.brk"] as? NSPopUpButton)?.indexOfSelectedItem ?? 0))]
        ui["pom.end"] = Date().addingTimeInterval(Double(mins) * 60)
        (ui["pom.phase"] as? NSTextField)?.stringValue = "Break"
        (ui["pom.phase"] as? NSTextField)?.textColor = NSColor.systemGreen
      }
      return
    }
    label.stringValue = String(format: "%02d:%02d", Int(left) / 60, Int(left) % 60)
  }

  // ---- CPU & Memory ----
  func buildCPUMem() -> NSStackView {
    let st = status("Live")
    let cpu = lbl("—", 26, .bold, INK); cpu.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
    let mem = lbl("—", 18, .semibold, INK); mem.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
    ui["cm.cpu"] = cpu; ui["cm.mem"] = mem
    let card = cardWrap(NSStackView(views: [lbl("CPU load", 11.5, .medium, MUTED), cpu, lbl("Memory", 11.5, .medium, MUTED), mem]), inset: 14)
    let upd = { [unowned self] in self.cpumemUpdate() }
    let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in upd() }
    timers["cm"] = t
    upd()
    return page("CPU & Memory", "Live system load and memory usage.", status: st, [card])
  }
  func cpumemUpdate() {
    var loads = [Double](repeating: 0, count: 3)
    getloadavg(&loads, 3)
    let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
    let pct = min(999, loads[0] / max(1, cores) * 100)
    (ui["cm.cpu"] as? NSTextField)?.stringValue = String(format: "%.0f%%  (load %.2f)", pct, loads[0])
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) { p in
      p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    let total = Double(ProcessInfo.processInfo.physicalMemory)
    if kr == KERN_SUCCESS {
      let page = Double(vm_kernel_page_size)
      let used = (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
      (ui["cm.mem"] as? NSTextField)?.stringValue = String(format: "%.1f / %.1f GB  (%.0f%%)", used / 1_073_741_824, total / 1_073_741_824, used / total * 100)
    } else {
      (ui["cm.mem"] as? NSTextField)?.stringValue = String(format: "%.1f GB total", total / 1_073_741_824)
    }
  }

  // ---- Disk Usage ----
  func buildDisk() -> NSStackView {
    let st = status("Live")
    let used = lbl("—", 24, .bold, INK); used.font = .monospacedDigitSystemFont(ofSize: 24, weight: .bold)
    let free = lbl("—", 15, .medium, MUTED)
    ui["disk.used"] = used; ui["disk.free"] = free
    let bar = BarView(); bar.translatesAutoresizingMaskIntoConstraints = false; bar.heightAnchor.constraint(equalToConstant: 6).isActive = true
    ui["disk.bar"] = bar
    let upd = { [unowned self] in self.diskUpdate() }
    let t = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in upd() }
    timers["disk"] = t
    upd()
    let card = cardWrap(NSStackView(views: [lbl("Startup disk", 11.5, .medium, MUTED), used, bar, free]), inset: 14)
    return page("Disk Usage", "Free and used space on the startup disk.", status: st, [card])
  }
  func diskUpdate() {
    let url = URL(fileURLWithPath: "/")
    guard let vals = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
          let total = vals.volumeTotalCapacity else { return }
    let avail = vals.volumeAvailableCapacityForImportantUsage ?? 0
    let tot = Double(total), used = tot - Double(avail)
    (ui["disk.used"] as? NSTextField)?.stringValue = String(format: "%.0f GB used of %.0f GB", used / 1_073_741_824, tot / 1_073_741_824)
    (ui["disk.free"] as? NSTextField)?.stringValue = String(format: "%.0f GB free", Double(avail) / 1_073_741_824)
    (ui["disk.bar"] as? BarView)?.fraction = CGFloat(used / max(1, tot))
  }

  // ---- Battery ----
  func buildBattery() -> NSStackView {
    let st = status("Live")
    let pct = lbl("—", 30, .bold, INK); pct.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
    let state = lbl("—", 13, .medium, MUTED)
    ui["bat.pct"] = pct; ui["bat.state"] = state
    let upd = { [unowned self] in self.batteryUpdate() }
    let t = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in upd() }
    timers["bat"] = t
    upd()
    let card = cardWrap(NSStackView(views: [pct, state]), inset: 14)
    return page("Battery", "Battery level and charging state.", status: st, [card])
  }
  func batteryUpdate() {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return }
    guard let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef], !list.isEmpty else {
      (ui["bat.pct"] as? NSTextField)?.stringValue = "—"
      (ui["bat.state"] as? NSTextField)?.stringValue = "No battery (desktop Mac)"
      return
    }
    for ps in list {
      guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
      guard let cap = desc[kIOPSCurrentCapacityKey] as? Int, let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
      let p = Int(Double(cap) / Double(max) * 100)
      let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
      (ui["bat.pct"] as? NSTextField)?.stringValue = "\(p)%"
      (ui["bat.state"] as? NSTextField)?.stringValue = charging ? "Charging" : "On battery"
      return
    }
  }

  // ---- Network Info ----
  func buildNetwork() -> NSStackView {
    let st = status("Ready")
    let host = lbl("—", 14, .semibold, INK)
    let ips = lbl("—", 12, .regular, MUTED)
    ips.maximumNumberOfLines = 6; ips.lineBreakMode = .byWordWrapping
    ui["net.host"] = host; ui["net.ips"] = ips
    let refresh = btn("Refresh", "arrow.clockwise") { [unowned self] in self.networkUpdate() }
    let card = cardWrap(NSStackView(views: [lbl("Host", 11.5, .medium, MUTED), host, lbl("Addresses", 11.5, .medium, MUTED), ips]), inset: 14)
    networkUpdate()
    return page("Network Info", "Local IP addresses and hostname — no internet needed.", status: st, [card, refresh])
  }
  func networkUpdate() {
    (ui["net.host"] as? NSTextField)?.stringValue = ProcessInfo.processInfo.hostName
    var out: [(String, String)] = []
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
    for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
      let flags = Int32(ptr.pointee.ifa_flags)
      guard let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
      guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING), (flags & IFF_LOOPBACK) == 0 else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
        out.append((String(cString: ptr.pointee.ifa_name), String(cString: host)))
      }
    }
    freeifaddrs(ifaddr)
    (ui["net.ips"] as? NSTextField)?.stringValue = out.isEmpty ? "No active IPv4 interface" : out.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
  }

  // ---- Open Ports ----
  func buildPorts() -> NSStackView {
    let st = status("Ready")
    let scroll = textView("ports.tv", height: 300)
    let tv = ui["ports.tv"] as! NSTextView
    tv.isEditable = false
    let refresh = btn("Refresh", "arrow.clockwise") { [unowned self] in self.portsUpdate(st) }
    portsUpdate(st)
    return page("Open Ports", "TCP ports listening on this Mac (via lsof).", status: st, [scroll, refresh])
  }
  func portsUpdate(_ st: NSTextField) {
    let out = runOut("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"])
    let lines = out.components(separatedBy: "\n").filter { !$0.isEmpty }
    (ui["ports.tv"] as? NSTextView)?.string = lines.isEmpty ? "No listening TCP ports found." : lines.joined(separator: "\n")
    setStatus(st, "● \(max(0, lines.count - 1)) listeners")
  }

  // ---- Uptime ----
  func buildUptime() -> NSStackView {
    let st = status("Live")
    let up = lbl("—", 24, .bold, INK); up.font = .monospacedDigitSystemFont(ofSize: 24, weight: .bold)
    let since = lbl("—", 13, .medium, MUTED)
    ui["up.time"] = up; ui["up.since"] = since
    let upd = { [unowned self] in self.uptimeUpdate() }
    let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in upd() }
    timers["up"] = t
    upd()
    let card = cardWrap(NSStackView(views: [up, since]), inset: 14)
    return page("Uptime", "How long your Mac has been awake.", status: st, [card])
  }
  func uptimeUpdate() {
    let t = ProcessInfo.processInfo.systemUptime
    let d = Int(t) / 86400, h = (Int(t) % 86400) / 3600, m = (Int(t) % 3600) / 60, s = Int(t) % 60
    (ui["up.time"] as? NSTextField)?.stringValue = d > 0 ? "\(d)d \(h)h \(m)m" : "\(h)h \(m)m \(s)s"
    let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
    (ui["up.since"] as? NSTextField)?.stringValue = "Awake since " + f.string(from: Date().addingTimeInterval(-t))
  }

  // ---- Top Processes ----
  func buildTopProc() -> NSStackView {
    let st = status("Ready")
    let scroll = textView("top.tv", height: 310)
    (ui["top.tv"] as? NSTextView)?.isEditable = false
    let refresh = btn("Refresh", "arrow.clockwise") { [unowned self] in self.topProcUpdate(st) }
    topProcUpdate(st)
    return page("Top Processes", "Processes using the most CPU right now.", status: st, [scroll, refresh])
  }
  func topProcUpdate(_ st: NSTextField) {
    let out = runOut("/bin/ps", ["-A", "-o", "%cpu=,comm=", "-r"])
    let lines = out.components(separatedBy: "\n").filter { !$0.isEmpty }.prefix(14)
    var rowsOut: [String] = []
    for l in lines {
      let trimmed = l.trimmingCharacters(in: .whitespaces)
      guard let sp = trimmed.firstIndex(of: " ") else { continue }
      let cpu = String(trimmed[..<sp])
      let cmd = String(trimmed[sp...]).trimmingCharacters(in: .whitespaces)
      let name = (cmd as NSString).lastPathComponent
      rowsOut.append(String(format: "%6@%%  %@", cpu as NSString, name))
    }
    (ui["top.tv"] as? NSTextView)?.string = rowsOut.joined(separator: "\n")
    setStatus(st, "● \(rowsOut.count) processes")
  }

  // ---- Mouse Jiggler ----
  func buildJiggler() -> NSStackView {
    let st = status("Stopped")
    let interval = field("jig.sec", "5", mono: true)
    let start = primaryBtn("Start") { [unowned self] in self.jigToggle(st) }
    ui["jig.btn"] = start
    ui["jig.running"] = false
    ui["jig.dir"] = 1.0
    let card = cardWrap(NSStackView(views: [row("Interval (seconds)", NSStackView(views: [interval, lbl("s", 12, .regular, MUTED)])), start]), inset: 14)
    let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [unowned self] _ in self.jigTick() }
    timers["jig"] = t
    return page("Mouse Jiggler", "Nudges the pointer 1 px back and forth at your interval so the Mac looks active.", status: st, [card])
  }
  func jigToggle(_ st: NSTextField) {
    let running = (ui["jig.running"] as? Bool) ?? false
    ui["jig.running"] = !running
    (ui["jig.btn"] as? NSButton)?.title = running ? "Start" : "Stop"
    ui["jig.last"] = Date()
    setStatus(st, running ? "Stopped" : "● Jiggling", running ? MUTED : ACCENT)
  }
  func jigTick() {
    guard (ui["jig.running"] as? Bool) == true else { return }
    let secs = Double((ui["jig.sec"] as? NSTextField)?.stringValue ?? "5") ?? 5
    let last = ui["jig.last"] as? Date ?? Date()
    guard Date().timeIntervalSince(last) >= max(1, secs) else { return }
    ui["jig.last"] = Date()
    let dir = ui["jig.dir"] as? Double ?? 1
    ui["jig.dir"] = -dir
    let loc = NSEvent.mouseLocation
    let h = NSScreen.screens.first?.frame.height ?? 900
    let pt = CGPoint(x: loc.x + dir, y: h - loc.y)
    CGWarpMouseCursorPosition(pt)
  }

  // ---- Window Snapper ----
  func buildSnap() -> NSStackView {
    let st = status("Ready")
    let bL = btn("Left Half", "rectangle.leadinghalf.inset.filled") { [unowned self] in self.snapWindow(0, st) }
    let bR = btn("Right Half", "rectangle.trailinghalf.inset.filled") { [unowned self] in self.snapWindow(1, st) }
    let bF = btn("Fill Screen", "rectangle.fill") { [unowned self] in self.snapWindow(2, st) }
    let bC = btn("Center", "rectangle.center.inset.filled") { [unowned self] in self.snapWindow(3, st) }
    let bTL = btn("Top Left", "rectangle.inset.filled") { [unowned self] in self.snapWindow(4, st) }
    let bTR = btn("Top Right", "rectangle.inset.filled") { [unowned self] in self.snapWindow(5, st) }
    let bBL = btn("Bottom Left", "rectangle.inset.filled") { [unowned self] in self.snapWindow(6, st) }
    let bBR = btn("Bottom Right", "rectangle.inset.filled") { [unowned self] in self.snapWindow(7, st) }
    let bLT = btn("Left Third", "rectangle.leadinghalf.inset.filled") { [unowned self] in self.snapWindow(8, st) }
    let bRT = btn("Right Third", "rectangle.trailinghalf.inset.filled") { [unowned self] in self.snapWindow(9, st) }
    let r1 = NSStackView(views: [bL, bR]); r1.orientation = .horizontal; r1.spacing = 8; r1.distribution = .fillEqually
    let r2 = NSStackView(views: [bF, bC]); r2.orientation = .horizontal; r2.spacing = 8; r2.distribution = .fillEqually
    let r3 = NSStackView(views: [bTL, bTR]); r3.orientation = .horizontal; r3.spacing = 8; r3.distribution = .fillEqually
    let r4 = NSStackView(views: [bBL, bBR]); r4.orientation = .horizontal; r4.spacing = 8; r4.distribution = .fillEqually
    let r5 = NSStackView(views: [bLT, bRT]); r5.orientation = .horizontal; r5.spacing = 8; r5.distribution = .fillEqually
    let card = cardWrap(NSStackView(views: [r1, r2, r3, r4, r5]), inset: 12)
    return page("Window Snapper", "Moves the frontmost window to halves, corners, thirds, full screen or center. Needs Accessibility.", status: st, [card])
  }
  func snapWindow(_ mode: Int, _ st: NSTextField) {
    guard AXIsProcessTrusted() else { setStatus(st, "Needs Accessibility", DANGER); return }
    guard let front = NSWorkspace.shared.frontmostApplication else { return }
    let ax = AXUIElementCreateApplication(front.processIdentifier)
    var winRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
          let w = winRef else { setStatus(st, "No focused window", DANGER); return }
    guard CFGetTypeID(w) == AXUIElementGetTypeID() else { setStatus(st, "No focused window", DANGER); return }
    let win = unsafeBitCast(w, to: AXUIElement.self)
    var sizeRef: CFTypeRef?
    AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef)
    var curSize = CGSize(width: 800, height: 600)
    if let s = sizeRef, CFGetTypeID(s) == AXValueGetTypeID() {
      AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &curSize)
    }
    guard let mainScreen = NSScreen.screens.first else { setStatus(st, "No display", DANGER); return }
    let screen = NSScreen.main ?? mainScreen
    let vf = screen.visibleFrame, H = mainScreen.frame.height
    let target: NSRect
    switch mode {
    case 0: target = NSRect(x: vf.minX, y: vf.minY, width: vf.width / 2, height: vf.height)
    case 1: target = NSRect(x: vf.midX, y: vf.minY, width: vf.width / 2, height: vf.height)
    case 2: target = vf
    case 4: target = NSRect(x: vf.minX, y: vf.midY, width: vf.width / 2, height: vf.height / 2)
    case 5: target = NSRect(x: vf.midX, y: vf.midY, width: vf.width / 2, height: vf.height / 2)
    case 6: target = NSRect(x: vf.minX, y: vf.minY, width: vf.width / 2, height: vf.height / 2)
    case 7: target = NSRect(x: vf.midX, y: vf.minY, width: vf.width / 2, height: vf.height / 2)
    case 8: target = NSRect(x: vf.minX, y: vf.minY, width: vf.width / 3, height: vf.height)
    case 9: target = NSRect(x: vf.maxX - vf.width / 3, y: vf.minY, width: vf.width / 3, height: vf.height)
    default: target = NSRect(x: vf.midX - curSize.width / 2, y: vf.midY - curSize.height / 2, width: curSize.width, height: curSize.height)
    }
    var point = CGPoint(x: target.minX, y: H - target.maxY)
    var size = CGSize(width: target.width, height: target.height)
    if let pv = AXValueCreate(.cgPoint, &point), let sv = AXValueCreate(.cgSize, &size) {
      AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pv)
      AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sv)
      setStatus(st, "● Snapped")
    }
  }

  // ---- Screenshot ----
  func buildScreenshot() -> NSStackView {
    let st = status("Ready")
    ui["shot.status"] = st
    let copyCheck = NSButton(checkboxWithTitle: "Copy to clipboard (otherwise saves to Desktop)", target: nil, action: nil)
    copyCheck.state = .on
    copyCheck.font = .systemFont(ofSize: 12)
    ui["shot.copy"] = copyCheck
    let region = btn("Region", "viewfinder") { [unowned self] in self.captureShot(0, st) }
    let window = btn("Window", "macwindow") { [unowned self] in self.captureShot(1, st) }
    let full = btn("Full Screen", "display") { [unowned self] in self.captureShot(2, st) }
    let row = NSStackView(views: [region, window, full])
    row.orientation = .horizontal; row.spacing = 6; row.distribution = .fillEqually
    row.heightAnchor.constraint(equalToConstant: 32).isActive = true
    let inner = NSStackView(views: [row, copyCheck])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 10
    inner.widthAnchor.constraint(equalToConstant: 380).isActive = true
    row.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
    return page("Screenshot", "Capture a screen region, a window or the whole display.", status: st, [cardWrap(inner)])
  }
  func captureShot(_ mode: Int, _ st: NSTextField) {
    let copy = (ui["shot.copy"] as? NSButton)?.state == .on
    let fm = FileManager.default
    let dir = fm.urls(for: .desktopDirectory, in: .userDomainMask).first ?? fm.homeDirectoryForCurrentUser
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let path = dir.appendingPathComponent("Screenshot \(f.string(from: Date())).png").path
    var args: [String] = []
    if mode == 0 { args = ["-i"] }
    else if mode == 1 { args = ["-i", "-w"] }
    else { args = ["-x"] }
    args.append(copy ? "-c" : path)
    setStatus(st, "Capturing…")
    NSApp.hide(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = args
      p.terminationHandler = { proc in
        DispatchQueue.main.async {
          if proc.terminationStatus == 0 {
            self.setStatus(st, copy ? "● Copied to clipboard" : "● Saved to Desktop")
            if !copy { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
          } else {
            self.setStatus(st, "Cancelled", MUTED)
          }
          NSApp.unhide(nil)
          self.app?.window.makeKeyAndOrderFront(nil)
          NSApp.activate(ignoringOtherApps: true)
        }
      }
      do { try p.run() } catch { self.setStatus(st, "screencapture failed", DANGER); NSApp.unhide(nil) }
    }
  }

  // ---- Plain Text Paste ----
  func buildPlainPaste() -> NSStackView {
    let st = status("Ready")
    let preview = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 110))
    preview.isEditable = false; preview.isRichText = false
    preview.font = .systemFont(ofSize: 12.5); preview.textColor = INK
    preview.drawsBackground = true; preview.backgroundColor = NSColor(white: 1, alpha: 0.07)
    preview.wantsLayer = true; preview.layer?.cornerRadius = 8
    preview.layer?.borderWidth = 1; preview.layer?.borderColor = HAIR.cgColor
    preview.layer?.masksToBounds = true; preview.textContainerInset = NSSize(width: 4, height: 6)
    preview.autoresizingMask = [.width]; preview.isVerticallyResizable = true
    ui["plain.tv"] = preview
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = preview
    scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
    let refresh = btn("Show Clipboard", "eye") { [unowned self] in self.plainRefresh(st) }
    let strip = btn("Strip Formatting", "scissors") { [unowned self] in self.plainStrip(st) }
    let row = NSStackView(views: [refresh, strip])
    row.orientation = .horizontal; row.spacing = 8; row.distribution = .fillEqually
    row.heightAnchor.constraint(equalToConstant: 32).isActive = true
    plainRefresh(st)
    return page("Plain Text Paste", "Removes fonts, colours and images from copied text. After stripping, paste with ⌘V as usual.", status: st, [scroll, row])
  }
  func plainRefresh(_ st: NSTextField) {
    let s = NSPasteboard.general.string(forType: .string) ?? ""
    (ui["plain.tv"] as? NSTextView)?.string = s
    setStatus(st, s.isEmpty ? "Clipboard has no text" : "● \(s.count) characters on clipboard")
  }
  func plainStrip(_ st: NSTextField) {
    let pb = NSPasteboard.general
    guard let s = pb.string(forType: .string), !s.isEmpty else { NSSound.beep(); setStatus(st, "Clipboard has no text", DANGER); return }
    pb.clearContents()
    pb.setString(s, forType: .string)
    (ui["plain.tv"] as? NSTextView)?.string = s
    setStatus(st, "● Plain text copied — paste with ⌘V")
  }

  // ---- Image Compress ----
  func buildImageTool() -> NSStackView {
    let st = status("Ready")
    ui["img.url"] = ""
    let pathLabel = lbl("No image selected", 11.5, .regular, MUTED)
    pathLabel.lineBreakMode = .byTruncatingMiddle
    ui["img.label"] = pathLabel
    let choose = btn("Choose Image…", "folder") { [unowned self] in self.imageChoose(st) }
    let quality = field("img.q", "70", mono: true)
    let maxW = field("img.w", "0", mono: true)
    let compress = btn("Compress to JPEG", "arrow.down.right.and.arrow.up.left") { [unowned self] in self.imageCompress(st) }
    let btnRow = NSStackView(views: [choose, compress])
    btnRow.orientation = .horizontal; btnRow.spacing = 8; btnRow.distribution = .fillEqually
    btnRow.heightAnchor.constraint(equalToConstant: 32).isActive = true
    let qRow = row("JPEG quality (1–100)", quality)
    let wRow = row("Max width px (0 = keep)", maxW)
    let inner = NSStackView(views: [pathLabel, btnRow, qRow, wRow])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 8
    for v in [pathLabel, btnRow, qRow, wRow] as [NSView] {
      v.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
    }
    return page("Image Compress", "Compress or resize a PNG, JPEG, HEIC or TIFF to a smaller JPEG next to the original.", status: st, [cardWrap(inner)])
  }
  func imageChoose(_ st: NSTextField) {
    let p = NSOpenPanel()
    p.allowedFileTypes = ["png", "jpg", "jpeg", "heic", "tiff", "bmp", "gif"]
    p.allowsMultipleSelection = false
    if p.runModal() == .OK, let u = p.url {
      ui["img.url"] = u.path
      if let l = ui["img.label"] as? NSTextField { l.stringValue = u.lastPathComponent }
      let size = ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0
      setStatus(st, "Selected · \(size / 1024) KB")
    }
  }
  func imageCompress(_ st: NSTextField) {
    guard let src = ui["img.url"] as? String, !src.isEmpty else { NSSound.beep(); setStatus(st, "Choose an image first", DANGER); return }
    let q = max(1, min(100, Int((ui["img.q"] as? NSTextField)?.stringValue ?? "70") ?? 70))
    let w = max(0, Int((ui["img.w"] as? NSTextField)?.stringValue ?? "0") ?? 0)
    let out = (src as NSString).deletingPathExtension + "-compressed.jpg"
    var args: [String] = []
    if w > 0 { args += ["--resampleWidth", "\(w)"] }
    args += ["-s", "format", "jpeg", "-s", "formatOptions", "\(q)", src, "--out", out]
    let r = runOut("/usr/bin/sips", args)
    let fm = FileManager.default
    if fm.fileExists(atPath: out) {
      let before = ((try? fm.attributesOfItem(atPath: src))?[.size] as? NSNumber)?.intValue ?? 0
      let after = ((try? fm.attributesOfItem(atPath: out))?[.size] as? NSNumber)?.intValue ?? 0
      setStatus(st, "● \(before / 1024) KB → \(after / 1024) KB")
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: out)])
    } else {
      setStatus(st, "Compress failed", DANGER)
    }
    _ = r
  }

  // ---- QR Code ----
  func buildQR() -> NSStackView {
    let st = status("Ready")
    let input = NSTextField(); input.placeholderString = "Text or link"
    ui["qr.in"] = input
    let imgView = NSImageView()
    imgView.translatesAutoresizingMaskIntoConstraints = false
    imgView.widthAnchor.constraint(equalToConstant: 170).isActive = true
    imgView.heightAnchor.constraint(equalToConstant: 170).isActive = true
    imgView.imageScaling = .scaleProportionallyUpOrDown
    imgView.wantsLayer = true
    imgView.layer?.backgroundColor = NSColor.white.cgColor
    imgView.layer?.cornerRadius = 8
    ui["qr.img"] = imgView
    let gen = primaryBtn("Generate") { [unowned self] in self.qrGenerate(st) }
    let copy = btn("Copy Image", "doc.on.doc") { [unowned self] in
      if let iv = self.ui["qr.img"] as? NSImageView, let img = iv.image {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        self.setStatus(st, "● Image copied")
      }
    }
    let r = NSStackView(views: [gen, copy]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    r.heightAnchor.constraint(equalToConstant: 34).isActive = true
    let card = cardWrap(NSStackView(views: [row("Text", input), imgView]), inset: 14)
    return page("QR Code", "Turns text or a link into a QR code you can copy or screenshot.", status: st, [card, r])
  }
  func qrGenerate(_ st: NSTextField) {
    guard let input = ui["qr.in"] as? NSTextField, let iv = ui["qr.img"] as? NSImageView else { return }
    let text = input.stringValue
    guard !text.isEmpty else { NSSound.beep(); return }
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(Data(text.utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let out = filter.outputImage else { setStatus(st, "Failed", DANGER); return }
    let scaled = out.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let rep = NSCIImageRep(ciImage: scaled)
    let img = NSImage(size: rep.size)
    img.addRepresentation(rep)
    iv.image = img
    setStatus(st, "● Generated")
  }

  // ---- Color Converter ----
  func buildColorConv() -> NSStackView {
    let st = status("Ready")
    let hex = field("cc.hex", "#7C5CFF", width: 110)
    hex.alignment = .left
    let r = field("cc.r", "124"), g = field("cc.g", "92"), b = field("cc.b", "255")
    let swatch = NSView()
    swatch.wantsLayer = true
    swatch.layer?.cornerRadius = 10
    swatch.layer?.borderWidth = 1
    swatch.layer?.borderColor = HAIR.cgColor
    swatch.layer?.backgroundColor = NSColor(srgbRed: 124/255, green: 92/255, blue: 255/255, alpha: 1).cgColor
    swatch.translatesAutoresizingMaskIntoConstraints = false
    swatch.widthAnchor.constraint(equalToConstant: 54).isActive = true
    swatch.heightAnchor.constraint(equalToConstant: 54).isActive = true
    ui["cc.swatch"] = swatch
    let toRGB = btn("Hex → RGB") { [unowned self] in self.ccHexToRGB(st) }
    let toHex = btn("RGB → Hex") { [unowned self] in self.ccRGBToHex(st) }
    let copy = btn("Copy Hex", "doc.on.doc") { [unowned self] in
      if let h = self.ui["cc.hex"] as? NSTextField { self.copyToPasteboard(h.stringValue); self.setStatus(st, "● Copied") }
    }
    let r1 = NSStackView(views: [toRGB, toHex, copy]); r1.orientation = .horizontal; r1.spacing = 8; r1.distribution = .fillEqually
    let card = cardWrap(NSStackView(views: [row("Hex", hex), row("Red", r), row("Green", g), row("Blue", b), swatch]), inset: 14)
    return page("Color Converter", "Convert between HEX and RGB values.", status: st, [card, r1])
  }
  func ccHexToRGB(_ st: NSTextField) {
    guard let h = (ui["cc.hex"] as? NSTextField)?.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "# ")),
          let v = UInt32(h, radix: 16), h.count == 6,
          let r = ui["cc.r"] as? NSTextField, let g = ui["cc.g"] as? NSTextField, let b = ui["cc.b"] as? NSTextField else {
      setStatus(st, "Invalid hex", DANGER); return
    }
    let rv = Int(v >> 16 & 255), gv = Int(v >> 8 & 255), bv = Int(v & 255)
    r.stringValue = "\(rv)"; g.stringValue = "\(gv)"; b.stringValue = "\(bv)"
    (ui["cc.swatch"] as? NSView)?.layer?.backgroundColor = NSColor(srgbRed: CGFloat(rv)/255, green: CGFloat(gv)/255, blue: CGFloat(bv)/255, alpha: 1).cgColor
    setStatus(st, "● Converted")
  }
  func ccRGBToHex(_ st: NSTextField) {
    guard let r = ui["cc.r"] as? NSTextField, let g = ui["cc.g"] as? NSTextField, let b = ui["cc.b"] as? NSTextField else { return }
    func clamp(_ s: String) -> Int { max(0, min(255, Int(s) ?? 0)) }
    let rv = clamp(r.stringValue), gv = clamp(g.stringValue), bv = clamp(b.stringValue)
    let hex = String(format: "#%02X%02X%02X", rv, gv, bv)
    (ui["cc.hex"] as? NSTextField)?.stringValue = hex
    (ui["cc.swatch"] as? NSView)?.layer?.backgroundColor = NSColor(srgbRed: CGFloat(rv)/255, green: CGFloat(gv)/255, blue: CGFloat(bv)/255, alpha: 1).cgColor
    copyToPasteboard(hex)
    setStatus(st, "● \(hex) copied")
  }
}
