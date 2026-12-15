import SwiftUI
import VitalsCore

struct ProcessesView: View {
    @EnvironmentObject var monitor: Monitor
    @AppStorage("groupByApp") private var groupByApp = true
    @State private var search = ""
    @State private var appSort = [KeyPathComparator(\AppUsage.cpu, order: .reverse)]
    @State private var procSort = [KeyPathComparator(\ProcessSample.cpu, order: .reverse)]

    private let rowLimit = 200

    var body: some View {
        let s = monitor.latest
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Picker("", selection: $groupByApp) {
                    Text("By app").tag(true)
                    Text("By process").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                Summary(snapshot: s)
                Spacer()
                TextField("Filter", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            .padding(12)

            if groupByApp {
                let rows = s.processes.groupedByApp()
                    .filter { search.isEmpty || $0.app.localizedCaseInsensitiveContains(search) }
                    .sorted(using: appSort)
                Table(Array(rows.prefix(rowLimit)), sortOrder: $appSort) {
                    TableColumn("App", value: \.app) { Text($0.app).lineLimit(1) }
                        .width(min: 180, ideal: 260)
                    TableColumn("% CPU", value: \.cpu) { Text(Fmt.pct1($0.cpu)).monospacedDigit() }
                        .width(70)
                    TableColumn("% GPU", value: \.gpu) { Text(Fmt.pct1($0.gpu)).monospacedDigit() }
                        .width(70)
                    TableColumn("Memory", value: \.memory) { Text(Fmt.bytes($0.memory)).monospacedDigit() }
                        .width(90)
                    TableColumn("Disk", value: \.diskBytesPerSecond) { Text(Fmt.rate($0.diskBytesPerSecond)).monospacedDigit() }
                        .width(90)
                    TableColumn("Power", value: \.watts) { Text($0.watts < 0.01 ? "—" : String(format: "%.2f W", $0.watts)).monospacedDigit() }
                        .width(70)
                    TableColumn("Processes", value: \.processCount) { Text("\($0.processCount)").monospacedDigit() }
                        .width(70)
                }
            } else {
                let rows = s.processes
                    .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.app.localizedCaseInsensitiveContains(search) }
                    .sorted(using: procSort)
                Table(Array(rows.prefix(rowLimit)), sortOrder: $procSort) {
                    TableColumn("Process", value: \.name) { p in
                        Text(p.name).lineLimit(1).help(p.path ?? p.name)
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn("App", value: \.app) { Text($0.app).lineLimit(1).foregroundStyle(.secondary) }
                        .width(min: 100, ideal: 150)
                    TableColumn("PID", value: \.pid) { Text("\($0.pid)").monospacedDigit().foregroundStyle(.secondary) }
                        .width(60)
                    TableColumn("% CPU", value: \.cpu) { Text(Fmt.pct1($0.cpu)).monospacedDigit() }
                        .width(65)
                    TableColumn("% GPU", value: \.gpu) { Text(Fmt.pct1($0.gpu)).monospacedDigit() }
                        .width(65)
                    TableColumn("Memory", value: \.memory) { Text(Fmt.bytes($0.memory)).monospacedDigit() }
                        .width(90)
                    TableColumn("Disk", value: \.diskBytesPerSecond) { Text(Fmt.rate($0.diskBytesPerSecond)).monospacedDigit() }
                        .width(90)
                    TableColumn("Power", value: \.watts) { Text($0.watts < 0.01 ? "—" : String(format: "%.2f W", $0.watts)).monospacedDigit() }
                        .width(70)
                }
            }

            Text("% CPU: 100 = one full core (\(s.cpu.coreCount) cores here). Helpers count toward the app that started them (a Safari tab is Safari). System processes show memory as resident size. Power is each process's own energy estimate.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }
}

private struct Summary: View {
    let snapshot: Snapshot

    var body: some View {
        HStack(spacing: 14) {
            Text("CPU \(Fmt.pct(snapshot.cpu.total))").foregroundStyle(Heat.load(snapshot.cpu.total))
            Text("GPU \(Fmt.pct(snapshot.gpu?.device))").foregroundStyle(Heat.load(snapshot.gpu?.device))
            Text("\(snapshot.processes.count) processes").foregroundStyle(.secondary)
        }
        .font(.callout.monospacedDigit())
    }
}
