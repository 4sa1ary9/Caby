import AppKit
import ImageIO

// 生成可选的应用图标：Caby.icns 为默认的白菜，AppIcon-<名称>.icns 供设置中切换程序坞图标。
// 名称须与 DeviceSettings.AppIcon 的 rawValue 一致。

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

struct Cabbage {
    let top: UInt32, bottom: UInt32
    let ink: UInt32, head: UInt32, leaf: UInt32, eye: UInt32
    var stars = false
}

let tileRect = NSRect(x: 100, y: 100, width: 824, height: 824)

func drawTile(_ top: UInt32, _ bottom: UInt32) {
    let tile = NSBezierPath(roundedRect: tileRect, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 24
    shadow.shadowColor = color(0x000000, 0.22)
    shadow.set()
    color(bottom).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(top), ending: color(bottom))?.draw(in: tile, angle: -90)
}

func mirrored(_ path: NSBezierPath) -> NSBezierPath {
    let copy = path.copy() as! NSBezierPath
    var transform = AffineTransform(translationByX: 1024, byY: 0)
    transform.scale(x: -1, y: 1)
    copy.transform(using: transform)
    return copy
}

func stroke(_ path: NSBezierPath, _ width: CGFloat, _ ink: NSColor) {
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    ink.setStroke()
    path.stroke()
}

func drawCabbage(_ style: Cabbage) {
    drawTile(style.top, style.bottom)
    let ink = color(style.ink)

    if style.stars {
        for (x, y, r) in [(250.0, 800.0, 13.0), (330, 860, 7), (790, 820, 10), (735, 875, 6), (850, 720, 6)] {
            color(0xFFE9A8, 0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
        }
    }

    color(0x000000, style.stars ? 0.28 : 0.09).setFill()
    NSBezierPath(ovalIn: NSRect(x: 322, y: 236, width: 380, height: 48)).fill()

    // 菜心：圆圆的浅色叶球，侧面两道叶片的弧线。
    let head = NSBezierPath(ovalIn: NSRect(x: 302, y: 318, width: 420, height: 412))
    color(style.head).setFill()
    head.fill()
    stroke(head, 24, ink)
    let layer = NSBezierPath()
    layer.move(to: NSPoint(x: 566, y: 690))
    layer.curve(to: NSPoint(x: 668, y: 560), controlPoint1: NSPoint(x: 626, y: 676), controlPoint2: NSPoint(x: 664, y: 624))
    stroke(layer, 16, ink)
    let small = NSBezierPath()
    small.move(to: NSPoint(x: 384, y: 616))
    small.curve(to: NSPoint(x: 444, y: 684), controlPoint1: NSPoint(x: 392, y: 650), controlPoint2: NSPoint(x: 414, y: 674))
    stroke(small, 16, ink)

    // 外叶像一只碗从底部托住叶球，两侧叶尖略向外翘。
    let leaves = NSBezierPath()
    leaves.move(to: NSPoint(x: 256, y: 604))
    leaves.curve(to: NSPoint(x: 512, y: 262), controlPoint1: NSPoint(x: 222, y: 420), controlPoint2: NSPoint(x: 340, y: 262))
    leaves.curve(to: NSPoint(x: 768, y: 604), controlPoint1: NSPoint(x: 684, y: 262), controlPoint2: NSPoint(x: 802, y: 420))
    leaves.curve(to: NSPoint(x: 512, y: 356), controlPoint1: NSPoint(x: 724, y: 474), controlPoint2: NSPoint(x: 622, y: 356))
    leaves.curve(to: NSPoint(x: 256, y: 604), controlPoint1: NSPoint(x: 402, y: 356), controlPoint2: NSPoint(x: 300, y: 474))
    leaves.close()
    color(style.leaf).setFill()
    leaves.fill()
    stroke(leaves, 24, ink)
    let vein = NSBezierPath()
    vein.move(to: NSPoint(x: 494, y: 308))
    vein.curve(to: NSPoint(x: 282, y: 536), controlPoint1: NSPoint(x: 398, y: 304), controlPoint2: NSPoint(x: 300, y: 404))
    for path in [vein, mirrored(vein)] { stroke(path, 13, ink) }

    // 脸：黑豆眼、小嘴和腮红。
    color(0xFF8FA3, 0.55).setFill()
    for x in [404.0, 620] { NSBezierPath(ovalIn: NSRect(x: x - 28, y: 476, width: 56, height: 32)).fill() }
    for x in [452.0, 572] {
        color(style.eye).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 17, y: 518, width: 34, height: 42)).fill()
        color(0xFFFFFF).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 7, y: 542, width: 11, height: 11)).fill()
    }
    let smile = NSBezierPath()
    smile.move(to: NSPoint(x: 490, y: 498))
    smile.curve(to: NSPoint(x: 534, y: 498), controlPoint1: NSPoint(x: 498, y: 474), controlPoint2: NSPoint(x: 526, y: 474))
    stroke(smile, 12, color(style.eye))
}

