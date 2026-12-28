import AppKit

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
    NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
}

func drawIcon() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(21, 56, 122), ending: color(24, 136, 219))!.draw(in: tile, angle: 74)
    let back = NSBezierPath(roundedRect: NSRect(x: 218, y: 272, width: 588, height: 448), xRadius: 74, yRadius: 74)
    color(12, 42, 94).setFill()
    back.fill()
    for (offset, fill) in [(0, color(125, 210, 253)), (84, color(205, 239, 255))] {
        fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: 285, y: 360 - offset, width: 454, height: 340), xRadius: 34, yRadius: 34)
            .fill()
    }
    let front = NSBezierPath()
    front.move(to: NSPoint(x: 218, y: 491))
    front.line(to: NSPoint(x: 395, y: 491))
    front.curve(
        to: NSPoint(x: 629, y: 491), controlPoint1: NSPoint(x: 403, y: 350), controlPoint2: NSPoint(x: 621, y: 350))
    front.line(to: NSPoint(x: 806, y: 491))
    front.line(to: NSPoint(x: 806, y: 270))
    front.line(to: NSPoint(x: 218, y: 270))
    front.close()
    NSGraphicsContext.saveGraphicsState()
    back.addClip()
    NSColor.white.setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: 630, y: 597, width: 208, height: 208)).fill()
    color(255, 116, 65).setFill()
    NSBezierPath(ovalIn: NSRect(x: 650, y: 617, width: 168, height: 168)).fill()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
    }
}
