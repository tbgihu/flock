import Darwin
import Foundation
import IOKit

/// Reads this Mac's metrics where Activity Monitor and Stats read them: the kernel's CPU ticks and memory counters,
/// the GPU's own statistics in the I/O Registry, and the SMC's power sensor. Nothing needs a privilege, and a reading
/// takes well under a millisecond. Only the metrics asked for are read.
public final class Sampler {
    private let host = mach_host_self()
    private let pageSize = UInt64(getpagesize())
    private let physical = ProcessInfo.processInfo.physicalMemory
    /// The CPU's ticks at the last reading: its share of busy time is the difference to the next.
    private var ticks: CPUTicks?
    /// The GPUs' registry entries, found once and kept.
    private var accelerators: [io_registry_entry_t]?
    /// Opened on first use; nil after that when this Mac has no power sensor.
    private lazy var smc: SMC? = SMC()

    public init() {
        ticks = cpuTicks()
    }

    /// What this Mac can measure: CPU and memory always, the GPU when it reports its utilization, power when the
    /// SMC has the sensor (every Apple silicon Mac).
    public private(set) lazy var available: Set<Metric> = {
        var metrics: Set<Metric> = [.cpu, .memory]
        if self.gpu() != nil { metrics.insert(.gpu) }
        if self.smc != nil { metrics.insert(.power) }
        return metrics
    }()

    deinit {
        accelerators?.forEach { IOObjectRelease($0) }
        mach_port_deallocate(mach_task_self_, host)
    }

    public func read(_ metrics: Set<Metric>) -> Reading {
        var reading = Reading()
        if metrics.contains(.cpu) { reading.cpu = cpu() }
        if metrics.contains(.gpu) { reading.gpu = gpu() }
        if metrics.contains(.memory) { reading.memory = memory() }
        if metrics.contains(.power) { reading.power = smc?.read("PSTR").map { max($0, 0) } }
        return reading
    }

    // MARK: CPU

    struct CPUTicks: Equatable {
        var busy: UInt32
        var idle: UInt32

        /// The share of busy ticks between `earlier` and these. The counters wrap, so the differences do too.
        func busyShare(since earlier: CPUTicks) -> Double? {
            let busy = Double(self.busy &- earlier.busy), idle = Double(self.idle &- earlier.idle)
            return busy + idle > 0 ? busy / (busy + idle) : nil
        }
    }

    private func cpu() -> Double? {
        guard let now = cpuTicks() else { return nil }
        defer { ticks = now }
        return ticks.flatMap { now.busyShare(since: $0) }
    }

    /// Every core's ticks added up: user, system and nice are busy.
    private func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return CPUTicks(busy: user &+ system &+ nice, idle: idle)
    }

    // MARK: Memory

    /// Memory Used as Activity Monitor shows it: app memory (anonymous pages, less the purgeable), wired and
    /// compressed.
    private func memory() -> Reading.Memory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = UInt64(stats.internal_page_count) &- min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return Reading.Memory(used: min(pages * pageSize, physical), total: physical)
    }

    // MARK: GPU

    /// The busiest GPU's utilization. Apple silicon has one.
    private func gpu() -> Double? {
        if accelerators == nil { accelerators = Self.findAccelerators() }
        var busiest: Double?
        for entry in accelerators ?? [] {
            guard let property = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString,
                                                                 kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let statistics = property as? [String: Any],
                  let value = (statistics["Device Utilization %"] ?? statistics["GPU Activity(%)"]) as? NSNumber
            else { continue }
            busiest = max(busiest ?? 0, min(max(value.doubleValue / 100, 0), 1))
        }
        if busiest == nil, let found = accelerators, !found.isEmpty {
            found.forEach { IOObjectRelease($0) }                   // gone, as after a GPU was replaced: look again
            accelerators = nil
        }
        return busiest
    }

    private static func findAccelerators() -> [io_registry_entry_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [io_registry_entry_t] = []
        var entry = IOIteratorNext(iterator)
        while entry != IO_OBJECT_NULL {
            found.append(entry)
            entry = IOIteratorNext(iterator)
        }
        return found
    }
}

/// The System Management Controller's float sensors, readable without privileges. `PSTR` is what the whole Mac
/// draws, in watts.
final class SMC {
    private var connection: io_connect_t = 0
    private var keys: [UInt32: (size: UInt32, type: UInt32)] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        guard read("PSTR") != nil else {
            IOServiceClose(connection)
            return nil
        }
    }

    deinit { IOServiceClose(connection) }

    // The kernel's SMCKeyData_t, 80 bytes: key at 0, keyInfo.dataSize at 28, keyInfo.dataType at 32, result at 40,
    // data8 (the command) at 42, bytes at 48. Built by offset: Swift's layout of the C struct differs.
    private static let readKey: UInt8 = 5, keyInfo: UInt8 = 9
    private static let float = fourCharacterCode("flt ")

    /// A float key's value, nil if this Mac doesn't have it.
    func read(_ name: String) -> Double? {
        let key = Self.fourCharacterCode(name)
        if keys[key] == nil {
            var input = [UInt8](repeating: 0, count: 80)
            Self.put(key, into: &input, at: 0)
            input[42] = Self.keyInfo
            guard let info = call(input), info[40] == 0 else { return nil }
            keys[key] = (Self.get(info, at: 28), Self.get(info, at: 32))
        }
        guard let (size, type) = keys[key], type == Self.float, size == 4 else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        Self.put(key, into: &input, at: 0)
        Self.put(size, into: &input, at: 28)
        input[42] = Self.readKey
        guard let output = call(input), output[40] == 0 else { return nil }
        let value = output[48..<52].withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
        return value.isFinite ? Double(value) : nil
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 80)
        var size = 80
        let result = input.withUnsafeBytes { i in
            output.withUnsafeMutableBytes { o in
                IOConnectCallStructMethod(connection, 2, i.baseAddress, 80, o.baseAddress, &size)
            }
        }
        return result == KERN_SUCCESS ? output : nil
    }

    private static func fourCharacterCode(_ string: String) -> UInt32 {
        string.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func put(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        withUnsafeBytes(of: value) { for (index, byte) in $0.enumerated() { bytes[offset + index] = byte } }
    }

    private static func get(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }
}
