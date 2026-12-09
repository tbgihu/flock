import AppKit
import Network

/// This Mac's connection to your worker: one WebSocket (worker/src/index.js), kept open while Flock runs.
///
/// Binary frames in are other Macs' sealed reports, handed to `onFrame`; text frames are `Message`s, handed to
/// `onMessage`, and the first marks the connection open. A connection that fails is tried again after a delay that
/// doubles from 1 s to a minute, with jitter so your Macs don't all come back at once; at once when the network
/// returns or the Mac wakes. A worker that refuses the join code's token (403: a code made for another worker) or
/// has too many Macs connected (429) is tried every 10 minutes. The socket is closed before the Mac sleeps. A ping
/// every 30 s finds a connection that died quietly; the worker answers pings without waking up, so they cost
/// nothing.
@MainActor
final class Link {
    enum State: Equatable {
        /// Not joined.
        case off
        case connecting
        /// Open, with the Macs connected, this one included.
        case connected(online: Set<UUID>)
        /// Waiting to try again, in trouble `since`: the worker could not be reached, or (`found` false) something
        /// at its address answered that isn't your server, as a server just set up does for a minute or two while
        /// its address spreads.
        case waiting(until: Date, since: Date, found: Bool)
        /// The worker turned this Mac away.
        case refused(Refusal)
    }

    enum Refusal: Equatable {
        /// The worker doesn't take the join code's token: it was made for another worker, or is damaged.
        case forbidden
        /// Too many Macs are connected.
        case full
    }

    private(set) var state = State.off { didSet { if state != oldValue { onState?() } } }
    var onFrame: ((Data) -> Void)?
    var onMessage: ((Message) -> Void)?
    var onState: (() -> Void)?

    private var key: JoinKey?
    private let mac: UUID
    private var task: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var retry: Timer?
    private var pinger: Timer?
    private var failures = 0
    /// Why this Mac hasn't reached its server yet, until it has (`ConnectionStatus`): kept across launches.
    var first = Preferences.firstConnection {
        didSet { Preferences.firstConnection = first }
    }
    /// When the trouble that has the connection waiting began: nil while it isn't.
    private var troubleSince: Date?
    private let session: URLSession
    private let path = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []

    static let pingInterval: TimeInterval = 30
    static let refusedRetry: TimeInterval = 600

    init(mac: UUID) {
        self.mac = mac
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
        path.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.retryNow() }
        }
        path.start(queue: .main)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryNow() }
        })
    }

    /// Connects to `key`'s worker, leaving the one before; nil leaves.
    func connect(_ key: JoinKey?) {
        guard key != self.key || task == nil else { return }
        close()
        self.key = key
        failures = 0
        troubleSince = nil
        if key == nil { state = .off } else { open() }
    }

    /// Leaves as `connect(nil)` does, telling the worker first, when connected, to delete everything it keeps
    /// (`Message.erase`).
    func leave(erasing: Bool) {
        guard erasing, isConnected, let task else { return connect(nil) }
        task.send(.string(Message(erase: true).text)) { [weak self] _ in
            Task { @MainActor in if self?.task === task { self?.connect(nil) } }
        }
    }

    /// Sends a sealed report, when connected; otherwise it is dropped, as a later one will follow.
    func send(_ frame: Data) { send(.data(frame)) }

    /// Sends a message, when connected; otherwise it is dropped, and sent anew on connecting.
    func send(_ message: Message) { send(.string(message.text)) }

    private func send(_ message: URLSessionWebSocketTask.Message) {
        guard isConnected, let task else { return }
        task.send(message) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in self?.failed(task) }
        }
    }

    var isConnected: Bool {
        if case .connected = state { true } else { false }
    }

    /// The Macs connected, this one included; none while not connected.
    var online: Set<UUID> {
        if case .connected(let online) = state { online } else { [] }
    }

    // MARK: Connecting

    private func open() {
        guard let key, task == nil else { return }
        retry?.invalidate()
        retry = nil
        var request = URLRequest(url: key.socket)
        request.setValue("Bearer \(key.token)", forHTTPHeaderField: "Authorization")
        request.setValue(mac.hex, forHTTPHeaderField: "Flock-Mac")
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 64 * 1024
        self.task = task
        state = .connecting
        task.resume()
        reader = Task { [weak self] in await self?.read(task) }
    }

    /// Receives until the socket fails. The worker's first text frame marks the connection open.
    private func read(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do { message = try await task.receive() } catch {
                failed(task)
                return
            }
            guard task === self.task else { return }
            switch message {
            case .data(let frame):
                onFrame?(frame)
            case .string(let text):
                guard let message = Message(text: text) else { break }
                if let online = message.online {
                    opened(online: Set(online.compactMap(UUID.init(hex:))).union([mac]))
                } else if !isConnected {
                    opened(online: [mac])
                }
                onMessage?(message)
            @unknown default:
                break
            }
        }
    }

    private func opened(online: Set<UUID>) {
        first = nil
        failures = 0
        troubleSince = nil
        state = .connected(online: online)
        guard pinger == nil else { return }
        let pinger = Timer(timeInterval: Self.pingInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.ping() }
        }
        pinger.tolerance = 5
        RunLoop.main.add(pinger, forMode: .common)
        self.pinger = pinger
    }

    private func ping() {
        guard let task else { return }
        task.sendPing { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in self?.failed(task) }
        }
    }

    /// The socket `task` failed: says why and tries again later. Nothing when a newer socket replaced it.
    private func failed(_ task: URLSessionWebSocketTask) {
        guard task === self.task else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        close()
        let delay: TimeInterval
        switch status {
        case 403:
            state = .refused(.forbidden)
            delay = Self.refusedRetry
        case 429:
            state = .refused(.full)
            delay = Self.refusedRetry
        default:
            // Anything else, the network down or an address not yet serving, passes: tried again soon.
            failures += 1
            delay = Self.backoff(failures: failures)
            let since = troubleSince ?? Date()
            troubleSince = since
            state = .waiting(until: Date().addingTimeInterval(delay), since: since, found: status == nil || status == 101)
        }
        let retry = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.open() }
        }
        retry.tolerance = min(delay / 10, 30)
        RunLoop.main.add(retry, forMode: .common)
        self.retry = retry
    }

    /// 1, 2, 4 … 60 seconds after the 1st, 2nd, 3rd … failure in a row, each between 50% and 100% of that.
    static func backoff(failures: Int, jitter: Double = .random(in: 0.5...1)) -> TimeInterval {
        min(pow(2, Double(max(failures, 1) - 1)), 60) * jitter
    }

    /// The network is back or the Mac woke: try at once, unless the worker turned this Mac away. A socket that
    /// looks open may have died while the Mac slept: a ping finds out.
    private func retryNow() {
        guard key != nil else { return }
        switch state {
        case .waiting: open()
        case .connected: ping()
        case .off, .connecting, .refused: break
        }
    }

    private func close() {
        retry?.invalidate()
        retry = nil
        pinger?.invalidate()
        pinger = nil
        reader?.cancel()
        reader = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        if key != nil, isConnected { state = .waiting(until: Date(), since: Date(), found: true) }
    }
}
