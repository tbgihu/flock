import CryptoKit
import Foundation
import Testing
@testable import FlockCore

@Suite struct JoinKeyTests {
    let worker = URL(string: "https://flock.example.workers.dev")!

    @Test func codeRoundTrips() throws {
        let key = try #require(JoinKey.new(worker: worker))
        #expect(JoinKey(code: key.code) == key)
        #expect(key.code.hasPrefix("flock2."))
    }

    @Test func codeSurvivesWhiteSpace() throws {
        let key = try #require(JoinKey.new(worker: worker))
        let broken = "  " + key.code.prefix(20) + "\n " + key.code.dropFirst(20) + "\n"
        #expect(JoinKey(code: broken) == key)
    }

    @Test(arguments: ["", "flock2", "flock1.AAAA.AAAA", "flock2.AAAA.aHR0cHM6Ly94", "flock2.+++.aHR0cHM6Ly94"])
    func damagedCodesAreRefused(_ code: String) {
        #expect(JoinKey(code: code) == nil)
    }

    /// However an address comes, it is kept and shown one way, the way the README writes it.
    @Test(arguments: ["https://flock.you.workers.dev", "https://flock.you.workers.dev/", "HTTPS://Flock.You.Workers.dev//",
                      "https://flock.you.workers.dev:443"])
    func addressesAreWrittenOneWay(_ address: String) throws {
        let url = try #require(URL(string: address))
        let key = try #require(JoinKey.new(worker: url))
        #expect(key.address == "https://flock.you.workers.dev")
        #expect(JoinKey(code: key.code)?.address == "https://flock.you.workers.dev")
    }

    /// Only https, or http on this Mac, with nothing but a host, a port and a path.
    @Test(arguments: ["http://flock.example.com", "https://user:pass@flock.example.com", "https://flock.example.com/?q=1",
                      "ftp://flock.example.com", "http://flock.example.com:80"])
    func otherAddressesAreRefused(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(JoinKey.new(worker: url) == nil)
        #expect(JoinKey.new(worker: URL(string: "http://localhost:8787")!)?.address == "http://localhost:8787")
    }

    /// A code made before addresses were written one way reads as if it had been.
    @Test func olderCodesAreNormalized() throws {
        let secret = Data(repeating: 7, count: 32)
        let code = "flock2.\(Base64URL.encode(secret)).\(Base64URL.encode(Data("https://Flock.you.workers.dev/".utf8)))"
        #expect(JoinKey(code: code)?.address == "https://flock.you.workers.dev")
    }

    @Test func socketAddress() throws {
        let key = try #require(JoinKey.new(worker: URL(string: "https://flock.example.com/base/")!))
        #expect(key.socket.absoluteString == "wss://flock.example.com/base/v2/rooms/\(key.room)")
        let local = try #require(JoinKey.new(worker: URL(string: "http://localhost:8787")!))
        #expect(local.socket.absoluteString == "ws://localhost:8787/v2/rooms/\(local.room)")
    }

    /// The worker computes the room from the token the same way (worker/src/rules.js, roomOf), and checks the
    /// token's shape: 43 characters of base64url.
    @Test func tokenAndRoomMatchTheWorker() throws {
        let key = try #require(JoinKey(worker: worker, secret: Data(repeating: 7, count: 32)))
        #expect(key.token.count == 43)
        #expect(key.token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        let digest = SHA256.hash(data: Data(key.token.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        #expect(key.room == digest)
        #expect(key.room.count == 32)
    }
}

@Suite struct SealingTests {
    let report = Report(device: UUID(), time: Date(timeIntervalSince1970: 1_800_000_000),
                        reading: Reading(cpu: 0.12, gpu: 0.04, memory: .init(used: 8 << 30, total: 24 << 30), power: 8.4))
    let key = JoinKey.new(worker: URL(string: "https://flock.example.com")!)!

    @Test func sealedReportsOpenWithTheSameKey() throws {
        let frame = try key.seal(report)
        #expect(key.open(frame) == report)
        #expect(frame.count <= JoinKey.maxSample)
    }

    @Test func anotherKeyCantOpenThem() throws {
        let other = try #require(JoinKey.new(worker: URL(string: "https://flock.example.com")!))
        #expect(other.open(try key.seal(report)) == nil)
    }

    @Test func alteredFramesAreRefused() throws {
        var frame = try key.seal(report)
        frame[frame.count / 2] ^= 1
        #expect(key.open(frame) == nil)
        #expect(key.open(Data()) == nil)
    }

    @Test func recordsAreBoundToTheirPlace() throws {
        let id = UUID()
        let record = Record(id: id, rev: 3, body: .flock(FlockInfo(name: "Compute", members: [id])))
        let wire = try key.wire(record)
        #expect(wire.id == id.hex && wire.rev == 3)
        #expect(key.record(wire) == record)
        var moved = wire
        moved.id = UUID().hex
        var older = wire
        older.rev = 2
        #expect(key.record(moved) == nil && key.record(older) == nil)
        #expect(key.record(WireRecord(id: id.hex, rev: 0, data: nil)) == Record(id: id, rev: 0, body: nil))
        #expect(key.record(WireRecord(id: id.hex, rev: 0, data: wire.data)) == nil)
    }

