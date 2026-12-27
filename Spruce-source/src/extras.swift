// extras.swift — 25 additional Spruce tools (system, network, text, dev utilities).
import Cocoa

extension ToolKit {

  // MARK: - small helpers
  func extraField(_ key: String, _ value: String, width: CGFloat = 120) -> NSTextField {
    let f = NSTextField(frame: .zero)
    f.stringValue = value
    f.font = .systemFont(ofSize: 12.5)
    f.translatesAutoresizingMaskIntoConstraints = false
    f.widthAnchor.constraint(equalToConstant: width).isActive = true
    f.heightAnchor.constraint(equalToConstant: 22).isActive = true
    ui[key] = f
    return f
  }
  func extraTextView(_ key: String, height: CGFloat = 140, editable: Bool = true) -> NSScrollView {
    let s = textView(key, height: height)
    if let tv = ui[key] as? NSTextView { tv.isEditable = editable }
    return s
  }
  func sysText(_ path: String, _ args: [String]) -> String {
    let out = runOut(path, args)
    return out.isEmpty ? "(no output)" : out
  }

  // MARK: 1. System Info
  func buildSysInfo() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("sysinfo.tv", height: 190, editable: false)
    let b = btn("Refresh", "arrow.clockwise") { [unowned self] in self.sysInfoDo(st) }
    sysInfoDo(st)
    return page("System Info", "macOS version, chip, memory and host name.", status: st, [scroll, b])
  }
  func sysInfoDo(_ st: NSTextField) {
    let v = sysText("/usr/bin/sw_vers", [])
    let arch = sysText("/usr/bin/uname", ["-m"])
    let chip = sysText("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"])
    let memRaw = sysText("/usr/sbin/sysctl", ["-n", "hw.memsize"])
    let mem = (Double(memRaw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) / 1_073_741_824
    let host = ProcessInfo.processInfo.hostName
    let s = "\(v)\nArchitecture: \(arch)\nChip: \(chip)\nMemory: \(String(format: "%.0f GB", mem))\nHost: \(host)"
    (ui["sysinfo.tv"] as? NSTextView)?.string = s
    setStatus(st, "● Updated")
  }

  // MARK: 2. Display Info
  func buildDisplayInfo() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("disp.tv", height: 180, editable: false)
    let b = btn("Refresh", "arrow.clockwise") { [unowned self] in self.displayInfoDo(st) }
    displayInfoDo(st)
    return page("Display Info", "Connected displays, resolutions and scale factors.", status: st, [scroll, b])
  }
  func displayInfoDo(_ st: NSTextField) {
    var lines: [String] = []
    for (i, s) in NSScreen.screens.enumerated() {
      let f = s.frame
      lines.append("Display \(i + 1)\((s === NSScreen.main) ? " (main)" : ""): \(Int(f.width))×\(Int(f.height))  @\(Int(s.backingScaleFactor))x")
    }
    (ui["disp.tv"] as? NSTextView)?.string = lines.isEmpty ? "No displays" : lines.joined(separator: "\n")
    setStatus(st, "● \(NSScreen.screens.count) display(s)")
  }

  // MARK: 3. Battery Health
  func buildBatteryHealth() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("bhealth.tv", height: 160, editable: false)
    let b = btn("Refresh", "arrow.clockwise") { [unowned self] in self.batteryHealthDo(st) }
    batteryHealthDo(st)
    return page("Battery Health", "Cycle count, condition and max capacity from system_profiler.", status: st, [scroll, b])
  }
  func batteryHealthDo(_ st: NSTextField) {
    let out = runOut("/usr/sbin/system_profiler", ["SPPowerDataType"])
    let wanted = ["Cycle Count", "Condition", "Maximum Capacity", "Full Charge Capacity", "State of Charge"]
    var lines: [String] = []
    for line in out.components(separatedBy: .newlines) {
      let t = line.trimmingCharacters(in: .whitespaces)
      if wanted.contains(where: { t.hasPrefix($0) }) { lines.append(t) }
    }
    (ui["bhealth.tv"] as? NSTextView)?.string = lines.isEmpty ? "No battery information (desktop Mac?)" : lines.joined(separator: "\n")
    setStatus(st, "● Updated")
  }

  // MARK: 4. Wi-Fi Details
  func buildWiFi() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("wifi.tv", height: 120, editable: false)
    let b = btn("Refresh", "arrow.clockwise") { [unowned self] in self.wifiDo(st) }
    wifiDo(st)
    return page("Wi-Fi Details", "Current Wi-Fi network and interface addresses.", status: st, [scroll, b])
  }
  func wifiDo(_ st: NSTextField) {
    let net = runOut("/usr/sbin/networksetup", ["-getairportnetwork", "en0"])
    let ip = runOut("/usr/sbin/ipconfig", ["getifaddr", "en0"])
    let s = net + "\n" + (ip.isEmpty ? "No Wi-Fi IPv4 address" : "IP: \(ip)")
    (ui["wifi.tv"] as? NSTextView)?.string = s
    setStatus(st, "● Updated")
  }

  // MARK: 5. DNS Lookup
  func buildDNS() -> NSStackView {
    let st = status("Ready")
    let f = extraField("dns.host", "apple.com", width: 220)
    let scroll = extraTextView("dns.tv", height: 150, editable: false)
    let go = btn("Lookup", "magnifyingglass") { [unowned self] in self.dnsDo(st) }
    let r = row("Domain", f)
    return page("DNS Lookup", "Resolve a hostname with dig.", status: st, [r, go, scroll])
  }
  func dnsDo(_ st: NSTextField) {
    guard let h = (ui["dns.host"] as? NSTextField)?.stringValue.trimmingCharacters(in: .whitespaces), !h.isEmpty else { NSSound.beep(); return }
    setStatus(st, "Looking up…")
    let out = runOut("/usr/bin/dig", ["+short", h])
    (ui["dns.tv"] as? NSTextView)?.string = out.isEmpty ? "No records found" : out
    setStatus(st, out.isEmpty ? "No records" : "● Resolved")
  }

  // MARK: 6. Ping
  func buildPing() -> NSStackView {
    let st = status("Ready")
    let f = extraField("ping.host", "1.1.1.1", width: 220)
    let scroll = extraTextView("ping.tv", height: 150, editable: false)
    let go = btn("Ping (4×)", "waveform.path.ecg") { [unowned self] in self.pingDo(st) }
    return page("Ping", "Send four ICMP echo requests.", status: st, [row("Host", f), go, scroll])
  }
  func pingDo(_ st: NSTextField) {
    guard let h = (ui["ping.host"] as? NSTextField)?.stringValue.trimmingCharacters(in: .whitespaces), !h.isEmpty else { NSSound.beep(); return }
    setStatus(st, "Pinging…")
    let out = runOut("/sbin/ping", ["-c", "4", "-W", "1000", h])
    (ui["ping.tv"] as? NSTextView)?.string = out.isEmpty ? "Ping failed" : out
    setStatus(st, out.contains("0.0% packet loss") ? "● Reachable" : "Done")
  }

  // MARK: 7. Empty Trash
  func buildEmptyTrash() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Empty Trash") { [unowned self] in self.emptyTrashDo(st) }
    return page("Empty Trash", "Permanently remove everything in the Trash.", status: st, [cardWrap(NSStackView(views: [b]))])
  }
  func emptyTrashDo(_ st: NSTextField) {
    let a = NSAlert(); a.messageText = "Empty the Trash?"; a.informativeText = "This cannot be undone."
    a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Empty Trash")
    if a.runModal() == .alertSecondButtonReturn {
      osascript("tell application \"Finder\" to empty trash")
      setStatus(st, "● Trash emptied")
    }
  }

  // MARK: 8. Hidden Files
  func buildHiddenFiles() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Toggle Hidden Files") { [unowned self] in self.toggleHidden(st) }
    refreshHidden(st)
    return page("Hidden Files", "Show or hide macOS dotfiles in Finder.", status: st, [cardWrap(NSStackView(views: [b]))])
  }
  func refreshHidden(_ st: NSTextField) {
    let v = runOut("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"])
    setStatus(st, v.lowercased() == "true" || v == "1" ? "● Hidden files visible" : "● Hidden files hidden")
  }
  func toggleHidden(_ st: NSTextField) {
    let v = runOut("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"])
    let nowOn = v.lowercased() == "true" || v == "1"
    run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", nowOn ? "false" : "true"])
    run("/usr/bin/killall", ["Finder"])
    setStatus(st, nowOn ? "● Hidden files hidden" : "● Hidden files visible")
  }

  // MARK: 9. Eject Disks
  func buildEjectDisks() -> NSStackView {
    let st = status("Ready")
    let b = primaryBtn("Eject External Disks") { [unowned self] in
      self.osascript("tell application \"Finder\" to eject (every disk whose ejectable is true)")
      self.setStatus(st, "● Ejected ejectable disks")
    }
    return page("Eject Disks", "Eject every ejectable volume — safe before unplugging.", status: st, [cardWrap(NSStackView(views: [b]))])
  }

  // MARK: 10. World Clock
  func buildWorldClock() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("world.tv", height: 180, editable: false)
    let b = btn("Refresh", "arrow.clockwise") { [unowned self] in self.worldClockDo(st) }
    worldClockDo(st)
    return page("World Clock", "Local time in major cities.", status: st, [scroll, b])
  }
  func worldClockDo(_ st: NSTextField) {
    let zones: [(String, String)] = [("Local", TimeZone.current.identifier), ("London", "Europe/London"),
      ("New York", "America/New_York"), ("Los Angeles", "America/Los_Angeles"), ("Berlin", "Europe/Berlin"),
      ("Tokyo", "Asia/Tokyo"), ("Sydney", "Australia/Sydney")]
    let f = DateFormatter(); f.dateFormat = "HH:mm  EEE"
    let lines = zones.compactMap { name, id -> String? in
      guard let tz = TimeZone(identifier: id) else { return nil }
      f.timeZone = tz
      return "\(name.padding(toLength: 12, withPad: " ", startingAt: 0)) \(f.string(from: Date()))"
    }
    (ui["world.tv"] as? NSTextView)?.string = lines.joined(separator: "\n")
    setStatus(st, "● \(lines.count) cities")
  }

  // MARK: 11. Trim Whitespace
  func buildTrimText() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("trim.tv", height: 180)
    let b = btn("Trim", "scissors") { [unowned self] in
      guard let tv = self.ui["trim.tv"] as? NSTextView else { return }
      let out = tv.string.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      tv.string = out
      self.setStatus(st, "● Trimmed & copied")
      self.copyToPasteboard(out)
    }
    return page("Trim Text", "Remove leading/trailing spaces on every line.", status: st, [scroll, b])
  }

  // MARK: 12. Sort Lines
  func buildSortLines() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("sort.tv", height: 180)
    let b1 = btn("A→Z") { [unowned self] in self.sortDo(st, 0) }
    let b2 = btn("Z→A") { [unowned self] in self.sortDo(st, 1) }
    let r = NSStackView(views: [b1, b2]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    return page("Sort Lines", "Sort the lines in the box alphabetically.", status: st, [scroll, r])
  }
  func sortDo(_ st: NSTextField, _ mode: Int) {
    guard let tv = ui["sort.tv"] as? NSTextView else { return }
    var lines = tv.string.components(separatedBy: .newlines)
    lines = lines.sorted { mode == 0 ? $0.localizedCaseInsensitiveCompare($1) == .orderedAscending : $0.localizedCaseInsensitiveCompare($1) == .orderedDescending }
    tv.string = lines.joined(separator: "\n")
    copyToPasteboard(tv.string)
    setStatus(st, "● Sorted & copied")
  }

  // MARK: 13. Remove Duplicate Lines
  func buildDedupe() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("dedupe.tv", height: 180)
    let b = btn("Remove duplicates", "minus.circle") { [unowned self] in
      guard let tv = self.ui["dedupe.tv"] as? NSTextView else { return }
      var seen = Set<String>()
      let lines = tv.string.components(separatedBy: .newlines).filter { seen.insert($0).inserted }
      tv.string = lines.joined(separator: "\n")
      self.copyToPasteboard(tv.string)
      self.setStatus(st, "● \(lines.count) unique lines copied")
    }
    return page("Remove Duplicate Lines", "Delete repeated lines, keeping the first occurrence.", status: st, [scroll, b])
  }

  // MARK: 14. Number Lines
  func buildNumberLines() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("numlines.tv", height: 180)
    let b = btn("Add line numbers", "list.number") { [unowned self] in
      guard let tv = self.ui["numlines.tv"] as? NSTextView else { return }
      let lines = tv.string.components(separatedBy: .newlines)
      let out = lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
      tv.string = out
      self.copyToPasteboard(out)
      self.setStatus(st, "● Numbered & copied")
    }
    return page("Number Lines", "Prefix every line with its number.", status: st, [scroll, b])
  }

  // MARK: 15. Find & Replace
  func buildFindReplace() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("fr.tv", height: 150)
    let f = extraField("fr.find", "", width: 150)
    let r = extraField("fr.repl", "", width: 150)
    let go = btn("Replace All", "arrow.left.arrow.right") { [unowned self] in
      guard let tv = self.ui["fr.tv"] as? NSTextView,
            let fv = (self.ui["fr.find"] as? NSTextField)?.stringValue,
            let rv = (self.ui["fr.repl"] as? NSTextField)?.stringValue, !fv.isEmpty else { NSSound.beep(); return }
      let count = tv.string.components(separatedBy: fv).count - 1
      tv.string = tv.string.replacingOccurrences(of: fv, with: rv)
      self.copyToPasteboard(tv.string)
      self.setStatus(st, "● \(count) replaced")
    }
    return page("Find & Replace", "Replace every occurrence in the text below.", status: st, [scroll, row("Find", f), row("Replace with", r), go])
  }

  // MARK: 16. URL Encode / Decode
  func buildURLCodec() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("urlcodec.tv", height: 160)
    let enc = btn("Encode") { [unowned self] in
      if let tv = self.ui["urlcodec.tv"] as? NSTextView {
        tv.string = tv.string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tv.string
        self.copyToPasteboard(tv.string); self.setStatus(st, "● Encoded")
      }
    }
    let dec = btn("Decode") { [unowned self] in
      if let tv = self.ui["urlcodec.tv"] as? NSTextView {
        tv.string = tv.string.removingPercentEncoding ?? tv.string
        self.copyToPasteboard(tv.string); self.setStatus(st, "● Decoded")
      }
    }
    let r = NSStackView(views: [enc, dec]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    return page("URL Encode / Decode", "Percent-encode or decode text.", status: st, [scroll, r])
  }

  // MARK: 17. HTML Entities
  func buildEntities() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("ent.tv", height: 160)
    func enc(_ s: String) -> String {
      s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
       .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    func dec(_ s: String) -> String {
      s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
       .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
       .replacingOccurrences(of: "&amp;", with: "&")
    }
    let b1 = btn("Encode") { [unowned self] in
      if let tv = self.ui["ent.tv"] as? NSTextView { tv.string = enc(tv.string); self.copyToPasteboard(tv.string); self.setStatus(st, "● Encoded") }
    }
    let b2 = btn("Decode") { [unowned self] in
      if let tv = self.ui["ent.tv"] as? NSTextView { tv.string = dec(tv.string); self.copyToPasteboard(tv.string); self.setStatus(st, "● Decoded") }
    }
    let r = NSStackView(views: [b1, b2]); r.orientation = .horizontal; r.spacing = 8; r.distribution = .fillEqually
    return page("HTML Entities", "Escape or unescape &amp; &lt; &gt; &quot;.", status: st, [scroll, r])
  }

  // MARK: 18. Slugify
  func buildSlugify() -> NSStackView {
    let st = status("Ready")
    let scroll = extraTextView("slug.tv", height: 170)
    let b = btn("Make slug", "link") { [unowned self] in
      guard let tv = self.ui["slug.tv"] as? NSTextView else { return }
      let allowed = CharacterSet.alphanumerics
      let parts = tv.string.lowercased().components(separatedBy: allowed.inverted).filter { !$0.isEmpty }
      let out = parts.joined(separator: "-")
      tv.string = out; self.copyToPasteboard(out); self.setStatus(st, "● slug made")
    }
    return page("Slugify", "Turn a title into a URL-friendly slug.", status: st, [scroll, b])
  }

  // MARK: 19. Markdown to HTML
  func buildMD2HTML() -> NSStackView {
    let st = status("Ready")
    let input = extraTextView("md.in", height: 130)
    let out = extraTextView("md.out", height: 130, editable: false)
    let b = btn("Convert", "chevron.left.forwardslash.chevron.right") { [unowned self] in self.mdConvert(st) }
    return page("Markdown → HTML", "Basic Markdown (headings, bold, italic, code, links) to HTML.", status: st, [lbl("Markdown", 11.5, .medium, MUTED), input, b, lbl("HTML", 11.5, .medium, MUTED), out])
  }
  func mdConvert(_ st: NSTextField) {
    guard let inp = ui["md.in"] as? NSTextView, let out = ui["md.out"] as? NSTextView else { return }
    var htmlLines: [String] = []
    for raw in inp.string.components(separatedBy: .newlines) {
      var line = raw
      if line.hasPrefix("### ") { htmlLines.append("<h3>\(line.dropFirst(4))</h3>"); continue }
      if line.hasPrefix("## ") { htmlLines.append("<h2>\(line.dropFirst(3))</h2>"); continue }
      if line.hasPrefix("# ") { htmlLines.append("<h1>\(line.dropFirst(2))</h1>"); continue }
      line = line.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
      let escaped = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
      htmlLines.append(escaped.isEmpty ? "" : "<p>\(escaped)</p>")
    }
    let html = htmlLines.joined(separator: "\n")
    let cleaned = html.replacingOccurrences(of: "\\*([^*]+)\\*", with: "<em>$1</em>", options: .regularExpression)
      .replacingOccurrences(of: "`([^`]+)`", with: "<code>$1</code>", options: .regularExpression)
      .replacingOccurrences(of: "\\[([^\\]]+)\\]\\(([^)]+)\\)", with: "<a href=\"$2\">$1</a>", options: .regularExpression)
    out.string = cleaned
    copyToPasteboard(cleaned)
    setStatus(st, "● Converted & copied")
  }

  // MARK: 20. CSV to JSON
  func buildCSVJSON() -> NSStackView {
    let st = status("Ready")
    let input = extraTextView("csv.in", height: 120)
    let out = extraTextView("csv.out", height: 140, editable: false)
    let b = btn("Convert", "tablecells") { [unowned self] in self.csvDo(st) }
    return page("CSV → JSON", "Convert simple comma-separated rows to JSON.", status: st, [lbl("CSV", 11.5, .medium, MUTED), input, b, lbl("JSON", 11.5, .medium, MUTED), out])
  }
  func csvDo(_ st: NSTextField) {
    guard let inp = ui["csv.in"] as? NSTextView, let out = ui["csv.out"] as? NSTextView else { return }
    let rows = inp.string.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
    guard let header = rows.first, rows.count > 1 else { setStatus(st, "Need a header and one row", DANGER); return }
    var arr: [[String: String]] = []
    for r in rows.dropFirst() {
      var obj: [String: String] = [:]
      for (i, h) in header.enumerated() { obj[h] = i < r.count ? r[i] : "" }
      arr.append(obj)
    }
    if let d = try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys]), let s = String(data: d, encoding: .utf8) {
      out.string = s; copyToPasteboard(s); setStatus(st, "● \(arr.count) rows")
    } else { setStatus(st, "Invalid data", DANGER) }
  }

  // MARK: 21. Regex Tester
  func buildRegex() -> NSStackView {
    let st = status("Ready")
    let pat = extraField("rx.pat", "(\\w+)", width: 220)
    let scroll = extraTextView("rx.tv", height: 110)
    let out = extraTextView("rx.out", height: 90, editable: false)
    let b = btn("Find matches", "magnifyingglass") { [unowned self] in self.regexDo(st) }
    return page("Regex Tester", "Test a regular expression against text below.", status: st, [scroll, row("Pattern", pat), b, out])
  }
  func regexDo(_ st: NSTextField) {
    guard let tv = ui["rx.tv"] as? NSTextView, let out = ui["rx.out"] as? NSTextView,
          let p = (ui["rx.pat"] as? NSTextField)?.stringValue else { return }
    do {
      let rx = try NSRegularExpression(pattern: p)
      let ns = tv.string as NSString
      let ms = rx.matches(in: tv.string, range: NSRange(location: 0, length: ns.length))
      let lines = ms.map { m -> String in
        var s = ns.substring(with: m.range)
        if m.numberOfRanges > 1 { s += "  →  " + ns.substring(with: m.range(at: 1)) }
        return "\(m.range.location): \(s)"
      }
      out.string = lines.isEmpty ? "No matches" : lines.prefix(50).joined(separator: "\n")
      setStatus(st, "● \(ms.count) match(es)")
    } catch {
      out.string = "Invalid regex: \(error.localizedDescription)"; setStatus(st, "Invalid regex", DANGER)
    }
  }

  // MARK: 22. Timestamp Converter
  func buildTimestamp() -> NSStackView {
    let st = status("Ready")
    let f = extraField("ts.field", "\(Int(Date().timeIntervalSince1970))", width: 200)
    let out = lbl("—", 17, .semibold, INK)
    out.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
    ui["ts.out"] = out
    let go = btn("Convert Unix → Date", "clock") { [unowned self] in self.timestampDo(st) }
    let now = btn("Now", "arrow.clockwise") { [unowned self] in
      (self.ui["ts.field"] as? NSTextField)?.stringValue = "\(Int(Date().timeIntervalSince1970))"
      self.timestampDo(st)
    }
    return page("Timestamp Converter", "Convert a Unix timestamp to a readable date.", status: st, [row("Timestamp", f), out, go, now])
  }
  func timestampDo(_ st: NSTextField) {
    let raw = (ui["ts.field"] as? NSTextField)?.stringValue.trimmingCharacters(in: .whitespaces) ?? ""
    guard let v = Double(raw) else { setStatus(st, "Not a timestamp", DANGER); return }
    let d = Date(timeIntervalSince1970: v)
    let f = DateFormatter(); f.dateStyle = .full; f.timeStyle = .medium
    let line = f.string(from: d)
    (ui["ts.out"] as? NSTextField)?.stringValue = line
    copyToPasteboard(line)
    setStatus(st, "● Copied date")
  }

  // MARK: 23. Contrast Checker
  func buildContrast() -> NSStackView {
    let st = status("Ready")
    let fg = extraField("ct.fg", "#111111", width: 110)
    let bg = extraField("ct.bg", "#FFFFFF", width: 110)
    let result = lbl("—", 20, .bold, INK)
    ui["ct.res"] = result
    let go = btn("Check WCAG", "circle.lefthalf.filled") { [unowned self] in self.contrastDo(st) }
    return page("Contrast Checker", "WCAG contrast ratio between foreground and background colours.", status: st, [row("Foreground", fg), row("Background", bg), result, go])
  }
  func contrastDo(_ st: NSTextField) {
    func rgb(_ hex: String) -> (Double, Double, Double)? {
      let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
      guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
      return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
    }
    guard let a = rgb((ui["ct.fg"] as? NSTextField)?.stringValue ?? ""), let b = rgb((ui["ct.bg"] as? NSTextField)?.stringValue ?? "") else { setStatus(st, "Enter 6-digit hex", DANGER); return }
    func lum(_ c: (Double, Double, Double)) -> Double {
      func l(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
      return 0.2126 * l(c.0) + 0.7152 * l(c.1) + 0.0722 * l(c.2)
    }
    let la = lum(a), lb = lum(b)
    let ratio = (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    let verdict = ratio >= 7 ? "AAA" : ratio >= 4.5 ? "AA" : ratio >= 3 ? "AA large" : "Fail"
    if let lbl = ui["ct.res"] as? NSTextField { lbl.stringValue = String(format: "%.2f : 1  —  %@", ratio, verdict) }
    // overwrite result label even if not stored: store quickly? fallback status
    setStatus(st, String(format: "%.2f : 1 — %@", ratio, verdict))
  }

  // MARK: 24. Aspect Ratio
  func buildAspect() -> NSStackView {
    let st = status("Ready")
    let w = extraField("as.w", "1920", width: 80)
    let h = extraField("as.h", "1080", width: 80)
    let out = lbl("16:9", 26, .bold, INK)
    out.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
    ui["as.res"] = out
    let go = btn("Calculate", "aspectratio") { [unowned self] in
      let wv = max(1, Int((self.ui["as.w"] as? NSTextField)?.stringValue ?? "1") ?? 1)
      let hv = max(1, Int((self.ui["as.h"] as? NSTextField)?.stringValue ?? "1") ?? 1)
      func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
      let g = gcd(wv, hv)
      let r = "\(wv / g):\(hv / g)"
      (self.ui["as.res"] as? NSTextField)?.stringValue = r
      self.copyToPasteboard(r)
      self.setStatus(st, String(format: "● %.3f (ratio %@)", Double(wv) / Double(hv), r))
    }
    return page("Aspect Ratio", "Reduce a width × height to its simplest ratio.", status: st, [cardWrap(NSStackView(views: [row("Width", w), row("Height", h), out, go]))])
  }

  // MARK: 25. File Checksum
  func buildChecksum() -> NSStackView {
    let st = status("Ready")
    let pathLbl = lbl("No file selected", 11.5, .regular, MUTED)
    pathLbl.lineBreakMode = .byTruncatingMiddle
    ui["cs.path"] = pathLbl
    let out = extraTextView("cs.out", height: 120, editable: false)
    let choose = btn("Choose File…", "folder") { [unowned self] in
      let p = NSOpenPanel(); p.canChooseDirectories = false
      if p.runModal() == .OK, let u = p.url {
        (self.ui["cs.path"] as? NSTextField)?.stringValue = u.lastPathComponent
        self.ui["cs.url"] = u.path
        let sha = self.runOut("/usr/bin/shasum", ["-a", "256", u.path])
        let md5 = self.runOut("/usr/bin/md5", ["-q", u.path])
        let hash = sha.components(separatedBy: " ").first ?? ""
        (self.ui["cs.out"] as? NSTextView)?.string = "SHA-256: \(hash)\nMD5: \(md5)"
        self.copyToPasteboard(hash)
        self.setStatus(st, "● SHA-256 copied")
      }
    }
    let inner = NSStackView(views: [pathLbl, choose])
    inner.orientation = .vertical; inner.alignment = .leading; inner.spacing = 8
    inner.widthAnchor.constraint(equalToConstant: 360).isActive = true
    choose.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
    return page("File Checksum", "SHA-256 and MD5 of any file.", status: st, [cardWrap(inner), out])
  }
}
