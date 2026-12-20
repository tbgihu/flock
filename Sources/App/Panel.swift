import AppKit

/// The panel: Liquid Glass dropping down from the status item, with your Macs, flock by flock, and all they share. It
/// never activates Flock, closes on a click elsewhere, Esc or the item, and is torn down when closed, so nothing of
/// it stays in memory.
@MainActor
final class PanelController {
    private let model: Model
    private var panel: Panel?
    private var content: PanelContent?
    private var monitors: [Any] = []
    var onSettings: (() -> Void)?
    /// The Settings sections where the updates a reminder points at are made (`Reminder`), nil for none; and what a
    /// click on it does.
    var reminder: [String]? {
        didSet { if reminder != oldValue { content?.reminder = reminder; reload() } }
    }
    var onReminder: (([String]) -> Void)?
    /// The status items' windows: a click there is the item's to handle.
    var itemWindows: () -> [NSWindow] = { [] }
    /// The panel opened below an item's window, or closed (nil).
    var onOpen: ((NSWindow?) -> Void)?
    /// The window the open panel hangs from.
    private(set) var anchor: NSWindow?

    init(model: Model) { self.model = model }

    var isOpen: Bool { panel != nil }

    func open(below anchor: NSWindow?) {
        guard panel == nil else { return }
        self.anchor = anchor
        let content = PanelContent(model: model)
        content.onSettings = { [weak self] in
            self?.close()
            self?.onSettings?()
        }
        content.reminder = reminder
        content.onReminder = { [weak self] sections in
            self?.close()
            self?.onReminder?(sections)
        }
        let panel = Panel(content: content)
        panel.onCancel = { [weak self] in self?.close() }
        self.panel = panel
        self.content = content
        model.panelOpen = true
        content.reload()
        place(panel, below: anchor)
        let fade = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = fade ? 0 : 1
        panel.orderFrontRegardless()
        panel.makeKey()
        if fade { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 } }
        NSAccessibility.post(element: panel, notification: .created)

