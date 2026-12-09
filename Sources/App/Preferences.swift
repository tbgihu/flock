import Foundation

/// Every setting Flock keeps in its defaults, by key, in one place.
enum Preferences {
    private static var defaults: UserDefaults { .standard }

    /// This Mac's id among your Macs: a random UUID made on first launch, nothing derived from the hardware.
    static let device: UUID = {
        if let stored = defaults.string(forKey: "device").flatMap(UUID.init(uuidString:)) { return stored }
        let made = UUID()
        defaults.set(made.uuidString, forKey: "device")
        return made
    }()

    /// Whether this Mac shares its stats with your other Macs. On by default.
    static var sharing: Bool {
        get { defaults.object(forKey: "sharing") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "sharing") }
    }

    /// What this Mac shares when it shares. Everything by default.
    static var shared: Set<Metric> {
        get {
            guard let raw = defaults.stringArray(forKey: "shared") else { return Set(Metric.allCases) }
            return Set(raw.compactMap(Metric.init(rawValue:)))
        }
        set { defaults.set(newValue.ordered.map(\.rawValue), forKey: "shared") }
    }

    /// Why this Mac hasn't reached its server yet (`Link.first`).
    static var firstConnection: ConnectionStatus.First? {
        get { defaults.string(forKey: "firstConnection").flatMap(ConnectionStatus.First.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: "firstConnection") }
    }

    /// The signing key pinned for each of your Macs (`Pins`).
    static var pins: Pins? {
        get { defaults.data(forKey: "pins").flatMap { try? JSONDecoder().decode(Pins.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "pins") }
    }

    /// Every Mac and flock, as the worker last told (`Directory`).
    static var directory: Directory? {
        get { defaults.data(forKey: "directory").flatMap { try? JSONDecoder().decode(Directory.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "directory") }
    }

    /// What this Mac shows, and the other Macs' latest readings (`Roster`). Nil before the first launch: then the menu
    /// bar shows everything this Mac measures, until something else is chosen.
    static var roster: Roster? {
        get { defaults.data(forKey: "roster").flatMap { try? JSONDecoder().decode(Roster.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "roster") }
    }

    /// Since when the server has wanted the one this Flock comes with: a Mac without a token offers to install it
    /// only once it has waited a while for a Mac with one to do so.
    static var serverOutdatedSince: Date? {
        get { defaults.object(forKey: "serverOutdatedSince") as? Date }
        set { defaults.set(newValue, forKey: "serverOutdatedSince") }
    }

    /// Since when this Flock has been known to be out of date (`Reminder`).
    static var flockOutdatedSince: Date? {
        get { defaults.object(forKey: "flockOutdatedSince") as? Date }
        set { defaults.set(newValue, forKey: "flockOutdatedSince") }
    }

    /// When you last followed a reminder of an update (`Reminder`).
    static var reminderSeen: Date? {
        get { defaults.object(forKey: "reminderSeen") as? Date }
        set { defaults.set(newValue, forKey: "reminderSeen") }
    }

    /// One status item for each flock and each Mac of no flock, instead of one for everything.
    static var separateItems: Bool {
        get { defaults.bool(forKey: "separateItems") }
        set { defaults.set(newValue, forKey: "separateItems") }
    }

    /// Set once Flock has registered itself as a login item, so turning that off sticks.
    static var loginItemInitialized: Bool {
        get { defaults.bool(forKey: "loginItemInitialized") }
        set { defaults.set(newValue, forKey: "loginItemInitialized") }
    }

    static var updates: String? {
        get { defaults.string(forKey: "updates") }
        set { defaults.set(newValue, forKey: "updates") }
    }

    /// The prepared commit Automatically last tried to install by itself (`Updater`).
    static var updateTried: String? {
        get { defaults.string(forKey: "updateTried") }
        set { defaults.set(newValue, forKey: "updateTried") }
    }
}