    @Test func aFullFlockFits() throws {
        let members = Set((0 ..< 64).map { _ in UUID() })
        let record = Record(id: UUID(), rev: 1, body: .flock(FlockInfo(name: String(repeating: "x", count: 500), members: members)))
        #expect(try key.wire(record).data != nil)
        #expect(try key.seal(Report(device: UUID(), time: Date(), reading: report.reading)).count <= JoinKey.maxSample)
    }
}

@Suite struct RosterTests {
    let id = UUID()

    func report(_ seconds: TimeInterval, cpu: Double? = 0.5) -> Report {
        Report(device: id, time: Date(timeIntervalSince1970: seconds), reading: Reading(cpu: cpu))
    }

    @Test func olderReportsAreDropped() {
        // #expect can't call a mutating method itself, so each result is taken first.
        var roster = Roster()
        let first = roster.receive(report(100), at: Date())
        let same = roster.receive(report(100, cpu: 0.9), at: Date())
        let older = roster.receive(report(50, cpu: 0.9), at: Date())
        #expect(first && !same && !older)
        #expect(roster.devices[id]?.reading.cpu == 0.5)
        let newer = roster.receive(report(105, cpu: 0.9), at: Date())
        #expect(newer)
        #expect(roster.devices[id]?.reading.cpu == 0.9)
    }

    @Test func onlySharedChoicesAreShown() {
        var roster = Roster()
        roster.choose(.cpu, for: id, true)
        roster.choose(.power, for: id, true)
        #expect(roster.shown(id, available: [.cpu, .gpu]) == [.cpu])
        #expect(roster.shown(id, available: Set(Metric.allCases)) == [.cpu, .power])
        roster.choose(.cpu, for: id, false)
        roster.choose(.power, for: id, false)
        #expect(roster.chosen[id] == nil)
    }

    @Test func forgettingDropsChoicesToo() {
        var roster = Roster()
        roster.receive(report(1), at: Date())
        roster.choose(.cpu, for: id, true)
        roster.forget(id)
        #expect(roster.devices.isEmpty && roster.chosen.isEmpty)
    }

    @Test func liveness() {
        let now = Date()
        let device = Device(id: id, reading: Reading(), taken: now, received: now)
        #expect(device.isLive(at: now.addingTimeInterval(14)))
        #expect(!device.isLive(at: now.addingTimeInterval(15)))
    }

    @Test func ordersKeepTheirPlaceAndNewOnesGoLast() {
        let me = UUID(), a = UUID(), b = UUID(), c = UUID(), flock = UUID(), other = UUID()
        var roster = Roster()
        var changed = roster.arrange(macs: [me, a, b], flocks: [flock])
        #expect(changed)
        roster.reorder(macs: [b, me, a])
        roster.reorder(macs: [b, me])                     // not the same Macs: ignored
        #expect(roster.macOrder == [b, me, a])
        changed = roster.arrange(macs: [me, a, b], flocks: [flock])
        #expect(!changed)
        changed = roster.arrange(macs: [c, me, a, b], flocks: [other, flock])
        #expect(changed)
        #expect(roster.macOrder == [b, me, a, c])
        #expect(roster.flockOrder == [flock, other])
        roster.showTotals(of: flock, true)
        roster.arrange(macs: [me, a], flocks: [other])    // b, c and the flock are gone
        #expect(roster.macOrder == [me, a] && roster.flockOrder == [other] && roster.totals.isEmpty)
    }

    @Test func survivesEncoding() throws {
        var roster = Roster()
        roster.receive(report(1), at: Date(timeIntervalSince1970: 2))
        roster.choose(.gpu, for: id, true)
        roster.arrange(macs: [id], flocks: [id])
        roster.showTotals(of: id, true)
        #expect(try JSONDecoder().decode(Roster.self, from: JSONEncoder().encode(roster)) == roster)
    }
}

@Suite struct ConnectionStatusTests {
    let now = Date(timeIntervalSince1970: 1_000_000_000)

