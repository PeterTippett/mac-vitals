import SwiftUI
import VitalsCore

struct IncidentsView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Every stretch where the Mac stayed under heavy load for \(Int(monitor.thresholds.sustainSeconds)) seconds or more is recorded here with what was using it — so you can see what keeps causing it. Change what counts in Settings (⌘,).")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if monitor.incidents.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal").font(.largeTitle).foregroundStyle(.green)
                        Text("No high-load stretches yet. Leave Mac Vitals running in the menu bar and they'll be caught.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    RepeatOffenders(incidents: monitor.incidents)
                    ForEach(monitor.incidents) { i in
                        IncidentCard(incident: i, active: i.id == monitor.activeIncidentID)
                    }
                    HStack {
                        Spacer()
                        Button("Clear log…", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .padding(20)
        }
        .confirmationDialog("Clear the high-load log?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { monitor.clearIncidents() }
        } message: {
            Text("All recorded incidents are removed. This can't be undone.")
        }
    }
}

/// Which apps show up at the top of incident after incident.
struct RepeatOffenders: View {
    let incidents: [Incident]

    struct Row: Identifiable {
        let app: String
        let topCount: Int
        let appearances: Int
        let avgCPU: Double
        var id: String { app }
    }

    var body: some View {
        let rows = Self.rank(incidents)
        VStack(alignment: .leading, spacing: 8) {
            Text("Repeat offenders").font(.title3.bold())
            Text("\(incidents.count) incident\(incidents.count == 1 ? "" : "s") · \(Fmt.duration(incidents.reduce(0) { $0 + $1.duration })) under heavy load in total")
                .font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("App")
                    Text("Top cause")
                    Text("Involved in")
                    Text("Avg CPU while involved")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(rows.prefix(6)) { r in
                    GridRow {
                        Text(r.app).bold()
                        Text("\(r.topCount)×").monospacedDigit()
                        Text("\(r.appearances) of \(incidents.count)").monospacedDigit()
                        Text(Fmt.pct1(r.avgCPU) + "%").monospacedDigit()
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }

    static func rank(_ incidents: [Incident]) -> [Row] {
        var top: [String: Int] = [:]
        var seen: [String: Int] = [:]
        var cpu: [String: Double] = [:]
        for i in incidents {
            if let first = i.culprits.first { top[first.app, default: 0] += 1 }
            // "Involved" = a meaningful share: at least a quarter of a core.
            for c in i.culprits where c.avgCPU >= 25 || c.avgGPU >= 10 {
                seen[c.app, default: 0] += 1
                cpu[c.app, default: 0] += c.avgCPU
            }
        }
        return seen.keys.map { app in
            Row(app: app, topCount: top[app] ?? 0, appearances: seen[app] ?? 0,
                avgCPU: (cpu[app] ?? 0) / Double(max(seen[app] ?? 1, 1)))
        }
        .sorted { ($0.topCount, $0.appearances) > ($1.topCount, $1.appearances) }
    }
}

struct IncidentCard: View {
    let incident: Incident
    let active: Bool

    var body: some View {
        let i = incident
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: active ? "flame.fill" : "flame").foregroundStyle(active ? .red : .orange)
                Text(i.start.formatted(date: .abbreviated, time: .standard)).bold()
                Text(active ? "happening now · \(Fmt.duration(i.duration))" : "lasted \(Fmt.duration(i.duration))")
                    .foregroundStyle(.secondary)
                Spacer()
                ForEach(i.reasons, id: \.self) { r in
                    Text(r)
                        .font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.2)))
                }
            }

            HStack(spacing: 18) {
                Peak(label: "CPU load", value: Fmt.pct(i.peakCPULoad))
                Peak(label: "GPU load", value: Fmt.pct(i.peakGPULoad))
                Peak(label: "CPU temp", value: Fmt.temp(i.peakCPUTemp))
                Peak(label: "GPU temp", value: Fmt.temp(i.peakGPUTemp))
                Peak(label: "Fan", value: i.peakFanRPM > 0 ? Fmt.rpm(i.peakFanRPM) : "—")
                Peak(label: "Power", value: i.peakPower > 0 ? Fmt.watts(i.peakPower) : "—")
                if i.throttled {
                    Label("macOS throttled", systemImage: "tortoise.fill").foregroundStyle(.red).font(.caption.bold())
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("What was using it").gridColumnAlignment(.leading)
                    Text("avg CPU")
                    Text("avg GPU")
                    Text("peak memory")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(i.culprits.prefix(5)) { c in
                    GridRow {
                        Text(c.app)
                        Text(Fmt.pct1(c.avgCPU) + "%").monospacedDigit()
                        Text(Fmt.pct1(c.avgGPU) + "%").monospacedDigit()
                        Text(Fmt.bytes(c.peakMemory)).monospacedDigit()
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color.red.opacity(0.08) : Color.clear))
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

private struct Peak: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("peak " + label).font(.caption2).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}
