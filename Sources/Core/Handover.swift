import CryptoKit
import Foundation

/// The Cloudflare API token, handed from a Mac that leaves to one that stays, so your server's updates don't stop
/// with the Mac that kept them. It travels as a record like any other, sealed with your Macs' key, and inside it
/// sealed again, with HPKE (X25519, HKDF-SHA256, ChaCha20-Poly1305), to the public key of the one Mac it is for:
/// whoever holds the join code, and the server, see a record they can't open. Each Mac makes its key pair once and
/// keeps the private key to itself; its public key is in its record, signed (`Identity`), and a token goes only to
/// a key your Mac has pinned for that Mac (`Pins`). It is signed by the Mac it is from, so a Mac takes a token only
/// from one of your Macs it has pinned, never one slipped in by someone with the join code. The Mac the token is
/// for takes it and deletes the record.
public struct Handover: Codable, Hashable, Sendable {
    /// The Mac it is for.
    public let to: UUID
    /// The Mac it is from.
    public let from: UUID
    /// The token, sealed to that Mac: HPKE's encapsulated key, then the ciphertext.
    public let sealed: Data
    /// The signature of `from`'s signing key over all three.
    public let signature: Data

    static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    /// Bound to the Mac it is for, so a handover moved to another Mac's name can't be opened there.
    static func info(_ to: UUID) -> Data { Data("flock token handover \(to.hex)".utf8) }

    /// `token`, sealed to the Mac `to`, whose public key is `publicKey` (`Pins.handoverKey`), and signed by the Mac
    /// `from` with its `signing` key.
    public static func seal(_ token: String, to: UUID, publicKey: Data, from: UUID,
                            signing: Curve25519.Signing.PrivateKey) throws -> Handover {
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        var sender = try HPKE.Sender(recipientKey: key, ciphersuite: suite, info: info(to))
        let sealed = sender.encapsulatedKey + (try sender.seal(Data(token.utf8)))
        return Handover(to: to, from: from, sealed: sealed, signature: try signing.signature(for: signed(to, from, sealed)))
    }

    static func signed(_ to: UUID, _ from: UUID, _ sealed: Data) -> Data {
        Data("flock token handover \(to.hex) from \(from.hex)".utf8) + sealed
    }

    /// The token, for the Mac `me` with `privateKey`; nil for any other Mac, or a handover that is damaged.
    public func open(me: UUID, privateKey: Curve25519.KeyAgreement.PrivateKey) -> String? {
        let size = privateKey.publicKey.rawRepresentation.count
        guard to == me, sealed.count > size,
              var recipient = try? HPKE.Recipient(privateKey: privateKey, ciphersuite: Self.suite, info: Self.info(me),
                                                  encapsulatedKey: sealed.prefix(size)),
              let plain = try? recipient.open(sealed.dropFirst(size)) else { return nil }
        return String(data: plain, encoding: .utf8)
    }
}
