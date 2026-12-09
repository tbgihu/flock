import Foundation

/// One look at a Mac: each metric it measured, or nil where it has none or doesn't share it.
public struct Reading: Sendable, Equatable, Codable {
    /// Share of all cores' time spent working since the last reading, 0 to 1.
    public var cpu: Double?
    /// The GPU's utilization as the GPU reports it, 0 to 1.
    public var gpu: Double?
    /// Memory in use, as Activity Monitor counts it (app memory, wired and compressed), and all there is, in bytes.
    public var memory: Memory?
    /// What the whole Mac draws, in watts.
    public var power: Double?

    public struct Memory: Sendable, Equatable, Codable {
        public var used: UInt64
        public var total: UInt64

        public init(used: UInt64, total: UInt64) {
            self.used = used
            self.total = total
        }

        /// Used of all, 0 to 1.
        public var fraction: Double { total == 0 ? 0 : min(Double(used) / Double(total), 1) }
    }

    public init(cpu: Double? = nil, gpu: Double? = nil, memory: Memory? = nil, power: Double? = nil) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.power = power
    }

    /// The metrics it has a value for.
    public var metrics: Set<Metric> {
        var metrics: Set<Metric> = []
        if cpu != nil { metrics.insert(.cpu) }
        if gpu != nil { metrics.insert(.gpu) }
        if memory != nil { metrics.insert(.memory) }
        if power != nil { metrics.insert(.power) }
        return metrics
    }

    /// Only the values of `metrics`: what is shared of it.
    public func keeping(_ metrics: Set<Metric>) -> Reading {
        Reading(cpu: metrics.contains(.cpu) ? cpu : nil, gpu: metrics.contains(.gpu) ? gpu : nil,
                memory: metrics.contains(.memory) ? memory : nil, power: metrics.contains(.power) ? power : nil)
    }

    /// The totals of a flock: CPU and GPU the mean of the readings that have one, memory used and all there is
    /// summed (so its fraction is the share of all the flock's memory in use), power summed. A metric none of them has
    /// is nil.
    public static func total(_ readings: [Reading]) -> Reading {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let memories = readings.compactMap(\.memory), powers = readings.compactMap(\.power)
        return Reading(cpu: mean(readings.compactMap(\.cpu)), gpu: mean(readings.compactMap(\.gpu)),
                       memory: memories.isEmpty ? nil : Memory(used: memories.reduce(0) { $0 + $1.used },
                                                               total: memories.reduce(0) { $0 + $1.total }),
                       power: powers.isEmpty ? nil : powers.reduce(0, +))
    }

    /// A metric's value as a fraction of its full scale, for a bar: nil for power, which has none.
    public func fraction(_ metric: Metric) -> Double? {
        switch metric {
        case .cpu: cpu.map { min(max($0, 0), 1) }
        case .gpu: gpu.map { min(max($0, 0), 1) }
        case .memory: memory?.fraction
        case .power: nil
        }
    }

    /// The short value the menu bar shows ("12%", "8.4W"), nil when there is none.
    public func short(_ metric: Metric) -> String? {
        switch metric {
        case .cpu, .gpu, .memory: fraction(metric).map(Format.percent)
        case .power: power.map(Format.watts)
        }
    }

    /// The value the panel shows, with detail where there is some ("18.2 of 24 GB").
    public func detail(_ metric: Metric) -> String? {
        guard metric == .memory, let memory else { return short(metric) }
        return "\(Format.gigabytes(memory.used)) of \(Format.gigabytes(memory.total, decimals: 0)) GB"
    }
}

/// How numbers are written, everywhere the same.
public enum Format {
    /// Whole percent: "7%", "100%".
    public static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    /// Watts to two significant digits below 10 ("4.6W"), whole above ("38W").
    public static func watts(_ watts: Double) -> String {
        let watts = max(watts, 0)
        return watts < 9.95 ? String(format: "%.1fW", watts) : "\(Int(watts.rounded()))W"
    }

    /// Gigabytes as macOS counts memory (2^30 bytes), without the unit.
    public static func gigabytes(_ bytes: UInt64, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f", Double(bytes) / 1_073_741_824)
    }

    /// How long ago, in words: "now" under 10 seconds, then "12 s ago", "4 min ago", "3 h ago", "2 d ago".
    public static func age(_ seconds: TimeInterval) -> String {
        let seconds = max(seconds, 0)
        switch seconds {
        case ..<10: return "now"
        case ..<60: return "\(Int(seconds)) s ago"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3600)) h ago"
        default: return "\(Int(seconds / 86_400)) d ago"
        }
    }
}
