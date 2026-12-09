import AppKit

/// A list of rows in Settings, in an order the user drags. A drag lifts a row and it follows the pointer within the
/// list; the others slide aside as soon as its centre enters their slot, and it settles into place on release. It
/// all happens inside this view, with no drag session or pasteboard. Controls in a row take their own clicks; a press
/// anywhere else in the row starts a drag once the pointer moves 3 points. VoiceOver gets Move Up and Move Down.
@MainActor
final class ReorderList<Row: ReorderRow>: NSView {
    var onReorder: (([UUID]) -> Void)?
    /// Makes the row of a new id.
    var make: ((UUID) -> Row)?

    private let rowHeight: CGFloat
    private(set) var ids: [UUID] = []
    private(set) var rows: [UUID: Row] = [:]
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    /// The pressed row, where it was grabbed, whether it moved far enough to be a drag, and the order before.
    private struct Drag { let id: UUID; let grab: CGFloat; let start: NSPoint; var lifted = false; let before: [UUID] }
    private var drag: Drag?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(rowHeight: CGFloat, label: String) {
        self.rowHeight = rowHeight
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        height.isActive = true
        setAccessibilityRole(.list)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Controls inside rows get their clicks; everything else is the list's, for dragging.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if drag == nil, let hit = super.hitTest(point), hit is NSControl || hit.superview is NSControl
            || hit is NSText { return hit }
        return self
    }

    /// Shows `ids` in order, making rows for new ones and dropping those gone. Returns whether the list's height
    /// changed.
    @discardableResult
    func show(_ newIDs: [UUID]) -> Bool {
        if newIDs != ids, drag == nil {
            for (id, row) in rows where !newIDs.contains(id) { row.removeFromSuperview(); rows[id] = nil }
            for id in newIDs where rows[id] == nil {
                guard let row = make?(id) else { continue }
                row.setAccessibilityCustomActions([
                    NSAccessibilityCustomAction(name: "Move Up") { [weak self] in self?.move(id, by: -1) ?? false },
                    NSAccessibilityCustomAction(name: "Move Down") { [weak self] in self?.move(id, by: 1) ?? false },
                ])
                rows[id] = row
                addSubview(row)
            }
            ids = newIDs
            needsLayout = true
            settle(except: nil, animated: false)
        }
        let total = CGFloat(ids.count) * rowHeight
        guard height.constant != total else { return false }
        height.constant = total
        return true
    }

    private func slot(_ index: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
    }

    override func layout() {
        super.layout()
        for (index, id) in ids.enumerated() {
            if id == drag?.id, drag?.lifted == true { rows[id]?.frame.size.width = bounds.width } else { rows[id]?.frame = slot(index) }
        }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Slides every row but the dragged one to its slot.
    private func settle(except dragged: UUID?, animated: Bool = true) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion || !animated ? 0 : 0.18
            context.allowsImplicitAnimation = animated
            for (index, id) in ids.enumerated() where id != dragged {
                if animated { rows[id]?.animator().frame = slot(index) } else { rows[id]?.frame = slot(index) }
            }
        }
        for (index, id) in ids.enumerated() { rows[id]?.showsSeparator = index < ids.count - 1 }
    }

    // MARK: Mouse

    /// The menu of the row under the pointer: the list takes the clicks outside controls, so it hands it on.
    override func menu(for event: NSEvent) -> NSMenu? {
        let index = Int(convert(event.locationInWindow, from: nil).y / rowHeight)
        return ids.indices.contains(index) ? rows[ids[index]]?.menu : nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        let point = convert(event.locationInWindow, from: nil)
        let index = Int(point.y / rowHeight)
        guard ids.indices.contains(index) else { return }
        drag = Drag(id: ids[index], grab: point.y - slot(index).minY, start: point, before: ids)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, let row = rows[drag.id], ids.count > 1 else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !drag.lifted {
            guard hypot(point.x - drag.start.x, point.y - drag.start.y) >= 3 else { return }   // still a click
            drag.lifted = true
            row.lifted = true
            addSubview(row, positioned: .above, relativeTo: nil)
            NSCursor.closedHand.push()
        }
        autoscroll(with: event)                                       // Settings scroll when taller than the screen
        let last = CGFloat(ids.count - 1) * rowHeight
        row.frame.origin.y = min(max(point.y - drag.grab, 0), last)
        let target = min(max(Int(row.frame.midY / rowHeight), 0), ids.count - 1)
        if let current = ids.firstIndex(of: drag.id), current != target {
            ids.insert(ids.remove(at: current), at: target)
            settle(except: drag.id)
        }
        self.drag = drag
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag, let row = rows[drag.id] else { self.drag = nil; return }
        self.drag = nil
        guard drag.lifted else { return }
        NSCursor.pop()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0 : 0.18
            context.allowsImplicitAnimation = true
            row.animator().frame = slot(ids.firstIndex(of: drag.id) ?? 0)
        }, completionHandler: { MainActor.assumeIsolated { row.lifted = false } })
        if ids != drag.before { onReorder?(ids) }
    }

    /// VoiceOver's Move Up and Move Down.
    private func move(_ id: UUID, by offset: Int) -> Bool {
        guard drag == nil, let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return false }
        ids.swapAt(index, index + offset)
        settle(except: nil)
        onReorder?(ids)
        return true
    }
}

/// A row of a `ReorderList`: its content in one line, centred, a separator beneath, and raised while dragged.
@MainActor
class ReorderRow: NSView {
    let line = NSStackView()
    private let separator = NSBox()
    var lifted = false { didSet { updateLift() } }
    var showsSeparator = false { didSet { separator.isHidden = !showsSeparator || lifted } }

    init(views: [NSView]) {
        super.init(frame: .zero)
        wantsLayer = true
        line.setViews(views, in: .leading)
        line.alignment = .centerY
        line.spacing = 8
        line.translatesAutoresizingMaskIntoConstraints = false
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        addSubview(separator)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateLift() {
        separator.isHidden = lifted || !showsSeparator
        guard let layer else { return }
        layer.cornerRadius = 8
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = lifted ? NSColor.windowBackgroundColor.cgColor : nil
        }
        layer.shadowOpacity = lifted ? 0.22 : 0
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.zPosition = lifted ? 1 : 0
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLift()
    }
}
