import AppKit
import SystemConfiguration

/// Everything Flock knows and does: this Mac's readings, the other Macs' reports, the Macs and flocks, what is
/// shared and what is shown.
///
/// While another of your Macs is connected, this Mac sends it everything it shares every 5 s, so whatever any Mac
/// shows, in its menu bar or in its panel when opened, is there at once. It samples every 5 s only while a reading
/// is wanted: by another Mac, the menu bar or the open panel. Otherwise no timer runs at all. Each sample reads only
/// the metrics wanted.
@MainActor
final class Model {
    let me = Preferences.device
    let link: Link
    private let sampler: Sampler
    /// What this Mac can measure.
    let available: Set<Metric>

    private(set) var key: JoinKey?
    private(set) var roster: Roster
    private(set) var directory: Directory
    private var pins = Preferences.pins ?? Pins()
    /// This Mac's latest reading.
    private(set) var own = Reading()
    /// What to say about the last change the worker refused (`ConnectionStatus.refusal`), until the next goes through.
    private(set) var refusal: String?
    /// Whether the worker connected to is as new as this Flock wants (`ServerProtocol`).
    private(set) var server = ServerProtocol.Status.current
    /// A status item for each flock and each Mac of no flock (`StatusBar`).
    var separateItems = Preferences.separateItems {
        didSet { Preferences.separateItems = separateItems; changed() }
    }
    var sharing: Bool { didSet { Preferences.sharing = sharing; shareChanged() } }
    var shared: Set<Metric> { didSet { Preferences.shared = shared; shareChanged() } }
    /// The panel is open: everything of this Mac is wanted.
    var panelOpen = false { didSet { if panelOpen != oldValue { schedule(); changed() } } }

    var onChange: [() -> Void] = []
    private var timer: Timer?
    private var saver: Timer?
    private var lastSent = Reading()
    /// Changes sent to the worker and not yet heard back, with how often the worker refused them for a conflict.
    private var pending: [Edit: Int] = [:]

    init() {
        let sampler = Sampler()
        self.sampler = sampler
        available = sampler.available
        link = Link(mac: Preferences.device)
        key = Secrets.join
        sharing = Preferences.sharing
        shared = Preferences.shared
        directory = Preferences.directory ?? Directory()
        if let stored = Preferences.roster {
            roster = stored
        } else {
            var first = Roster()                              // a first launch: this Mac, all of it
            for metric in Metric.allCases { first.choose(metric, for: Preferences.device, true) }
            roster = first
        }
        arrange()
        link.onFrame = { [weak self] frame in self?.received(frame) }
        link.onMessage = { [weak self] message in self?.received(message) }
        link.onState = { [weak self] in self?.linkChanged() }
    }

    func start() {
        link.connect(key)
        schedule()
    }

    // MARK: Macs and flocks

    /// The computer name in System Settings: this Mac's name until it is given another.
    private var computerName: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    /// Every Mac, in this Mac's order: those with a record, those connected, and this one.
    var macs: [UUID] { roster.macOrder }

    /// The flocks, in this Mac's order.
    var flocks: [UUID] { roster.flockOrder }

    func name(_ id: UUID) -> String {
        id == me && directory.macs[me] == nil ? computerName : directory.name(id)
    }

    func badge(_ id: UUID) -> Badge {
        id == me && directory.macs[me] == nil ? Badge(tint: nil, tag: Badge.tag(from: computerName)) : directory.badge(id)
    }

    /// The panel's sections: its flocks, each with its Macs, then the Macs of no flock.
    var sections: [(flock: UUID?, macs: [UUID])] { directory.sections(flocks: flocks, macs: macs) }

    /// The flocks as the menu bar shows them.
    var menuBarFlocks: [MenuBarContent.Flock] {
        flocks.compactMap { id in
            directory.flocks[id].map { .init(id: id, members: $0.members, totals: roster.totals.contains(id)) }
        }
    }

    /// A Mac in a flock whose totals the menu bar shows in its place.
    func inTotals(_ id: UUID) -> Bool { menuBarFlocks.contains { $0.totals && $0.members.contains(id) } }

