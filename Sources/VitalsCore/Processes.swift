import Foundation
import Darwin
import CVitals

public struct ProcessSample: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let name: String
    /// The app the process belongs to (a helper of Chrome is "Google Chrome"),
    /// or the process name when it is not part of an app.
    public let app: String
    public let path: String?
    /// Activity Monitor style: 100 = one full core.
    public let cpu: Double
    /// Share of the GPU's time, 0...100.
    public let gpu: Double
    public let memory: UInt64
    public let diskBytesPerSecond: Double
    public let watts: Double

    public var id: Int32 { pid }
}

/// One row per app: its processes added together.
public struct AppUsage: Identifiable, Hashable, Sendable {
    public let app: String
    public let cpu: Double
    public let gpu: Double
    public let memory: UInt64
    public let diskBytesPerSecond: Double
    public let watts: Double
    public let processCount: Int
    public var id: String { app }
}

public extension Array where Element == ProcessSample {
    func groupedByApp() -> [AppUsage] {
        Dictionary(grouping: self, by: \.app).map { app, procs in
            AppUsage(
                app: app,
                cpu: procs.reduce(0) { $0 + $1.cpu },
                gpu: procs.reduce(0) { $0 + $1.gpu },
                memory: procs.reduce(0) { $0 + $1.memory },
                diskBytesPerSecond: procs.reduce(0) { $0 + $1.diskBytesPerSecond },
                watts: procs.reduce(0) { $0 + $1.watts },
                processCount: procs.count
            )
        }
    }
}

/// Per-process CPU, GPU, memory, disk and energy, as deltas since the last call.
public final class ProcessReader {
    private struct Previous { let cpuNS: UInt64; let disk: UInt64; let energy: UInt64; let gpuNS: UInt64 }
    private struct Identity { let name: String; let app: String; let path: String? }

    private var previous: [Int32: Previous] = [:]
    private var identities: [Int32: Identity] = [:]
    private var lastTime: UInt64 = 0

    /// Processes that neither the direct call nor ps could read.
    public private(set) var unreadableCount = 0

    public init() {}

    public func read(gpuTimeByPID: [Int32: UInt64]) -> [ProcessSample] {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsedNS = lastTime == 0 ? 0 : Double(now - lastTime)
        lastTime = now

        let pids = Self.allPIDs()
        // Other users' processes (WindowServer, kernel_task, Spotlight...)
        // can't be read directly; /bin/ps is setuid root and can.
        var fromPS: [Int32: (cpuNS: UInt64, rss: UInt64)]?
        var next: [Int32: Previous] = [:]
        next.reserveCapacity(pids.count)
        var samples: [ProcessSample] = []
        samples.reserveCapacity(pids.count)
        var unreadable = 0

        for pid in pids {
            var u = vitals_proc_usage_t()
            if vitals_proc_usage(pid, &u) != 0 {
                if fromPS == nil { fromPS = Self.psSnapshot() }
                guard let row = fromPS?[pid] else { unreadable += 1; continue }
                u.cpu_ns = row.cpuNS
                u.footprint = row.rss
            }
            let disk = u.disk_read &+ u.disk_written
            let gpuNS = gpuTimeByPID[pid] ?? 0
            let cur = Previous(cpuNS: u.cpu_ns, disk: disk, energy: u.energy_nj, gpuNS: gpuNS)
            next[pid] = cur

            let identity = identities[pid] ?? Self.identity(of: pid)
            identities[pid] = identity

            var cpu = 0.0, gpu = 0.0, diskRate = 0.0, watts = 0.0
            if elapsedNS > 0, let p = previous[pid] {
                let seconds = elapsedNS / 1e9
                cpu = Double(cur.cpuNS > p.cpuNS ? cur.cpuNS - p.cpuNS : 0) / elapsedNS * 100
                gpu = min(Double(cur.gpuNS > p.gpuNS ? cur.gpuNS - p.gpuNS : 0) / elapsedNS * 100, 100)
                diskRate = Double(cur.disk > p.disk ? cur.disk - p.disk : 0) / seconds
                watts = Double(cur.energy > p.energy ? cur.energy - p.energy : 0) / 1e9 / seconds
            }
            samples.append(ProcessSample(
                pid: pid, name: identity.name, app: identity.app, path: identity.path,
                cpu: cpu, gpu: gpu, memory: u.footprint, diskBytesPerSecond: diskRate, watts: watts
            ))
        }

        // Forget processes that have gone, so a reused pid gets a fresh name.
        previous = next
        identities = identities.filter { next[$0.key] != nil }
        unreadableCount = unreadable
        return samples
    }

    static func allPIDs() -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 64)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return [] }
        return Array(pids.prefix(Int(n))).filter { $0 >= 0 }
    }

    private static func identity(of pid: Int32) -> Identity {
        let path = pathOf(pid)
        let name = nameOf(pid, path: path)

        // A WebKit page or XPC helper counts toward the app macOS holds
        // responsible for it (Safari, Mail, ...), as in Activity Monitor.
        var app = appName(forPath: path) ?? name
        let owner = vitals_responsible_pid(pid)
        if owner > 0, owner != pid {
            let ownerPath = pathOf(owner)
            app = appName(forPath: ownerPath) ?? nameOf(owner, path: ownerPath)
        }
        return Identity(name: name, app: app, path: path)
    }

    private static func pathOf(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    private static func nameOf(_ pid: Int32, path: String?) -> String {
        if pid == 0 { return "kernel_task" }
        var buf = [CChar](repeating: 0, count: 256)
        let name = proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
        if !name.isEmpty { return name }
        return path.map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)"
    }

    /// pid -> (CPU time so far, resident memory) for every process, from /bin/ps.
    static func psSnapshot() -> [Int32: (cpuNS: UInt64, rss: UInt64)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-A", "-o", "pid=,time=,rss="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [:] }

        var out: [Int32: (cpuNS: UInt64, rss: UInt64)] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 3, let pid = Int32(f[0]), let secs = parseCPUTime(String(f[1])), let rssKB = UInt64(f[2]) else { continue }
            out[pid] = (UInt64(secs * 1e9), rssKB * 1024)
        }
        return out
    }

    /// ps's TIME column: "[[dd-]hh:]mm:ss.cc" with minutes allowed past 59.
    static func parseCPUTime(_ s: String) -> Double? {
        var rest = Substring(s)
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let total = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return days * 86_400 + total
    }

    /// The outermost .app in a path: helpers nested inside an app's bundle
    /// count as that app.
    static func appName(forPath path: String?) -> String? {
        guard let path else { return nil }
        for component in path.split(separator: "/") where component.hasSuffix(".app") {
            return String(component.dropLast(4))
        }
        return nil
    }
}