        // Close on a click anywhere else: in other apps (global) or in Flock's other windows (local).
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, let panel = self.panel, event.window !== panel || !panel.isOnGlass(event),
                   !self.itemWindows().contains(where: { $0 === event.window }) { self.close() }
            }
            return event
        }) { monitors.append(local) }
        onOpen?(anchor)
    }

    func close() {
        guard let panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        self.panel = nil
        content = nil
        model.panelOpen = false
        panel.orderOut(nil)
        panel.contentView = nil
        anchor = nil
        onOpen?(nil)
    }

    func reload() {
        guard let panel, let content else { return }
        if content.reload() { fit(panel) }
    }

    private func place(_ panel: Panel, below anchor: NSWindow?) {
        // The item's own screen; when the item isn't on any (hidden by a full menu bar), the top right of the main
        // screen, where status items live.
        let shown = anchor.flatMap { $0.isVisible && $0.screen != nil ? $0 : nil }
        guard let screen = shown?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let item = shown?.frame ?? NSRect(x: visible.maxX - 8, y: visible.maxY, width: 0, height: 0)
        let size = NSSize(width: PanelContent.width, height: min(panel.wantedHeight, visible.height - 20))
        let x = min(max(item.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let top = min(item.minY, visible.maxY) - 6
        let glass = NSRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
        panel.setFrame(Panel.frame(around: glass), display: true)
    }

    /// Grows or shrinks the panel downwards, keeping its top edge under the item.
    private func fit(_ panel: Panel) {
        guard let screen = panel.screen else { return }
        var frame = panel.frame
        let height = min(panel.wantedHeight, screen.visibleFrame.height - 20) + Panel.margin.top + Panel.margin.bottom
        guard abs(frame.height - height) > 0.5 else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }
}

/// A borderless, non-activating panel whose whole content is one glass surface.
@MainActor
private final class Panel: NSPanel {
    /// Clear room around the glass for the shadow it draws: cut off at the window's edge, it shows as a grey square behind each
    /// rounded corner. Above there is only the gap to the menu bar, whose items must get their clicks.
    static let margin = NSEdgeInsets(top: 6, left: 32, bottom: 40, right: 32)

    var onCancel: (() -> Void)?
    private let glass = NSGlassEffectView()
    private let document: PanelContent

    init(content: PanelContent) {
        document = content
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelContent.width, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        // The glass draws its own edge. A window shadow on a clear borderless window makes the window server draw
        // an outline of the window's square frame too, a rim around the rounded glass.
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        autorecalculatesKeyViewLoop = true
        setAccessibilityLabel("Flock")

        glass.cornerRadius = 20
        let scroll = NSScrollView()
        scroll.contentView = TopClipView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = content
        content.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            content.topAnchor.constraint(equalTo: clip.topAnchor),
        ])
        glass.contentView = scroll
        glass.translatesAutoresizingMaskIntoConstraints = false
        let room = NSView()
        room.addSubview(glass)
        contentView = room
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: room.topAnchor, constant: Self.margin.top),
            glass.leadingAnchor.constraint(equalTo: room.leadingAnchor, constant: Self.margin.left),
            room.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: Self.margin.right),
            room.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: Self.margin.bottom),
        ])
    }

    /// The window's frame for the glass at `glass` on screen.
    static func frame(around glass: NSRect) -> NSRect {
        NSRect(x: glass.minX - margin.left, y: glass.minY - margin.bottom,
               width: glass.width + margin.left + margin.right, height: glass.height + margin.top + margin.bottom)
    }

    /// Whether a click was on the glass, not in the clear room around it.
    func isOnGlass(_ event: NSEvent) -> Bool { glass.frame.contains(event.locationInWindow) }

    var wantedHeight: CGFloat {
        document.layoutSubtreeIfNeeded()
        return ceil(document.fittingSize.height)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Keeps the panel's content at its top while it grows or shrinks.
private final class TopClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// The panel's content: each flock under its name and its totals, with a section per Mac of it, then the Macs of no
/// flock, in this Mac's order. A Mac's section has its short name in its color, its name unless that is the short
/// name, how fresh its reading is, and what it shares two by two, with a bar in its color where the value has a full
/// scale. At the foot, always, what is wrong with the connection if anything, and the gear that opens Settings. At
/// the top, when one is due, a reminder of an update waiting, which opens Settings where it is made.
@MainActor
final class PanelContent: NSView {
    /// Wide enough for the widest cell, "Memory" beside "511.9 of 512 GB", in each of a Mac's two columns.
    static let width: CGFloat = 346
    var onSettings: (() -> Void)?
    var reminder: [String]?
    var onReminder: (([String]) -> Void)?
    private let notice = NSButton(title: "Update available", target: nil, action: nil)

    /// What is shown, top to bottom: rebuilt only when it changes, otherwise updated in place.
    private enum Piece: Equatable {
        case flock(UUID)
        case mac(Section.Shape)
        /// A flock with no Macs, or a panel with nothing at all.
        case empty(String)
    }

    private let model: Model
    private let stack = NSStackView()
    private let pieces = NSStackView()
    private let status = NSTextField(labelWithString: "")
    private var layout: [Piece]?
    private var headers: [UUID: FlockHeader] = [:]
    private var sections: [Section] = []

    init(model: Model) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100))
        pieces.orientation = .vertical
        pieces.alignment = .leading
        pieces.spacing = 14
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let gear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")!,
                            target: self, action: #selector(settings))
        gear.isBordered = false
        gear.toolTip = "Settings"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [status, spacer, gear])
        footer.alignment = .centerY
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        notice.target = self
        notice.action = #selector(noticeClicked)
        notice.isBordered = false
        notice.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        notice.imagePosition = .imageLeading
        notice.contentTintColor = .controlAccentColor
        notice.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        notice.isHidden = true
        stack.addArrangedSubview(notice)
        stack.addArrangedSubview(pieces)
        stack.addArrangedSubview(footer)
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            pieces.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Brings the content up to date. Returns whether its height may have changed.
    @discardableResult
    func reload() -> Bool {
        let noticeChanged = notice.isHidden != (reminder == nil)
        notice.isHidden = reminder == nil
        let now = Date()
        let model = model
        let groups = model.sections
        let named = groups.contains { $0.flock != nil }
        var pieces: [Piece] = []
        for group in groups {
            // Macs of no flock under flocks get a heading of their own, so they don't read as the last flock's.
            if let flock = group.flock ?? (named ? Self.loose : nil) { pieces.append(.flock(flock)) }
            for id in group.macs {
                pieces.append(.mac(.init(id: id, metrics: model.available(id).ordered)))
            }
            if group.flock != nil, group.macs.isEmpty { pieces.append(.empty("No Macs")) }
        }
        if pieces.isEmpty { pieces.append(.empty("No Macs to show")) }
        let rebuilt = pieces != layout
        if rebuilt { rebuild(pieces) }
        for (id, header) in headers {
            if id == Self.loose {
                header.show(name: "Other Macs", tint: nil, totals: nil, faded: false)
            } else {
                let (totals, live) = model.totals(id, at: now)
                header.show(name: model.directory.flocks[id]?.name ?? "", tint: model.directory.tint(ofFlock: id),
                            totals: totals, faded: !live)
            }
        }
        for section in sections {
            let id = section.shape.id
            let device = model.roster.devices[id]
            let note: String?, empty: String, faded: Bool
            if id == model.me {
                (note, empty, faded) = ("This Mac", "Not sharing", false)
            } else if let device {
                let live = device.isLive(at: now)
                (note, empty, faded) = (live ? nil : Format.age(now.timeIntervalSince(device.received)), "Not sharing", !live)
            } else {
                let online = model.link.online.contains(id)
                (note, empty, faded) = (nil, online ? "Waiting for a reading" : "Offline", !online)
            }
            section.show(name: model.name(id), badge: model.badge(id), note: note, empty: empty,
                         reading: model.reading(id, at: now).reading, faded: faded)
        }
        let status = model.key == nil ? nil
            : model.server == .flockTooOld ? "Update Flock to continue: see Settings" : Self.status(model.link, now: now)
        self.status.stringValue = status ?? ""
        self.status.isHidden = status == nil
        return rebuilt || noticeChanged
    }

    /// The heading of the Macs of no flock, under flocks.
    private static let loose = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private func rebuild(_ layout: [Piece]) {
        pieces.arrangedSubviews.forEach { $0.removeFromSuperview() }
        headers = [:]
        sections = []
        for piece in layout {
            let view: NSView
            switch piece {
            case .flock(let id):
                let header = FlockHeader()
                headers[id] = header
                view = header
            case .mac(let shape):
                let section = Section(shape)
                sections.append(section)
                view = section
            case .empty(let text):
                let label = NSTextField(labelWithString: text)
                label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                label.textColor = .tertiaryLabelColor
                view = label
            }
            pieces.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: pieces.widthAnchor).isActive = true
            if case .flock = piece { pieces.setCustomSpacing(8, after: view) }
        }
        self.layout = layout
    }

    @objc private func settings() { onSettings?() }
    @objc private func noticeClicked() { reminder.map { onReminder?($0) } }

    /// One line about the connection of a joined Mac, in the panel's foot and Settings (`ConnectionStatus`); nil
    /// when it is fine.
    static func status(_ link: Link, now: Date) -> String? {
        let trouble: ConnectionStatus.Trouble?, since: Date
        switch link.state {
        case .connected: return nil
        case .off, .connecting: (trouble, since) = (nil, now)
        case .waiting(_, let from, let found): (trouble, since) = (found ? .unreachable : .notFound, from)
        case .refused(.forbidden): (trouble, since) = (.forbidden, now)
        case .refused(.full): (trouble, since) = (.full, now)
        }
        return ConnectionStatus.text(first: link.first, trouble: trouble, since: since, now: now)
    }
}

