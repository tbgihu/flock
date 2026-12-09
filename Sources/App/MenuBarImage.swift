import AppKit

/// Draws the menu bar's content (`MenuBarContent`), light and close together as the system's own items are. Each
/// Mac's values follow its short name, set upright, reading from bottom to top, in its color. Two values share a
/// place, one above the other, set small to fill the bar's height; one on its own is set larger. A flock is drawn
/// as a thin rim in its color around its Macs or its totals. Each place is as wide as its widest value now, its
/// values right-aligned: digits are all one width, so a place only grows or shrinks when a value gains or loses a
/// digit, and the gap between places is always the same. Every line is on a device pixel.
@MainActor
enum MenuBarImage {
    /// The content's height. A rim stands `rimOutset` above and below it: the status item takes an image taller
    /// than the system's 22 points, and the bar (30 points, 39 beside a notch) leaves room for it.
    static let height: CGFloat = 22, rimOutset: CGFloat = 2
    static let fadedAlpha: CGFloat = 0.4
    /// Between a Mac's places, between its short name and its values, between Macs, between groups, and inside a
    /// rim, from its line to what it holds.
    static let columnGap: CGFloat = 3, tagGap: CGFloat = 2.5, entryGap: CGFloat = 7, groupGap: CGFloat = 4,
               rimPadding: CGFloat = 4
    static let rimWidth: CGFloat = 1, rimRadius: CGFloat = 4.5

    /// One font for every short name, in its natural proportions. A name too long for the bar's height (most of
    /// four characters) is set smaller as a whole, never narrowed, so it reads the same as a shorter one.
    static let tagFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
    static var tagWidth: CGFloat { (tagFont.capHeight * 2).rounded(.up) / 2 }
    /// The room a short name has along its line: the bar's height inside a rim, with half a point to spare at
    /// each end.
    static let tagLength: CGFloat = height - 2 * rimWidth - 1

    /// The fonts of a place, and where its baselines go, from the bottom.
    @MainActor
    struct Style {
        let font: NSFont
        let baselines: [CGFloat]

