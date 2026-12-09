import Foundation

/// A Mac as all your Macs know it: its name, its short name (nil for none) and its color (nil for Default); its
/// signed identity, with the key a token is handed to it with (`Identity`, `Handover`), and whether it keeps a
/// token, so it can keep your server up to date. A Mac writes the last two of itself (`Edit.own`); an edit from
/// Settings changes only the first three (`Edit.mac`).
public struct MacInfo: Codable, Hashable, Sendable {
    public var name: String
    public var tag: String?
    public var tint: Tint?
    public var identity: Identity?
    public var keepsServer: Bool?

    public init(name: String, tag: String? = nil, tint: Tint? = nil, identity: Identity? = nil, keepsServer: Bool? = nil) {
        self.name = Names.clean(name) ?? "Mac"
        self.tag = tag.flatMap(Badge.clean)
        self.tint = tint
        self.identity = identity
        self.keepsServer = keepsServer
    }

    enum CodingKeys: String, CodingKey {
        case name, tag, tint, identity, keepsServer
    }

    /// Reads a Mac of any Flock: a color this one doesn't know (a newer Flock's) is left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try container.decode(String.self, forKey: .name),
                  tag: try? container.decodeIfPresent(String.self, forKey: .tag),
                  tint: try? container.decodeIfPresent(Tint.self, forKey: .tint),
                  identity: try? container.decodeIfPresent(Identity.self, forKey: .identity),
                  keepsServer: try? container.decodeIfPresent(Bool.self, forKey: .keepsServer))
    }
}

/// A flock: a named group of your Macs, for showing them together, with its color (nil for Default). A Mac can be
/// in several flocks, or in none. Flocks change nothing about what is sent or to whom.
public struct FlockInfo: Codable, Hashable, Sendable {
    public var name: String
    public var members: Set<UUID>
    public var tint: Tint?

    public init(name: String, members: Set<UUID> = [], tint: Tint? = nil) {
        self.name = Names.clean(name) ?? "Flock"
        self.members = members
        self.tint = tint
    }

    enum CodingKeys: String, CodingKey {
        case name, members, tint
    }

    /// Reads a flock of any Flock: a color this one doesn't know (a newer Flock's) is left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try container.decode(String.self, forKey: .name),
                  members: try container.decode(Set<UUID>.self, forKey: .members),
                  tint: try? container.decodeIfPresent(Tint.self, forKey: .tint))
    }
}

/// Names of Macs and flocks: trimmed, and at most `limit` characters, so a record always fits.
public enum Names {
    public static let limit = 64

    /// Nil when nothing is left.
    public static func clean(_ name: String) -> String? {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Ordered as Finder orders names ("Mac 2" before "Mac 10"), ties by id so the order never changes by itself.
    public static func sorted(_ names: [UUID: String]) -> [UUID] {
        names.sorted {
            let order = $0.value.localizedStandardCompare($1.value)
            return order == .orderedSame ? $0.key.uuidString < $1.key.uuidString : order == .orderedAscending
        }.map(\.key)
    }
}

/// What a record holds. A Flock that doesn't know a kind of record (a newer Flock's) leaves it out.
public enum RecordBody: Codable, Equatable, Sendable {
    case mac(MacInfo)
    case flock(FlockInfo)
    case handover(Handover)
}

/// One record the worker keeps, at a revision: a Mac's under the Mac's id, a flock's under its own. No body when it
/// was deleted.
public struct Record: Equatable, Sendable {
    public let id: UUID
    public let rev: Int
    public let body: RecordBody?

    public init(id: UUID, rev: Int, body: RecordBody?) {
        self.id = id
        self.rev = rev
        self.body = body
    }
}

/// A change made in Settings, on any Mac, to any Mac or flock.
public enum Edit: Hashable, Sendable {
    /// A Mac's name, short name and color, as edited; the rest of its record stays as it is.
    case mac(UUID, MacInfo)
    /// A Mac's own record, whole, as the Mac writes it of itself.
    case own(UUID, MacInfo)
    /// Forgets a Mac: its record, its place in every flock, and a token handed to it that it hasn't taken. It comes
    /// back when it connects again.
    case forget(UUID)
    /// Hands the API token to a Mac (`Handover`), in a record of its own.
    case handover(UUID, Handover)
    /// The Mac a handover is for took it, or couldn't open it: its record goes.
    case took(UUID)
    case newFlock(UUID, name: String)
    case renameFlock(UUID, String)
    case colorFlock(UUID, Tint)
    case deleteFlock(UUID)
    case member(UUID, flock: UUID, Bool)
}

/// Every Mac and flock, as the worker last told: the same on all your Macs. Changes go to the worker as records at
/// the next revision, which it takes only if no other Mac changed the record first (`puts`); every Mac then hears
/// the change. Kept across launches, so the panel shows names before the worker is reached.
public struct Directory: Codable, Equatable, Sendable {
    public private(set) var macs: [UUID: MacInfo] = [:]
    public private(set) var flocks: [UUID: FlockInfo] = [:]
    /// Tokens handed to a Mac and not yet taken, by their records' ids.
    public private(set) var handovers: [UUID: Handover] = [:]
    private var revs: [UUID: Int] = [:]

