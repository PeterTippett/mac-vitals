import Foundation
import Combine
import VitalsCore

struct HistoryPoint: Identifiable {
    let date: Date
    let cpuTemp: Double?
    let cpuTempMax: Double?
    let gpuTemp: Double?
    let cpuLoad: Double
    let gpuLoad: Double?
    let fans: [Double]
    let power: Double?
    let memoryUsed: Double
    var id: Date { date }
}

/// Samples the machine on a background queue and publishes on the main thread.
/// Keeps running while the window is closed, so incidents are still caught.
final class Monitor: ObservableObject {
    static let shared = Monitor()

    @Published private(set) var latest = Snapshot()
    @Published private(set) var history: [HistoryPoint] = []
    @Published private(set) var insights: [Insight] = []
    @Published private(set) var incidents: [Incident] = []
    @Published private(set) var activeIncidentID: UUID?
    @Published private(set) var started = false
    /// Lowest and highest reading of each sensor since the app started
    /// (temperatures by sensor id, fans as "fan<n>", power as "power").
    @Published private(set) var seen: [String: ClosedRange<Double>] = [:]

    @Published var interval: Double {
        didSet {
            UserDefaults.standard.set(interval, forKey: "interval")
            schedule()
        }
    }

    @Published var thresholds: Thresholds {
        didSet {
            if let data = try? JSONEncoder().encode(thresholds) { UserDefaults.standard.set(data, forKey: "thresholds") }
            let t = thresholds
            queue.async { self.tracker.thresholds = t }
        }
    }

    static let historyWindow: TimeInterval = 30 * 60

    private let queue = DispatchQueue(label: "app.macvitals.sampler", qos: .utility)
    private var reader: SystemReader?
    private let tracker: IncidentTracker
    private var timer: DispatchSourceTimer?
    private var lastPersist = Date.distantPast

    private init() {
        let savedInterval = UserDefaults.standard.double(forKey: "interval")
        interval = savedInterval > 0 ? savedInterval : 2
        var t = Thresholds()
        if let data = UserDefaults.standard.data(forKey: "thresholds"),
           let saved = try? JSONDecoder().decode(Thresholds.self, from: data) { t = saved }
        thresholds = t
        tracker = IncidentTracker(thresholds: t)
        incidents = IncidentStore.load()

        queue.async {
            self.reader = SystemReader()
            DispatchQueue.main.async {
                self.started = true
                self.schedule()
            }
        }
    }

    private func schedule() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        let seconds = interval
        t.schedule(deadline: .now() + .milliseconds(300), repeating: seconds, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.tick(interval: seconds) }
        t.resume()
        timer = t
    }

    /// On the sampler queue.
    private func tick(interval: Double) {
        guard let reader else { return }
        let s = reader.sample()
        let event = tracker.ingest(s, interval: interval)
        let insights = Insights.explain(s)
        let point = HistoryPoint(
            date: s.date,
            cpuTemp: s.cpuTemp,
            cpuTempMax: s.cpuTempMax,
            gpuTemp: s.gpuTemp,
            cpuLoad: s.cpu.total,
            gpuLoad: s.gpu?.device,
            fans: s.fans.map(\.rpm),
            power: s.systemPower,
            memoryUsed: s.memory.usedFraction * 100
        )
        DispatchQueue.main.async {
            self.latest = s
            self.insights = insights
            self.recordSeen(s)
            self.history.append(point)
            let cutoff = s.date.addingTimeInterval(-Self.historyWindow)
            if let first = self.history.firstIndex(where: { $0.date >= cutoff }), first > 0 {
                self.history.removeFirst(first)
            }
            if let event { self.apply(event) }
        }
    }

    private func recordSeen(_ s: Snapshot) {
        var seen = self.seen
        func note(_ id: String, _ v: Double) {
            if let r = seen[id] { seen[id] = min(r.lowerBound, v)...max(r.upperBound, v) } else { seen[id] = v...v }
        }
        for t in s.sensors { note(t.id, t.celsius) }
        for f in s.fans { note("fan\(f.id)", f.rpm) }
        if let w = s.systemPower { note("power", w) }
        self.seen = seen
    }

    private func apply(_ event: IncidentTracker.Event) {
        switch event {
        case .started(let i):
            incidents.insert(i, at: 0)
            activeIncidentID = i.id
            persist(force: true)
        case .updated(var i):
            i.lastSeen = Date()
            if let idx = incidents.firstIndex(where: { $0.id == i.id }) { incidents[idx] = i }
            persist(force: false)
        case .ended(let i):
            if let idx = incidents.firstIndex(where: { $0.id == i.id }) { incidents[idx] = i }
            activeIncidentID = nil
            persist(force: true)
        }
    }

    private func persist(force: Bool) {
        guard force || Date().timeIntervalSince(lastPersist) > 15 else { return }
        lastPersist = Date()
        IncidentStore.save(incidents)
    }

    func clearIncidents() {
        incidents.removeAll { $0.id != activeIncidentID }
        IncidentStore.save(incidents)
    }

    func saveNow() { IncidentStore.save(incidents) }
}

/// Incidents kept across launches, newest first.
enum IncidentStore {
    static let limit = 500

    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacVitals", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("incidents.json")
    }

    static func load() -> [Incident] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var list = (try? decoder.decode([Incident].self, from: data)) ?? []
        // One left open by a quit or crash: close it where we last saw it.
        for i in list.indices where list[i].end == nil {
            list[i].end = list[i].lastSeen ?? list[i].start
        }
        return list
    }

    static func save(_ incidents: [Incident]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(Array(incidents.prefix(limit))) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
