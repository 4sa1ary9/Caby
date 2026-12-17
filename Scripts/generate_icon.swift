import AppKit
import ImageIO

// 生成全部图标：Caby.icns 为默认白菜；AppIcon-<名称>.icns 供设置中切换程序坞图标；
// MenuBarIcon-<名称>.png（含 @2x）为菜单栏模板图。名称与 DeviceSettings 中的 rawValue 一致。

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }

func bezier(_ a: NSPoint, _ b: NSPoint, _ c: NSPoint, _ d: NSPoint, _ t: CGFloat) -> NSPoint {
    let u = 1 - t
    return P(u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x,
             u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y)
}

extension NSBezierPath {
    /// 沿一段三次曲线画叶缘的波浪：每一小段向行进方向的右侧鼓出。
    func wavy(_ c1: NSPoint, _ c2: NSPoint, _ end: NSPoint, bumps: Int, depth: CGFloat) {
        let start = currentPoint
        var previous = start
        for index in 1...bumps {
            let next = bezier(start, c1, c2, end, CGFloat(index) / CGFloat(bumps))
            let dx = next.x - previous.x, dy = next.y - previous.y
            let length = max(hypot(dx, dy), 1)
            let mid = P((previous.x + next.x) / 2 + dy / length * depth, (previous.y + next.y) / 2 - dx / length * depth)
            curve(to: next, controlPoint1: P(previous.x + (mid.x - previous.x) * 1.1, previous.y + (mid.y - previous.y) * 1.1),
                  controlPoint2: P(next.x + (mid.x - next.x) * 1.1, next.y + (mid.y - next.y) * 1.1))
            previous = next
        }
    }
}

func mirrored(_ path: NSBezierPath) -> NSBezierPath {
    let copy = path.copy() as! NSBezierPath
    var transform = AffineTransform(translationByX: 1024, byY: 0)
    transform.scale(x: -1, y: 1)
    copy.transform(using: transform)
    return copy
}

func curve(_ points: NSPoint...) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: points[0])
    path.curve(to: points[points.count - 1], controlPoint1: points[1], controlPoint2: points[points.count - 2])
    return path
}

// 白菜由左右两片后叶、圆形菜心和左右两片前叶叠成，坐标为 1024 画布，根部在底部中央。
func backLeaf() -> NSBezierPath {
    let leaf = NSBezierPath()
    leaf.move(to: P(500, 262))
    leaf.curve(to: P(196, 470), controlPoint1: P(380, 254), controlPoint2: P(220, 330))
    leaf.wavy(P(176, 560), P(196, 676), P(268, 734), bumps: 4, depth: 18)
    leaf.curve(to: P(376, 694), controlPoint1: P(312, 772), controlPoint2: P(370, 752))
    leaf.curve(to: P(500, 262), controlPoint1: P(384, 560), controlPoint2: P(440, 330))
    leaf.close()
    return leaf
}

func frontLeaf() -> NSBezierPath {
    let leaf = NSBezierPath()
    leaf.move(to: P(520, 262))
    leaf.curve(to: P(262, 420), controlPoint1: P(400, 252), controlPoint2: P(290, 316))
    leaf.wavy(P(240, 520), P(270, 600), P(330, 640), bumps: 3, depth: 14)
    leaf.wavy(P(400, 640), P(500, 560), P(560, 470), bumps: 4, depth: 14)
    leaf.curve(to: P(520, 262), controlPoint1: P(560, 380), controlPoint2: P(540, 300))
    leaf.close()
    return leaf
}

func cabbageLayers() -> [NSBezierPath] {
    [backLeaf(), mirrored(backLeaf()), NSBezierPath(ovalIn: NSRect(x: 318, y: 372, width: 388, height: 388)),
     frontLeaf(), mirrored(frontLeaf())]
}

struct Palette {
    let top: UInt32, bottom: UInt32, ink: UInt32, head: UInt32, back: UInt32, front: UInt32, vein: UInt32
    var stars = false
}

