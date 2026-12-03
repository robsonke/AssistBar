// Generates Resources/AppIcon.icns. Run: swift Tools/make-icon.swift   (needs only the Command Line Tools)
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024  // draw on a 1024 canvas, scaled
    let t = NSAffineTransform(); t.scale(by: s); t.concat()

    // Squircle plate in teal, on the standard macOS icon grid (824 pt art inside 1024).
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 184, yRadius: 184)
    NSGradient(colors: [NSColor(srgbRed: 0.25, green: 0.86, blue: 0.78, alpha: 1), NSColor(srgbRed: 0.04, green: 0.55, blue: 0.58, alpha: 1)])!
        .draw(in: plate, angle: -90)

    // Shrink the house and mic so there is breathing room inside the plate.
    let inset = NSAffineTransform()
    inset.translateX(by: 512, yBy: 505); inset.scale(by: 0.84); inset.translateX(by: -512, yBy: -505)
    inset.concat()

    // White house (the HA motif), corners rounded by a round-joined stroke of the same colour.
    let house = NSBezierPath()
    house.move(to: NSPoint(x: 512, y: 790))
    house.line(to: NSPoint(x: 820, y: 540)); house.line(to: NSPoint(x: 820, y: 250))
    house.line(to: NSPoint(x: 204, y: 250)); house.line(to: NSPoint(x: 204, y: 540)); house.close()
    NSColor.white.setFill(); NSColor.white.setStroke()
    house.lineWidth = 60; house.lineJoinStyle = .round
    house.fill(); house.stroke()

    // Microphone and sound waves cut into the house, in teal.
    let ink = NSColor(srgbRed: 0.04, green: 0.50, blue: 0.54, alpha: 1)
    ink.setFill(); ink.setStroke()
    NSBezierPath(roundedRect: NSRect(x: 462, y: 420, width: 100, height: 190), xRadius: 50, yRadius: 50).fill()
    let cradle = NSBezierPath()
    cradle.appendArc(withCenter: NSPoint(x: 512, y: 490), radius: 88, startAngle: 180, endAngle: 360, clockwise: false)
    cradle.lineWidth = 24; cradle.lineCapStyle = .round; cradle.stroke()
    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 512, y: 402)); stem.line(to: NSPoint(x: 512, y: 360))
    stem.move(to: NSPoint(x: 462, y: 360)); stem.line(to: NSPoint(x: 562, y: 360))
    stem.lineWidth = 24; stem.lineCapStyle = .round; stem.stroke()
    for (i, r) in [CGFloat(150), 205].enumerated() {
        ink.withAlphaComponent(i == 0 ? 0.75 : 0.4).setStroke()
        for (a0, a1) in [(CGFloat(-34), CGFloat(34)), (146, 214)] {
            let w = NSBezierPath()
            w.appendArc(withCenter: NSPoint(x: 512, y: 500), radius: r, startAngle: a0, endAngle: a1)
            w.lineWidth = 22; w.lineCapStyle = .round; w.stroke()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = "AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
    try render(base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
try FileManager.default.removeItem(atPath: set)
print("Wrote Resources/AppIcon.icns")
