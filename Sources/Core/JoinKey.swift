import CryptoKit
import Foundation

/// What a Mac holds to be one of your Macs: the address of your worker, where they meet, and the secret they share,
/// 32 random bytes made by the Mac that started. Every Mac holds both, as its join code; the worker never sees the
/// secret.
///
/// From the secret come, each by HKDF-SHA256 with its own label:
/// - the **token** a Mac shows the worker (unpadded base64url), and from it the **room**: the first 16 bytes of the
///   token's SHA-256, in hex. The worker checks one against the other without storing anything (worker/src/rules.js).
/// - the **sealing key**: every sample and every record is sealed with ChaCha20-Poly1305, so the worker passes and
///   keeps bytes it can't read, and nothing it could forge or alter is accepted.
public struct JoinKey: Sendable, Equatable {
    /// The worker's address: https, or http for one on this Mac (`npm run dev`), written one way (`address`).
    public let worker: URL
    public let secret: Data

    static let secretSize = 32
    static let prefix = "flock2"

    public init?(worker: URL, secret: Data) {
        guard secret.count == Self.secretSize, let worker = Self.normalized(worker) else { return nil }
        self.worker = worker
        self.secret = secret
    }

    /// A new set of Macs meeting at `worker`, with a secret of its own.
    public static func new(worker: URL) -> JoinKey? {
        JoinKey(worker: worker, secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    // MARK: The code

    /// What another Mac pastes to join: `flock2.<secret>.<worker>`, both in base64url.
    public var code: String {
        [Self.prefix, Base64URL.encode(secret), Base64URL.encode(Data(worker.absoluteString.utf8))].joined(separator: ".")
    }

    /// The key a code holds, ignoring white space around it and inside it (a code broken over lines).
    public init?(code: String) {
        let parts = code.filter { !$0.isWhitespace }.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == Self.prefix,
              let secret = Base64URL.decode(parts[1]),
              let text = Base64URL.decode(parts[2]).flatMap({ String(data: $0, encoding: .utf8) }),
              let worker = URL(string: text) else { return nil }
        self.init(worker: worker, secret: secret)
    }

    /// The worker's address as Settings and the README write it: "https://flock.you.workers.dev".
    public var address: String { worker.absoluteString }

    /// `url` written one way: scheme and host in lower case, no default port, no trailing slash. Nil unless it is
    /// https anywhere, or http only on this Mac, with nothing but a host, a port and a path.
    static func normalized(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil
        else { return nil }
        let scheme = components.scheme?.lowercased()
        switch scheme {
        case "https": if components.port == 443 { components.port = nil }
        case "http" where ["localhost", "127.0.0.1", "::1"].contains(host): if components.port == 80 { components.port = nil }
        default: return nil
        }
        components.scheme = scheme
        if !host.contains(":") { components.host = host }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }

    // MARK: What comes from the secret

    private func derive(_ label: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data(label.utf8), outputByteCount: 32)
    }

    public var token: String { derive("flock token v2").withUnsafeBytes { Base64URL.encode(Data($0)) } }

    public var room: String {
        SHA256.hash(data: Data(token.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The worker's socket for these Macs: wss (ws for one on this Mac), at `v2/rooms/<room>` under its path.
    public var socket: URL {
        var components = URLComponents(url: worker, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        components.path += "/v2/rooms/" + room
        return components.url!
    }

    private var sealingKey: SymmetricKey { derive("flock seal v2") }

    // MARK: Samples

    /// The largest sample the worker passes, sealed: half a kilobyte, plus nonce and tag (worker/src/rules.js).
    public static let maxSample = 512 + 28

    public func seal(_ report: Report) throws -> Data {
        let sealed = try ChaChaPoly.seal(try Report.encoder.encode(report), using: sealingKey,
                                         authenticating: Data("sample".utf8)).combined
        guard sealed.count <= Self.maxSample else { throw FlockError.tooLarge }
        return sealed
    }

    /// The report a frame holds, nil when it wasn't sealed with this key or is damaged.
    public func open(_ frame: Data) -> Report? {
        guard frame.count <= Self.maxSample, let plain = open(frame, authenticating: "sample") else { return nil }
        return try? Report.decoder.decode(Report.self, from: plain)
    }

    // MARK: Records

    /// The largest record the worker keeps, sealed: four kilobytes, plus nonce and tag (worker/src/rules.js).
    public static let maxRecord = 4096 + 28

    /// A record as the worker keeps it: its body sealed, bound to its identifier and revision, so the worker can
    /// neither move a body to another record nor pass an old one off as new.
    public func wire(_ record: Record) throws -> WireRecord {
        guard let body = record.body else { return WireRecord(id: record.id.hex, rev: record.rev, data: nil) }
        let sealed = try ChaChaPoly.seal(try JSONEncoder().encode(body), using: sealingKey,
                                         authenticating: Data(Self.binding(record.id, record.rev).utf8)).combined
        guard sealed.count <= Self.maxRecord else { throw FlockError.tooLarge }
        return WireRecord(id: record.id.hex, rev: record.rev, data: Base64URL.encode(sealed))
    }

    /// The record the worker sent, nil when it wasn't sealed with this key, is damaged or isn't bound to its place.
    /// A deleted one has no data, and revision 0 when the worker never kept it.
    public func record(_ wire: WireRecord) -> Record? {
        guard let id = UUID(hex: wire.id), wire.rev >= 0 else { return nil }
        guard let data = wire.data else { return Record(id: id, rev: wire.rev, body: nil) }
        guard wire.rev > 0, let sealed = Base64URL.decode(data), sealed.count <= Self.maxRecord,
              let plain = open(sealed, authenticating: Self.binding(id, wire.rev)),
              let body = try? JSONDecoder().decode(RecordBody.self, from: plain) else { return nil }
        return Record(id: id, rev: wire.rev, body: body)
    }

    private static func binding(_ id: UUID, _ rev: Int) -> String { "record \(id.hex) \(rev)" }

    private func open(_ sealed: Data, authenticating label: String) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed) else { return nil }
        return try? ChaChaPoly.open(box, using: sealingKey, authenticating: Data(label.utf8))
    }
}

public enum FlockError: Error {
    case tooLarge
}

/// Base64 with `-` and `_` for `+` and `/`, and no padding (RFC 4648, section 5).
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode<S: StringProtocol>(_ text: S) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
