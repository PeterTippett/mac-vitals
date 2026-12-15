import SwiftUI
import VitalsCore

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case processes = "What's using it"
    case incidents = "High-load log"
    case disk = "Disk space"
    case sensors = "Sensor health"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .processes: return "list.bullet.rectangle"
        case .incidents: return "flame"
        case .disk: return "internaldrive"
        case .sensors: return "thermometer.medium"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var section: Section? = .overview
    @StateObject private var cleanup = DiskCleanup.shared

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { s in
                Label {
                    HStack {
                        Text(s.rawValue)
                        Spacer()
                        if s == .disk, monitor.latest.disk.level != .ok {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Heat.disk(monitor.latest.disk.level))
                        }
                        if s == .incidents, !monitor.incidents.isEmpty {
                            Text("\(monitor.incidents.count)")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 6)
                                .background(Capsule().fill(monitor.activeIncidentID != nil ? Color.red.opacity(0.8) : Color.secondary.opacity(0.25)))
                        }
                    }
                } icon: {
                    Image(systemName: s.icon)
                }
                .tag(s)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            Group {
                if !monitor.started {
                    ProgressView("Reading sensors…")
                } else {
                    switch section ?? .overview {
                    case .overview: OverviewView(section: $section)
                    case .processes: ProcessesView()
                    case .incidents: IncidentsView()
                    case .disk: DiskView()
                    case .sensors: SensorsView()
                    }
                }
            }
            .navigationTitle((section ?? .overview).rawValue)
        }
        .onChange(of: cleanup.openRequested, initial: true) { _, open in
            if open { section = .disk; cleanup.openRequested = false }
        }
    }
}
