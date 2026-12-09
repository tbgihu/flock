import AppKit

/// Draws the app icon (seen in Finder, Login Items and Spotlight): three lavender sheep, one in front of two, on
/// white. build.sh turns the .iconset into AppIcon.icns.
///
/// It follows Apple's icon guidelines for macOS 26 and later: filled shapes with soft gradients, no drop shadow or
/// highlight drawn in, and a fully opaque square that macOS masks to its own shape. An icon with transparent margins
/// is instead shrunk onto a gray plate.
@MainActor
enum Icon {
    static func write(to iconset: URL) {
        try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                try? png(pixels).write(to: iconset.appending(path: name))
            }
        }
    }

    private static func png(_ pixels: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 1024, height: 1024)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(pixels)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    private static let lavender = (top: NSColor(srgbRed: 0.737, green: 0.663, blue: 0.965, alpha: 1),
                                   bottom: NSColor(srgbRed: 0.549, green: 0.447, blue: 0.886, alpha: 1))

    /// The flock drawn at `pixels`, back to front, each sheep in the box it fills: a loose flock, one far off, one
    /// turned toward the others and one in front. At 64 pixels and below, where three blur, one large sheep with a
    /// wider gap, as Apple redraws its own icons for small sizes.
    private static func flock(_ pixels: Int) -> [Sheep.Figure] {
        if pixels <= 64 { return [Sheep.figure(in: CGRect(x: 92, y: 212, width: 840, height: 600), gap: 0.079)] }
        return [Sheep.figure(in: CGRect(x: 140, y: 640, width: 270, height: 193), gap: 0.055),
                Sheep.figure(in: CGRect(x: 575, y: 500, width: 360, height: 257), gap: 0.055, facingLeft: true),
                Sheep.figure(in: CGRect(x: 190, y: 190, width: 520, height: 371), gap: 0.055)]
    }

    private static func draw(_ pixels: Int) {
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()
        Sheep.layer {
            for sheep in flock(pixels) { Sheep.draw(sheep, fill: lavender) }
        }
    }
}
