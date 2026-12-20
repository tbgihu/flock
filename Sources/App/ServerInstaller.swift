import Foundation

/// Sets up your server on your Cloudflare account, and updates it, through Cloudflare's API (`Cloudflare`) with an
/// API token of yours: the worker's files ship inside Flock (worker/src, copied by build.sh), so nothing needs Node,
/// wrangler or a repository of your own.
///
/// One account has one server, the Worker `flock`, and it serves one set of Macs: the room it is uploaded with.
/// Setting up and updating are the same steps: check the token, find its account and its workers.dev subdomain
/// (`find`), then upload the worker with the room it serves (with the migration that creates its Durable Object
/// class, only the first time) and serve it there (`upload`).
struct ServerInstaller {
    let token: String

    enum Failure: LocalizedError {
        case token
        case noAccount
        case severalAccounts([String])
        case permission
        case missingFiles
        case otherServer
        case taken
        case network(String)

        var errorDescription: String? {
            switch self {
            case .token: "Cloudflare doesn’t accept this token: it may be cut short, revoked or expired. Create a new one and paste it."
            case .noAccount: "This token can’t reach any Cloudflare account. Create it with the Workers Scripts Edit permission."
            case .severalAccounts(let names):
                "This token reaches several Cloudflare accounts (\(names.joined(separator: ", "))). Create one for the account your server should be on."
            case .permission: "This token may not change Workers. Create it with the Workers Scripts Edit permission."
            case .missingFiles: "This copy of Flock is missing its server’s files. Install Flock again."
            case .otherServer: "This token is for another Cloudflare account than the server this Mac is connected to."
            case .taken: "Your Cloudflare account already has a Worker named flock."
            case .network: "Cloudflare can’t be reached. Check this Mac’s connection and try again."
            }
        }
    }

    /// Where the server goes: the account, its address, and whether the account already has one.
    struct Target {
        let account: String
        let address: URL
        let migrate: Bool
        let exists: Bool
    }

    /// Checks the token and finds the account and the server's address, claiming a workers.dev subdomain for an
    /// account that has none. Changes nothing else.
    func find() async throws -> Target {
        let verified: Cloudflare.Verified
        do { verified = try await send(Cloudflare.verify(token: token)) } catch let refusal as Cloudflare.Refusal
            where [400, 401, 403].contains(refusal.status) { throw Failure.token }
        guard verified.status == "active" else { throw Failure.token }
        let accounts: [Cloudflare.Account] = try await send(Cloudflare.accounts(token: token))
        guard let account = accounts.first else { throw Failure.noAccount }
        guard accounts.count == 1 else { throw Failure.severalAccounts(accounts.map(\.name)) }
        do {
            let address = Cloudflare.address(subdomain: try await subdomain(account: account.id))
            let scripts: [Cloudflare.Script] = try await send(Cloudflare.scripts(account: account.id, token: token))
            return Target(account: account.id, address: address, migrate: Cloudflare.needsMigration(scripts),
                          exists: scripts.contains { $0.id == Cloudflare.script })
        } catch let refusal as Cloudflare.Refusal where refusal.status == 403 {
            throw Failure.permission
        }
    }

    /// Uploads the server that ships with this Flock to `target`, serving `room` alone, and serves it at its
    /// address. A room other than the one it served before starts it over: it deletes all it kept.
    func upload(to target: Target, room: String) async throws {
        let modules = try Self.modules()
        do {
            let _: Cloudflare.Empty = try await send(Cloudflare.upload(
                modules, room: room, migrate: target.migrate, account: target.account, token: token))
            let _: Cloudflare.Empty = try await send(Cloudflare.enable(account: target.account, token: token))
        } catch let refusal as Cloudflare.Refusal where refusal.status == 403 {
            throw Failure.permission
        }
    }

    /// The account's workers.dev subdomain, claiming one first if it has none.
    private func subdomain(account: String) async throws -> String {
        do {
            let found: Cloudflare.Subdomain = try await send(Cloudflare.subdomain(account: account, token: token))
            return found.subdomain
        } catch let refusal as Cloudflare.Refusal where Cloudflare.isNoSubdomain(refusal) {
            let made: Cloudflare.Subdomain = try await send(
                Cloudflare.createSubdomain(Cloudflare.newSubdomain(), account: account, token: token))
            return made.subdomain
        }
    }

    /// The worker's files, as they ship inside Flock: index.js, the main module, first.
    static func modules() throws -> [Cloudflare.Module] {
        guard let folder = Bundle.main.url(forResource: "worker", withExtension: nil),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              names.contains("index.js") else { throw Failure.missingFiles }
        return try names.filter { $0.hasSuffix(".js") }.sorted { $0 == "index.js" || ($1 != "index.js" && $0 < $1) }
            .map { Cloudflare.Module(name: $0, source: try Data(contentsOf: folder.appending(path: $0))) }
    }

    private func send<Result: Decodable>(_ request: URLRequest) async throws -> Result {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw Failure.network(error.localizedDescription)
        }
        return try Cloudflare.result(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
