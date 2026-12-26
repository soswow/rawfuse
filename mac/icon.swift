// Draws AppIcon.icns: swift icon.swift FOLDER && iconutil -c icns FOLDER -o AppIcon.icns
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale, k = CGFloat(pixels) / 1024
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: CGRect(x: x * k, y: y * k, width: w * k, height: h * k), xRadius: r * k, yRadius: r * k) }
        NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.21, blue: 0.25, alpha: 1), ending: NSColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1))!.draw(in: rounded(100, 100, 824, 824, 185), angle: -90)
        // A bracket of exposures, dark to bright, fused into the light above.
        for (i, level) in [0.20, 0.38, 0.62, 0.95].enumerated() {
            NSColor(srgbRed: level, green: level * 0.86, blue: level * 0.62, alpha: 1).setFill()
            rounded(212 + CGFloat(i) * 156, 230, 132, 170 + CGFloat(i) * 60, 26).fill()
        }
        let sun = NSBezierPath(ovalIn: CGRect(x: 412 * k, y: 640 * k, width: 200 * k, height: 200 * k))
        NSColor(srgbRed: 1, green: 0.78, blue: 0.32, alpha: 1).setFill()
        sun.fill()
        NSGraphicsContext.current?.flushGraphics()
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