func drawTile(_ top: UInt32, _ bottom: UInt32) {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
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

func drawCabbage(_ palette: Palette) {
    drawTile(palette.top, palette.bottom)
    let ink = color(palette.ink)
    func stroke(_ path: NSBezierPath, _ width: CGFloat, _ stroke: NSColor) {
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        stroke.setStroke()
        path.stroke()
    }

    if palette.stars {
        color(0xFFE9A8, 0.9).setFill()
        for (x, y, r) in [(232.0, 830.0, 12.0), (318, 878, 7), (800, 846, 10), (724, 884, 6), (860, 780, 6)] {
            NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
        }
    }
    color(0x000000, palette.stars ? 0.28 : 0.08).setFill()
    NSBezierPath(ovalIn: NSRect(x: 300, y: 222, width: 424, height: 50)).fill()

    let layers = cabbageLayers()
    for (path, fill) in zip(layers, [palette.back, palette.back, palette.head]) {
        color(fill).setFill()
        path.fill()
        stroke(path, 22, ink)
    }
    // 菜心上两道包叶的弧线。
    stroke(curve(P(448, 748), P(388, 700), P(372, 620)), 16, ink)
    stroke(curve(P(560, 752), P(650, 720), P(676, 620)), 16, ink)

    // 前叶：浅色主脉从根部伸出，再分出几条侧脉。
    let veins = [curve(P(508, 290), P(420, 330), P(350, 430), P(320, 560)), curve(P(440, 330), P(440, 410), P(470, 500)),
                 curve(P(380, 380), P(390, 470), P(420, 580)), curve(P(340, 470), P(300, 480), P(270, 470))]
    for (leaf, leafVeins) in [(layers[3], veins), (layers[4], veins.map(mirrored))] {
        color(palette.front).setFill()
        leaf.fill()
        for vein in leafVeins { stroke(vein, 12, color(palette.vein)) }
        stroke(leaf, 22, ink)
    }
}

func drawCode() {
    drawTile(0x2E3F7D, 0x2E3F7D)
    let code = NSBezierPath()
    code.move(to: P(394, 639))
    code.line(to: P(268, 512))
    code.line(to: P(394, 385))
    code.move(to: P(630, 639))
    code.line(to: P(756, 512))
    code.line(to: P(630, 385))
    code.lineWidth = 45
    code.lineCapStyle = .round
    code.lineJoinStyle = .round
    NSColor.white.setStroke()
    code.stroke()
    let slash = NSBezierPath()
    slash.move(to: P(556, 649))
    slash.line(to: P(473, 375))
    slash.lineWidth = 41
    slash.lineCapStyle = .round
    color(0x94D4FF).setStroke()
    slash.stroke()
}

/// 18pt 菜单栏模板图：线条款只描边；实心款填满外叶、菜心仍描边，叶片之间留一道缝。
func drawMenuBarCabbage(solid: Bool) {
    guard let context = NSGraphicsContext.current else { return }
    let transform = NSAffineTransform()
    transform.translateX(by: 9, yBy: 8.8)
    transform.scale(by: 16.0 / 700)
    transform.translateX(by: -512, yBy: -512)
    transform.concat()
    let width: CGFloat = 1.1 * 700 / 16
    NSColor.black.set()
    for (index, path) in cabbageLayers().enumerated() {
        path.lineJoinStyle = .round
        if solid && index != 2 {
            if index > 0 {
                context.compositingOperation = .clear
                path.lineWidth = width * 1.8
                path.stroke()
            }
            context.compositingOperation = .sourceOver
            path.fill()
        } else {
            context.compositingOperation = .clear
            path.fill()
            context.compositingOperation = .sourceOver
            path.lineWidth = width
            path.stroke()
        }
    }
}

func bitmap(pixels: Int, points: CGFloat, _ draw: @escaping () -> Void) throws -> NSBitmapImageRep {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else { throw CocoaError(.fileWriteUnknown) }
    rep.size = NSSize(width: points, height: points)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / points, y: CGFloat(pixels) / points)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writeIcon(_ draw: @escaping () -> Void, to output: URL) throws {
    guard let source = try bitmap(pixels: 1024, points: 1024, draw).cgImage,
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let data = CFDataCreateMutable(nil, 0),
          let destination = CGImageDestinationCreateWithData(data, "com.apple.icns" as CFString, 10, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    // 只按 1024 画一次再缩小：NSShadow 的偏移和模糊不随坐标缩放，直接画小尺寸会让阴影过重。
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

let appIcons: [(name: String, draw: () -> Void)] = [
    ("cabbage", { drawCabbage(.init(top: 0xFFF8E7, bottom: 0xFCE7C4, ink: 0x2F5E25, head: 0xE8F6BE, back: 0x6FB443, front: 0x9BD46A, vein: 0xE2F3BE)) }),
    ("purple", { drawCabbage(.init(top: 0xF7F0FF, bottom: 0xE5D6FB, ink: 0x4A2A75, head: 0xEEDDFC, back: 0x8A5AC6, front: 0xB28BE3, vein: 0xEADCFB)) }),
    ("night", { drawCabbage(.init(top: 0x2C3A5E, bottom: 0x161E36, ink: 0x1F4318, head: 0xE8F6BE, back: 0x6FB443, front: 0x9BD46A, vein: 0xE2F3BE, stars: true)) }),
    ("code", drawCode),
]

do {
    guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileWriteInvalidFileName) }
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for icon in appIcons {
        try writeIcon(icon.draw, to: directory.appending(path: "AppIcon-\(icon.name).icns"))
    }
    try FileManager.default.copyItem(
        at: directory.appending(path: "AppIcon-\(appIcons[0].name).icns"), to: directory.appending(path: "Caby.icns")
    )
    for (name, solid) in [("cabbage", false), ("solid", true)] {
        for (suffix, pixels) in [("", 18), ("@2x", 36)] {
            guard let png = try bitmap(pixels: pixels, points: 18, { drawMenuBarCabbage(solid: solid) })
                .representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: directory.appending(path: "MenuBarIcon-\(name)\(suffix).png"))
        }
    }
} catch {
    FileHandle.standardError.write(Data("无法生成 Caby 图标：\(error.localizedDescription)\n".utf8))
    exit(1)
}