    @Test func aNewServerIsGivenTimeBeforeAnythingIsSaid() {
        let setting = "Setting up your server. This can take a few minutes."
        #expect(ConnectionStatus.text(first: .setUp, trouble: nil, since: now, now: now) == setting)
        #expect(ConnectionStatus.text(first: .setUp, trouble: .notFound, since: now - 29 * 60, now: now) == setting)
        #expect(ConnectionStatus.text(first: .joined, trouble: .unreachable, since: now - 29 * 60, now: now)
                == "Connecting to your server. This can take a few minutes.")
        #expect(ConnectionStatus.text(first: .setUp, trouble: .notFound, since: now - 30 * 60, now: now)
                == "Flock can’t find your server. If it was deleted, choose Disconnect, then Set Up Server.")
    }

    @Test func aServerReachedBeforeGetsFiveMinutes() {
        #expect(ConnectionStatus.text(first: nil, trouble: nil, since: now, now: now) == "Connecting…")
        #expect(ConnectionStatus.text(first: nil, trouble: .unreachable, since: now - 4 * 60, now: now) == "Connecting…")
        #expect(ConnectionStatus.text(first: nil, trouble: .unreachable, since: now - 5 * 60, now: now)
                == "Can’t reach your server. Flock keeps trying.")
    }

    @Test func whatOnlyYouCanEndIsSaidAtOnceAndNeverAsACode() {
        for first in [ConnectionStatus.First.setUp, .joined, nil] {
            #expect(ConnectionStatus.text(first: first, trouble: .forbidden, since: now, now: now).hasPrefix("Your server no longer takes this Mac."))
            #expect(ConnectionStatus.text(first: first, trouble: .full, since: now, now: now).hasPrefix("Your server has as many Macs"))
        }
        let all: [ConnectionStatus.Trouble?] = [nil, .unreachable, .notFound, .forbidden, .full]
        for trouble in all {
            let text = ConnectionStatus.text(first: nil, trouble: trouble, since: now - 3600, now: now)
            #expect(!text.contains { $0.isNumber })
        }
        #expect(ConnectionStatus.refusal("full").hasSuffix("to make room."))
        #expect(ConnectionStatus.refusal("tooLarge").hasSuffix("Update Flock, then try again."))
        #expect(!(Cloudflare.Refusal(status: 500, codes: [10000], message: "Internal").errorDescription ?? "").contains { $0.isNumber })
    }
}

@Suite struct HandoverTests {
    let mine = Curve25519.KeyAgreement.PrivateKey(), me = UUID(), other = UUID()
    let sender = Curve25519.Signing.PrivateKey()

    func handover(_ token: String = "cf-token", to: UUID? = nil) throws -> Handover {
        try Handover.seal(token, to: to ?? me, publicKey: mine.publicKey.rawRepresentation, from: other, signing: sender)
    }

    /// Pins as a Mac has them that has seen `other`'s identity.
    func pinned() throws -> Pins {
        var pins = Pins()
        pins.see(other, try Identity.make(mac: other, signing: sender, handover: Data(count: 32)))
        return pins
    }

    @Test func onlyTheMacItIsForOpensIt() throws {
        let handover = try handover()
        #expect(handover.open(me: me, privateKey: mine) == "cf-token")
        #expect(handover.open(me: me, privateKey: Curve25519.KeyAgreement.PrivateKey()) == nil)
        #expect(handover.open(me: other, privateKey: mine) == nil)
        let moved = Handover(to: other, from: other, sealed: handover.sealed, signature: handover.signature)
        #expect(moved.open(me: other, privateKey: mine) == nil)
        var damaged = handover.sealed
        damaged[damaged.count - 1] ^= 1
        #expect(Handover(to: me, from: other, sealed: damaged, signature: handover.signature).open(me: me, privateKey: mine) == nil)
        #expect(Handover(to: me, from: other, sealed: Data(), signature: Data()).open(me: me, privateKey: mine) == nil)
        #expect(!handover.sealed.contains(Data("cf-token".utf8)))
    }

    @Test func isTakenOnlyFromAPinnedMac() throws {
        let pins = try pinned()
        let handover = try handover()
        #expect(pins.signed(handover))
        #expect(!Pins().signed(handover))
        // Someone with the join code seals their own token to this Mac, in another Mac's name or their own.
        let forged = try Handover.seal("theirs", to: me, publicKey: mine.publicKey.rawRepresentation, from: other, signing: .init())
        #expect(!pins.signed(forged))
        let stranger = try Handover.seal("theirs", to: me, publicKey: mine.publicKey.rawRepresentation, from: UUID(), signing: .init())
        #expect(!pins.signed(stranger))
        let redirected = Handover(to: UUID(), from: other, sealed: handover.sealed, signature: handover.signature)
        #expect(!pins.signed(redirected))
    }

    @Test func travelsAsARecordAndGoesWithTheMacItIsFor() throws {
        let key = try #require(JoinKey.new(worker: URL(string: "https://flock.test")!))
        let handover = try handover()
        var directory = Directory()
        directory.reset([Record(id: me, rev: 1, body: .mac(MacInfo(name: "mac2"))),
                         Record(id: other, rev: 1, body: .mac(MacInfo(name: "mac3", keepsServer: true)))])
        #expect(directory.keepers(besides: other).isEmpty)
        #expect(directory.keepers(besides: me) == [other])
        let id = UUID()
        let put = try #require(directory.puts(.handover(id, handover)).first)
        let received = try #require(key.record(try key.wire(put)))
        directory.apply(received)
        #expect(directory.handovers == [id: handover])
        #expect(directory.keepers(besides: other) == [me])
        #expect(directory.puts(.handover(id, handover)).isEmpty)
        #expect(directory.puts(.took(id)) == [Record(id: id, rev: 2, body: nil)])
        #expect(directory.puts(.forget(me)) == [Record(id: id, rev: 2, body: nil), Record(id: me, rev: 2, body: nil)])
        #expect(directory.puts(.forget(other)) == [Record(id: other, rev: 2, body: nil)])
    }

