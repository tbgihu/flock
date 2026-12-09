import Foundation

/// What Flock asks of Cloudflare's API to set up your server and update it (`ServerInstaller`), only when you choose
/// Set Up Server or Install Server Update, with an API token of yours. Requests and answers only: nothing here
/// reaches the network, so all of it is tested.
///
/// Your server is the worker named `flock` on your account, from the files of `worker/src` that ship inside Flock,
/// with one Durable Object class (`Room`, bound as `ROOMS`) in SQLite storage, at `https://flock.<your
/// subdomain>.workers.dev`. Updating it uploads the same files anew and keeps the class, so nothing it keeps is
/// lost.
public enum Cloudflare {
    static let api = URL(string: "https://api.cloudflare.com/client/v4")!
    public static let script = "flock"
    /// The same as `compatibility_date` in worker/wrangler.jsonc, which a test checks.
    public static let compatibilityDate = "2026-12-01"
    /// The Durable Object migration that creates the class: sent only to a worker that hasn't had it.
    static let migrationTag = "v1"

    /// Cloudflare's page for a new API token, with the one permission Flock needs filled in: Workers Scripts, Edit.
    public static let tokenPage: URL = {
        var components = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        components.queryItems = [
            .init(name: "permissionGroupKeys", value: #"[{"key":"workers_scripts","type":"edit"}]"#),
            .init(name: "accountId", value: "*"), .init(name: "zoneId", value: "all"), .init(name: "name", value: "Flock server"),
        ]
        return components.url!
    }()

    /// One of the worker's files, by its name in `worker/src`.
    public struct Module: Equatable, Sendable {
        public let name: String
        public let source: Data

        public init(name: String, source: Data) {
            self.name = name
            self.source = source
        }
    }

    // MARK: Requests

    static func request(_ method: String, _ path: String, token: String, json: [String: Any]? = nil) -> URLRequest {
        var request = URLRequest(url: api.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        }
        return request
    }

    public static func verify(token: String) -> URLRequest { request("GET", "user/tokens/verify", token: token) }
    public static func accounts(token: String) -> URLRequest { request("GET", "accounts", token: token) }
    public static func scripts(account: String, token: String) -> URLRequest {
        request("GET", "accounts/\(account)/workers/scripts", token: token)
    }
    public static func subdomain(account: String, token: String) -> URLRequest {
        request("GET", "accounts/\(account)/workers/subdomain", token: token)
    }
    /// Claims `name`.workers.dev for an account that has no subdomain yet.
    public static func createSubdomain(_ name: String, account: String, token: String) -> URLRequest {
        request("PUT", "accounts/\(account)/workers/subdomain", token: token, json: ["subdomain": name])
    }
    /// Serves the worker at its workers.dev address, without preview addresses.
    public static func enable(account: String, token: String) -> URLRequest {
        request("POST", "accounts/\(account)/workers/scripts/\(script)/subdomain", token: token,
                json: ["enabled": true, "previews_enabled": false])
    }

    /// What the upload says of the worker, as worker/wrangler.jsonc does: its first module, the date of the
    /// runtime it was written for, its Durable Object binding, the one `room` it serves, Workers Logs off (so
    /// Cloudflare keeps no log of your Macs' requests), and with `migrate`, the migration that creates the class.
    public static func metadata(main: String, room: String, migrate: Bool) -> Data {
        var metadata: [String: Any] = [
            "main_module": main,
            "compatibility_date": compatibilityDate,
            "bindings": [["type": "durable_object_namespace", "name": "ROOMS", "class_name": "Room"],
                         ["type": "plain_text", "name": "ROOM", "text": room]],
            "observability": ["enabled": false],
        ]
        if migrate { metadata["migrations"] = ["new_tag": migrationTag, "new_sqlite_classes": ["Room"]] }
        return try! JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
    }

    /// Uploads `modules`, the first the main one, as the worker, in one multipart request.
    public static func upload(_ modules: [Module], room: String, migrate: Bool, account: String, token: String,
                              boundary: String = UUID().uuidString) -> URLRequest {
        var request = request("PUT", "accounts/\(account)/workers/scripts/\(script)", token: token)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func part(_ name: String, type: String, _ content: Data, file: Bool) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(file ? "; filename=\"\(name)\"" : "")\r\n".utf8))
            body.append(Data("Content-Type: \(type)\r\n\r\n".utf8))
            body.append(content)
            body.append(Data("\r\n".utf8))
        }
        part("metadata", type: "application/json", metadata(main: modules[0].name, room: room, migrate: migrate), file: false)
        for module in modules { part(module.name, type: "application/javascript+module", module.source, file: true) }
        body.append(Data("--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }

    /// The server's address for an account's workers.dev subdomain.
    public static func address(subdomain: String) -> URL {
        URL(string: "https://\(script).\(subdomain).workers.dev")!
    }

    /// A subdomain of its own for an account that has none: "flock-" and eight random letters and digits.
    public static func newSubdomain() -> String {
        "flock-" + String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
    }

    // MARK: Answers

    /// Every answer: whether it worked, why not, and what it holds.
    struct Envelope<Result: Decodable>: Decodable {
        struct Message: Decodable {
            let code: Int
            let message: String
        }
        let success: Bool
        let errors: [Message]?
        let result: Result?
    }

    public struct Verified: Decodable, Equatable, Sendable { public let status: String }
    public struct Account: Decodable, Equatable, Sendable {
        public let id: String
        public let name: String
    }
    public struct Script: Decodable, Equatable, Sendable {
        public let id: String
        public let migrationTag: String?
        enum CodingKeys: String, CodingKey {
            case id
            case migrationTag = "migration_tag"
        }
    }
    public struct Subdomain: Decodable, Equatable, Sendable { public let subdomain: String }
    public struct Empty: Decodable, Equatable, Sendable { public init() {} }

    /// Why Cloudflare said no: `status` is the HTTP status, `codes` its own, `message` its words. The refusals
    /// Flock knows become sentences of their own (`ServerInstaller.Failure`); any other one says what to do, not
    /// Cloudflare's words.
    public struct Refusal: LocalizedError, Equatable, Sendable {
        public let status: Int
        public let codes: [Int]
        public let message: String

        public var errorDescription: String? { "Cloudflare couldn’t do this just now. Try again in a few minutes." }
    }

    /// The result of an answer with HTTP `status`; a refusal when it didn't work. A missing result decodes as
    /// `Empty` only.
    public static func result<Result: Decodable>(_ data: Data, status: Int, as type: Result.Type = Result.self) throws -> Result {
        let envelope = try? JSONDecoder().decode(Envelope<Result>.self, from: data)
        guard let envelope, envelope.success, (200..<300).contains(status) else {
            let errors = (try? JSONDecoder().decode(Envelope<Empty>.self, from: data))?.errors ?? nil ?? []
            throw Refusal(status: status, codes: errors.map(\.code),
                          message: errors.isEmpty ? "HTTP \(status)" : errors.map(\.message).joined(separator: " "))
        }
        if let result = envelope.result { return result }
        if let empty = Empty() as? Result { return empty }
        throw Refusal(status: status, codes: [], message: "No result")
    }

    /// Whether a refusal is the account having no workers.dev subdomain yet.
    public static func isNoSubdomain(_ refusal: Refusal) -> Bool { refusal.status == 404 || refusal.codes.contains(10007) }

    /// Whether the migration that creates the class is still to come for a worker in `scripts`.
    public static func needsMigration(_ scripts: [Script]) -> Bool {
        scripts.first { $0.id == script }?.migrationTag != migrationTag
    }
}
