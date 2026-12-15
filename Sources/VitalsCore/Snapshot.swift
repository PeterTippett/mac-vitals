import Foundation

/// One reading of the whole machine.
public struct Snapshot: Sendable {
    public var date = Date()
    public var sensors: [TempSensor] = []
    public var fans: [Fan] = []
    public var systemPower: Double?
    public var cpu = CPULoad()
    public var gpu: GPULoad?
    public var memory = MemoryStats()
    public var disk = DiskSpace()
    public var loadAverage: [Double] = []
    public var thermalState: ProcessInfo.ThermalState = .nominal
    public var processes: [ProcessSample] = []
    public var unreadableProcesses = 0

    public var cpuTemp: Double? { sensors.average(.cpu) }
    public var cpuTempMax: Double? { sensors.hottest(.cpu) }
    public var gpuTemp: Double? { sensors.average(.gpu) }
    public var gpuTempMax: Double? { sensors.hottest(.gpu) }
    public var fanRPMMax: Double? { fans.map(\.rpm).max() }

    public init() {}
}

public extension ProcessInfo.ThermalState {
    var label: String {
        switch self {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Throttling"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}

/// Reads everything. Use from one queue only.
public final class SystemReader {
    private let sensors = SensorReader()
    private let cpu = CPUReader()
    private let gpu = GPUReader()
    private let processes = ProcessReader()

    public init() {
        // Prime the delta-based readers so the first real sample has a baseline.
        _ = processes.read(gpuTimeByPID: gpu.read().gpuTimeByPID)
    }

    public func sample() -> Snapshot {
        var s = Snapshot()
        s.sensors = sensors.temperatures()
        s.fans = sensors.fans()
        s.systemPower = sensors.systemPower()
        s.cpu = cpu.read()
        let g = gpu.read()
        s.gpu = g.load
        s.processes = processes.read(gpuTimeByPID: g.gpuTimeByPID)
        s.unreadableProcesses = processes.unreadableCount
        s.memory = MemoryReader.read()
        s.disk = DiskSpace.read()
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) == 3 { s.loadAverage = load }
        s.thermalState = ProcessInfo.processInfo.thermalState
        return s
    }
}