    @Test func macsKeepTheirIdentityThroughOlderRecordsAndEdits() throws {
        let identity = try Identity.make(mac: me, signing: .init(), handover: mine.publicKey.rawRepresentation)
        let mac = MacInfo(name: "mac2", identity: identity, keepsServer: true)
        #expect(try JSONDecoder().decode(MacInfo.self, from: JSONEncoder().encode(mac)) == mac)
        let old = try JSONDecoder().decode(MacInfo.self, from: Data(#"{"name":"mac2"}"#.utf8))
        #expect(old == MacInfo(name: "mac2") && old.identity == nil && old.keepsServer == nil)

        // Renamed in Settings, on any Mac: the name changes, the identity and the token flag stay.
        var directory = Directory()
        directory.reset([Record(id: me, rev: 3, body: .mac(mac))])
        let renamed = MacInfo(name: "Studio", identity: identity, keepsServer: true)
        #expect(directory.puts(.mac(me, MacInfo(name: "Studio"))) == [Record(id: me, rev: 4, body: .mac(renamed))])
        #expect(directory.puts(.mac(me, MacInfo(name: "mac2"))).isEmpty)
        #expect(directory.puts(.own(me, MacInfo(name: "mac2", identity: identity)))
                == [Record(id: me, rev: 4, body: .mac(MacInfo(name: "mac2", identity: identity)))])
    }

    @Test func aMacIsHeldToTheKeyItFirstShowed() throws {
        let signing = Curve25519.Signing.PrivateKey(), handover = mine.publicKey.rawRepresentation
        let real = try Identity.make(mac: me, signing: signing, handover: handover)
        #expect(real.verifies(mac: me) && !real.verifies(mac: other))
        #expect(real.matches(mac: me, signing: signing, handover: handover))
        var pins = Pins()
        #expect(pins.handoverKey(me, real) == nil)
        pins.see(me, real)
        #expect(pins.handoverKey(me, real) == handover)

        // Someone with the join code rewrites the record with keys of their own: refused, and the pin holds.
        let theirs = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let swapped = try Identity.make(mac: me, signing: .init(), handover: theirs)
        pins.see(me, swapped)
        #expect(pins.handoverKey(me, swapped) == nil)
        #expect(pins.handoverKey(me, real) == handover)
        let forged = Identity(signingKey: real.signingKey, handoverKey: theirs, signature: real.signature)
        #expect(!forged.verifies(mac: me) && pins.handoverKey(me, forged) == nil)
        let copied = try Identity.make(mac: other, signing: .init(), handover: theirs)
        pins.see(me, copied)
        #expect(pins.handoverKey(me, copied) == nil)

        // Forgotten, the Mac is pinned anew when it comes back.
        pins.forget(me)
        #expect(pins.handoverKey(me, real) == nil)
        pins.see(me, swapped)
        #expect(pins.handoverKey(me, swapped) == theirs)
        #expect(try JSONDecoder().decode(Pins.self, from: JSONEncoder().encode(pins)) == pins)
    }
}

@Suite struct DirectoryTests {
    let me = UUID(), mini = UUID(), compute = UUID()

    func directory() -> Directory {
        var directory = Directory()
        directory.reset([Record(id: me, rev: 1, body: .mac(MacInfo(name: "mac1"))),
                         Record(id: mini, rev: 4, body: .mac(MacInfo(name: "Mac mini"))),
                         Record(id: compute, rev: 2, body: .flock(FlockInfo(name: "Compute", members: [mini], tint: .blue)))])
        return directory
    }

