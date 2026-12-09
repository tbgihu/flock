import AppKit

/// Flock's sheep, one filled silhouette as Apple's icons and the filled SF Symbols are: a body and neck of wool with
/// a soft, curly edge, a small head held up at the front with curls on top, and four sturdy legs. Its ear and eye are
/// cut out of it. A sheep in front is cut free of the ones behind it by a thin gap, so a flock reads in one color.
/// The menu bar's glyph, each flock's mark in Settings and the app icon are all drawn from it, so the sheep is one
/// character everywhere.
@MainActor
enum Sheep {
    /// One sheep placed in a picture: its outline, the features cut out of it, and the gap that sets it apart from
    /// what is behind it, which scales with it.
    struct Figure {
        let body: CGPath
        let features: [CGPath]
        let gap: CGFloat
    }

    /// The sheep facing right, about 0.71 wide and 0.51 tall, in a space where y goes up.
    private static let unit: (body: CGPath, features: [CGPath]) = {
        func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, turn: CGFloat = 0) -> CGPath {
            var place = CGAffineTransform(translationX: x, y: y).rotated(by: turn * .pi / 180)
            return CGPath(ellipseIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry), transform: &place)
        }
        // The body is one outline, the union of its parts, so its gap follows the outline alone.
        var parts = [woolly(centre: CGPoint(x: 0.42, y: 0.45), radii: CGSize(width: 0.27, height: 0.18),
                            squareness: 2.05, turn: 3, curls: 24),
                     woolly(centre: CGPoint(x: 0.645, y: 0.53), radii: CGSize(width: 0.105, height: 0.085),
                            squareness: 2, turn: 40, curls: 11)]
        // The head: a crown and a narrower muzzle joined by their common tangents, under three curls.
        let head = CGMutablePath()
        let crown = (centre: CGPoint(x: 0.73, y: 0.565), radius: 0.078 as CGFloat)
        let muzzle = (centre: CGPoint(x: 0.81, y: 0.505), radius: 0.038 as CGFloat)
        let heading = atan2(muzzle.centre.y - crown.centre.y, muzzle.centre.x - crown.centre.x)
        let reach = acos((crown.radius - muzzle.radius)
                         / hypot(muzzle.centre.x - crown.centre.x, muzzle.centre.y - crown.centre.y))
        head.addArc(center: crown.centre, radius: crown.radius, startAngle: heading + reach,
                    endAngle: heading - reach + 2 * .pi, clockwise: false)
        head.addArc(center: muzzle.centre, radius: muzzle.radius, startAngle: heading - reach,
                    endAngle: heading + reach, clockwise: false)
        head.closeSubpath()
        parts.append(head)
        let top: [(CGFloat, CGFloat, CGFloat)] = [(0.685, 0.62, 0.032), (0.725, 0.64, 0.032), (0.765, 0.625, 0.028)]
        for (x, y, r) in top { parts.append(oval(x, y, r, r)) }
        // The legs taper from the wool to round hooves; the near leg of each pair stands a little apart.
        let stance: [(top: CGFloat, hoof: CGFloat)] = [(0.25, 0.245), (0.32, 0.33), (0.53, 0.525), (0.60, 0.615)]
        for leg in stance {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: leg.top - 0.031, y: 0.34))
            path.addLine(to: CGPoint(x: leg.hoof - 0.022, y: 0.187))
            path.addArc(center: CGPoint(x: leg.hoof, y: 0.187), radius: 0.022, startAngle: .pi, endAngle: 2 * .pi,
                        clockwise: false)
            path.addLine(to: CGPoint(x: leg.top + 0.031, y: 0.34))
            path.closeSubpath()
            parts.append(path)
        }
        let features = [oval(0.69, 0.588, 0.026, 0.009, turn: 25), oval(0.768, 0.565, 0.011, 0.011)]
        return (parts.dropFirst().reduce(parts[0]) { $0.union($1) }, features)
    }()

    /// A rounded shape with a woolly edge: a superellipse of `squareness` (2 is an ellipse) turned `turn` degrees,
    /// its outline split into `curls` equal lengths, each bulging out a little and a little more or less than the
    /// next, so the edge reads as wool and not as a row of circles.
    private static func woolly(centre: CGPoint, radii: CGSize, squareness: CGFloat, turn: CGFloat,
                               curls: Int) -> CGPath {
        let place = CGAffineTransform(translationX: centre.x, y: centre.y).rotated(by: turn * .pi / 180)
        func power(_ value: CGFloat) -> CGFloat { copysign(pow(abs(value), 2 / squareness), value) }
        let dense = (0..<720).map { index in
            let angle = CGFloat(index) * 2 * .pi / 720
            return CGPoint(x: radii.width * power(cos(angle)), y: radii.height * power(sin(angle))).applying(place)
        }
        var lengths: [CGFloat] = [0]
        for index in dense.indices {
            let a = dense[index], b = dense[(index + 1) % dense.count]
            lengths.append(lengths[index] + hypot(b.x - a.x, b.y - a.y))
        }
        var points: [CGPoint] = []
        var index = 0
        for curl in 0..<curls {
            let wanted = CGFloat(curl) * lengths[dense.count] / CGFloat(curls)
            while lengths[index + 1] < wanted { index += 1 }
            points.append(dense[index])
        }
        let path = CGMutablePath()
        path.move(to: points[0])
        for (curl, a) in points.enumerated() {
            let b = points[(curl + 1) % points.count]
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let length = hypot(b.x - a.x, b.y - a.y)
            var normal = CGPoint(x: (b.y - a.y) / length, y: (a.x - b.x) / length)
            if (middle.x - centre.x) * normal.x + (middle.y - centre.y) * normal.y < 0 {
                normal = CGPoint(x: -normal.x, y: -normal.y)
            }
            let bulge = 0.032 * (1 + 0.3 * sin(CGFloat(curl) * 2.3) + 0.15 * sin(CGFloat(curl) * 5.1))
            path.addQuadCurve(to: b, control: CGPoint(x: middle.x + normal.x * bulge, y: middle.y + normal.y * bulge))
        }
        path.closeSubpath()
        return path
    }

    /// The sheep as large as fits in `rect`, centred on it, with a gap of `gap` times its height, facing right or,
    /// mirrored, left.
    static func figure(in rect: CGRect, gap: CGFloat, facingLeft: Bool = false) -> Figure {
        let bounds = unit.body.boundingBoxOfPath
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        var place = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: facingLeft ? -scale : scale, y: scale)
            .translatedBy(x: -bounds.midX, y: -bounds.midY)
        return Figure(body: unit.body.copy(using: &place)!, features: unit.features.map { $0.copy(using: &place)! },
                      gap: gap * bounds.height * scale)
    }

    /// Draws one sheep over what was drawn before on its `layer`, which it clears for its gap all around: filled with
    /// a gradient from top to bottom, its ear and eye cut out.
    static func draw(_ sheep: Figure, fill: (top: NSColor, bottom: NSColor)) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setLineJoin(.round)
        context.setBlendMode(.clear)
        context.setLineWidth(2 * sheep.gap)
        context.addPath(sheep.body)
        context.fillPath()
        context.addPath(sheep.body)
        context.strokePath()
        context.setBlendMode(.normal)
        context.saveGState()
        let box = sheep.body.boundingBoxOfPath
        context.addPath(sheep.body)
        context.clip()
        let gradient = CGGradient(colorsSpace: nil, colors: [fill.top.cgColor, fill.bottom.cgColor] as CFArray,
                                  locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY),
                                   end: CGPoint(x: box.midX, y: box.minY), options: [])
        context.restoreGState()
        context.setBlendMode(.clear)
        for feature in sheep.features {
            context.addPath(feature)
            context.fillPath()
        }
        context.restoreGState()
    }

    /// Draws one sheep in a single color.
    static func draw(_ sheep: Figure, color: NSColor) {
        draw(sheep, fill: (color, color))
    }

    /// Draws sheep on a layer of their own, so the gaps they clear show what is under the picture, never clearing it.
    static func layer(_ draw: () -> Void) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
    }

    /// The menu bar's glyph when it shows no value: one sheep, a template image as SF Symbols are, as tall as the
    /// menu bar's own symbols.
    static var glyph: NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { rect in
            MainActor.assumeIsolated {
                layer { draw(figure(in: rect.insetBy(dx: 0.5, dy: 0.5), gap: 0.069), color: .black) }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Flock"
        return image
    }

    /// A flock's mark in Settings: two sheep in its color, the one behind smaller and higher, as a flock seen across
    /// a field.
    static func flock(_ color: NSColor, size: NSSize = NSSize(width: 28, height: 17)) -> NSImage {
        NSImage(size: size, flipped: false) { _ in
            MainActor.assumeIsolated {
                layer {
                    draw(figure(in: CGRect(x: 0, y: 6, width: 13, height: 11), gap: 0.12), color: color)
                    draw(figure(in: CGRect(x: size.width - 15.5, y: 0, width: 15.5, height: 12.5), gap: 0.12),
                         color: color)
                }
            }
            return true
        }
    }
}
