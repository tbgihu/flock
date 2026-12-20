import AppKit

/// A Mac's short name in its color and its name, as Settings shows a Mac: the name alone, in the Mac's color, when
/// it has no short name; the short name alone when the name is the same.
@MainActor
final class MacLabel: NSStackView {
    private let tagLabel = NSTextField(labelWithString: "")
    private let name = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        alignment = .firstBaseline
        spacing = 6
        tagLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .bold)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addArrangedSubview(tagLabel)
        addArrangedSubview(name)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(name: String, badge: Badge) {
        tagLabel.stringValue = badge.tag ?? ""
        tagLabel.textColor = badge.tint.textColor
        tagLabel.isHidden = badge.tag == nil
        self.name.stringValue = name
        self.name.isHidden = name == badge.tag
        self.name.font = badge.tag == nil ? .systemFont(ofSize: NSFont.systemFontSize, weight: .bold) : .systemFont(ofSize: NSFont.systemFontSize)
        self.name.textColor = badge.tag == nil ? badge.tint.textColor : .labelColor
    }
}

/// A Mac in the Macs section, in one line: its short name and name, This Mac, and Edit, which changes its name,
/// short name and color for all your Macs (`MacEditor`). Dragged to change the order.
@MainActor
final class MacRow: ReorderRow {
    static let height: CGFloat = 34
    var onEdit: (() -> Void)?
    private let label = MacLabel()
    private let edit = NSButton(title: "Edit…", target: nil, action: nil)

    init(mine: Bool) {
        let note = NSTextField(labelWithString: "This Mac")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.isHidden = !mine
        super.init(views: [label, note, SettingsView.spacer(), edit])
        line.setCustomSpacing(6, after: label)
        edit.target = self
        edit.action = #selector(editClicked)
        edit.controlSize = .small
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(name: String, badge: Badge, editable: Bool) {
        label.show(name: name, badge: badge)
        edit.isEnabled = editable
        edit.setAccessibilityLabel("Edit \(name)")
        setAccessibilityLabel(name)
    }

    @objc private func editClicked() { onEdit?() }
}

/// The Edit sheet's fields for one Mac: Name, Short Name (up to `Badge.tagLimit` characters, or none) and Color.
@MainActor
final class MacEditor: NSGridView {
    private let nameField = NSTextField()
    private let tagField = LimitedField(limit: Badge.tagLimit)
    private let color = NSPopUpButton(frame: .zero, pullsDown: false)
    private let mac: MacInfo

    init(_ mac: MacInfo) {
        self.mac = mac
        super.init(frame: .zero)
        nameField.stringValue = mac.name
        nameField.placeholderString = mac.name
        nameField.widthAnchor.constraint(equalToConstant: 200).isActive = true
        tagField.stringValue = mac.tag ?? ""
        tagField.placeholderString = "None"
        tagField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        for tint in Tint.allCases { tint.add(to: color) }
        color.selectItem(at: Tint.allCases.firstIndex(of: mac.tint ?? .primary) ?? 0)
        let limit = NSTextField(labelWithString: "Up to \(Badge.tagLimit) characters")
        limit.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        limit.textColor = .secondaryLabelColor
        let tagLine = NSStackView(views: [tagField, limit])
        tagLine.alignment = .firstBaseline
        for (title, control) in [("Name:", nameField as NSView), ("Short Name:", tagLine), ("Color:", color)] {
            let label = NSTextField(labelWithString: title)
            label.alignment = .right
            addRow(with: [label, control])
        }
        column(at: 0).xPlacement = .trailing
        rowAlignment = .firstBaseline
        columnSpacing = 8
        rowSpacing = 10
        nameField.setAccessibilityLabel("Name")
        tagField.setAccessibilityLabel("Short name")
        color.setAccessibilityLabel("Color")
        nameField.nextKeyView = tagField
        tagField.nextKeyView = color
        frame.size = fittingSize
    }

    required init?(coder: NSCoder) { fatalError() }

    var first: NSView { nameField }

    /// The Mac as edited: an empty name keeps the one before, an empty short name is none, and Default is no color
    /// chosen.
    var edited: MacInfo {
        let picked = Tint.allCases[max(color.indexOfSelectedItem, 0)]
        return MacInfo(name: Names.clean(nameField.stringValue) ?? mac.name, tag: tagField.stringValue,
                       tint: picked == .primary ? nil : picked)
    }
}

/// A text field that takes at most `limit` characters, cutting what is typed or pasted beyond it.
@MainActor
final class LimitedField: NSTextField {
    private let limit: Int

