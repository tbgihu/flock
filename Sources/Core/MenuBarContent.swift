import Foundation

/// What the menu bar shows, reduced to what is drawn, so an unchanged value never causes a redraw: groups left to
/// right, each a flock in a thin rim of its color or Macs of no flock without one, and in each group, entries: a
/// Mac's values, or a flock's totals.
public struct MenuBarContent: Sendable, Equatable {
    public struct Value: Sendable, Equatable {
        public let metric: Metric
        /// "12%", "8.4W"; nil when there is none yet.
        public let text: String?

        public init(metric: Metric, text: String?) {
            self.metric = metric
            self.text = text
        }
    }

    /// One Mac's values in `Metric` order, marked with its short name in its color; or a flock's totals, unmarked.
    public struct Entry: Sendable, Equatable {
        /// The Mac's or the flock's name, for VoiceOver and the tooltip.
        public let name: String
        public let tag: String?
        public let tint: Tint
        /// This Mac.
        public let mine: Bool
        public let values: [Value]
        /// No longer live: drawn faded, its values "-".
        public let faded: Bool

        public init(name: String, tag: String?, tint: Tint, mine: Bool, values: [Value], faded: Bool) {
            self.name = name
            self.tag = tag
            self.tint = tint
            self.mine = mine
            self.values = values
            self.faded = faded
        }

        /// The values as drawn, left to right: in pairs, each a stack of two lines, and an odd last one on its own,
        /// larger. One value is one place, two a stack, three a stack and a place, four two stacks.
        public var columns: [[Value]] {
            stride(from: 0, to: values.count, by: 2).map { Array(values[$0 ..< min($0 + 2, values.count)]) }
        }
    }

    public struct Group: Sendable, Equatable {
        /// The flock's color, drawn as a rim around the group; nil for the Macs of no flock.
        public let rim: Tint?
        public let entries: [Entry]

        public init(rim: Tint?, entries: [Entry]) {
            self.rim = rim
            self.entries = entries
        }
    }

    public var groups: [Group]

    public init(groups: [Group]) { self.groups = groups.filter { !$0.entries.isEmpty } }

    public var isEmpty: Bool { groups.isEmpty }

    /// Short names mark each Mac once anything but this Mac alone is shown.
    public var showsTags: Bool {
        let entries = groups.flatMap(\.entries)
        return entries.count > 1 || entries.contains { !$0.mine } || groups.contains { $0.rim != nil }
    }

    /// Words for VoiceOver and the tooltip: "Studio: CPU 12%, GPU 4%; Compute in total: Power 80W", without names for
    /// this Mac alone.
    public var summary: String {
        groups.flatMap { group in
            group.entries.map { entry in
                let values = entry.values.map { "\($0.metric.title) \($0.text ?? "unknown")" }.joined(separator: ", ")
                return showsTags ? "\(entry.name): \(values)" : values
            }
        }.joined(separator: "; ")
    }

    /// A flock as the menu bar shows it: its Macs, or with `totals`, its totals in their place.
    public struct Flock: Sendable, Equatable {
        public let id: UUID
        public let members: Set<UUID>
        public let totals: Bool

        public init(id: UUID, members: Set<UUID>, totals: Bool) {
            self.id = id
            self.members = members
            self.totals = totals
        }
    }

    /// Which Macs go where, left to right: each flock in `flocks`' order, with its Macs not shown yet in `macs`'
    /// order, or its totals; then the Macs of no flock. A Mac in a flock that shows its totals is shown in no other
    /// place, and each other Mac once, in its first flock.
    public static func arrange(flocks: [Flock], macs: [UUID]) -> [(flock: UUID?, totals: Bool, macs: [UUID])] {
        let covered = flocks.filter(\.totals).reduce(into: Set<UUID>()) { $0.formUnion($1.members) }
        var placed = covered
        var groups: [(flock: UUID?, totals: Bool, macs: [UUID])] = flocks.map { flock in
            if flock.totals { return (flock.id, true, macs.filter(flock.members.contains)) }
            let own = macs.filter { flock.members.contains($0) && !placed.contains($0) }
            placed.formUnion(own)
            return (flock.id, false, own)
        }
        groups.append((nil, false, macs.filter { !placed.contains($0) }))
        return groups.filter { !$0.macs.isEmpty }
    }
}
