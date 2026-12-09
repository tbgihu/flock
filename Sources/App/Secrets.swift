import CryptoKit
import Foundation

/// The secrets this Mac keeps, each in a file of `~/Library/Application Support/Flock` readable by this user
/// alone (0600): the join code of the Macs this Mac is one of (`join`); on a Mac that keeps your server up to
/// date, the Cloudflare API token it does so with (`token`); and this Mac's private keys: the one it signs its
/// identity with (`identity`) and the one a token is handed to it with (`handover`), `Identity` and `Handover`.
/// The token leaves this Mac only for Cloudflare's API, or sealed to the one Mac it is handed to: it is in no
/// join code, and your server never sees it.
///
/// Not in the Keychain: an item made through the Security framework is tied to the exact build of a locally
/// signed app, so every update would ask for the login password; through `/usr/bin/security` instead, any
/// process of this user reads it without asking, which is no better than these files. FileVault encrypts them
/// at rest. SECURITY.md says the same.
enum Secrets {
    static var join: JoinKey? { read("join").flatMap(JoinKey.init(code:)) }

    static func write(join key: JoinKey?) throws { try write("join", key?.code) }

    static var token: String? { read("token") }

    static func write(token: String?) throws { try write("token", token) }

    /// This Mac's handover key, made the first time it is asked for.
    static func handoverKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        let data = try key("handover") { Curve25519.KeyAgreement.PrivateKey().rawRepresentation }
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    /// This Mac's signing key, made the first time it is asked for.
    static func signingKey() throws -> Curve25519.Signing.PrivateKey {
        let data = try key("identity") { Curve25519.Signing.PrivateKey().rawRepresentation }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }

    /// The 32 bytes of the private key kept in `name`, or of a `new` one, then kept.
    private static func key(_ name: String, new: () -> Data) throws -> Data {
        if let data = read(name).flatMap({ Data(base64Encoded: $0) }), data.count == 32 { return data }
        let data = new()
        try write(name, data.base64EncodedString())
        return data
    }

    private static func read(_ name: String) -> String? {
        (try? String(contentsOf: Paths.support.appending(path: name), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Writes `text`, or removes the file for none. Atomic: a crash leaves the old text or the new.
    private static func write(_ name: String, _ text: String?) throws {
        let url = Paths.support.appending(path: name)
        guard let text else {
            do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
            return
        }
        try FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let staged = url.appendingPathExtension("new")
        guard FileManager.default.createFile(atPath: staged.path, contents: Data((text + "\n").utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(staged.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
