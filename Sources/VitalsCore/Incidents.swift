import Foundation

/// When a stretch of load counts as a high-load incident.
public struct Thresholds: Codable, Hashable, Sendable {
    public var cpuLoad: Double = 85        // % of the whole machine
    public var gpuLoad: Double = 85
    public var temperature: Double = 95    // hottest CPU or GPU sensor, °C
    public var sustainSeconds: Double = 20 // must stay hot this long to count
    public var calmSeconds: Double = 15    // and cool this long to end

    public init() {}
}

public struct Culprit: Codable, Hashable, Identifiable, Sendable {
    public var app: String
    public var avgCPU: Double   // 100 = one core, averaged over the incident
    public var avgGPU: Double
    public var peakMemory: UInt64
    public var id: String { app }
}

public struct Incident: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Date
    public var end: Date?
    /// When it was last seen still going; closes an incident left open by a quit.
    public var lastSeen: Date?
    public var reasons: [String] = []
    public var peakCPULoad: Double = 0
    public var peakGPULoad: Double = 0
    public var peakCPUTemp: Double = 0
    public var peakGPUTemp: Double = 0
    public var peakFanRPM: Double = 0
    public var peakPower: Double = 0
    public var throttled = false
    public var culprits: [Culprit] = []

    public var duration: TimeInterval { (end ?? Date()).timeIntervalSince(start) }
}

/// Watches snapshots and records sustained high load with what caused it.
public final class IncidentTracker {
    public enum Event { case started(Incident), updated(Incident), ended(Incident) }

    public var thresholds: Thresholds

    private var candidateStart: Date?
    private var lastHot: Date?
    private var active: Incident?
    private var reasons: [String] = []
    private var cpuSeconds: [String: Double] = [:]
    private var gpuSeconds: [String: Double] = [:]
    private var peakMemory: [String: UInt64] = [:]
    private var observed: TimeInterval = 0
    private var peaks = Incident(start: Date())

    public init(thresholds: Thresholds = Thresholds()) { self.thresholds = thresholds }

    /// Why this snapshot counts as hot; empty when it does not.
    public func hotReasons(_ s: Snapshot) -> [String] {
        var r: [String] = []
        if s.cpu.total >= thresholds.cpuLoad { r.append("CPU ≥ \(Int(thresholds.cpuLoad))%") }
        if let g = s.gpu, g.device >= thresholds.gpuLoad { r.append("GPU ≥ \(Int(thresholds.gpuLoad))%") }
        if let t = s.cpuTempMax, t >= thresholds.temperature { r.append("CPU ≥ \(Int(thresholds.temperature))°C") }
        if let t = s.gpuTempMax, t >= thresholds.temperature { r.append("GPU ≥ \(Int(thresholds.temperature))°C") }
        if s.thermalState == .serious || s.thermalState == .critical { r.append("macOS throttling") }
        if s.memory.pressure == .critical { r.append("Memory pressure critical") }
        return r
    }

    public func ingest(_ s: Snapshot, interval: TimeInterval) -> Event? {
        let now = s.date
        let hot = hotReasons(s)

        if !hot.isEmpty {
            lastHot = now
            if active == nil && candidateStart == nil { reset(start: now) }
            for r in hot where !reasons.contains(r) { reasons.append(r) }
        }

        if active != nil || candidateStart != nil { accumulate(s, interval: interval) }

        if var incident = active {
            if let lastHot, now.timeIntervalSince(lastHot) >= thresholds.calmSeconds {
                incident = finish(incident, end: lastHot)
                active = nil
                candidateStart = nil
                return .ended(incident)
            }
            incident = finish(incident, end: nil)
            active = incident
            return .updated(incident)
        }

        if let start = candidateStart {
            if let lastHot, now.timeIntervalSince(lastHot) > 5 {
                candidateStart = nil   // a blip, not an incident
                return nil
            }
            if now.timeIntervalSince(start) >= thresholds.sustainSeconds {
                let incident = finish(Incident(start: start), end: nil)
                active = incident
                return .started(incident)
            }
        }
        return nil
    }

    private func reset(start: Date) {
        candidateStart = start
        reasons = []
        cpuSeconds = [:]
        gpuSeconds = [:]
        peakMemory = [:]
        observed = 0
        peaks = Incident(start: start)
    }

    private func accumulate(_ s: Snapshot, interval: TimeInterval) {
        observed += interval
        for app in s.processes.groupedByApp() {
            cpuSeconds[app.app, default: 0] += app.cpu * interval
            gpuSeconds[app.app, default: 0] += app.gpu * interval
            peakMemory[app.app] = max(peakMemory[app.app] ?? 0, app.memory)
        }
        peaks.peakCPULoad = max(peaks.peakCPULoad, s.cpu.total)
        peaks.peakGPULoad = max(peaks.peakGPULoad, s.gpu?.device ?? 0)
        peaks.peakCPUTemp = max(peaks.peakCPUTemp, s.cpuTempMax ?? 0)
        peaks.peakGPUTemp = max(peaks.peakGPUTemp, s.gpuTempMax ?? 0)
        peaks.peakFanRPM = max(peaks.peakFanRPM, s.fanRPMMax ?? 0)
        peaks.peakPower = max(peaks.peakPower, s.systemPower ?? 0)
        if s.thermalState == .serious || s.thermalState == .critical { peaks.throttled = true }
    }

    private func finish(_ incident: Incident, end: Date?) -> Incident {
        var i = incident
        i.end = end
        i.reasons = reasons
        i.peakCPULoad = peaks.peakCPULoad
        i.peakGPULoad = peaks.peakGPULoad
        i.peakCPUTemp = peaks.peakCPUTemp
        i.peakGPUTemp = peaks.peakGPUTemp
        i.peakFanRPM = peaks.peakFanRPM
        i.peakPower = peaks.peakPower
        i.throttled = peaks.throttled
        let span = max(observed, 1)
        i.culprits = cpuSeconds.keys
            .map { app in
                Culprit(app: app,
                        avgCPU: (cpuSeconds[app] ?? 0) / span,
                        avgGPU: (gpuSeconds[app] ?? 0) / span,
                        peakMemory: peakMemory[app] ?? 0)
            }
            .sorted { ($0.avgCPU + $0.avgGPU) > ($1.avgCPU + $1.avgGPU) }
            .prefix(8)
            .map { $0 }
        return i
    }
}
