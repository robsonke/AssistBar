// Generates Resources/MenuBar/{idle,listening,thinking,error}.png: black template glyphs (macOS tints them).
// Run: swift Tools/make-menubar-icons.swift
import AppKit

let px = 72  // 18 pt at 4x

func render(_ name: String, _ draw: () -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 18); t.concat()  // draw on an 18-unit grid
    NSColor.black.setFill(); NSColor.black.setStroke()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Resources/MenuBar/\(name).png"))
}

func house() -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 9, y: 16)); p.line(to: NSPoint(x: 16, y: 10.2)); p.line(to: NSPoint(x: 16, y: 2))
    p.line(to: NSPoint(x: 2, y: 2)); p.line(to: NSPoint(x: 2, y: 10.2)); p.close()
    p.lineJoinStyle = .round
    return p
}

func mic(width: CGFloat = 1.2) {
    NSBezierPath(roundedRect: NSRect(x: 7.9, y: 6.2, width: 2.2, height: 4), xRadius: 1.1, yRadius: 1.1).fill()
    let cradle = NSBezierPath()
    cradle.appendArc(withCenter: NSPoint(x: 9, y: 7.6), radius: 2.7, startAngle: 180, endAngle: 360, clockwise: false)
    cradle.move(to: NSPoint(x: 9, y: 4.9)); cradle.line(to: NSPoint(x: 9, y: 4.2))
    cradle.move(to: NSPoint(x: 7.7, y: 4.2)); cradle.line(to: NSPoint(x: 10.3, y: 4.2))
    cradle.lineWidth = width; cradle.lineCapStyle = .round; cradle.stroke()
}

func outline() { let h = house(); h.lineWidth = 1.5; h.stroke() }

try render("idle") { outline(); mic() }

try render("listening") {  // solid house, mic knocked out
    let h = house(); h.lineWidth = 1.5; h.fill(); h.stroke()
    NSGraphicsContext.current?.compositingOperation = .clear
    mic(width: 1.3)
}

try render("thinking") {
    outline()
    for x in [5.8, 9.0, 12.2] { NSBezierPath(ovalIn: NSRect(x: x - 1, y: 5.6, width: 2, height: 2)).fill() }
}

try render("error") {
    outline()
    let bar = NSBezierPath(); bar.move(to: NSPoint(x: 9, y: 9.6)); bar.line(to: NSPoint(x: 9, y: 6.2))
    bar.lineWidth = 1.6; bar.lineCapStyle = .round; bar.stroke()
    NSBezierPath(ovalIn: NSRect(x: 8.1, y: 3.4, width: 1.8, height: 1.8)).fill()
}
print("Wrote Resources/MenuBar/*.png")
