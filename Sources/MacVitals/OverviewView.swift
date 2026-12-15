import SwiftUI
import Charts
import VitalsCore

struct OverviewView: View {
    @EnvironmentObject var monitor: Monitor
    @Binding var section: Section?
    @AppStorage("chartMinutes") private var minutes = 5

    var body: some View {
        let s = monitor.latest
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                InsightsBox(insights: monitor.insights, incidentActive: monitor.activeIncidentID != nil) {
                    section = .incidents
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                    Tile(title: "CPU temperature", value: Fmt.temp(s.cpuTemp), color: Heat.temp(s.cpuTempMax),
                         detail: "hottest core \(Fmt.temp(s.cpuTempMax))", icon: "cpu")
                    Tile(title: "GPU temperature", value: Fmt.temp(s.gpuTemp), color: Heat.temp(s.gpuTempMax),
                         detail: "hottest \(Fmt.temp(s.gpuTempMax))", icon: "square.stack.3d.up")
                    ForEach(s.fans) { fan in
                        Tile(title: "Fan \(fan.id + 1)", value: Fmt.rpm(fan.rpm), color: Heat.load(fan.fraction * 100),
                             detail: String(format: "%.0f%% of max (%.0f)", fan.fraction * 100, fan.maxRPM), icon: "fanblades",
                             meter: fan.fraction)
                    }
                    if s.fans.isEmpty {
                        Tile(title: "Fans", value: "None", color: .secondary, detail: "this Mac has no fan", icon: "fanblades")
                    }
                    Tile(title: "CPU load", value: Fmt.pct(s.cpu.total), color: Heat.load(s.cpu.total),
                         detail: "apps \(Fmt.pct(s.cpu.user)) · system \(Fmt.pct(s.cpu.system))", icon: "speedometer",
                         meter: s.cpu.total / 100)
                    Tile(title: "GPU load", value: Fmt.pct(s.gpu?.device), color: Heat.load(s.gpu?.device),
                         detail: s.gpu.map { "render \(Fmt.pct($0.renderer)) · tiler \(Fmt.pct($0.tiler))" } ?? "",
                         icon: "display", meter: (s.gpu?.device ?? 0) / 100)
                    Tile(title: "Memory", value: Fmt.bytes(s.memory.used), color: Heat.pressure(s.memory.pressure),
                         detail: "of \(Fmt.bytes(s.memory.total)) · pressure \(s.memory.pressure.label.lowercased()) · swap \(Fmt.bytes(s.memory.swapUsed))",
                         icon: "memorychip", meter: s.memory.usedFraction)
                    Button { section = .disk } label: {
                        Tile(title: "Disk space", value: Fmt.disk(s.disk.free), color: Heat.disk(s.disk.level),
                             detail: "free of \(Fmt.disk(s.disk.total)) · click to clean up", icon: "internaldrive",
                             meter: s.disk.usedFraction)
                    }
                    .buttonStyle(.plain)
                    Tile(title: "Power draw", value: Fmt.watts(s.systemPower), color: Heat.load((s.systemPower ?? 0) / 1.2),
                         detail: "whole Mac", icon: "bolt")
                    Tile(title: "Thermal state", value: s.thermalState.label, color: Heat.thermal(s.thermalState),
                         detail: s.loadAverage.count == 3 ? String(format: "load avg %.1f · %.1f · %.1f", s.loadAverage[0], s.loadAverage[1], s.loadAverage[2]) : "",
                         icon: "thermometer.sun")
                }

                HStack {
                    Text("History").font(.title3.bold())
                    Spacer()
                    Picker("", selection: $minutes) {
                        Text("2 min").tag(2)
                        Text("5 min").tag(5)
                        Text("15 min").tag(15)
                        Text("30 min").tag(30)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 280)
                }

                let points = monitor.history.filter { $0.date >= Date().addingTimeInterval(-Double(minutes) * 60) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    HistoryChart(title: "Temperature °C", points: points, series: [
                        ("CPU avg", { $0.cpuTemp }),
                        ("CPU hottest", { $0.cpuTempMax }),
                        ("GPU", { $0.gpuTemp }),
                    ], domain: nil)
                    HistoryChart(title: "Load %", points: points, series: [
                        ("CPU", { $0.cpuLoad }),
                        ("GPU", { $0.gpuLoad }),
                        ("Memory used", { $0.memoryUsed }),
                    ], domain: 0...100)
                    HistoryChart(title: "Fan speed rpm", points: points, series: (0..<s.fans.count).map { i in
                        ("Fan \(i + 1)", { p in i < p.fans.count ? p.fans[i] : nil })
                    }, domain: nil)
                    HistoryChart(title: "Power W", points: points, series: [
                        ("Whole Mac", { $0.power }),
                    ], domain: nil)
                }

                CoresView(cores: s.cpu.cores)

                TopAppsView(apps: Array(s.processes.groupedByApp().sorted { $0.cpu + $0.gpu > $1.cpu + $1.gpu }.prefix(8)),
                            coreCount: s.cpu.coreCount) {
                    section = .processes
                }
            }
            .padding(20)
        }
    }
}