    @Test func editsGoAtTheNextRevision() {
        let directory = directory()
        #expect(directory.puts(.mac(mini, MacInfo(name: "mac2"))) == [Record(id: mini, rev: 5, body: .mac(MacInfo(name: "mac2")))])
        #expect(directory.puts(.mac(mini, MacInfo(name: "Mac mini"))).isEmpty)
        #expect(directory.puts(.member(me, flock: compute, true))
                == [Record(id: compute, rev: 3, body: .flock(FlockInfo(name: "Compute", members: [me, mini], tint: .blue)))])
        #expect(directory.puts(.member(mini, flock: compute, true)).isEmpty)
        #expect(directory.puts(.renameFlock(compute, "  ")).isEmpty)
        #expect(directory.puts(.deleteFlock(compute)) == [Record(id: compute, rev: 3, body: nil)])
        let new = UUID()
        #expect(directory.puts(.newFlock(new, name: "Render"))
                == [Record(id: new, rev: 1, body: .flock(FlockInfo(name: "Render", tint: .red)))])
        #expect(directory.puts(.newFlock(compute, name: "Again")).isEmpty)
    }

    @Test func flocksHaveTheirColor() throws {
        var directory = directory()
        #expect(directory.tint(ofFlock: compute) == .blue)
        #expect(directory.puts(.colorFlock(compute, .blue)).isEmpty)
        directory.apply(directory.puts(.colorFlock(compute, .mint))[0])
        #expect(directory.tint(ofFlock: compute) == .mint)
        let unknown = #"{"name":"Render","members":[],"tint":"chartreuse"}"#
        #expect(try JSONDecoder().decode(FlockInfo.self, from: Data(unknown.utf8)).tint == nil)
    }

    @Test func forgettingAMacTakesItOutOfEveryFlock() {
        let puts = directory().puts(.forget(mini))
        #expect(puts == [Record(id: compute, rev: 3, body: .flock(FlockInfo(name: "Compute", tint: .blue))), Record(id: mini, rev: 5, body: nil)])
    }

    @Test func anEditIsMadeAgainOnTheRecordAsItIs() {
        var directory = directory()
        let edit = Edit.member(me, flock: compute, true)
        // Another Mac renamed the flock first: the worker refused the put and sent the record as it is.
        directory.apply(Record(id: compute, rev: 3, body: .flock(FlockInfo(name: "Render farm", members: [mini], tint: .blue))))
        #expect(directory.puts(edit)
                == [Record(id: compute, rev: 4, body: .flock(FlockInfo(name: "Render farm", members: [me, mini], tint: .blue)))])
        directory.apply(directory.puts(edit)[0])
        #expect(directory.puts(edit).isEmpty)
    }

    @Test func aDeletionTravelsAsNull() throws {
        let put = Message(put: WireRecord(id: UUID().hex, rev: 7, data: nil)).text
        #expect(put.contains("\"data\":null"))
        #expect(Message(text: put)?.put?.data == nil)
    }

    @Test func deletedRecordsStartOver() {
        var directory = directory()
        directory.apply(Record(id: compute, rev: 3, body: nil))
        #expect(directory.flocks.isEmpty)
        #expect(directory.puts(.newFlock(compute, name: "Compute")).first?.rev == 1)
    }

    @Test func panelSections() {
        var directory = directory()
        let loose = UUID()
        directory.apply(Record(id: loose, rev: 1, body: .mac(MacInfo(name: "MacBook"))))
        let sections = directory.sections(flocks: [compute], macs: [loose, mini, me])
        #expect(sections.map(\.flock) == [compute, nil])
        #expect(sections.map(\.macs) == [[mini], [loose, me]])
        #expect(directory.sections(flocks: [compute], macs: [mini]).map(\.macs) == [[mini]])
        #expect(Directory().sections(flocks: [], macs: [me]).map(\.macs) == [[me]])
    }

    @Test func newFlocksTakeTheNextColorAndDefaultLast() {
        #expect(Tint.next(after: []) == .red)
        #expect(Tint.next(after: [.red, .orange]) == .yellow)
        #expect(Tint.next(after: Array(Tint.allCases.dropLast())) == .primary)
        #expect(Tint.next(after: Tint.allCases) == .red)
        #expect(Tint.allCases.last == .primary && Tint.primary.title == "Default")
    }

    @Test func namesAndBadges() {
        let directory = directory()
        #expect(directory.ordered([mini, me], first: me) == [me, mini])
        #expect(directory.badge(mini) == Badge(tint: .primary, tag: nil))
        #expect(directory.tint(ofFlock: UUID()) == .primary)
        #expect(directory.name(UUID()) == "Mac")
        #expect(MacInfo(name: String(repeating: "x", count: 100)).name.count == Names.limit)
    }
}

@Suite struct MessageTests {
    @Test func idsAreHex() throws {
        let id = UUID()
        #expect(id.hex.count == 32 && id.hex == id.hex.lowercased())
        #expect(UUID(hex: id.hex) == id)
        #expect(UUID(hex: "xyz") == nil)
    }

    @Test func messagesRoundTrip() throws {
        let erase = Message(erase: true)
        #expect(Message(text: erase.text) == erase)
        #expect(erase.text == #"{"erase":true}"#)
        let incoming = try #require(Message(text: #"{"records":[],"version":1}"#))
        #expect(incoming.records == [] && incoming.version == 1 && incoming.online == nil)
        #expect(Message(text: "not json") == nil)
    }

    /// A server older than this Flock's needs an update; one newer is due this Flock's, which must update once the
    @Test func remindersWaitThenComeBackWeekly() {
        let now = Date(timeIntervalSince1970: 1_000_000_000), day: TimeInterval = 24 * 3600
        #expect(!Reminder.due(waitingSince: nil, seen: nil, now: now))
        #expect(!Reminder.due(waitingSince: now - 13 * day, seen: nil, now: now))
        #expect(Reminder.due(waitingSince: now - 14 * day, seen: nil, now: now))
        #expect(!Reminder.due(waitingSince: now - 30 * day, seen: now - 6 * day, now: now))
        #expect(Reminder.due(waitingSince: now - 30 * day, seen: now - 7 * day, now: now))
        #expect(Reminder.due(waitingSince: now - 30 * day, seen: now + day, now: now))
    }

    /// server no longer speaks its protocol.
    @Test func serverStatus() {
        let (latest, minimum) = (ServerProtocol.latest, ServerProtocol.minimum)
        #expect(minimum <= latest)
        #expect(ServerProtocol.status(version: nil, oldest: nil) == .updateRequired)
        #expect(ServerProtocol.status(version: minimum - 1, oldest: minimum - 2) == .updateRequired)
        #expect(ServerProtocol.status(version: latest, oldest: latest - 1) == .current)
        #expect(ServerProtocol.status(version: latest + 1, oldest: latest) == .newer)
        #expect(ServerProtocol.status(version: latest + 2, oldest: latest + 1) == .flockTooOld)
        #expect(ServerProtocol.status(version: latest, oldest: nil) == .current)
        if minimum < latest {
            #expect(ServerProtocol.status(version: minimum, oldest: minimum) == .updateAvailable)
        }
        #expect(ServerProtocol.outdated(.updateAvailable) && ServerProtocol.outdated(.updateRequired))
        #expect(!ServerProtocol.outdated(.newer) && !ServerProtocol.outdated(.current) && !ServerProtocol.outdated(.flockTooOld))
    }
}

