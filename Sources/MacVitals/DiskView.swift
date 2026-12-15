import SwiftUI
import AppKit
import VitalsCore

/// Runs scans and cleanups off the main thread. Shared, so one keeps going
/// when the window closes.
@MainActor
final class DiskCleanup: ObservableObject {
    static let shared = DiskCleanup()

    @Published private(set) var items: [CleanupItem] = []
    @Published private(set) var status: String?      // set while working
    @Published private(set) var scannedAt: Date?
    @Published private(set) var lastResult: CleanupResult?
    @Published var selected: Set<String> = []
    @Published var openRequested = false
    @Published var days: Int {
        didSet { UserDefaults.standard.set(days, forKey: "cleanupDays"); selectDefaults() }
    }

    private init() {
        let saved = UserDefaults.standard.integer(forKey: "cleanupDays")
        days = saved > 0 ? saved : 3
    }

    var working: Bool { status != nil }

    func canClean(_ i: CleanupItem) -> Bool { i.blocked == nil && i.isIdle(days: days) }
    func items(in c: CleanupCategory) -> [CleanupItem] { items.filter { $0.category == c } }
    var chosen: [CleanupItem] { items.filter { selected.contains($0.id) && canClean($0) } }

    func select(_ list: [CleanupItem], _ on: Bool) {
        let ids = list.filter(canClean).map(\.id)
        if on { selected.formUnion(ids) } else { selected.subtract(ids) }
    }

    private func selectDefaults() {
        selected = Set(items.filter { $0.category.selectedByDefault && canClean($0) }.map(\.id))
    }

    func scan() {
        guard !working else { return }
        status = "Starting…"
        lastResult = nil
        Task { await runScan() }
    }

    private func runScan() async {
        let found = await Task.detached(priority: .userInitiated) {
            DiskCleaner().scan { text in Task { @MainActor in DiskCleanup.shared.note(text) } }
        }.value
        items = found
        scannedAt = Date()
        selectDefaults()
        status = nil
    }

    func clean() {
        let list = chosen, days = days
        guard !working, !list.isEmpty else { return }
        status = "Starting…"
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                DiskCleaner().clean(list, idleDays: days) { n, item in
                    Task { @MainActor in DiskCleanup.shared.note("Clearing \(n + 1) of \(list.count): \(item.name)") }
                }
            }.value
            lastResult = result
            let gone = Set(result.cleaned.map(\.id))
            items.removeAll { gone.contains($0.id) }
            selected.subtract(gone)
            status = nil
        }
    }

    private func note(_ text: String) { if working { status = text } }
}

struct DiskView: View {
    @EnvironmentObject var monitor: Monitor
    @ObservedObject private var cleanup = DiskCleanup.shared
    @State private var confirming = false
    @State private var expanded: Set<CleanupCategory> = []

    var body: some View {
        let disk = monitor.latest.disk
        let total = cleanup.chosen.reduce(UInt64(0)) { $0 + $1.bytes }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(Fmt.disk(disk.free)) free").font(.title.bold()).foregroundStyle(Heat.disk(disk.level))
                        Text("of \(Fmt.disk(disk.total))").foregroundStyle(.secondary)
                        Spacer()
                        Button(cleanup.scannedAt == nil ? "Scan" : "Scan again") { cleanup.scan() }.disabled(cleanup.working)
                    }
                    Meter(value: disk.usedFraction, color: Heat.disk(disk.level), height: 10)
                    if let status = cleanup.status {
                        HStack { ProgressView().controlSize(.small); Text(status).lineLimit(1).truncationMode(.middle) }
                    } else if cleanup.scannedAt == nil {
                        Text("Scan to find files that builds, installs and tools make again. A scan can take a few minutes and deletes nothing.")
                            .foregroundStyle(.secondary)
                    }
                    if let r = cleanup.lastResult { ResultText(result: r) }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))

                if cleanup.scannedAt != nil {
                    HStack {
                        Picker("Only what has not been used for", selection: $cleanup.days) {
                            ForEach([1, 3, 7, 14, 30], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                        }
                        .fixedSize()
                        Spacer()
                        Button("Delete \(Fmt.disk(total))…", role: .destructive) { confirming = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(cleanup.chosen.isEmpty)
                    }
                    .disabled(cleanup.working)

                    ForEach(CleanupCategory.allCases) { c in
                        let list = cleanup.items(in: c)
                        if !list.isEmpty { category(c, list) }
                    }
                    .disabled(cleanup.working)

                    Text("In a project, only folders that git ignores and tracks nothing in are listed. Sizes are the least you get back, because copies can share space.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .confirmationDialog("Delete \(cleanup.chosen.count) items for good?", isPresented: $confirming) {
            Button("Delete \(Fmt.disk(total))", role: .destructive) { cleanup.clean() }
        } message: {
            Text(confirmation)
        }
    }

    private var confirmation: String {
        let kinds = CleanupCategory.allCases.filter { c in cleanup.chosen.contains { $0.category == c } }
        return "They do not go to the Trash and cannot be put back.\n\n"
            + kinds.map { "\($0.title): \($0.explanation)" }.joined(separator: "\n\n")
    }

    @ViewBuilder
    private func category(_ c: CleanupCategory, _ list: [CleanupItem]) -> some View {
        let ready = list.filter(cleanup.canClean)
        let held = list.count - ready.count
        let picked = ready.filter { cleanup.selected.contains($0.id) }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Toggle(isOn: Binding(get: { picked > 0 && picked == ready.count }, set: { cleanup.select(list, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.headline)
                        Text(c.explanation).font(.caption).foregroundStyle(.secondary)
                        Text("\(picked) of \(ready.count) selected" + (held > 0 ? " · \(held) left alone (in use or recent)" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(ready.isEmpty)
                Spacer()
                Text(Fmt.disk(ready.reduce(0) { $0 + $1.bytes })).font(.title3.bold()).monospacedDigit()
                Button {
                    if expanded.remove(c) == nil { expanded.insert(c) }
                } label: {
                    Image(systemName: expanded.contains(c) ? "chevron.down" : "chevron.right").frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(expanded.contains(c) ? "Hide items" : "Show items")
            }
            if expanded.contains(c) {
                Divider()
                LazyVStack(spacing: 4) { ForEach(list) { row($0) } }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }

    private func row(_ i: CleanupItem) -> some View {
        let can = cleanup.canClean(i)
        return HStack {
            Toggle(isOn: Binding(get: { can && cleanup.selected.contains(i.id) }, set: { cleanup.select([i], $0) })) {
                Text(i.name).lineLimit(1).truncationMode(.middle).help(i.path)
            }
            .disabled(!can)
            Spacer()
            Group {
                if let why = i.blocked { Text(why) }
                else if i.category != .toolCaches, let used = i.lastUsed { Text("used \(used, format: .relative(presentation: .named))") }
            }
            .font(.caption).foregroundStyle(.secondary)
            Text(Fmt.disk(i.bytes)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show in Finder")
        }
        .font(.callout)
    }
}

private struct ResultText: View {
    let result: CleanupResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Freed \(Fmt.disk(result.freed)). Cleared \(result.cleaned.count) items.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if !result.skipped.isEmpty {
                DisclosureGroup("\(result.skipped.count) left alone") {
                    ForEach(result.skipped, id: \.item.id) { s in
                        Text("\(s.item.name): \(s.reason)").font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