    init(limit: Int) {
        self.limit = limit
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func textDidChange(_ notification: Notification) {
        if stringValue.count > limit { stringValue = String(stringValue.prefix(limit)) }
        super.textDidChange(notification)
    }
}

/// A flock in the Flocks section, in one line: its sheep in its color, which pick the color; its name, edited
/// in place; how many Macs it has, which opens a list of your Macs to choose them; whether this Mac's menu bar
/// shows its totals; and Delete, also in its context menu. Name, color and Macs change for all your Macs; the
/// totals only here. Dragged to change the order.
@MainActor
final class FlockRow: ReorderRow {
    static let height: CGFloat = 38
    var onRename: ((String) -> Void)?
    var onColor: ((Tint) -> Void)?
    var onTotals: ((Bool) -> Void)?
    var onMember: ((UUID, Bool) -> Void)?
    var onDelete: (() -> Void)?
    private let color = NSPopUpButton(frame: .zero, pullsDown: true)
    private let nameField = NSTextField()
    private let members = NSButton(title: "", target: nil, action: nil)
    private let totals = NSButton(checkboxWithTitle: "Totals in Menu Bar", target: nil, action: nil)
    private let delete = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Delete")!,
                                  target: nil, action: nil)
    private var name = ""
    private var tint = Tint.primary
    /// Your Macs, in order, with their name and badge, and those in the flock: what the list of Macs shows.
    private var macs: [(id: UUID, name: String, badge: Badge)] = []
    private var chosen: Set<UUID> = []
    private var popover: NSPopover?

    init() {
        super.init(views: [])
        color.isBordered = false
        (color.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        color.imagePosition = .imageOnly
        color.addItem(withTitle: "")
        for tint in Tint.allCases { tint.add(to: color) }
        color.target = self
        color.action = #selector(colorChanged)
        color.widthAnchor.constraint(equalToConstant: 36).isActive = true
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .default
        nameField.lineBreakMode = .byTruncatingTail
        nameField.target = self
        nameField.action = #selector(renamed)
        nameField.cell?.sendsActionOnEndEditing = true
        nameField.setContentHuggingPriority(.init(1), for: .horizontal)
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        members.bezelStyle = .push
        members.controlSize = .small
        members.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        members.imagePosition = .imageTrailing
        members.target = self
        members.action = #selector(chooseMembers)
        totals.controlSize = .small
        totals.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        totals.target = self
        totals.action = #selector(totalsChanged)
        delete.isBordered = false
        delete.contentTintColor = .secondaryLabelColor
        delete.target = self
        delete.action = #selector(deleteClicked)
        delete.toolTip = "Delete Flock…"
        menu = NSMenu()
        menu?.autoenablesItems = false
        menu?.addItem(withTitle: "Delete Flock…", action: #selector(deleteClicked), keyEquivalent: "").target = self
        for view in [color, nameField, members, totals, delete] { line.addArrangedSubview(view) }
        line.setCustomSpacing(4, after: color)
        line.setCustomSpacing(12, after: members)
        line.setCustomSpacing(12, after: totals)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ flock: FlockInfo, tint: Tint, totals: Bool, macs: [(id: UUID, name: String, badge: Badge)],
              editable: Bool) {
        name = flock.name
        self.tint = tint
        self.macs = macs
        chosen = flock.members
        color.item(at: 0)?.image = Sheep.flock(tint.color)
        for item in color.itemArray.dropFirst() { item.state = item.representedObject as? String == tint.rawValue ? .on : .off }
        color.isEnabled = editable
        color.setAccessibilityLabel("Color of \(flock.name): \(tint.title)")
        if nameField.currentEditor() == nil { nameField.stringValue = flock.name }
        nameField.isEditable = editable
        nameField.setAccessibilityLabel("Name of the flock")
        let count = macs.filter { flock.members.contains($0.id) }.count
        members.title = count == 1 ? "1 Mac" : "\(count) Macs"
        members.isEnabled = editable
        members.setAccessibilityLabel("Macs in \(flock.name): \(count)")
        self.totals.state = totals ? .on : .off
        self.totals.setAccessibilityLabel("Show the totals of \(flock.name) in the menu bar")
        delete.isEnabled = editable
        menu?.items.first?.isEnabled = editable
        delete.setAccessibilityLabel("Delete \(flock.name)")
        setAccessibilityLabel(flock.name)
        (popover?.contentViewController as? MemberList)?.show(macs, chosen: chosen)
    }

    @objc private func renamed() {
        guard let renamed = Names.clean(nameField.stringValue), renamed != name else {
            nameField.stringValue = name
            return
        }
        onRename?(renamed)
    }

    @objc private func colorChanged() {
        guard let raw = color.selectedItem?.representedObject as? String, let tint = Tint(rawValue: raw) else { return }
        onColor?(tint)
    }

    @objc private func chooseMembers() {
        let list = MemberList()
        list.onMember = { [weak self] mac, on in self?.onMember?(mac, on) }
        list.show(macs, chosen: chosen)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = list
        popover.show(relativeTo: members.bounds, of: members, preferredEdge: .maxY)
        self.popover = popover
    }

    @objc private func totalsChanged() { onTotals?(totals.state == .on) }

    @objc private func deleteClicked() { onDelete?() }
}

/// The list a flock's "n Macs" opens: a checkbox for each of your Macs, titled with its short name in its color and
/// its name, checked for those in the flock.
@MainActor
private final class MemberList: NSViewController {
    var onMember: ((UUID, Bool) -> Void)?
    private let stack = NSStackView()
    private var boxes: [UUID: NSButton] = [:]

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        view = stack
    }

    func show(_ macs: [(id: UUID, name: String, badge: Badge)], chosen: Set<UUID>) {
        _ = view
        if macs.map(\.id) != stack.arrangedSubviews.compactMap({ $0.identifier.flatMap { UUID(uuidString: $0.rawValue) } }) {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            boxes = [:]
            for mac in macs {
                let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled))
                box.identifier = NSUserInterfaceItemIdentifier(mac.id.uuidString)
                boxes[mac.id] = box
                stack.addArrangedSubview(box)
            }
        }
        for mac in macs {
            guard let box = boxes[mac.id] else { continue }
            let title = NSMutableAttributedString()
            if let tag = mac.badge.tag {
                title.append(NSAttributedString(string: tag + "  ", attributes: [
                    .foregroundColor: mac.badge.tint.textColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .bold)]))
            }
            if mac.name != mac.badge.tag {
                title.append(NSAttributedString(string: mac.name, attributes: [
                    .foregroundColor: mac.badge.tag == nil ? mac.badge.tint.textColor : NSColor.labelColor,
                    .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: mac.badge.tag == nil ? .bold : .regular)]))
            }
            box.attributedTitle = title
            box.state = chosen.contains(mac.id) ? .on : .off
            box.setAccessibilityLabel(mac.name)
        }
        preferredContentSize = stack.fittingSize
    }

    @objc private func toggled(_ box: NSButton) {
        guard let mac = box.identifier.flatMap({ UUID(uuidString: $0.rawValue) }) else { return }
        onMember?(mac, box.state == .on)
    }
}