@Suite struct ReadingTests {
    @Test func keepsOnlyWhatIsShared() {
        let reading = Reading(cpu: 0.1, gpu: 0.2, memory: .init(used: 1, total: 2), power: 3)
        #expect(reading.keeping([.cpu, .power]) == Reading(cpu: 0.1, power: 3))
        #expect(reading.keeping([]).metrics.isEmpty)
        #expect(reading.metrics == Set(Metric.allCases))
    }

    /// CPU and GPU are averaged, memory and power summed, over the readings that have them.
    @Test func totals() {
        let total = Reading.total([Reading(cpu: 0.2, gpu: 0.5, memory: .init(used: 8, total: 16), power: 10),
                                   Reading(cpu: 0.6, memory: .init(used: 24, total: 48), power: 4.5)])
        #expect(total == Reading(cpu: 0.4, gpu: 0.5, memory: .init(used: 32, total: 64), power: 14.5))
        #expect(total.short(.memory) == "50%")
        #expect(Reading.total([]) == Reading())
        #expect(Reading.total([Reading(power: 3)]).metrics == [.power])
    }

    @Test func formats() {
        #expect(Format.percent(0.123) == "12%")
        #expect(Format.percent(1.4) == "100%")
        #expect(Format.watts(4.56) == "4.6W")
        #expect(Format.watts(9.96) == "10W")
        #expect(Format.watts(38.4) == "38W")
        #expect(Format.age(3) == "now")
        #expect(Format.age(42) == "42 s ago")
        #expect(Format.age(600) == "10 min ago")
        let memory = Reading(memory: .init(used: 18 << 30, total: 24 << 30))
        #expect(memory.detail(.memory) == "18.0 of 24 GB")
        #expect(memory.short(.memory) == "75%")
    }

    @Test func cpuShareSurvivesWrappedCounters() {
        let earlier = Sampler.CPUTicks(busy: .max - 9, idle: 100)
        let later = Sampler.CPUTicks(busy: 10, idle: 120)
        #expect(later.busyShare(since: earlier) == 0.5)
        #expect(later.busyShare(since: later) == nil)
    }

    @Test func samplerReadsThisMac() {
        let sampler = Sampler()
        #expect(sampler.available.isSuperset(of: [.cpu, .memory]))
        let reading = sampler.read([.memory])
        #expect(reading.metrics == [.memory])
        #expect((reading.memory?.used ?? 0) > 0)
    }
}

@Suite struct UpdateTests {
    @Test func storedModes() {
        #expect(UpdateMode.stored(nil) == .automatic)
        #expect(UpdateMode.stored("manual") == .manual)
        #expect(UpdateMode.stored("bogus") == .automatic)
    }

    @Test func states() {
        #expect(UpdateState.current(mode: .automatic, ready: false, newer: true) == .none)
        #expect(UpdateState.current(mode: .manual, ready: false, newer: true) == .download)
        #expect(UpdateState.current(mode: .downloadOnly, ready: true, newer: false) == .restart)
    }

    @Test func installsOncePerCommit() {
        #expect(UpdatePolicy.installsByItself(mode: .automatic, ready: true, alreadyTried: false))
        #expect(!UpdatePolicy.installsByItself(mode: .automatic, ready: true, alreadyTried: true))
        #expect(!UpdatePolicy.installsByItself(mode: .downloadOnly, ready: true, alreadyTried: false))
    }

    /// New commits not signed by a key pinned at install are said so, never "up to date", until a check finds otherwise.
    @Test func unsignedIsNeverUpToDate() {
        #expect([0, 10, 3, 11, 12, 1].map { UpdateCheck(status: Int32($0)) }
                == [.done, .available, .offline, .diverged, .unsigned, .failed])
        #expect(UpdateActivity(.unsigned) == .unsigned)
        #expect(UpdateActivity.unsigned.status(.none) == UpdateActivity.unsignedStatus)
        #expect(UpdateActivity.upToDate.status(.none, unsigned: true) == UpdateActivity.unsignedStatus)
        #expect(UpdateActivity.checking.status(.none, unsigned: true) == "Checking for Updates…")
        #expect(UpdateActivity.unsignedStatus.hasPrefix("Update not installed: not signed by a trusted key"))
    }
}

@Suite struct BadgeTests {
    @Test(arguments: [("mac2", "mac2"), ("Studio", "Stud"), ("Mac Studio", "MS"), ("Jane’s MacBook Pro", "JMP"),
                      ("MacBook Pro 16", "MP16"), ("Mac-mini-2", "Mm2"), ("", nil), ("  ", nil), ("…", nil)])
    func tagsComeFromNames(_ name: String, _ tag: String?) {
        #expect(Badge.tag(from: name) == tag)
    }