/// A flock's heading in the panel: its name in its color, as a section heading is set, smaller than the Macs
/// beneath it, and on the same line its totals in the color of text, each after its metric's label set smaller, so
/// the name always fits whole.
@MainActor
private final class FlockHeader: NSStackView {
    private let name = NSTextField(labelWithString: "")
    private let totals = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        alignment = .firstBaseline
        spacing = 4
        name.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        totals.lineBreakMode = .byTruncatingTail
        totals.maximumNumberOfLines = 1
        totals.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        for view in [name, spacer, totals] { addArrangedSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `totals` nil for the heading of the Macs of no flock, which has none.
    func show(name: String, tint: Tint?, totals: Reading?, faded: Bool) {
        self.name.stringValue = name
        self.name.textColor = tint?.textColor ?? .secondaryLabelColor
        let values = totals.map { totals in totals.metrics.ordered.map { ($0.label, totals.short($0) ?? "-") } } ?? []
        let text = NSMutableAttributedString()
        for (index, (label, value)) in values.enumerated() {
            text.append(NSAttributedString(string: (index == 0 ? "" : " ") + label + "\u{2009}", attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize - 2, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor]))
            text.append(NSAttributedString(string: value, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
                .foregroundColor: NSColor.labelColor]))
        }
        self.totals.attributedStringValue = text
        self.totals.alphaValue = faded ? 0.5 : 1
        setAccessibilityLabel(values.isEmpty ? name : "\(name), in total: " + (totals.map { totals in
            totals.metrics.ordered.map { "\($0.title) \(totals.short($0) ?? "unknown")" }.joined(separator: ", ") } ?? ""))
    }
}

