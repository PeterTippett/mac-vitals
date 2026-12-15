import Foundation
import IOKit

public struct GPULoad: Hashable, Sendable {
    public var device: Double     // 0...100, "Device Utilization %"
    public var renderer: Double
    public var tiler: Double
    public var memoryInUse: UInt64?
}

/// GPU use from the IOAccelerator's statistics, plus GPU time per process from
/// its user clients (the same numbers Activity Monitor's GPU column uses).
public final class GPUReader {
    public init() {}

    public struct Reading {
        public var load: GPULoad?
        /// Total GPU time so far, nanoseconds, per process id.
        public var gpuTimeByPID: [Int32: UInt64]
    }

    public func read() -> Reading {
        var reading = Reading(load: nil, gpuTimeByPID: [:])
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return reading
        }
        defer { IOObjectRelease(iterator) }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iterator) }

            if reading.load == nil,
               let stats = property(entry, "PerformanceStatistics") as? [String: Any],
               let device = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                reading.load = GPULoad(
                    device: device,
                    renderer: (stats["Renderer Utilization %"] as? NSNumber)?.doubleValue ?? 0,
                    tiler: (stats["Tiler Utilization %"] as? NSNumber)?.doubleValue ?? 0,
                    memoryInUse: (stats["In use system memory"] as? NSNumber)?.uint64Value
                )
            }

            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            var child = IOIteratorNext(children)
            while child != 0 {
                if let creator = property(child, "IOUserClientCreator") as? String,
                   let pid = Self.pid(fromCreator: creator),
                   let usage = property(child, "AppUsage") as? [[String: Any]] {
                    let ns = usage.reduce(UInt64(0)) { $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value) ?? 0) }
                    reading.gpuTimeByPID[pid, default: 0] += ns
                }
                IOObjectRelease(child)
                child = IOIteratorNext(children)
            }
            IOObjectRelease(children)
        }
        return reading
    }

    private func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// "pid 398, WindowServer" -> 398
    static func pid(fromCreator s: String) -> Int32? {
        guard s.hasPrefix("pid ") else { return nil }
        let digits = s.dropFirst(4).prefix { $0.isNumber }
        return Int32(digits)
    }
}
