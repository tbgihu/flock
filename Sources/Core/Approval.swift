import Foundation

/// A permission only you can give in System Settings, and the guided sheet that walks you through it: what to do,
/// step by step, a button that opens the exact pane, Flock's icon to drag into a list that needs the app added by
/// hand, and a check every `pollInterval` while the sheet is open that closes it by itself once the permission is
/// given. Flock needs one: its login item, when macOS holds it for approval.
enum Approval: String, CaseIterable, Sendable {
    case loginItem

    /// How often the sheet checks whether the permission was given. Only while the sheet is open.
    static let pollInterval: TimeInterval = 1

    var title: String { "Allow Flock to Open at Login" }

    /// What the button that opens System Settings says.
    var button: String { "Open Login Items Settings" }

    /// The System Settings pane it opens.
    var pane: URL { URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")! }

    /// Whether the sheet shows Flock's icon to drag into a list in that pane.
    var dragsApp: Bool { true }

    /// The steps, in order.
    var steps: [String] {
        [
            "Click Open Login Items Settings below. System Settings opens at General › Login Items & Extensions.",
            "Under Open at Login, look for Flock. If it isn’t listed, drag the Flock icon below into that list, or click + and choose Flock in Applications.",
            "If Flock is listed under Allow in the Background, turn it on. macOS may ask for your password.",
            "Come back here: this closes by itself as soon as Flock is allowed.",
        ]
    }

    /// What the sheet says while it waits.
    var waiting: String { "Waiting for Flock to be allowed…" }
}