func drawCode() {
    drawTile(0x2E3F7D, 0x2E3F7D)
    let code = NSBezierPath()
    code.move(to: NSPoint(x: 394, y: 639))
    code.line(to: NSPoint(x: 268, y: 512))
    code.line(to: NSPoint(x: 394, y: 385))
    code.move(to: NSPoint(x: 630, y: 639))
    code.line(to: NSPoint(x: 756, y: 512))
    code.line(to: NSPoint(x: 630, y: 385))
    stroke(code, 45, .white)
    let slash = NSBezierPath()
    slash.move(to: NSPoint(x: 556, y: 649))
    slash.line(to: NSPoint(x: 473, y: 375))
    stroke(slash, 41, color(0x94D4FF))
}

let icons: [(name: String, draw: () -> Void)] = [
    ("cabbage", { drawCabbage(.init(top: 0xFFF8E7, bottom: 0xFCE7C4, ink: 0x3A6B2C, head: 0xE6F6B9, leaf: 0x92CF63, eye: 0x2B3825)) }),
    ("purple", { drawCabbage(.init(top: 0xF7F0FF, bottom: 0xE5D6FB, ink: 0x523080, head: 0xEBDDFB, leaf: 0xAD86E0, eye: 0x2F2442)) }),
    ("night", { drawCabbage(.init(top: 0x2C3A5E, bottom: 0x161E36, ink: 0x2F5A25, head: 0xE6F6B9, leaf: 0x92CF63, eye: 0x2B3825, stars: true)) }),
    ("code", drawCode),
]

func writeIcon(_ draw: @escaping () -> Void, to output: URL) throws {
    let image = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in draw(); return true }
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let source = bitmap.cgImage,
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let data = CFDataCreateMutable(nil, 0),
          let destination = CGImageDestinationCreateWithData(data, "com.apple.icns" as CFString, 10, nil)
    else { throw CocoaError(.fileWriteUnknown) }

    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            guard let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw CocoaError(.fileWriteUnknown) }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            guard let representation = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            let dpi = 72 * scale
            CGImageDestinationAddImage(destination, representation, [
                kCGImagePropertyDPIWidth: dpi,
                kCGImagePropertyDPIHeight: dpi,
            ] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    try (data as Data).write(to: output)
}

do {
    guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileWriteInvalidFileName) }
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for icon in icons {
        try writeIcon(icon.draw, to: directory.appending(path: "AppIcon-\(icon.name).icns"))
    }
    try FileManager.default.copyItem(
        at: directory.appending(path: "AppIcon-\(icons[0].name).icns"), to: directory.appending(path: "Caby.icns")
    )
} catch {
    FileHandle.standardError.write(Data("无法生成 Caby 图标：\(error.localizedDescription)\n".utf8))
    exit(1)
}
