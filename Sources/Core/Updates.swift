import Foundation

/// How updates arrive, the Updates setting. Automatically checks every 2 hours, prepares (fetches and builds) what
/// is new, and installs it as soon as it is ready. Download Only checks and prepares the same way, then installs
/// when you click Restart to Update. Manually checks only when you click Check for Updates.
public enum UpdateMode: String, CaseIterable, Sendable {
    case automatic, downloadOnly = "download", manual

    public var title: String {
        switch self {
        case .automatic: "Automatically"
        case .downloadOnly: "Download Only"
        case .manual: "Manually"
        }
    }

    /// The stored setting; Automatically when there is none.
    public static func stored(_ raw: String?) -> UpdateMode {
        raw.flatMap(UpdateMode.init(rawValue:)) ?? .automatic
    }
}

/// The update shown in Settings: nothing to install, a newer version found but not downloaded (Manually), or one
/// downloaded and ready.
public enum UpdateState: Equatable, Sendable {
    case none, download, restart

    /// What its button says.
    public var title: String {
        switch self {
        case .none: ""
        case .download: "Download and Install"
        case .restart: "Restart to Update"
        }
    }

    public var summary: String {
        switch self {
        case .none: ""
        case .download: "A new version of Flock is available."
        case .restart: "A new version of Flock is ready."
        }
    }

    /// One already downloaded (`ready`), or in Manually mode a newer version a check found (`newer`).
    public static func current(mode: UpdateMode, ready: Bool, newer: Bool) -> UpdateState {
        guard ready || (mode == .manual && newer) else { return .none }
        return ready ? .restart : .download
    }
}

/// How a check or a prepare ended, from `update.sh`'s exit status: 0 done, 10 a newer version exists (check), 3
/// the remote couldn't be reached, 11 the clone's history diverged from its source (`relation` in scripts/lib.sh), so
/// only resetting it, which Flock never does by itself, can update it, 12 a new commit isn't signed by the
/// publisher's key pinned at install (`verified` in scripts/lib.sh), so nothing of it is built or installed.
public enum UpdateCheck: Equatable, Sendable {
    case done, available, offline, diverged, unsigned, failed

    public init(status: Int32) {
        self = switch status {
        case 0: .done
        case 10: .available
        case 3: .offline
        case 11: .diverged
        case 12: .unsigned
        default: .failed
        }
    }
}

/// What a Check for Updates clicked in Settings is doing, or how it went.
public enum UpdateActivity: Equatable, Sendable {
    case none, checking, downloading, upToDate, offline, diverged, unsigned, failed

    /// What Settings says of a diverged clone, never "up to date".
    public static let divergedStatus = "Can’t update automatically: this copy’s history differs from the source."
    /// What to run in the clone to bring it back to its source.
    public static let repair = "git fetch origin && git reset --hard origin/main && make install"
    /// What Settings says when the source's new commits aren't signed by a key pinned at install.
    public static let unsignedStatus = "Update not installed: not signed by a trusted key. Details are in ~/Library/Logs/Flock/update.log."

    public var busy: Bool { self == .checking || self == .downloading }

    /// How a finished check is reported: "up to date" is shown only when no newer version is known.
    public init(_ check: UpdateCheck) {
        self = switch check {
        case .done, .available: .upToDate
        case .offline: .offline
        case .diverged: .diverged
        case .unsigned: .unsigned
        case .failed: .failed
        }
    }

    /// The line Settings shows: progress first, then a known update, then a clone that can't be updated (`diverged`
    /// or `unsigned`: the last check or prepare, clicked or not, found so), then how the last check went.
    public func status(_ update: UpdateState, diverged: Bool = false, unsigned: Bool = false) -> String {
        switch self {
        case .checking: "Checking for Updates…"
        case .downloading: "Downloading Update…"
        case _ where update != .none: update.summary
        case .diverged: Self.divergedStatus
        case .unsigned: Self.unsignedStatus
        case _ where diverged: Self.divergedStatus
        case _ where unsigned: Self.unsignedStatus
        case .upToDate: "Flock is up to date."
        case .offline: "Couldn’t check for updates. Try again when online."
        case .failed: "Couldn’t check for updates. Details are in ~/Library/Logs/Flock/update.log."
        case .none: ""
        }
    }
}

/// A gentle reminder of an update Flock couldn't make by itself (updates set to Manually, or a server update a Mac
/// with a token didn't make by itself): a dot on the menu bar item and "Update available" at the top of the panel,
/// once it has waited `after`, and again at most every `again` after you looked. Nothing asks for permission to
/// notify, and nothing runs on a timer of its own: it is weighed whenever Flock checks for updates or redraws.
public enum Reminder {
    public static let after: TimeInterval = 14 * 24 * 3600
    public static let again: TimeInterval = 7 * 24 * 3600

    /// Whether to remind of an update waiting since `waitingSince`, last looked at `seen`. A `seen` in the future
    /// (the clock was set back) doesn't hold the reminder back.
    public static func due(waitingSince: Date?, seen: Date?, now: Date = Date()) -> Bool {
        guard let waitingSince, now.timeIntervalSince(waitingSince) >= after else { return false }
        guard let seen, seen <= now else { return true }
        return now.timeIntervalSince(seen) >= again
    }
}

/// The decisions behind updates, apart from the processes and timers that carry them out.
public enum UpdatePolicy {
    /// How often Automatically and Download Only look for an update.
    public static let interval: TimeInterval = 2 * 3600

    /// Whether a prepare is due, the last one having finished at `lastChecked`. One in the future (the clock was
    /// set back) is due too, so a clock change can't stop updates.
    public static func due(lastChecked: Date?, now: Date = Date()) -> Bool {
        guard let lastChecked, lastChecked <= now else { return true }
        return now.timeIntervalSince(lastChecked) >= interval
    }

    /// Whether to install without asking: in Automatically mode as soon as an update is ready, and only once per
    /// prepared commit, so an install that didn't take can't restart Flock over and over. Restart to Update then
    /// remains.
    public static func installsByItself(mode: UpdateMode, ready: Bool, alreadyTried: Bool) -> Bool {
        mode == .automatic && ready && !alreadyTried
    }
}

/// Where updates come from, as Settings says: a copy built from source updates from signed commits of its clone, one
/// from the disk image from signed GitHub releases. Each prepares its updates in a folder of its own in the caches.
enum UpdateOrigin: Equatable, Sendable {
    case clone(String)
    case releases

    /// The folder in ~/Library/Caches/Flock (`stage` in scripts/lib.sh).
    var stage: String {
        switch self {
        case .clone: "update-source"
        case .releases: "update-release"
        }
    }

    /// "Updates from signed commits of ~/src/flock".
    func summary(home: String = NSHomeDirectory()) -> String {
        switch self {
        case .clone(let path):
            "Updates from signed commits of \(path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)"
        case .releases: "Updates from signed releases on GitHub"
        }
    }
}
