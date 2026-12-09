import AppKit

extension Tint {
    /// The system color it names, which resolves for the appearance it is drawn in: Default is the color of text.
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .cyan: .systemCyan
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        case .gray: .systemGray
        case .primary: .labelColor
        }
    }

    /// Adds it to a color menu as Finder shows a tag's color: a filled circle of it before its name. The circle is
    /// part of the title, not the item's image, which a pop-up button drawing only its own image leaves out.
    @MainActor
    func add(to popUp: NSPopUpButton) {
        popUp.addItem(withTitle: title)
        let item = popUp.lastItem
        item?.representedObject = rawValue
        let size = 10.0
        let dot = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        let font = popUp.font ?? .menuFont(ofSize: 0)
        let attachment = NSTextAttachment()
        attachment.image = dot
        attachment.bounds = NSRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
        let label = NSMutableAttributedString(attachment: attachment)
        label.append(NSAttributedString(string: "  " + title, attributes: [.font: font]))
        item?.attributedTitle = label
    }
}