    /// A Mac's reading, and whether it is live: this Mac's always is. A reading no longer live is not shown, so its
    /// values read "-" rather than numbers that are no longer true.
    func reading(_ id: UUID, at now: Date) -> (reading: Reading, live: Bool) {
        if id == me { return (own, true) }
        guard let device = roster.devices[id], device.isLive(at: now) else { return (Reading(), false) }
        return (device.reading, true)
    }

    /// A flock's totals, of its Macs whose reading is live, and whether any is.
    func totals(_ flock: UUID, at now: Date) -> (reading: Reading, live: Bool) {
        let members = directory.flocks[flock]?.members ?? []
        let live = macs.filter(members.contains).map { reading($0, at: now) }.filter(\.live).map(\.reading)
        return (Reading.total(live), !live.isEmpty)
    }

    /// Changes a Mac or a flock on every Mac. Only while connected: Settings offers it only then.
    func edit(_ edit: Edit) {
        guard link.isConnected, let key else { return }
        let puts = directory.puts(edit)
        guard !puts.isEmpty else { return }
        pending[edit] = 0
        for put in puts { if let wire = try? key.wire(put) { link.send(Message(put: wire)) } }
    }

    /// Forgets a Mac here and on every Mac, with what this Mac showed of it.
    func forget(_ id: UUID) {
        edit(.forget(id))
        pins.forget(id)
        Preferences.pins = pins
        roster.forget(id)
        saveRoster()
    }

    /// Keeps the order of the Macs and flocks in step with those there are: new ones at the bottom.
    private func arrange() {
        let all = Set(directory.macs.keys).union(link.online).union([me])
        if roster.arrange(macs: directory.ordered(all, first: me), flocks: directory.flockOrder) {
            Preferences.roster = roster
        }
    }

    // MARK: Sampling

    /// What this Mac shares now: nothing when sharing is off.
    var sharedNow: Set<Metric> { sharing ? shared.intersection(available) : [] }

    /// What is sent: everything this Mac shares, while another Mac is connected.
    private var sent: Set<Metric> { link.online.contains { $0 != me } ? sharedNow : [] }

    /// The metrics of this Mac something wants now.
    private var wanted: Set<Metric> {
        if panelOpen || inTotals(me) { return available }
        return Set(roster.shown(me, available: available)).union(sent)
    }

