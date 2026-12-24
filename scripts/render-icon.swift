import AppKit

let artwork = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/Narr8/Logos/Narr8-N-White.pdf")
guard let document = CGPDFDocument(artwork as CFURL), let mark = document.page(at: 1) else {
    fatalError("Cannot read Narr8 icon artwork at \(artwork.path)")
}

func tilePath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 512, y: 100))
    for _ in 0..<4 {
        path.line(to: NSPoint(x: 645, y: 100))
        path.curve(to: NSPoint(x: 869, y: 155),
                   controlPoint1: NSPoint(x: 769, y: 100),
                   controlPoint2: NSPoint(x: 826, y: 112))
        path.curve(to: NSPoint(x: 924, y: 379),
                   controlPoint1: NSPoint(x: 912, y: 198),
                   controlPoint2: NSPoint(x: 924, y: 255))
        path.line(to: NSPoint(x: 924, y: 512))
        path.transform(using: AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 1024))
    }
    path.close()
    return path
}

func drawIcon(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 32)!
    let canvas = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = canvas
    defer { NSGraphicsContext.restoreGraphicsState() }
    let context = canvas.cgContext
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    let tile = tilePath()
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 24 * scale,
                      color: NSColor.black.withAlphaComponent(0.32).cgColor)
    NSColor.black.setFill()
    tile.fill()
    context.restoreGState()

    context.saveGState()
    tile.addClip()
    tile.lineWidth = 8
    NSColor.white.withAlphaComponent(0.18).setStroke()
    tile.stroke()
    context.restoreGState()

    // Draw from the vector at every resolution. Give the mark more room
    // in small system lists such as Accessibility and Screen Recording.
    let box = mark.getBoxRect(.mediaBox)
    let side: CGFloat = pixels <= 32 ? 672 : 576
    let factor = side / max(box.width, box.height)
    context.translateBy(x: 512, y: 512)
    context.scaleBy(x: factor, y: factor)
    context.translateBy(x: -box.midX, y: -box.midY)
    context.drawPDFPage(mark)
    canvas.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        let name = "icon_\(size)x\(size)\(suffix).png"
        try drawIcon(pixels: size * scale).write(to: folder.appendingPathComponent(name))
    }
}
