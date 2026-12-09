import Foundation

/// What a Mac sends every 5 s while another Mac is connected: who it is, when it looked, and everything it shares.
/// An empty reading says it shares nothing.
public struct Report: Sendable, Equatable, Codable {
    public var device: UUID
    public var time: Date
    public var reading: Reading

    public init(device: UUID, time: Date, reading: Reading) {
        self.device = device
        self.time = time
        self.reading = reading
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
