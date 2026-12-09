import CryptoKit
import Foundation

/// Who a Mac is, as it says itself: its signing key (Ed25519), and the key a token is handed to it with (X25519,
/// `Handover`), signed with the signing key and bound to the Mac's id. Anyone with the join code can write any
/// record, so a record alone can't say which key is a Mac's; `Pins` holds each Mac to the signing key it first
/// showed. A Mac that loses its keys makes new ones, which your other Macs trust once it is forgotten there.
public struct Identity: Codable, Hashable, Sendable {
    public let signingKey: Data
    public let handoverKey: Data
    public let signature: Data

    /// The identity of the Mac `mac` with the private `signing` key and `handover`, its public handover key.
    public static func make(mac: UUID, signing: Curve25519.Signing.PrivateKey, handover: Data) throws -> Identity {
        let key = signing.publicKey.rawRepresentation
        return Identity(signingKey: key, handoverKey: handover, signature: try signing.signature(for: signed(mac, key, handover)))
    }

    /// Whether it is signed by its own signing key, for `mac`.
    public func verifies(mac: UUID) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: signingKey) else { return false }
        return key.isValidSignature(signature, for: Self.signed(mac, signingKey, handoverKey))
    }

    /// Whether it is this Mac's own: its keys, signed for `mac`.
    public func matches(mac: UUID, signing: Curve25519.Signing.PrivateKey, handover: Data) -> Bool {
        signingKey == signing.publicKey.rawRepresentation && handoverKey == handover && verifies(mac: mac)
    }

    static func signed(_ mac: UUID, _ key: Data, _ handover: Data) -> Data {
        Data("flock identity \(mac.hex)".utf8) + key + handover
    }
}

/// The signing key this Mac trusts for each of your Macs, pinned the first time it saw that Mac's identity (trust
/// on first use), so someone with the join code who rewrites a Mac's record later can't put their key in its place
/// and have a token handed to them, or hand one over in that Mac's name. Forgetting a Mac unpins it, so it is
/// pinned anew when it comes back.
public struct Pins: Codable, Equatable, Sendable {
    private var keys: [UUID: Data] = [:]

    public init() {}

    /// Sees `identity` in `mac`'s record: pins its signing key the first time. Anything later changes nothing.
    public mutating func see(_ mac: UUID, _ identity: Identity?) {
        guard keys[mac] == nil, let identity, identity.verifies(mac: mac) else { return }
        keys[mac] = identity.signingKey
    }

    /// The key a token may be handed to `mac` with: its identity's, only when signed by the key pinned for it.
    public func handoverKey(_ mac: UUID, _ identity: Identity?) -> Data? {
        guard let identity, let pinned = keys[mac], identity.signingKey == pinned, identity.verifies(mac: mac) else {
            return nil
        }
        return identity.handoverKey
    }

    /// Whether `handover` was signed by the Mac it says it is from, with the key pinned for that Mac.
    public func signed(_ handover: Handover) -> Bool {
        guard let pinned = keys[handover.from], let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pinned) else {
            return false
        }
        return key.isValidSignature(handover.signature, for: Handover.signed(handover.to, handover.from, handover.sealed))
    }

    public mutating func forget(_ mac: UUID) { keys[mac] = nil }
}
