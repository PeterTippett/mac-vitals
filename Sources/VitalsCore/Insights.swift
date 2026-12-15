import Foundation

public struct Insight: Identifiable, Hashable, Sendable {
    public enum Level: Int, Sendable { case info, warning, alert }
    public let id: String
    public let level: Level
    public let text: String
}

/// Plain-English reasons the Mac is working hard right now.
public enum Insights {
    public static func explain(_ s: Snapshot) -> [Insight] {
        var out: [Insight] = []
        let apps = s.processes.groupedByApp()
        let cores = Double(max(s.cpu.coreCount, 1))

        switch s.thermalState {
        case .serious, .critical:
            out.append(Insight(id: "thermal", level: .alert,
                text: "macOS is slowing the chip down to cool it (thermal state: \(s.thermalState.label)). Everything will feel sluggish until the load drops."))
        case .fair:
            out.append(Insight(id: "thermal", level: .info,
                text: "The chip is warm; macOS is ready to slow it down if the load keeps up."))
        default: break
        }

        if s.disk.level != .ok {
            out.append(Insight(id: "disk-space", level: s.disk.level == .critical ? .alert : .warning,
                text: String(format: "The disk is nearly full: %.0f GB free of %.0f GB. Open Disk space to clear old build files.",
                             Double(s.disk.free) / 1e9, Double(s.disk.total) / 1e9)))
        }

        if let top = apps.max(by: { $0.cpu < $1.cpu }), top.cpu >= 100 {
            let share = top.cpu / cores
            out.append(Insight(id: "cpu-top", level: share > 0.5 ? .alert : .warning,
                text: String(format: "%@ is using %.1f cores' worth of CPU (%.0f%% of the whole chip)%@.",
                             top.app, top.cpu / 100, share * 100,
                             top.processCount > 1 ? " across \(top.processCount) processes" : "")))
        }

        if let top = apps.max(by: { $0.gpu < $1.gpu }), top.gpu >= 25 {
            out.append(Insight(id: "gpu-top", level: top.gpu >= 60 ? .warning : .info,
                text: String(format: "%@ is using %.0f%% of the GPU.", top.app, top.gpu)))
        }

        if let kernel = s.processes.first(where: { $0.pid == 0 }), kernel.cpu >= 100 {
            out.append(Insight(id: "kernel", level: .warning,
                text: String(format: "kernel_task is at %.0f%%. macOS often does this to keep the CPU from overheating.", kernel.cpu)))
        }

        let gb = 1_073_741_824.0
        if s.memory.pressure >= .warning {
            let hog = apps.max(by: { $0.memory < $1.memory })
            out.append(Insight(id: "memory", level: s.memory.pressure == .critical ? .alert : .warning,
                text: String(format: "Memory is tight (pressure: %@, %.1f GB in swap).%@",
                             s.memory.pressure.label, Double(s.memory.swapUsed) / gb,
                             hog.map { String(format: " Biggest user: %@ at %.1f GB.", $0.app, Double($0.memory) / gb) } ?? "")))
        } else if Double(s.memory.swapUsed) > 4 * gb {
            out.append(Insight(id: "swap", level: .info,
                text: String(format: "%.1f GB is in swap. Fine for now, but it slows things when memory gets busy.", Double(s.memory.swapUsed) / gb)))
        }

        if let fan = s.fans.max(by: { $0.fraction < $1.fraction }), fan.fraction >= 0.7 {
            out.append(Insight(id: "fans", level: .warning,
                text: String(format: "Fans at %.0f%% of their top speed.", fan.fraction * 100)))
        }

        if let disk = apps.max(by: { $0.diskBytesPerSecond < $1.diskBytesPerSecond }), disk.diskBytesPerSecond > 50_000_000 {
            out.append(Insight(id: "disk", level: .info,
                text: String(format: "%@ is reading/writing %.0f MB/s.", disk.app, disk.diskBytesPerSecond / 1_000_000)))
        }

        if out.isEmpty {
            out.append(Insight(id: "calm", level: .info, text: "Nothing is straining the Mac right now."))
        }
        return out
    }
}
