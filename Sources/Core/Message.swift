import Foundation

/// A text frame between a Mac and its worker (worker/src/index.js): one JSON object with one field set. Samples
/// travel as binary frames instead, and the worker passes each to every other Mac connected.
///
/// From a Mac:
/// - `put`: a record to keep, at the revision after the one the worker holds, or nil data to delete it.
/// - `erase`: this Mac is disconnecting and is the last of your Macs: the worker deletes everything it keeps, if no
///   other Mac is connected.
///
/// From the worker:
/// - `online`: the ids of the Macs connected, whenever that changes.
/// - `records`: every record, on connecting, with `version`, the protocol the worker speaks, and `oldest`, the
///   oldest a Mac may speak to it (`ServerProtocol`);
///   `record`: one that changed, to every Mac, the one that put it included.
/// - `conflict`: a put that was refused because the record had changed, with the record as it is.
/// - `refused`: a put that was refused for good, in a word Flock says in its own (`ConnectionStatus.refusal`):
///   `full`, too many records, or `tooLarge`.
public struct Message: Codable, Equatable, Sendable {
    public var put: WireRecord?
    public var erase: Bool?
    public var online: [String]?
    public var records: [WireRecord]?
    public var version: Int?
    public var oldest: Int?
    public var record: WireRecord?
    public var conflict: WireRecord?
    public var refused: String?

    public init(put: WireRecord? = nil, erase: Bool? = nil, online: [String]? = nil, records: [WireRecord]? = nil,
                version: Int? = nil, oldest: Int? = nil, record: WireRecord? = nil, conflict: WireRecord? = nil, refused: String? = nil) {
        self.put = put
        self.erase = erase
        self.online = online
        self.records = records
        self.version = version
        self.oldest = oldest
        self.record = record
        self.conflict = conflict
        self.refused = refused
    }

    public var text: String { String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self) }

    public init?(text: String) {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(text.utf8)) else { return nil }
        self = message
    }
}

/// Which server and which Flock go together, while your Macs update one by one. A server speaks its protocol and
/// the one before (`oldest`), so Macs on the old Flock and the new keep working together while they update. This
/// Flock speaks `latest`, the protocol of the server it comes with (raised together with the worker's `PROTOCOL`),
/// and needs at least `minimum`, raised only when it can no longer work without what a newer server does.
public enum ServerProtocol {
    public static let latest = 1
    public static let minimum = 1

    public enum Status: Equatable, Sendable {
        case current
        /// Older than `latest`: this Flock works with it, and a newer one does more.
        case updateAvailable
        /// Older than `minimum`: this Flock can't work with it.
        case updateRequired
        /// Newer than this Flock: this Flock works with it, and is due an update itself.
        case newer
        /// So much newer that it no longer speaks this Flock's protocol: Flock must update to go on.
        case flockTooOld
    }

    /// The status of a server that speaks `version` and down to `oldest`; nil is one too old to say.
    public static func status(version: Int?, oldest: Int?) -> Status {
        let version = version ?? 0
        if latest < (oldest ?? version) { return .flockTooOld }
        return version < minimum ? .updateRequired : version < latest ? .updateAvailable : version > latest ? .newer : .current
    }

    /// Whether the server wants the one this Flock comes with.
    public static func outdated(_ status: Status) -> Bool { status == .updateAvailable || status == .updateRequired }
}

/// A record as the worker keeps and sends it: its id, its revision, and its sealed body in base64url, nil when
/// deleted (`JoinKey.wire`).
public struct WireRecord: Codable, Equatable, Sendable {
    public var id: String
    public var rev: Int
    public var data: String?

    public init(id: String, rev: Int, data: String?) {
        self.id = id
        self.rev = rev
        self.data = data
    }

    /// Writes `data` as null when there is none, as the worker reads a deletion: left out, the put isn't one.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(rev, forKey: .rev)
        try container.encode(data, forKey: .data)
    }
}

extension UUID {
    /// The 32 lowercase hex digits the worker knows a Mac or a record by.
    public var hex: String {
        withUnsafeBytes(of: uuid) { $0.map { String(format: "%02x", $0) }.joined() }
    }

    public init?(hex: String) {
        guard hex.count == 32, hex.allSatisfy(\.isHexDigit) else { return nil }
        let h = Array(hex.lowercased())
        let dashed = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(h[$0]) }.joined(separator: "-")
        self.init(uuidString: dashed)
    }
}
