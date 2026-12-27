import Cocoa

// Atomic app icon: violet gradient tile with a white atom mark.
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

// Rounded tile with gradient
let inset: CGFloat = 64
let tile = NSRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
let path = NSBezierPath(roundedRect: tile, xRadius: 224, yRadius: 224)
path.addClip()
let grad = NSGradient(colors: [
  NSColor(srgbRed: 0.62, green: 0.50, blue: 1.0, alpha: 1),
  NSColor(srgbRed: 0.34, green: 0.22, blue: 0.86, alpha: 1),
  NSColor(srgbRed: 0.20, green: 0.11, blue: 0.62, alpha: 1)])!
grad.draw(in: tile, angle: -60)

// Soft highlight
let hi = NSBezierPath(ovalIn: NSRect(x: 120, y: S - 460, width: 640, height: 420))
NSColor(white: 1, alpha: 0.10).setFill(); hi.fill()

// Atom: three rotated orbits + nucleus
let cx = S / 2, cy = S / 2
for angle in [0.0, 60.0, 120.0] {
  ctx.saveGState()
  ctx.translateBy(x: cx, y: cy)
  ctx.rotate(by: angle * .pi / 180)
  let orbit = NSBezierPath(ovalIn: NSRect(x: -320, y: -122, width: 640, height: 244))
  NSColor.white.setStroke()
  orbit.lineWidth = 40
  orbit.stroke()
  ctx.restoreGState()
}
// Nucleus
let nucleus = NSBezierPath(ovalIn: NSRect(x: cx - 68, y: cy - 68, width: 136, height: 136))
NSColor.white.setFill(); nucleus.fill()

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "icns/icon-1024.png"))
print("wrote icns/icon-1024.png")
