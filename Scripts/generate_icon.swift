import AppKit
import ImageIO

do {
    guard CommandLine.arguments.count == 2 else {
        throw CocoaError(.fileWriteInvalidFileName)
    }
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    let side: CGFloat = 1024
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        let tile = NSBezierPath(roundedRect: NSRect(x: 104, y: 104, width: 816, height: 816), xRadius: 188, yRadius: 188)
        NSColor(srgbRed: 0.18, green: 0.25, blue: 0.49, alpha: 1).setFill()
        tile.fill()

        let code = NSBezierPath()
        code.lineWidth = 45
        code.lineCapStyle = .round
        code.lineJoinStyle = .round
        code.move(to: NSPoint(x: 394, y: 639))
        code.line(to: NSPoint(x: 268, y: 512))
        code.line(to: NSPoint(x: 394, y: 385))
        code.move(to: NSPoint(x: 630, y: 639))
        code.line(to: NSPoint(x: 756, y: 512))
        code.line(to: NSPoint(x: 630, y: 385))
        NSColor.white.setStroke()
        code.stroke()

        let slash = NSBezierPath()
        slash.lineWidth = 41
        slash.lineCapStyle = .round
        slash.move(to: NSPoint(x: 556, y: 649))
        slash.line(to: NSPoint(x: 473, y: 375))
        NSColor(srgbRed: 0.58, green: 0.83, blue: 1, alpha: 1).setStroke()
        slash.stroke()
        return true
    }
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
} catch {
    FileHandle.standardError.write(Data("无法生成 Caby 图标：\(error.localizedDescription)\n".utf8))
    exit(1)
}