/// A Mac in the Menu Bar section: its short name and name, a note (This Mac, how old its reading is, Not sharing,
/// or the flock whose totals show in its place); beneath, a checkbox per metric for the menu bar, enabled for what it
/// measures or shares. All greyed out while a flock's totals show in its place.
@MainActor
final class DeviceRow: NSStackView {
    var onChoose: ((Metric, Bool) -> Void)?
    private let label = MacLabel()
    private let note = NSTextField(labelWithString: "")
    private var boxes: [Metric: NSButton] = [:]

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let title = NSStackView(views: [label, note, SettingsView.spacer()])
        title.alignment = .firstBaseline
        title.setCustomSpacing(6, after: label)

        var controls: [NSView] = []
        for metric in Metric.allCases {
            let box = NSButton(checkboxWithTitle: metric.label, target: self, action: #selector(toggled))
            box.tag = Metric.allCases.firstIndex(of: metric)!
            box.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            box.controlSize = .small
            boxes[metric] = box
            controls.append(box)
        }
        let options = NSStackView(views: controls + [SettingsView.spacer()])
        options.alignment = .centerY
        options.spacing = 10
        for line in [title, options] {
            addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `totals` names the flock whose totals the menu bar shows in this Mac's place, if any.
    func show(name: String, badge: Badge, note: String, available: Set<Metric>, chosen: Set<Metric>, totals: String?) {
        label.show(name: name, badge: badge)
        let note = totals.map { "In the totals of \($0)" } ?? note
        self.note.stringValue = note
        self.note.isHidden = note.isEmpty
        for (metric, box) in boxes {
            box.isEnabled = available.contains(metric) && totals == nil
            box.state = chosen.contains(metric) && available.contains(metric) ? .on : .off
            box.setAccessibilityLabel("Show \(metric.title) of \(name) in the menu bar")
        }
    }

    @objc private func toggled(_ box: NSButton) { onChoose?(Metric.allCases[box.tag], box.state == .on) }
}