    @Test func tagsAreCleaned() {
        #expect(Badge.clean("  mac1  ") == "mac1")
        #expect(Badge.clean("abcdef") == "abcd")
        #expect(Badge.clean("a\u{7}b\nc") == "abc")
        #expect(Badge.clean("ab  cd") == "ab")
        #expect(Badge.clean(" \n ") == nil)
    }

    @Test func aMacWithoutColorOrShortName() {
        #expect(Badge(tint: nil, tag: nil) == Badge(tint: .primary, tag: nil))
        #expect(Badge(tint: .mint, tag: " st ").tag == "st")
        #expect(Badge(tint: nil, tag: "  ").tag == nil)
    }

    @Test func macsOfANewerFlockAreRead() throws {
        let json = #"{"name":"  mac2 ","tint":"chartreuse","tag":"ma\u0007c2345"}"#
        let mac = try JSONDecoder().decode(MacInfo.self, from: Data(json.utf8))
        #expect(mac == MacInfo(name: "mac2", tag: "mac2"))
    }
}

@Suite struct MenuBarContentTests {
    let me = UUID(), other = UUID(), third = UUID(), compute = UUID(), render = UUID()

    func entry(_ count: Int, mine: Bool = true, name: String = "mac1") -> MenuBarContent.Entry {
        .init(name: name, tag: name, tint: .blue, mine: mine,
              values: Metric.allCases.prefix(count).map { .init(metric: $0, text: "1%") }, faded: false)
    }

    @Test func readingsStackInPairs() {
        for (count, shape) in [(0, []), (1, [1]), (2, [2]), (3, [2, 1]), (4, [2, 2])] {
            #expect(entry(count).columns.map(\.count) == shape)
        }
    }

    @Test func emptyGroupsAreLeftOut() {
        #expect(MenuBarContent(groups: [.init(rim: .blue, entries: [])]).isEmpty)
    }

    @Test func thisMacAloneNeedsNoTags() {
        #expect(!MenuBarContent(groups: [.init(rim: nil, entries: [entry(2)])]).showsTags)
        #expect(MenuBarContent(groups: [.init(rim: nil, entries: [entry(1, mine: false)])]).showsTags)
        #expect(MenuBarContent(groups: [.init(rim: .red, entries: [entry(1)])]).showsTags)
        #expect(MenuBarContent(groups: [.init(rim: nil, entries: [entry(1), entry(1, mine: false)])]).showsTags)
    }

    @Test func summaryNamesEachEntryOnce() {
        #expect(MenuBarContent(groups: [.init(rim: nil, entries: [entry(2)])]).summary == "CPU 1%, GPU 1%")
        let two = MenuBarContent(groups: [.init(rim: nil, entries: [entry(2), entry(1, mine: false, name: "mac2")])])
        #expect(two.summary == "mac1: CPU 1%, GPU 1%; mac2: CPU 1%")
    }

    /// Each Mac once, in its first flock; a flock showing totals takes its Macs out of every other place.
    @Test func macsAreArrangedFlockByFlock() {
        let macs = [me, other, third]
        let plain = MenuBarContent.arrange(flocks: [.init(id: compute, members: [other, me], totals: false),
                                                    .init(id: render, members: [me, third], totals: false)], macs: macs)
        #expect(plain.map(\.flock) == [compute, render])
        #expect(plain.map(\.macs) == [[me, other], [third]])
        let totals = MenuBarContent.arrange(flocks: [.init(id: compute, members: [other, me], totals: false),
                                                     .init(id: render, members: [me], totals: true)], macs: macs)
        #expect(totals.map(\.flock) == [compute, render, nil])
        #expect(totals.map(\.totals) == [false, true, false])
        #expect(totals.map(\.macs) == [[other], [me], [third]])
        #expect(MenuBarContent.arrange(flocks: [], macs: macs).map(\.macs) == [macs])
    }

    @Test func rostersThatKeptLessAreRead() throws {
        let roster = try JSONDecoder().decode(Roster.self, from: Data(#"{"devices":[],"chosen":[]}"#.utf8))
        #expect(roster == Roster())
    }
}

@Suite struct CloudflareTests {
    /// The repository's worker folder, beside the tests.
    static let worker = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../worker").standardized

    @Test func tokenPageAsksForWorkersScriptsEdit() throws {
        let items = try #require(URLComponents(url: Cloudflare.tokenPage, resolvingAgainstBaseURL: false)?.queryItems)
        let keys = try #require(items.first { $0.name == "permissionGroupKeys" }?.value)
        let groups = try #require(JSONSerialization.jsonObject(with: Data(keys.utf8)) as? [[String: String]])
        #expect(groups == [["key": "workers_scripts", "type": "edit"]])
        #expect(items.contains { $0.name == "name" && $0.value == "Flock server" })
    }

    @Test func metadataDescribesTheWorker() throws {
        let first = try #require(JSONSerialization.jsonObject(with: Cloudflare.metadata(main: "index.js", room: "ab12", migrate: true)) as? [String: Any])
        #expect(first["main_module"] as? String == "index.js")
        #expect(first["compatibility_date"] as? String == Cloudflare.compatibilityDate)
        #expect(first["bindings"] as? [[String: String]] == [["type": "durable_object_namespace", "name": "ROOMS", "class_name": "Room"],
                                                            ["type": "plain_text", "name": "ROOM", "text": "ab12"]])
        let migrations = try #require(first["migrations"] as? [String: Any])
        #expect(migrations["new_tag"] as? String == "v1")
        #expect(migrations["new_sqlite_classes"] as? [String] == ["Room"])
        let update = try #require(JSONSerialization.jsonObject(with: Cloudflare.metadata(main: "index.js", room: "ab12", migrate: false)) as? [String: Any])
        #expect(update["migrations"] == nil)
    }

