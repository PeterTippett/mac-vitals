import SwiftUI
import ServiceManagement
import VitalsCore

struct SettingsView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            SwiftUI.Section("Sampling") {
                Picker("Read the sensors every", selection: $monitor.interval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                }
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }

            SwiftUI.Section("What counts as high load") {
                Slider(value: $monitor.thresholds.cpuLoad, in: 50...100, step: 5) {
                    Text("CPU load ≥ \(Int(monitor.thresholds.cpuLoad))%")
                }
                Slider(value: $monitor.thresholds.gpuLoad, in: 50...100, step: 5) {
                    Text("GPU load ≥ \(Int(monitor.thresholds.gpuLoad))%")
                }
                Slider(value: $monitor.thresholds.temperature, in: 70...105, step: 1) {
                    Text("Hottest sensor ≥ \(Int(monitor.thresholds.temperature))°C")
                }
                Slider(value: $monitor.thresholds.sustainSeconds, in: 5...120, step: 5) {
                    Text("For at least \(Int(monitor.thresholds.sustainSeconds)) s")
                }
                Slider(value: $monitor.thresholds.calmSeconds, in: 5...60, step: 5) {
                    Text("Ends after \(Int(monitor.thresholds.calmSeconds)) s calm")
                }
                Text("macOS throttling and critical memory pressure always count.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding()
    }
}
