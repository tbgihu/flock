import AppKit

/// Flock's status items: every value chosen in Settings, Mac by Mac and flock by flock (`MenuBarContent`, drawn by
/// `MenuBarImage`), in color for the menu bar each sits on, light or dark, and drawn again when that changes. By
/// default one item holds it all, close together. With separate items (Settings), each flock and each Mac of no
/// flock has an item of its own that can be ⌘-dragged on its own; macOS remembers where each sits by its
/// `autosaveName`, so one that goes and comes back returns to its place. With nothing chosen, one item shows the
/// sheep glyph, so Flock is always there to click. Items are added before the ones they replace are removed, so the
/// menu bar never flickers empty, and each redraws only when what it shows changes.
@MainActor
final class StatusBar {
    private let model: Model
    /// The items shown, by `autosaveName`, and their order, left to right.
    private var items: [String: StatusItem] = [:]
    private var order: [String] = []
    /// The item the panel hangs from while it is open.
    private var anchor: StatusItem?
    /// A click on an item: its window, for the panel to hang from.
    var onClick: ((NSWindow?) -> Void)?
    /// A reminder of an update waiting (`Reminder`): a dot on the first item.
    var reminder = false {
        didSet { if reminder != oldValue { update() } }
    }

    init(model: Model) {
        self.model = model
        update()
    }

    /// The first item's window: where the panel hangs when nothing was clicked.
    var window: NSWindow? { order.first.flatMap { items[$0]?.window } }

    /// Every item's window: a click there is the item's to handle.
    var windows: [NSWindow] { items.values.compactMap(\.window) }

    /// Highlights the item the panel hangs from, `window`'s, or none.
    func setHighlighted(_ window: NSWindow?) {
        anchor?.highlight(false)
        anchor = items.values.first { $0.window === window && window != nil }
        anchor?.highlight(true)
    }

    func update() {
        let pieces = Self.pieces(model)
        // New items appear to the left of those already there: made last to first, they line up in order.
        for (key, _) in pieces.reversed() where items[key] == nil {
            let item = StatusItem(key: key)
            item.onClick = { [weak self, weak item] in self?.onClick?(item?.window) }
            items[key] = item
        }
        for (key, content) in pieces {
            items[key]?.show(content.content, tags: content.tags, dot: reminder && key == pieces.first?.key)
        }
        let keys = Set(pieces.map(\.key))
        for (key, item) in items where !keys.contains(key) {
            if item === anchor { anchor = nil }
            item.remove()
            items[key] = nil
        }
        order = pieces.map(\.key)
    }

    /// What each item shows, by `autosaveName`: all in one, or each flock and each Mac of no flock apart. Short
    /// names are drawn in every item or in none, as the whole menu bar calls for.
    static func pieces(_ model: Model) -> [(key: String, content: (content: MenuBarContent, tags: Bool))] {
        let groups = groups(model)
        let all = MenuBarContent(groups: groups.map(\.group))
        guard model.separateItems, !all.isEmpty else { return [("Flock", (all, all.showsTags))] }
        return groups.flatMap { key, group, keys in
            group.rim != nil ? [(key, (MenuBarContent(groups: [group]), all.showsTags))]
                : zip(keys, group.entries).map { key, entry in
                    (key, (MenuBarContent(groups: [.init(rim: nil, entries: [entry])]), all.showsTags))
                }
        }.filter { !$0.1.0.isEmpty }
    }

    /// The flocks and Macs in this Mac's order (`MenuBarContent.arrange`), each group with its item's key and each
    /// entry's key for an item of its own: each Mac with what is chosen and available of it, each flock
    /// showing totals with every metric its Macs share.
    private static func groups(_ model: Model) -> [(key: String, group: MenuBarContent.Group, keys: [String])] {
        let now = Date()
        return MenuBarContent.arrange(flocks: model.menuBarFlocks, macs: model.macs).map { group in
            let rim = group.flock.map(model.directory.tint(ofFlock:))
            let key = group.flock.map { "Flock " + $0.uuidString } ?? "Flock Macs"
            if group.totals, let flock = group.flock {
                let (reading, live) = model.totals(flock, at: now)
                guard !reading.metrics.isEmpty else { return (key, MenuBarContent.Group(rim: rim, entries: []), []) }
                let entry = MenuBarContent.Entry(
                    name: "\(model.directory.flocks[flock]?.name ?? "Flock") in total", tag: nil, tint: rim ?? .primary,
                    mine: false, values: reading.metrics.ordered.map { .init(metric: $0, text: reading.short($0)) },
                    faded: !live)
                return (key, MenuBarContent.Group(rim: rim, entries: [entry]), [key])
            }
            let entries = group.macs.compactMap { id -> (String, MenuBarContent.Entry)? in
                let metrics = model.roster.shown(id, available: model.available(id))
                guard !metrics.isEmpty else { return nil }
                let (reading, live) = model.reading(id, at: now)
                let badge = model.badge(id)
                return ("Flock Mac " + id.uuidString,
                        .init(name: model.name(id), tag: badge.tag, tint: badge.tint, mine: id == model.me,
                              values: metrics.map { .init(metric: $0, text: reading.short($0)) }, faded: !live))
            }
            return (key, MenuBarContent.Group(rim: rim, entries: entries.map(\.1)), entries.map(\.0))
        }
    }
}

/// One status item, drawing its content again only when it or the menu bar's appearance changes.
@MainActor
private final class StatusItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var shown: (content: MenuBarContent, tags: Bool, dot: Bool)?
    private var appearance: NSKeyValueObservation?
    var onClick: (() -> Void)?

    init(key: String) {
        item.autosaveName = key
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        appearance = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.redraw() }
        }
    }

    var window: NSWindow? { item.button?.window }

    @objc private func clicked() { onClick?() }

    func highlight(_ on: Bool) { item.button?.highlight(on) }

    func show(_ content: MenuBarContent, tags: Bool, dot: Bool) {
        guard shown.map({ $0.content != content || $0.tags != tags || $0.dot != dot }) ?? true,
              let button = item.button else { return }
        shown = (content, tags, dot)
        let image = content.isEmpty ? Sheep.glyph
            : MenuBarImage.image(content, tags: tags, appearance: button.effectiveAppearance)
        button.image = dot ? MenuBarImage.dotted(image, appearance: button.effectiveAppearance) : image
        let label = (content.isEmpty ? "Flock" : "Flock, " + content.summary) + (dot ? ", update available" : "")
        button.toolTip = content.isEmpty ? "Flock" : content.summary
        button.setAccessibilityLabel(label)
    }


    /// The menu bar turned light or dark: the same content, drawn for it.
    private func redraw() {
        guard let shown else { return }
        self.shown = nil
        show(shown.content, tags: shown.tags, dot: shown.dot)
    }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}
