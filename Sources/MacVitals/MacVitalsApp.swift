import SwiftUI
import AppKit
import VitalsCore

@main
struct MacVitalsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = Monitor.shared

    var body: some Scene {
        Window("Mac Vitals", id: "main") {
            ContentView()
                .environmentObject(monitor)
                .frame(minWidth: 900, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 820)

        MenuBarExtra {
            MenuPanel()
                .environmentObject(monitor)
        } label: {
            MenuLabel(snapshot: monitor.latest, hot: monitor.activeIncidentID != nil)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(monitor)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window leaves the menu bar item running and still watching.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { Monitor.shared.saveNow() }
}

struct MenuLabel: View {
    let snapshot: Snapshot
    let hot: Bool

    var body: some View {
        let cpu = Fmt.pct(snapshot.cpu.total)
        let temp = Fmt.temp(snapshot.cpuTempMax)
        HStack(spacing: 3) {
            Image(systemName: hot ? "flame.fill" : "cpu")
            Text("\(cpu) \(temp)")
                .monospacedDigit()
        }
    }
}
