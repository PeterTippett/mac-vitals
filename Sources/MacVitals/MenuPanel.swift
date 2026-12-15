import SwiftUI
import VitalsCore

struct MenuPanel: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = monitor.latest
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Row(label: "CPU", value: Fmt.pct(s.cpu.total), color: Heat.load(s.cpu.total))
                    Row(label: "CPU temp", value: Fmt.temp(s.cpuTempMax), color: Heat.temp(s.cpuTempMax))
                }
                GridRow {
                    Row(label: "GPU", value: Fmt.pct(s.gpu?.device), color: Heat.load(s.gpu?.device))
                    Row(label: "GPU temp", value: Fmt.temp(s.gpuTempMax), color: Heat.temp(s.gpuTempMax))
                }
                GridRow {
                    Row(label: "Memory", value: s.memory.pressure.label, color: Heat.pressure(s.memory.pressure))
                    Row(label: "Power", value: Fmt.watts(s.systemPower), color: .primary)
                }
                GridRow {
                    Row(label: "Disk free", value: Fmt.disk(s.disk.free), color: Heat.disk(s.disk.level))
                    Button("Clean up…") {
                        DiskCleanup.shared.openRequested = true
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    .controlSize(.small)
                }
                ForEach(s.fans) { f in
                    GridRow {
                        Row(label: "Fan \(f.id + 1)", value: Fmt.rpm(f.rpm), color: Heat.load(f.fraction * 100))
                        Meter(value: f.fraction, color: Heat.load(f.fraction * 100))
                    }
                }
            }

            Divider()
            Text("Top right now").font(.caption).foregroundStyle(.secondary)
            ForEach(s.processes.groupedByApp().sorted { $0.cpu + $0.gpu > $1.cpu + $1.gpu }.prefix(5)) { a in
                HStack {
                    Text(a.app).lineLimit(1)
                    Spacer()
                    Text("\(Fmt.pct1(a.cpu))% CPU").monospacedDigit().foregroundStyle(.secondary)
                    if a.gpu >= 1 { Text("\(Fmt.pct1(a.gpu))% GPU").monospacedDigit().foregroundStyle(.secondary) }
                }
                .font(.callout)
            }

            if let first = monitor.insights.first, first.id != "calm" {
                Divider()
                let (icon, color) = Heat.insight(first.level)
                HStack(alignment: .top) {
                    Image(systemName: icon).foregroundStyle(color)
                    Text(first.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()
            HStack {
                Button("Open Mac Vitals") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}

private struct Row: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().bold().foregroundStyle(color)
        }
        .frame(width: 135)
    }
}