/// One Mac in the panel.
@MainActor
private final class Section: NSStackView {
    struct Shape: Equatable {
        let id: UUID
        let metrics: [Metric]
    }

    let shape: Shape

    private let tagLabel = NSTextField(labelWithString: "")
    private let name = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private var rows: [(metric: Metric, cell: NSView, value: NSTextField, bar: Bar?)] = []

    init(_ shape: Shape) {
        self.shape = shape
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        tagLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .bold)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [tagLabel, name, spacer, note])
        header.setCustomSpacing(6, after: tagLabel)
        header.alignment = .firstBaseline
        addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        empty.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        empty.textColor = .tertiaryLabelColor
        if shape.metrics.isEmpty { addArrangedSubview(empty) }
        // Two by two: CPU and GPU, then Memory and Power. A metric not shared leaves its cell empty, and a line with
        // neither is left out.
        for pair in Self.grid where pair.contains(where: shape.metrics.contains) {
            let line = NSStackView(views: pair.map { shape.metrics.contains($0) ? cell($0) : NSView() })
            line.distribution = .fill
            line.alignment = .top
            line.spacing = 16
            // Two equal columns, required: the stack's own equal sizing gives way to its labels, so the second
            // column would start further right on a Mac with a longer value.
            line.views[0].widthAnchor.constraint(equalTo: line.views[1].widthAnchor).isActive = true
            addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    static let grid: [[Metric]] = [[.cpu, .gpu], [.memory, .power]]

    /// A metric's name and value, and beneath, a bar in its Mac's color where the value has a full scale.
    private func cell(_ metric: Metric) -> NSView {
        let label = NSTextField(labelWithString: metric.title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        let value = NSTextField(labelWithString: "")
        value.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        let line = NSStackView()
        line.addView(label, in: .leading)
        line.addView(value, in: .trailing)
        line.spacing = 8
        line.alignment = .firstBaseline
        let bar = metric == .power ? nil : Bar()
        let cell = NSStackView(views: [line] + (bar.map { [$0] } ?? []))
        cell.orientation = .vertical
        cell.alignment = .leading
        cell.spacing = 3
        for view in [line] + (bar.map { [$0] } ?? []) {
            view.widthAnchor.constraint(equalTo: cell.widthAnchor).isActive = true
        }
        cell.setAccessibilityElement(true)
        cell.setAccessibilityRole(.staticText)
        rows.append((metric, cell, value, bar))
        return cell
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(name: String, badge: Badge, note: String?, empty: String, reading: Reading, faded: Bool) {
        self.empty.stringValue = empty
        tagLabel.stringValue = badge.tag ?? ""
        tagLabel.textColor = badge.tint.textColor
        tagLabel.isHidden = badge.tag == nil
        self.name.stringValue = name
        self.name.isHidden = name == badge.tag
        self.name.textColor = badge.tag == nil ? badge.tint.textColor : .labelColor
        self.note.stringValue = note ?? ""
        alphaValue = faded ? 0.5 : 1
        for row in rows {
            row.value.stringValue = reading.detail(row.metric) ?? "-"
            row.bar?.fraction = reading.fraction(row.metric)
            row.bar?.color = badge.tint.color
            row.cell.setAccessibilityLabel("\(row.metric.title) \(reading.detail(row.metric) ?? "unknown")")
        }
    }
}

/// A thin capsule bar, filled from the left in its Mac's color.
@MainActor
private final class Bar: NSView {
    var fraction: Double? { didSet { if fraction != oldValue { needsDisplay = true } } }
    var color = NSColor.labelColor { didSet { if color != oldValue { needsDisplay = true } } }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 4) }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2)
        NSColor.quaternaryLabelColor.setFill()
        track.fill()
        guard let fraction, fraction > 0 else { return }
        var fill = bounds
        fill.size.width = max((bounds.width * fraction).rounded(), bounds.height)
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
    }
}
