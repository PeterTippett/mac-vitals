import Foundation

/// Where a reading sits against what is normal for that kind of sensor.
public enum HealthStatus: Int, Comparable, Sendable {
    case normal, warm, hot, critical

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warm: return "Warm"
        case .hot: return "Hot"
        case .critical: return "Too hot"
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// A scale with three boundaries: up to `normal` is fine, then warm, then hot,
/// and past `hot` is the danger zone. `scaleMin`/`scaleMax` are the ends of the bar.
public struct HealthRange: Sendable {
    public let scaleMin: Double
    public let normal: Double
    public let warm: Double
    public let hot: Double
    public let scaleMax: Double
    public let unit: String

    public func status(_ v: Double) -> HealthStatus {
        if v <= normal { return .normal }
        if v <= warm { return .warm }
        if v <= hot { return .hot }
        return .critical
    }

    /// 0...1 position on the bar.
    public func position(_ v: Double) -> Double {
        min(max((v - scaleMin) / (scaleMax - scaleMin), 0), 1)
    }
}

/// General guides for Apple Silicon Macs. Apple does not publish limits per
/// sensor; these follow how the chips behave and where macOS starts slowing
/// them down (around 100–105 °C for the CPU and GPU).
public extension SensorGroup {
    var range: HealthRange {
        switch self {
        case .cpu, .gpu:
            return HealthRange(scaleMin: 20, normal: 75, warm: 90, hot: 100, scaleMax: 110, unit: "°C")
        case .memory, .soc:
            return HealthRange(scaleMin: 20, normal: 75, warm: 90, hot: 100, scaleMax: 110, unit: "°C")
        case .ssd:
            return HealthRange(scaleMin: 20, normal: 55, warm: 65, hot: 75, scaleMax: 85, unit: "°C")
        case .battery:
            return HealthRange(scaleMin: 10, normal: 35, warm: 40, hot: 45, scaleMax: 60, unit: "°C")
        case .board:
            return HealthRange(scaleMin: 15, normal: 45, warm: 55, hot: 65, scaleMax: 80, unit: "°C")
        }
    }

    var guide: String {
        switch self {
        case .cpu:
            return "The CPU cores. 35–55° when idle; 70–90° under sustained heavy work is how Apple Silicon is designed to run. Near 100° macOS slows the cores to protect them."
        case .gpu:
            return "The graphics cores. 35–55° when idle; up to about 90° under games, video or many displays. Near 100° macOS slows the GPU."
        case .memory:
            return "The memory packaged next to the chip. It follows the chip's temperature; same ranges as the CPU."
        case .soc:
            return "Other parts of the chip (power management, media engines, interconnect). Same ranges as the CPU."
        case .ssd:
            return "The SSD. Usually 30–50°. Above about 70° it slows its own writes to cool down."
        case .battery:
            return "The battery. Best at 20–35°. Above 45° it ages faster; macOS will hold off charging when it gets hot."
        case .board:
            return "Sensors around the case, air intake and palm rests. These follow the room and how hard the fans are pushing."
        }
    }
}

public enum PowerGuide {
    /// Whole-Mac draw in watts. Light work sits under 30 W on Apple Silicon
    /// laptops; the biggest chips can briefly pull 90 W+.
    public static let range = HealthRange(scaleMin: 0, normal: 30, warm: 60, hot: 90, scaleMax: 140, unit: "W")
    public static let guide = "Everything the Mac is drawing. Under 30 W is everyday work; 30–60 W is busy; above 90 W is the chip flat out (the 16-inch's charger gives 140 W)."
}

public extension Fan {
    /// Fans are judged by how close they are to their top speed.
    var range: HealthRange {
        HealthRange(scaleMin: 0, normal: maxRPM * 0.5, warm: maxRPM * 0.75, hot: maxRPM * 0.95, scaleMax: maxRPM, unit: "rpm")
    }

    static let guide = "Fans sit at their minimum speed most of the time. Above half speed they are working; near full speed the Mac is shedding as much heat as it can."
}