struct InsightsBox: View {
    let insights: [Insight]
    let incidentActive: Bool
    let openLog: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if incidentActive {
                HStack {
                    Image(systemName: "flame.fill").foregroundStyle(.red)
                    Text("High load right now — being recorded in the log.").bold()
                    Spacer()
                    Button("Open log", action: openLog)
                }
            }
            ForEach(insights) { i in
                let (icon, color) = Heat.insight(i.level)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon).foregroundStyle(color)
                    Text(i.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

struct Tile: View {
    let title: String
    let value: String
    let color: Color
    let detail: String
    let icon: String
    var meter: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            if let meter { Meter(value: meter, color: color) }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

struct HistoryChart: View {
    struct Row: Identifiable {
        let date: Date
        let series: String
        let value: Double
        var id: String { "\(series)-\(date.timeIntervalSince1970)" }
    }

    let title: String
    let points: [HistoryPoint]
    let series: [(String, (HistoryPoint) -> Double?)]
    let domain: ClosedRange<Double>?

    var body: some View {
        let rows = series.flatMap { name, value in
            points.compactMap { p in value(p).map { Row(date: p.date, series: name, value: $0) } }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if rows.isEmpty {
                Text("Collecting…").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
            } else {
                let chart = Chart(rows) { r in
                    LineMark(x: .value("Time", r.date), y: .value(title, r.value))
                        .foregroundStyle(by: .value("Series", r.series))
                        .interpolationMethod(.monotone)
                }
                .chartLegend(position: .top, alignment: .leading)
                .frame(height: 160)
                if let domain {
                    chart.chartYScale(domain: domain)
                } else {
                    chart
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

struct CoresView: View {
    let cores: [CoreLoad]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CPU cores").font(.title3.bold())
                Spacer()
                HStack(spacing: 12) {
                    Label("apps", systemImage: "square.fill").foregroundStyle(.blue)
                    Label("system", systemImage: "square.fill").foregroundStyle(.red)
                }
                .font(.caption)
            }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(cores) { c in
                    VStack(spacing: 4) {
                        GeometryReader { geo in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                Rectangle().fill(.red).frame(height: geo.size.height * c.system / 100)
                                Rectangle().fill(.blue).frame(height: geo.size.height * c.user / 100)
                            }
                            .background(RoundedRectangle(cornerRadius: 3).fill(.quaternary))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                        .frame(height: 80)
                        Text("\(c.kind.rawValue)\(c.id + 1)").font(.caption2).foregroundStyle(.secondary)
                        Text(Fmt.pct(c.total)).font(.caption2.monospacedDigit())
                    }
                }
            }
            Text("E = efficiency cores (background work), P = performance cores. Both E cores pinned near 100% is normal; many P cores high means real load.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

struct TopAppsView: View {
    let apps: [AppUsage]
    let coreCount: Int
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Using the most right now").font(.title3.bold())
                Spacer()
                Button("See everything", action: showAll)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("App").gridColumnAlignment(.leading)
                    Text("CPU")
                    Text("")
                    Text("GPU")
                    Text("Memory")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(apps) { a in
                    GridRow {
                        Text(a.app).lineLimit(1)
                        Text(Fmt.pct1(a.cpu) + "%").monospacedDigit()
                        Meter(value: a.cpu / Double(max(coreCount, 1) * 100), color: Heat.load(a.cpu / Double(max(coreCount, 1))))
                            .frame(width: 160)
                        Text(Fmt.pct1(a.gpu) + "%").monospacedDigit()
                        Text(Fmt.bytes(a.memory)).monospacedDigit()
                    }
                }
            }
            Text("CPU here counts 100% per core, like Activity Monitor (this Mac has \(coreCount) cores, so \(coreCount * 100)% is everything). The bar shows its share of the whole chip.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}
