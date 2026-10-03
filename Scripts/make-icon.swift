// Renders Resources/AppIcon.icns — a soft glass lens over a blurred field.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Focal.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.17, blue: 0.24, alpha: 1),
                        NSColor(srgbRed: 0.33, green: 0.30, blue: 0.52, alpha: 1)])!.draw(in: tile, angle: 90)
    // Soft blurred blobs
    for (x, y, r, c) in [(0.28, 0.72, 0.30, NSColor.systemPink), (0.78, 0.30, 0.34, NSColor.systemTeal), (0.70, 0.80, 0.22, NSColor.systemOrange)] {
        let center = NSPoint(x: tile.minX + tile.width * x, y: tile.minY + tile.height * y)
        NSGradient(colors: [c.withAlphaComponent(0.55), c.withAlphaComponent(0)])!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: tile.width * r, options: [])
    }
    // Lens
    let lensR = tile.width * 0.26
    let lens = NSRect(x: tile.midX - lensR, y: tile.midY - lensR, width: lensR * 2, height: lensR * 2)
    NSColor.white.withAlphaComponent(0.92).setFill()
    NSBezierPath(ovalIn: lens).fill()
    NSColor.white.setStroke()
    let ring = NSBezierPath(ovalIn: lens.insetBy(dx: -tile.width * 0.035, dy: -tile.width * 0.035))
    ring.lineWidth = tile.width * 0.022
    NSColor.white.withAlphaComponent(0.6).setStroke()
    ring.stroke()
    let dotR = lensR * 0.34
    NSColor(srgbRed: 0.22, green: 0.22, blue: 0.34, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: tile.midX - dotR, y: tile.midY - dotR, width: dotR * 2, height: dotR * 2)).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "\(out)/AppIcon.icns"]
try! p.run()
p.waitUntilExit()
