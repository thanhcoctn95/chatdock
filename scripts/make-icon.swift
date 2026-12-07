// Renders the ChatDock app icon into an .iconset folder: swift make-icon.swift <out.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func bubble(_ rect: CGRect, tailRight: Bool) -> NSBezierPath {
    let radius = rect.height * 0.42
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let tail = NSBezierPath()
    let baseY = rect.minY + rect.height * 0.28
    if tailRight {
        tail.move(to: CGPoint(x: rect.maxX - rect.width * 0.30, y: baseY))
        tail.line(to: CGPoint(x: rect.maxX - rect.width * 0.02, y: rect.minY - rect.height * 0.16))
        tail.line(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: baseY + rect.height * 0.1))
    } else {
        tail.move(to: CGPoint(x: rect.minX + rect.width * 0.30, y: baseY))
        tail.line(to: CGPoint(x: rect.minX + rect.width * 0.02, y: rect.minY - rect.height * 0.16))
        tail.line(to: CGPoint(x: rect.minX + rect.width * 0.12, y: baseY + rect.height * 0.1))
    }
    tail.close()
    // Filled separately: as one path, opposite winding would punch a hole where they overlap.
    path.fill()
    tail.fill()
    return path
}

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let size = CGFloat(pixels)
    let inset = size * 0.0977
    let body = CGRect(x: inset, y: inset * 1.15, width: size - inset * 2, height: size - inset * 2)
    let corner = body.width * 0.2237
    let shape = NSBezierPath(roundedRect: body, xRadius: corner, yRadius: corner)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.03,
                  color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill()
    shape.fill()
    ctx.restoreGState()

    NSGradient(colors: [
        NSColor(red: 0.04, green: 0.62, blue: 1.0, alpha: 1),
        NSColor(red: 0.36, green: 0.30, blue: 0.98, alpha: 1),
        NSColor(red: 0.62, green: 0.22, blue: 0.95, alpha: 1),
    ])!.draw(in: shape, angle: -55)

    let unit = body.width
    let back = CGRect(x: body.minX + unit * 0.36, y: body.minY + unit * 0.40, width: unit * 0.48, height: unit * 0.34)
    NSColor(red: 0.66, green: 0.66, blue: 1.0, alpha: 1).setFill()
    _ = bubble(back, tailRight: true)

    let front = CGRect(x: body.minX + unit * 0.15, y: body.minY + unit * 0.22, width: unit * 0.54, height: unit * 0.38)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.006), blur: size * 0.02,
                  color: NSColor.black.withAlphaComponent(0.2).cgColor)
    NSColor.white.setFill()
    _ = bubble(front, tailRight: false)
    ctx.restoreGState()

    let dot = unit * 0.065
    NSColor(red: 0.30, green: 0.36, blue: 0.98, alpha: 1).setFill()
    for index in 0..<3 {
        let x = front.midX + CGFloat(index - 1) * dot * 1.7 - dot / 2
        NSBezierPath(ovalIn: CGRect(x: x, y: front.midY - dot / 2, width: dot, height: dot)).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let suffix = scale == 2 ? "@2x" : ""
    try render(points * scale).write(to: output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
}
