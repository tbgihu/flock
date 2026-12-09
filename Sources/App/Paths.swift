import Foundation

/// Where Flock keeps things, and what it is called. The scripts name the same places (scripts/lib.sh).
enum Paths {
    static let identifier = "io.github.tbgihu.flock"
    /// ~/Library/Application Support/Flock: the secrets (`Secrets`) and the signing identity (scripts/identity.sh).
    static let support = URL.applicationSupportDirectory.appending(path: "Flock", directoryHint: .isDirectory)
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
}
