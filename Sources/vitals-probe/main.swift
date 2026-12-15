import Foundation
import VitalsCore

// Prints two seconds of readings, so deltas (CPU, GPU per app) are real.
let reader = SystemReader()
Thread.sleep(forTimeInterval: 2)
let s = reader.sample()
func f(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "—" }
print("CPU temp avg \(f(s.cpuTemp)) max \(f(s.cpuTempMax))  GPU temp avg \(f(s.gpuTemp)) max \(f(s.gpuTempMax))  sensors \(s.sensors.count)")
for fan in s.fans { print("Fan \(fan.id): \(Int(fan.rpm)) rpm (min \(Int(fan.minRPM)) max \(Int(fan.maxRPM)))") }
print("Power \(f(s.systemPower)) W  thermal \(s.thermalState.label)  load \(s.loadAverage.map { String(format: "%.2f", $0) })")
print("CPU total \(f(s.cpu.total))% (user \(f(s.cpu.user)) sys \(f(s.cpu.system)))  cores: " + s.cpu.cores.map { "\($0.kind.rawValue)\(Int($0.total))" }.joined(separator: " "))
print("GPU device \(f(s.gpu?.device))% renderer \(f(s.gpu?.renderer)) tiler \(f(s.gpu?.tiler))")
let gb = 1_073_741_824.0
print(String(format: "Memory used %.1f / %.1f GB, compressed %.1f, swap %.1f, pressure %@", Double(s.memory.used)/gb, Double(s.memory.total)/gb, Double(s.memory.compressed)/gb, Double(s.memory.swapUsed)/gb, s.memory.pressure.label))
print("Processes read \(s.processes.count), unreadable \(s.unreadableProcesses)")
for a in s.processes.groupedByApp().sorted(by: { $0.cpu + $0.gpu > $1.cpu + $1.gpu }).prefix(10) {
    print(String(format: "  %-34@ cpu %6.1f%%  gpu %5.1f%%  mem %6.0f MB  disk %6.1f MB/s  %5.2f W  (%d procs)", a.app as NSString, a.cpu, a.gpu, Double(a.memory)/1e6, a.diskBytesPerSecond/1e6, a.watts, a.processCount))
}
print("Insights:"); for i in Insights.explain(s) { print("  -", i.text) }
if CommandLine.arguments.contains("--sensors") { for t in s.sensors { print("  ", t.group.rawValue, t.name, f(t.celsius)) } }