    @Test func uploadIsOneMultipartRequest() throws {
        let modules = [Cloudflare.Module(name: "index.js", source: Data("export default {}".utf8)),
                       Cloudflare.Module(name: "rules.js", source: Data("export const A = 1;".utf8))]
        let request = Cloudflare.upload(modules, room: "ab12", migrate: false, account: "abc", token: "t", boundary: "B")
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://api.cloudflare.com/client/v4/accounts/abc/workers/scripts/flock")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=B")
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        let parts = body.components(separatedBy: "--B")
        #expect(parts.count == 5)                        // before the first, three parts, the end
        #expect(parts[1].contains("name=\"metadata\"\r\nContent-Type: application/json"))
        #expect(parts[2].contains("name=\"index.js\"; filename=\"index.js\"\r\nContent-Type: application/javascript+module\r\n\r\nexport default {}\r\n"))
        #expect(parts[3].contains("name=\"rules.js\""))
        #expect(parts[4] == "--\r\n")
    }

    @Test func otherRequests() throws {
        #expect(Cloudflare.verify(token: "t").url?.path == "/client/v4/user/tokens/verify")
        let enable = Cloudflare.enable(account: "abc", token: "t")
        #expect(enable.httpMethod == "POST")
        #expect(enable.url?.path == "/client/v4/accounts/abc/workers/scripts/flock/subdomain")
        let sent = try #require(enable.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Bool])
        #expect(body == ["enabled": true, "previews_enabled": false])
        let create = Cloudflare.createSubdomain("me", account: "abc", token: "t")
        #expect(create.httpMethod == "PUT")
        #expect(String(decoding: try #require(create.httpBody), as: UTF8.self) == #"{"subdomain":"me"}"#)
        #expect(Cloudflare.address(subdomain: "me") == URL(string: "https://flock.me.workers.dev"))
        #expect(Cloudflare.newSubdomain().hasPrefix("flock-"))
    }

    @Test func answers() throws {
        let ok = Data(#"{"success":true,"errors":[],"messages":[],"result":{"subdomain":"me"}}"#.utf8)
        #expect(try Cloudflare.result(ok, status: 200, as: Cloudflare.Subdomain.self) == .init(subdomain: "me"))
        let empty = Data(#"{"success":true,"errors":[],"result":null}"#.utf8)
        #expect(try Cloudflare.result(empty, status: 200, as: Cloudflare.Empty.self) == .init())
        let missing = Data(#"{"success":false,"errors":[{"code":10007,"message":"workers.dev subdomain not found"}],"result":null}"#.utf8)
        do {
            _ = try Cloudflare.result(missing, status: 404, as: Cloudflare.Subdomain.self)
            Issue.record("A refusal was taken for an answer")
        } catch let refusal as Cloudflare.Refusal {
            #expect(refusal == .init(status: 404, codes: [10007], message: "workers.dev subdomain not found"))
            #expect(Cloudflare.isNoSubdomain(refusal))
        }
        #expect(throws: Cloudflare.Refusal.self) { try Cloudflare.result(Data("<html>".utf8), status: 502, as: Cloudflare.Empty.self) }
    }

    @Test func migrationOnlyTheFirstTime() {
        #expect(Cloudflare.needsMigration([]))
        #expect(Cloudflare.needsMigration([.init(id: "other", migrationTag: "v1")]))
        #expect(!Cloudflare.needsMigration([.init(id: "flock", migrationTag: "v1")]))
    }

    /// What Flock uploads matches the worker as wrangler runs it, and the version it expects is the one it ships.
    @Test func matchesTheWorkerFolder() throws {
        let wrangler = try String(contentsOf: Self.worker.appending(path: "wrangler.jsonc"), encoding: .utf8)
        #expect(wrangler.contains("\"compatibility_date\": \"\(Cloudflare.compatibilityDate)\""))
        #expect(wrangler.contains("\"main\": \"src/index.js\""))
        #expect(wrangler.contains(#"{ "name": "ROOMS", "class_name": "Room" }"#))
        #expect(wrangler.contains(#""vars": { "ROOM": "" }"#))
        #expect(wrangler.contains(#""tag": "v1", "new_sqlite_classes": ["Room"]"#))
        let rules = try String(contentsOf: Self.worker.appending(path: "src/rules.js"), encoding: .utf8)
        #expect(rules.contains("export const PROTOCOL = \(ServerProtocol.latest);"))
        #expect(rules.contains("export const OLDEST = Math.max(1, PROTOCOL - 1);"))
    }
}
