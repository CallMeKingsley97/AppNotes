import AppKit

// 使用 1024 点设计网格，图形坐标从左上角起算。
let canvasSize = 1024

func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: x, y: CGFloat(canvasSize) - y)
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func roundedRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(
        roundedRect: NSRect(origin: point(x, y + height), size: NSSize(width: width, height: height)),
        xRadius: radius, yRadius: radius
    )
}

func gradient(_ colors: [NSColor], from start: NSPoint, to end: NSPoint) {
    // 所有色标均由 sRGB 颜色组成，且至少有两个色标。
    guard let gradient = NSGradient(colors: colors) else {
        preconditionFailure("无效的图标渐变")
    }
    gradient.draw(from: start, to: end, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
}

func clipped(to path: NSBezierPath, draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    path.addClip()
    draw()
}

func shadowed(blur: CGFloat, offset: NSSize, opacity: CGFloat, draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let shadow = NSShadow()
    shadow.shadowColor = color(0x242044, alpha: opacity)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = offset
    shadow.set()
    draw()
}

func tileOutline() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: point(327, 100))
    path.line(to: point(697, 100))
    path.curve(to: point(924, 327), controlPoint1: point(860, 100), controlPoint2: point(924, 164))
    path.line(to: point(924, 697))
    path.curve(to: point(697, 924), controlPoint1: point(924, 860), controlPoint2: point(860, 924))
    path.line(to: point(327, 924))
    path.curve(to: point(100, 697), controlPoint1: point(164, 924), controlPoint2: point(100, 860))
    path.line(to: point(100, 327))
    path.curve(to: point(327, 100), controlPoint1: point(100, 164), controlPoint2: point(164, 100))
    path.close()
    return path
}

func drawIcon() {
    let tile = tileOutline()
    shadowed(blur: 16, offset: NSSize(width: 0, height: -8), opacity: 0.18) {
        color(0xE9E8F0).setFill()
        tile.fill()
    }
    clipped(to: tile) {
        gradient([color(0xFCFBFF), color(0xF1F0F7), color(0xE4E2EF)],
                 from: point(256, 100), to: point(766, 924))
        color(0xFFFFFF, alpha: 0.8).setStroke()
        tile.lineWidth = 3
        tile.stroke()
    }

    // 三枚应用色块与前景便笺组成紧凑的四宫格。
    let apps: [(CGFloat, CGFloat, UInt32, UInt32)] = [
        (235, 231, 0xA797FF, 0x7160E8),
        (535, 231, 0x84D9D0, 0x45B5AB),
        (235, 531, 0xFFB092, 0xF37E74)
    ]
    for (x, y, top, bottom) in apps {
        let app = roundedRect(x, y, 254, 254, radius: 64)
        shadowed(blur: 16, offset: NSSize(width: 0, height: -9), opacity: 0.12) {
            color(bottom).setFill()
            app.fill()
        }
        clipped(to: app) {
            gradient([color(top), color(bottom)], from: point(x, y), to: point(x + 254, y + 254))
        }
    }

    // 便笺轻轻错位，形成“把备注贴到应用上”的视觉关系。
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let transform = NSAffineTransform()
    transform.translateX(by: 665, yBy: 1024 - 655)
    transform.rotate(byDegrees: 8)
    transform.translateX(by: -665, yBy: -(1024 - 655))
    transform.concat()

    let note = roundedRect(478, 464, 338, 338, radius: 56)
    shadowed(blur: 26, offset: NSSize(width: 0, height: -15), opacity: 0.24) {
        color(0x4845A0).setFill()
        note.fill()
    }
    clipped(to: note) {
        gradient([color(0x6560CE), color(0x444198)], from: point(478, 464), to: point(816, 802))
        color(0xFFFFFF, alpha: 0.18).setStroke()
        note.lineWidth = 3
        note.stroke()
    }

    color(0xFFF9ED).setFill()
    roundedRect(539, 540, 116, 30, radius: 15).fill()
    color(0xF2EFFE).setFill()
    for (y, width) in [(610.0, 209.0), (672.0, 159.0)] {
        roundedRect(539, y, width, 26, radius: 13).fill()
    }

    // 底角用一块纸张翻折增加触感，不依赖细小描边。
    let fold = NSBezierPath()
    fold.move(to: point(816, 700))
    fold.line(to: point(816, 746))
    fold.curve(to: point(760, 802), controlPoint1: point(816, 783), controlPoint2: point(797, 802))
    fold.line(to: point(714, 802))
    fold.close()
    clipped(to: fold) {
        gradient([color(0xB9B2F5), color(0x8E85DC)], from: point(731, 716), to: point(804, 795))
        let crease = NSBezierPath()
        crease.move(to: point(714, 802))
        crease.line(to: point(816, 700))
        color(0xD4CEFF, alpha: 0.5).setStroke()
        crease.lineWidth = 3
        crease.stroke()
    }
}

enum IconError: Error {
    case missingOutputPath
    case imageCreationFailed
}

func renderIcon(to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: canvasSize, pixelsHigh: canvasSize,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw IconError.imageCreationFailed
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.cgContext.clear(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
    drawIcon()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError.imageCreationFailed
    }
    try png.write(to: url, options: .atomic)
}

guard CommandLine.arguments.count == 2 else {
    throw IconError.missingOutputPath
}
try renderIcon(to: URL(fileURLWithPath: CommandLine.arguments[1]))
