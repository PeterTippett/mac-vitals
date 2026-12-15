import Foundation
import Darwin

public enum MemoryPressure: Int, Codable, Sendable, Comparable {
    case normal = 1, warning = 2, critical = 4

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .critical: return "Critical"
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct MemoryStats: Hashable, Sendable {
    public var total: UInt64 = 0
    /// App memory + wired + compressed, as Activity Monitor counts "Memory Used".
    public var used: UInt64 = 0
    public var compressed: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var pressure: MemoryPressure = .normal

    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public enum MemoryReader {
    public static func read() -> MemoryStats {
        var stats = MemoryStats()
        stats.total = sysctl64("hw.memsize") ?? 0

        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let app = UInt64(vm.internal_page_count) - min(UInt64(vm.purgeable_count), UInt64(vm.internal_page_count))
            stats.compressed = UInt64(vm.compressor_page_count) * page
            stats.used = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { stats.swapUsed = swap.xsu_used }

        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            stats.pressure = MemoryPressure(rawValue: Int(level)) ?? .normal
        }
        return stats
    }

    private static func sysctl64(_ name: String) -> UInt64? {
        var v: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? v : nil
    }
}
