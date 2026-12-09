import Foundation

/// The one line Flock says about its connection to your server, in the panel's foot and in Settings: nil when all
/// is well, and never a code. Trouble that passes by itself reads as waiting; only trouble that lasts, or that only
/// you can end, gets a sentence, and that sentence says what to do.
public enum ConnectionStatus {
    /// How long a Mac waits, on its first connection after Set Up Server or Join, before saying more than that it
    /// is setting up. A new workers.dev address answers in about a minute (Cloudflare's docs), but a DNS resolver
    /// that looked the name up before it existed may keep its "no such name" for the workers.dev zone's negative
    /// caching time, 1800 s (its SOA record). So 30 minutes.
    public static let firstWindow: TimeInterval = 30 * 60
    /// The same, for a Mac that has reached its server before: a moment offline, or the server restarting.
    public static let window: TimeInterval = 5 * 60

    /// Why this Mac hasn't reached its server yet: it just set it up, or just joined.
    public enum First: String, Codable, Sendable {
        case setUp, joined
    }

    public enum Trouble: Equatable, Sendable {
        /// Nothing answered: the network, or Cloudflare.
        case unreachable
        /// Something answered at the address, but not your server.
        case notFound
        /// Your server turned this Mac away: it was set up again for other Macs.
        case forbidden
        /// Your server has as many Macs as it takes.
        case full
    }

    /// What to say when your server refused a change for good, by the word it sent (`Message.refused`). Flock
    /// seals no record too large to keep, so any word but `full` is one from a newer server than this Flock knows.
    public static func refusal(_ word: String) -> String {
        word == "full" ? "Your server keeps as many Macs and flocks as it can. Delete a flock or forget a Mac to make room."
            : "Your server couldn’t keep that change. Update Flock, then try again."
    }

    /// The line for a Mac connecting, or in `trouble` since `since`; `first` when it hasn't reached its server yet.
    public static func text(first: First?, trouble: Trouble?, since: Date, now: Date) -> String {
        let waiting = switch first {
        case .setUp?: "Setting up your server. This can take a few minutes."
        case .joined?: "Connecting to your server. This can take a few minutes."
        case nil: "Connecting…"
        }
        let patient = now.timeIntervalSince(since) < (first == nil ? window : firstWindow)
        switch trouble {
        case nil: return waiting
        case .unreachable?: return patient ? waiting : "Can’t reach your server. Flock keeps trying."
        case .notFound?:
            return patient ? waiting : "Flock can’t find your server. If it was deleted, choose Disconnect, then Set Up Server."
        case .forbidden?: return "Your server no longer takes this Mac. Choose Disconnect, then Join with a code from one of your Macs."
        case .full?: return "Your server has as many Macs as it takes. Disconnect one to make room."
        }
    }
}
