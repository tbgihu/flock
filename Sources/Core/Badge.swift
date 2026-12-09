import Foundation

/// A Mac's or a flock's color: one of the system's named colors, or Default, the color of text (black on a light
/// menu bar, white on a dark one), so it adapts to light, dark and increased contrast wherever it is drawn. In the
/// order Settings lists them.
public enum Tint: String, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, gray, primary

    /// The name in Settings.
    public var title: String { self == .primary ? "Default" : rawValue.capitalized }

    /// The color of a new flock: the first in Settings' order that no flock has, Default last; once every color is
    /// taken, round again.
    public static func next(after taken: [Tint]) -> Tint {
        allCases.first { !taken.contains($0) } ?? allCases[taken.count % allCases.count]
    }
}

/// How a Mac is marked in the menu bar, the panel and Settings: its color and its short name ("mac2"), if it has one.
/// The same on all your Macs (`MacInfo`).
public struct Badge: Sendable, Equatable {
    public let tint: Tint
    /// Nil for a Mac without one: the menu bar shows its values unmarked.
    public let tag: String?

    public init(tint: Tint?, tag: String?) {
        self.tint = tint ?? .primary
        self.tag = tag.flatMap(Self.clean)
    }

    /// A short name is at most this many characters.
    public static let tagLimit = 4

    /// A short name as typed, made fit: printable characters only, trimmed, at most `tagLimit` of them. Nil when
    /// nothing is left.
    public static func clean(_ text: String) -> String? {
        let printable = text.filter { character in
            !character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) }
        }
        let tag = String(printable.trimmingCharacters(in: .whitespacesAndNewlines).prefix(tagLimit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return tag.isEmpty ? nil : tag
    }

    /// The short name a Mac starts with, from its name: a name of one word is its start ("mac2", "Stud"), one of
    /// several words their initials, numbers whole ("MacBook Pro 16" is "MP16"). Nil for a name of neither letters
    /// nor numbers.
    public static func tag(from name: String) -> String? {
        let words = name.split { $0.isWhitespace || $0 == "-" || $0 == "_" }
            .map { $0.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return clean(words.count == 1
            ? words[0]
            : words.map { $0.allSatisfy(\.isNumber) ? $0 : String($0.prefix(1)) }.joined())
    }
}
