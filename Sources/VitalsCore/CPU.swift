import Foundation
import CVitals

public enum CoreKind: String, Codable, Sendable { case efficiency = "E", performance = "P" }

public struct CoreLoad: Identifiable, Hashable, Sendable {
    public let id: Int
    public let kind: CoreKind
    public let user: Double    // 0...100
    public let system: Double  // 0...100
    public var total: Double { user + system }
}

public struct CPULoad: Hashable, Sendable {
    public var user: Double = 0    // 0...100, share of the whole machine
    public var system: Double = 0
    public var cores: [CoreLoad] = []
    public var total: Double { user + system }
    public var coreCount: Int { cores.count }
}

/// Per-core CPU use from the kernel's tick counters, as a delta since the last call.
public final class CPUReader {
    private var previous: [UInt32] = []
    private let maxCPUs = 256
    private let efficiencyCount: Int

    public init() {
        // On Apple Silicon perflevel0 is the performance cluster and
        // perflevel1 the efficiency cluster; the efficiency cores come first.
        let levels = Self.sysctlInt("hw.nperflevels") ?? 1
        efficiencyCount = levels > 1 ? (Self.sysctlInt("hw.perflevel1.logicalcpu") ?? 0) : 0
        _ = read()
    }

    public func read() -> CPULoad {
        var ticks = [UInt32](repeating: 0, count: maxCPUs * 4)
        let n = Int(vitals_cpu_ticks(&ticks, Int32(maxCPUs)))
        guard n > 0 else { return CPULoad() }
        ticks = Array(ticks.prefix(n * 4))
        defer { previous = ticks }
        guard previous.count == ticks.count else { return CPULoad() }

        var cores: [CoreLoad] = []
        var sumUser = 0.0, sumSystem = 0.0
        for i in 0..<n {
            // Ticks wrap at 2^32; &- gives the right delta across a wrap.
            let user = Double(ticks[i * 4] &- previous[i * 4]) + Double(ticks[i * 4 + 3] &- previous[i * 4 + 3])
            let system = Double(ticks[i * 4 + 1] &- previous[i * 4 + 1])
            let idle = Double(ticks[i * 4 + 2] &- previous[i * 4 + 2])
            let all = user + system + idle
            let u = all > 0 ? user / all * 100 : 0
            let s = all > 0 ? system / all * 100 : 0
            sumUser += u
            sumSystem += s
            cores.append(CoreLoad(id: i, kind: i < efficiencyCount ? .efficiency : .performance, user: u, system: s))
        }
        return CPULoad(user: sumUser / Double(n), system: sumSystem / Double(n), cores: cores)
    }

    static func sysctlInt(_ name: String) -> Int? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
        return Int(v)
    }
}
