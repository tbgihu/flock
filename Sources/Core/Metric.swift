import Foundation

/// What Flock measures, in the order every list shows them.
public enum Metric: String, CaseIterable, Codable, Sendable, Comparable {
    case cpu, gpu, memory, power

    /// The name in Settings and the panel.
    public var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .power: "Power"
        }
    }

    /// The short name in Settings' Menu Bar section, where room is tight.
    public var label: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .power: "PWR"
        }
    }

    public static func < (a: Metric, b: Metric) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

extension Set where Element == Metric {
    /// In the order every list shows them.
    public var ordered: [Metric] { Metric.allCases.filter(contains) }
}
