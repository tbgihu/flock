import Foundation

/// Another Mac's latest reading, as this Mac last heard it.
public struct Device: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    /// Only what it shares of what was wanted.
    public var reading: Reading
    /// When it took that reading, by its own clock: a report no newer than this is a replay, and dropped.
    public var taken: Date
    /// When this Mac received it, by this Mac's clock: what freshness is judged by, whatever the other clock says.
    public var received: Date

    public init(id: UUID, reading: Reading, taken: Date, received: Date) {
        self.id = id
        self.reading = reading
        self.taken = taken
        self.received = received
    }

    /// What it shares.
    public var shares: Set<Metric> { reading.metrics }

    /// A reading is live while the next one could still be on its way: three sampling intervals.
    public static let liveFor: TimeInterval = 3 * Schedule.interval

    public func isLive(at now: Date) -> Bool { now.timeIntervalSince(received) < Self.liveFor }
}

/// How often a Mac samples and reports, in seconds.
public enum Schedule {
    public static let interval: TimeInterval = 5
}

/// What this Mac shows, and the latest readings it has to show: the other Macs' latest readings, what of each Mac
/// the menu bar shows, the flocks the menu bar shows as totals, and the order of the Macs and the flocks. Only this
/// Mac's: every Mac chooses for itself. Kept across launches, so the menu bar shows every Mac's latest reading before
/// it reports again.
public struct Roster: Sendable, Equatable, Codable {
    public private(set) var devices: [UUID: Device] = [:]
    /// What the menu bar shows of each Mac, this one included, as chosen in Settings. Only what a Mac shares is
    /// shown of it (`shown`), so a metric it stops sharing is still chosen when it shares it again.
    public private(set) var chosen: [UUID: Set<Metric>] = [:]
    /// The flocks the menu bar shows as totals, in place of their Macs.
    public private(set) var totals: Set<UUID> = []
    /// The Macs and the flocks in the order Settings, the panel and the menu bar show them, as dragged in Settings.
    public private(set) var macOrder: [UUID] = []
    public private(set) var flockOrder: [UUID] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case devices, chosen, totals, macOrder, flockOrder
    }

    /// Reads a roster kept by any Flock: readings it can't read are left out, and what it didn't keep is empty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        devices = (try? container.decode([UUID: Device].self, forKey: .devices)) ?? [:]
        chosen = try container.decode([UUID: Set<Metric>].self, forKey: .chosen)
        totals = try container.decodeIfPresent(Set<UUID>.self, forKey: .totals) ?? []
        macOrder = try container.decodeIfPresent([UUID].self, forKey: .macOrder) ?? []
        flockOrder = try container.decodeIfPresent([UUID].self, forKey: .flockOrder) ?? []
    }

    /// Takes in a report from another Mac. Returns whether anything changed; a report older than one already in hand
    /// (replayed by the worker, or out of order) changes nothing.
    @discardableResult
    public mutating func receive(_ report: Report, at now: Date) -> Bool {
        if let known = devices[report.device], report.time <= known.taken { return false }
        devices[report.device] = Device(id: report.device, reading: report.reading, taken: report.time, received: now)
        return true
    }

    public mutating func forget(_ id: UUID) {
        devices[id] = nil
        chosen[id] = nil
        macOrder.removeAll { $0 == id }
    }

    public mutating func choose(_ metric: Metric, for id: UUID, _ on: Bool) {
        var metrics = chosen[id] ?? []
        if on { metrics.insert(metric) } else { metrics.remove(metric) }
        chosen[id] = metrics.isEmpty ? nil : metrics
    }

    public mutating func showTotals(of flock: UUID, _ on: Bool) {
        if on { totals.insert(flock) } else { totals.remove(flock) }
    }

    /// Brings the orders up to date with the Macs and flocks there are, given in the order new ones should take:
    /// those gone are dropped, new ones go to the bottom. Returns whether anything changed.
    @discardableResult
    public mutating func arrange(macs: [UUID], flocks: [UUID]) -> Bool {
        func arranged(_ order: [UUID], _ ids: [UUID]) -> [UUID] {
            let present = Set(ids), known = Set(order)
            return order.filter(present.contains) + ids.filter { !known.contains($0) }
        }
        let before = (macOrder, flockOrder)
        macOrder = arranged(macOrder, macs)
        flockOrder = arranged(flockOrder, flocks)
        totals.formIntersection(flockOrder)
        return before != (macOrder, flockOrder)
    }

    /// A new order of the Macs, or of the flocks, as dragged in Settings: the same ids, in another order.
    public mutating func reorder(macs: [UUID]) {
        if Set(macs) == Set(macOrder) { macOrder = macs }
    }

    public mutating func reorder(flocks: [UUID]) {
        if Set(flocks) == Set(flockOrder) { flockOrder = flocks }
    }

    /// What the menu bar shows of a Mac that has `available`.
    public func shown(_ id: UUID, available: Set<Metric>) -> [Metric] {
        (chosen[id] ?? []).intersection(available).ordered
    }
}