    /// Starts or stops the 5 s timer as readings are wanted or not, reading at once when it starts.
    private func schedule() {
        let needed = !wanted.isEmpty
        guard needed != (timer != nil) else { return }
        guard needed else {
            timer?.invalidate()
            timer = nil
            return
        }
        let timer = Timer(timeInterval: Schedule.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        sample()
    }

    private func sample() {
        own = sampler.read(wanted)
        if !sent.isEmpty { report(own.keeping(sent)) }
        changed()
    }

    private func report(_ reading: Reading) {
        guard let key, let frame = try? key.seal(Report(device: me, time: Date(), reading: reading)) else { return }
        link.send(frame)
        lastSent = reading
    }

    /// Sharing was turned on or off, what is shared changed, or another Mac came or went: the others hear at once,
    /// an empty reading when this Mac stopped sharing.
    private func shareChanged() {
        schedule()
        if !sent.isEmpty, own.keeping(sent) != lastSent {
            sample()
            return
        }
        if sent.isEmpty, sharedNow.isEmpty, link.isConnected, lastSent != Reading() { report(Reading()) }
        changed()
    }

    // MARK: The worker

    /// The connection opened or closed, or a Mac connected or left.
    private func linkChanged() {
        if !link.isConnected { pending = [:] }
        arrange()
        shareChanged()
    }

    private func received(_ frame: Data) {
        guard let report = key?.open(frame), report.device != me else { return }
        if roster.receive(report, at: Date()) {
            saveSoon()
            changed()
        }
    }

    private func received(_ message: Message) {
        guard let key else { return }
        if let records = message.records {
            server = ServerProtocol.status(version: message.version, oldest: message.oldest)
            serverKnown = true
            if serverFailureRetryable { serverUpdateFailure = nil }   // a new connection tries again
            serverChanged()
            directory.reset(records.compactMap(key.record))
            directoryChanged()
        }
        if let record = message.record.flatMap(key.record) {
            directory.apply(record)
            refusal = nil
            pending = pending.filter { !directory.puts($0.key).isEmpty }
            directoryChanged()
        }
        if let record = message.conflict.flatMap(key.record) {
            directory.apply(record)
            retry(record.id)
            directoryChanged()
        }
        if let refused = message.refused {
            refusal = ConnectionStatus.refusal(refused)
            pending = [:]
            changed()
        }
    }

    /// Another Mac changed `id` first: each change of it still pending is made again on the record as it is now.
    /// This Mac's own record is written anew from it (`announce`).
    private func retry(_ id: UUID) {
        for (edit, _) in pending { if case .own = edit { pending[edit] = nil } }
        for (edit, tries) in pending {
            let puts = directory.puts(edit)
            guard tries < 3, let put = puts.first(where: { $0.id == id }), let key, let wire = try? key.wire(put) else {
                if puts.isEmpty || tries >= 3 { pending[edit] = nil }
                continue
            }
            pending[edit] = tries + 1
            link.send(Message(put: wire))
        }
    }

    private func directoryChanged() {
        Preferences.directory = directory
        let pinned = pins
        for (id, mac) in directory.macs where id != me { pins.see(id, mac.identity) }
        if pins != pinned { Preferences.pins = pins }
        takeHandovers()
        announce()
        arrange()
        schedule()
        changed()
    }

    /// Writes this Mac's record as it should be: its name, the computer's until it is given another; its signed
    /// identity, made anew only when the one there isn't this Mac's; and whether it keeps a token. Nothing is sent
    /// when it already is, a change of it is on its way, or this Mac is disconnecting.
    private func announce() {
        guard link.isConnected, !leaving, let signing = try? Secrets.signingKey(),
              let handover = try? Secrets.handoverKey().publicKey.rawRepresentation,
              !pending.keys.contains(where: { if case .own = $0 { true } else { false } }) else { return }
        var mine = directory.macs[me] ?? MacInfo(name: computerName, tag: Badge.tag(from: computerName))
        if mine.identity?.matches(mac: me, signing: signing, handover: handover) != true {
            guard let identity = try? Identity.make(mac: me, signing: signing, handover: handover) else { return }
            mine.identity = identity
        }
        mine.keepsServer = holdsToken ? true : nil
        edit(.own(me, mine))
    }

    /// Takes a token handed to this Mac (`Handover`) by one of your Macs it has pinned: this Mac keeps your server
    /// up to date from then on. The record goes once taken, or when it can't be trusted or opened, as after this
    /// Mac's handover key was lost.
    private func takeHandovers() {
        for (id, handover) in directory.handovers where handover.to == me && pending[.took(id)] == nil {
            if pins.signed(handover),
               let token = (try? Secrets.handoverKey()).flatMap({ handover.open(me: me, privateKey: $0) }) {
                guard (try? Secrets.write(token: token)) != nil else { continue }
                holdsToken = true
                serverUpdateFailure = nil
                serverChanged()
            }
            edit(.took(id))
        }
    }

    /// Joins the Macs of `key`, or leaves them for nil. Macs and flocks are those of the worker joined. The last of
    /// your Macs to leave has the worker delete what it keeps. `first` says why this Mac hasn't reached its server
    /// yet, for what it says meanwhile (`ConnectionStatus`).
    /// Disconnecting forgets the API token too: it is for the server this Mac leaves, and a token kept out of sight
    /// would be one nobody remembers to revoke. To hand it to a Mac that stays, see `disconnect(handingTo:)`.
    func join(_ key: JoinKey?, first: ConnectionStatus.First = .joined) throws {
        try Secrets.write(join: key)
        if key == nil, holdsToken {
            try Secrets.write(token: nil)
            holdsToken = false
        }
        let last = key == nil && Set(directory.macs.keys).union(link.online).isSubset(of: [me])
        if key != self.key {
            link.first = key == nil ? nil : first
            serverKnown = false
            pins = Pins()
            Preferences.pins = nil
            server = .current
            serverUpdateFailure = nil
            Preferences.serverOutdatedSince = nil
            directory = Directory()
            Preferences.directory = nil
        }
        self.key = key
        lastSent = Reading()
        if last { link.leave(erasing: true) } else { link.connect(key) }
        arrange()
        changed()
    }

    /// Leaves your Macs, as `join(nil)`. A Mac keeping a token first hands it to `heir`, one of `heirs`, so your
    /// server's updates go on: sealed to it alone (`Handover`), and only once the server has taken it; then its
    /// record says it no longer keeps the server, so your other Macs don't wait for it.
    func disconnect(handingTo heir: UUID?) async throws {
        leaving = true
        defer { leaving = false }
        if holdsToken, link.isConnected {
            if let heir {
                guard let token = Secrets.token, let publicKey = handoverKey(heir), let signing = try? Secrets.signingKey()
                else { throw HandoverFailure(mac: name(heir)) }
                let handing = Edit.handover(UUID(), try Handover.seal(token, to: heir, publicKey: publicKey, from: me, signing: signing))
                edit(handing)
                // Taken by the server once it is no longer pending: refused, or the connection lost, it is not.
                let taken = await until { self.pending[handing] == nil }
                guard taken, refusal == nil, link.isConnected else { throw HandoverFailure(mac: name(heir)) }
            }
            if var mine = directory.macs[me], mine.keepsServer != nil {
                mine.keepsServer = nil
                edit(.own(me, mine))
                _ = await until { self.directory.macs[self.me]?.keepsServer == nil }  // else the others wait a day for it
            }
        }
        try join(nil)
    }

    /// Waits up to 5 s for `done`, as the server answers.
    private func until(_ done: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        return done()
    }

    struct HandoverFailure: LocalizedError {
        let mac: String
        var errorDescription: String? {
            "Your server didn’t take the token for \(mac). Check this Mac’s connection and try again, or disconnect without handing it over."
        }
    }

    // MARK: Your server

    /// This Mac keeps an API token for your server's Cloudflare account: it keeps the server up to date.
    private(set) var holdsToken = Secrets.token != nil
    /// The server no longer speaks this Flock's protocol: Flock must update to go on.
    var onFlockTooOld: (() -> Void)?
    /// Why the last server update this Mac tried failed; nil when it didn't.
    private(set) var serverUpdateFailure: String?
    /// The failure was Cloudflare out of reach: the next connection tries again by itself.
    private var serverFailureRetryable = false
    private var updatingServer = false
    /// The server has said what it speaks since this Mac connected.
    private(set) var serverKnown = false
    private var leaving = false

    /// The key a token is handed to `mac` with: only one signed by the key pinned for it (`Pins`).
    private func handoverKey(_ mac: UUID) -> Data? { pins.handoverKey(mac, directory.macs[mac]?.identity) }

    /// The Macs this Mac can hand its token to: those of your Macs with a pinned identity, those connected first.
    var heirs: [UUID] {
        let online = Set(link.online)
        let able = macs.filter { $0 != me && handoverKey($0) != nil }
        return able.filter(online.contains) + able.filter { !online.contains($0) }
    }

    /// The other Macs that keep your server up to date, in this Mac's order.
    var keepers: [UUID] {
        let keepers = directory.keepers(besides: me)
        return macs.filter(keepers.contains)
    }

    /// Whether Settings offers Install Server Update. A Mac with a token installs it by itself unless updates are
    /// Manual, so it offers it then, or when that failed. A Mac without offers it when no Mac keeps the server up to
    /// date, the server can't work with this Flock, or it has waited a day for a Mac that does.
    var offersServerUpdate: Bool {
        guard ServerProtocol.outdated(server) else { return false }
        if holdsToken { return serverUpdateFailure != nil || Updater.mode == .manual }
        return keepers.isEmpty || server == .updateRequired
            || Date().timeIntervalSince(Preferences.serverOutdatedSince ?? Date()) > 24 * 60 * 60
    }

    /// The server said what it speaks. One that left this Flock behind has Flock update as its update mode says.
    /// One older, on a Mac with a token, gets the server that comes with this Flock, by itself, unless updates
    /// are Manual. Several Macs with tokens are safe: each uploads only when the server it connected to is older than
    /// its own, so should an older one upload over a newer one in the same moment, the newer Mac sees an older
    /// server at its next connection and uploads again: the newest wins. Two uploading the same at once upload the
    /// same files.
    func serverChanged() {
        if server == .flockTooOld { onFlockTooOld?() }
        let outdated = ServerProtocol.outdated(server)
        if outdated != (Preferences.serverOutdatedSince != nil) { Preferences.serverOutdatedSince = outdated ? Date() : nil }
        guard outdated, holdsToken, Updater.mode != .manual, !updatingServer, serverUpdateFailure == nil else { return }
        updatingServer = true
        Task {
            do { try await installServerUpdate(token: nil) } catch {
                serverUpdateFailure = error.localizedDescription
                if case ServerInstaller.Failure.network = error { serverFailureRetryable = true } else { serverFailureRetryable = false }
            }
            updatingServer = false
            changed()
        }
    }

    /// Sets up your server on the Cloudflare account of `token` (`ServerInstaller`) for a new set of Macs, keeps
    /// the token, and connects to the server as your first Mac. An account that has a server already throws
    /// `taken`, unless `startOver`: then the server serves the new set alone and deletes all it kept.
    func setUpServer(token: String, startOver: Bool) async throws {
        let installer = ServerInstaller(token: token)
        let target = try await installer.find()
        if target.exists, !startOver { throw ServerInstaller.Failure.taken }
        guard let key = JoinKey.new(worker: target.address) else { throw ServerInstaller.Failure.otherServer }
        try await installer.upload(to: target, room: key.room)
        try Secrets.write(token: token)
        holdsToken = true
        try join(key, first: .setUp)
    }

    /// Uploads the server that ships with this Flock to the server this Mac is connected to, for the same Macs,
    /// keeping all it keeps. Its Macs connect again on their own, and hear its new version. Any Mac connected can:
    /// with `token`, this Mac keeps it from then on; without, it uses the one it keeps. A kept token Cloudflare no
    /// longer accepts, revoked or expired, is forgotten, so the next try asks for a new one.
    func installServerUpdate(token: String?) async throws {
        guard let token = token ?? Secrets.token, let key else { return }
        let installer = ServerInstaller(token: token)
        do {
            let target = try await installer.find()
            guard target.address == key.worker else { throw ServerInstaller.Failure.otherServer }
            try await installer.upload(to: target, room: key.room)
        } catch ServerInstaller.Failure.token where holdsToken {
            try forgetToken()
            throw ServerInstaller.Failure.token
        }
        if !holdsToken {
            try Secrets.write(token: token)
            holdsToken = true
            announce()
        }
        serverUpdateFailure = nil
        changed()
    }

    /// Forgets the API token: this Mac no longer installs server updates.
    func forgetToken() throws {
        try Secrets.write(token: nil)
        holdsToken = false
        announce()
        changed()
    }

    // MARK: What this Mac shows

    func choose(_ metric: Metric, for id: UUID, _ on: Bool) {
        roster.choose(metric, for: id, on)
        saveRoster()
    }

    func showTotals(of flock: UUID, _ on: Bool) {
        roster.showTotals(of: flock, on)
        saveRoster()
    }

    func reorder(macs: [UUID]) {
        roster.reorder(macs: macs)
        saveRoster()
    }

    func reorder(flocks: [UUID]) {
        roster.reorder(flocks: flocks)
        saveRoster()
    }

    private func saveRoster() {
        Preferences.roster = roster
        schedule()
        changed()
    }

    /// What `id` (this Mac or another) has to show: for this Mac what it measures, for another what it shares.
    func available(_ id: UUID) -> Set<Metric> {
        id == me ? available : roster.devices[id]?.shares ?? []
    }

    /// Readings are kept across launches, at most every 5 minutes and at quit, so a Mac's latest reading is there
    /// even when it is off.
    private func saveSoon() {
        guard saver == nil else { return }
        let saver = Timer(timeInterval: 300, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
        saver.tolerance = 60
        RunLoop.main.add(saver, forMode: .common)
        self.saver = saver
    }

    func save() {
        saver?.invalidate()
        saver = nil
        Preferences.roster = roster
    }

    private func changed() {
        onChange.forEach { $0() }
    }
}