        static let single = Style(font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular), baselines: [6.5])
        static let stacked = Style(font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular), baselines: [12.5, 2.5])
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func style(_ column: [MenuBarContent.Value]) -> Style { column.count == 1 ? .single : .stacked }

    static func text(_ value: MenuBarContent.Value) -> String { value.text ?? "-" }

    static func width(_ column: [MenuBarContent.Value]) -> CGFloat {
        column.map { width(text($0), style(column).font) }.max() ?? 0
    }

    static func width(_ entry: MenuBarContent.Entry, tags: Bool) -> CGFloat {
        let columns = entry.columns.map(width)
        let tag = tags && entry.tag != nil ? tagWidth + tagGap : 0
        return tag + columns.reduce(0, +) + columnGap * CGFloat(max(columns.count - 1, 0))
    }

    static func width(_ group: MenuBarContent.Group, tags: Bool) -> CGFloat {
        let entries = group.entries.map { width($0, tags: tags) }
        let rim = group.rim == nil ? 0 : 2 * (rimWidth + rimPadding)
        return rim + entries.reduce(0, +) + entryGap * CGFloat(max(entries.count - 1, 0))
    }

    /// `tags`: whether short names are drawn, which with separate items is the whole menu bar's call.
    static func image(_ content: MenuBarContent, tags: Bool, appearance: NSAppearance) -> NSImage {
        let widths = content.groups.map { width($0, tags: tags) }
        let total = widths.reduce(0, +) + groupGap * CGFloat(max(widths.count - 1, 0))
        return NSImage(size: NSSize(width: ceil(total), height: height + 2 * rimOutset), flipped: false) { _ in
            MainActor.assumeIsolated {
                appearance.performAsCurrentDrawingAppearance {
                    NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: rimOutset)
                    var x: CGFloat = 0
                    for (group, width) in zip(content.groups, widths) {
                        draw(group, x: x, width: width, tags: tags)
                        x += width + groupGap
                    }
                }
            }
            return true
        }
    }

    private static func draw(_ group: MenuBarContent.Group, x: CGFloat, width: CGFloat, tags: Bool) {
        var x = x
        if let rim = group.rim {
            let faded = group.entries.allSatisfy(\.faded)
            self.rim(NSRect(x: x, y: -rimOutset, width: width, height: height + 2 * rimOutset),
                     color: rim.color.withAlphaComponent(faded ? fadedAlpha : 1))
            x += rimWidth + rimPadding
        }
        for entry in group.entries {
            draw(entry, x: x, tags: tags)
            x += self.width(entry, tags: tags) + entryGap
        }
    }

    /// The flock's rim: a thin rounded rectangle just inside `frame`.
    static func rim(_ frame: NSRect, color: NSColor) {
        color.setStroke()
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: rimWidth / 2, dy: rimWidth / 2), xRadius: rimRadius,
                                yRadius: rimRadius)
        path.lineWidth = rimWidth
        path.stroke()
    }

    private static func draw(_ entry: MenuBarContent.Entry, x: CGFloat, tags: Bool) {
        let alpha: CGFloat = entry.faded ? fadedAlpha : 1
        var x = x
        if tags, let tag = entry.tag {
            upright(tag, color: entry.tint.textColor.withAlphaComponent(alpha), x: x)
            x += tagWidth + tagGap
        }
        for column in entry.columns {
            let style = style(column), right = x + width(column)
            for (value, baseline) in zip(column, style.baselines) {
                let text = text(value)
                draw(text, style.font, NSColor.labelColor.withAlphaComponent(alpha),
                     at: NSPoint(x: right - width(text, style.font), y: baseline))
            }
            x = right + columnGap
        }
    }

    /// A short name turned to read from bottom to top, its capitals filling the strip at `x`, centred on the bar;
    /// set smaller as a whole when it is longer than the bar is high.
    private static func upright(_ tag: String, color: NSColor, x: CGFloat) {
        let natural = (tag as NSString).size(withAttributes: [.font: tagFont]).width
        let font = natural <= tagLength ? tagFont
            : NSFont.systemFont(ofSize: tagFont.pointSize * tagLength / natural, weight: .semibold)
        let length = (tag as NSString).size(withAttributes: [.font: font]).width
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: x + (tagWidth + font.capHeight) / 2, yBy: height / 2)
        transform.rotate(byDegrees: 90)
        transform.concat()
        draw(tag, font, color, at: NSPoint(x: -length / 2, y: 0))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Draws `string` with its baseline starting at `point`, on device pixels.
    private static func draw(_ string: String, _ font: NSFont, _ color: NSColor, at point: NSPoint) {
        let origin = NSPoint(x: (point.x * 2).rounded() / 2, y: (point.y * 2).rounded() / 2)
        (string as NSString).draw(with: NSRect(origin: origin, size: .zero), options: [],
                                  attributes: [.font: font, .foregroundColor: color])
    }

    /// `image` with an orange dot at its top right, for `appearance`: a template image, the sheep, is drawn in the
    /// color of the menu bar's text, so the dot keeps its color as it does beside the values.
    static func dotted(_ image: NSImage, appearance: NSAppearance) -> NSImage {
        let size = 4.0, gap = 1.5
        let dotted = NSImage(size: NSSize(width: image.size.width + gap + size, height: image.size.height), flipped: false) { rect in
            appearance.performAsCurrentDrawingAppearance {
                let frame = NSRect(origin: .zero, size: image.size)
                image.draw(in: frame)
                if image.isTemplate {
                    NSColor.labelColor.set()
                    frame.fill(using: .sourceAtop)
                }
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.maxX - size, y: rect.maxY - size - 2, width: size, height: size)).fill()
            }
            return true
        }
        return dotted
    }
}