    public init() {}

    /// Every record, as the worker sends them on connecting.
    public mutating func reset(_ records: [Record]) {
        self = Directory()
        records.forEach { apply($0) }
    }

    public mutating func apply(_ record: Record) {
        macs[record.id] = nil
        flocks[record.id] = nil
        handovers[record.id] = nil
        revs[record.id] = record.body == nil ? nil : record.rev
        switch record.body {
        case .mac(let mac)?: macs[record.id] = mac
        case .flock(let flock)?: flocks[record.id] = flock
        case .handover(let handover)?: handovers[record.id] = handover
        case nil: break
        }
    }

    /// The records `edit` changes, each at its next revision; none when it changes nothing. Running an edit again
    /// after the worker refused one of its records, on the directory as it is then, does what is still left to do.
    public func puts(_ edit: Edit) -> [Record] {
        func next(_ id: UUID, _ body: RecordBody?) -> Record { Record(id: id, rev: (revs[id] ?? 0) + 1, body: body) }
        switch edit {
        case .mac(let id, let edited):
            var mac = macs[id] ?? edited
            (mac.name, mac.tag, mac.tint) = (edited.name, edited.tag, edited.tint)
            return macs[id] == mac ? [] : [next(id, .mac(mac))]
        case .own(let id, let mac):
            return macs[id] == mac ? [] : [next(id, .mac(mac))]
        case .forget(let id):
            let left = flocks.filter { $0.value.members.contains(id) }.map { flockID, flock in
                var flock = flock
                flock.members.remove(id)
                return next(flockID, .flock(flock))
            }
            let handed = handovers.filter { $0.value.to == id }.keys.sorted { $0.uuidString < $1.uuidString }
            return left + handed.map { next($0, nil) } + (macs[id] == nil ? [] : [next(id, nil)])
        case .handover(let id, let handover):
            return revs[id] == nil ? [next(id, .handover(handover))] : []
        case .took(let id):
            return handovers[id] == nil ? [] : [next(id, nil)]
        case .newFlock(let id, let name):
            let tint = Tint.next(after: flockOrder.map(tint(ofFlock:)))
            return revs[id] == nil ? [next(id, .flock(FlockInfo(name: name, tint: tint)))] : []
        case .renameFlock(let id, let name):
            guard var flock = flocks[id], let name = Names.clean(name), name != flock.name else { return [] }
            flock.name = name
            return [next(id, .flock(flock))]
        case .colorFlock(let id, let tint):
            guard var flock = flocks[id], flock.tint != tint else { return [] }
            flock.tint = tint
            return [next(id, .flock(flock))]
        case .deleteFlock(let id):
            return flocks[id] == nil ? [] : [next(id, nil)]
        case .member(let mac, let id, let on):
            guard var flock = flocks[id], flock.members.contains(mac) != on else { return [] }
            if on { flock.members.insert(mac) } else { flock.members.remove(mac) }
            return [next(id, .flock(flock))]
        }
    }

    /// A Mac's short name and color.
    public func badge(_ id: UUID) -> Badge { Badge(tint: macs[id]?.tint, tag: macs[id]?.tag) }

    public func name(_ id: UUID) -> String { macs[id]?.name ?? "Mac" }

    /// The Macs other than `me` that keep a token, or have one handed to them: they keep your server up to date.
    public func keepers(besides me: UUID) -> Set<UUID> {
        Set(macs.filter { $0.value.keepsServer == true }.keys).union(handovers.values.map(\.to)).subtracting([me])
    }

    /// A flock's color: Default when none was chosen.
    public func tint(ofFlock id: UUID) -> Tint { flocks[id]?.tint ?? .primary }

    /// `ids` with `first` ahead of the rest, the rest by name: the order a Mac starts with, and new Macs follow.
    public func ordered(_ ids: Set<UUID>, first: UUID) -> [UUID] {
        let rest = Names.sorted(Dictionary(uniqueKeysWithValues: ids.subtracting([first]).map { ($0, name($0)) }))
        return ids.contains(first) ? [first] + rest : rest
    }

    /// The flocks, by name: the order a Mac starts with, and new flocks follow.
    public var flockOrder: [UUID] { Names.sorted(flocks.mapValues(\.name)) }

    /// The panel's sections: each flock in `flocks`' order with its Macs, then the Macs of no flock under no name;
    /// Macs in `macs`' order. With no flock at all, one section of every Mac.
    public func sections(flocks order: [UUID], macs: [UUID]) -> [(flock: UUID?, macs: [UUID])] {
        var sections = order.compactMap { id in flocks[id].map { flock in (flock: Optional(id), macs: macs.filter(flock.members.contains)) } }
        let grouped = flocks.values.reduce(into: Set<UUID>()) { $0.formUnion($1.members) }
        let loose = macs.filter { !grouped.contains($0) }
        if !loose.isEmpty || sections.isEmpty { sections.append((flock: nil, macs: loose)) }
        return sections
    }
}
