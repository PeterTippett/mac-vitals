import Foundation
import CVitals

public enum SensorGroup: String, CaseIterable, Codable, Sendable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memory"
    case soc = "Chip (other)"
    case ssd = "SSD"
    case battery = "Battery"
    case board = "Board & airflow"
}

public struct TempSensor: Identifiable, Hashable, Sendable {
    public let id: String       // SMC key or HID name
    public let name: String
    public let group: SensorGroup
    public let celsius: Double
}

public struct Fan: Identifiable, Hashable, Sendable {
    public let id: Int
    public let rpm: Double
    public let minRPM: Double
    public let maxRPM: Double
    public let targetRPM: Double?

    /// Share of the fan's maximum speed, 0...1.
    public var fraction: Double { maxRPM > 0 ? min(max(rpm / maxRPM, 0), 1) : 0 }
}

/// Reads temperatures (SMC first, the HID sensor hub when the SMC has none),
/// fans and total system power.
public final class SensorReader {
    private let smc = SMC.shared
    private var smcTempKeys: [String] = []
    private var fanCount = 0

    public init() {
        // Find this Mac's temperature keys once; reading all 2,000+ keys every
        // second would cost more than the readings are worth.
        smcTempKeys = smc.allKeys().filter { key in
            guard key.hasPrefix("T"), let v = smc.read(key) else { return false }
            return v > 5 && v < 130
        }
        fanCount = Int(smc.read("FNum") ?? 0)
    }

    public func temperatures() -> [TempSensor] {
        if !smcTempKeys.isEmpty {
            return smcTempKeys.compactMap { key in
                guard let v = smc.read(key), v > 5, v < 130 else { return nil }
                let (group, label) = Self.describe(smcKey: key)
                return TempSensor(id: key, name: "\(label) (\(key))", group: group, celsius: v)
            }
        }
        return hidTemperatures()
    }

    public func fans() -> [Fan] {
        (0..<fanCount).compactMap { i in
            guard let rpm = smc.read("F\(i)Ac") else { return nil }
            return Fan(
                id: i,
                rpm: max(rpm, 0),
                minRPM: smc.read("F\(i)Mn") ?? 0,
                maxRPM: smc.read("F\(i)Mx") ?? 0,
                targetRPM: smc.read("F\(i)Tg")
            )
        }
    }

    /// Whole-system power draw in watts (SMC key PSTR), when this Mac reports it.
    public func systemPower() -> Double? {
        guard let w = smc.read("PSTR"), w > 0, w < 1000 else { return nil }
        return w
    }

    private func hidTemperatures() -> [TempSensor] {
        guard let raw = vitals_copy_temperatures()?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var seen: [String: Int] = [:]
        return raw.compactMap { d in
            guard let name = d["name"] as? String, let v = d["value"] as? Double else { return nil }
            let n = (seen[name] ?? 0) + 1
            seen[name] = n
            let id = n > 1 ? "\(name) #\(n)" : name
            let lower = name.lowercased()
            let group: SensorGroup
            if lower.contains("tdie") || lower.contains("acc") || lower.contains("cpu") { group = .cpu }
            else if lower.contains("gpu") || lower.hasSuffix("g") && lower.contains("tp") { group = .gpu }
            else if lower.contains("nand") { group = .ssd }
            else if lower.contains("battery") { group = .battery }
            else { group = .soc }
            return TempSensor(id: id, name: id, group: group, celsius: v)
        }
    }

    /// What an SMC temperature key measures, from its prefix. These prefixes
    /// hold across Apple Silicon generations even where the exact keys move.
    static func describe(smcKey key: String) -> (SensorGroup, String) {
        let p2 = String(key.prefix(2))
        switch p2 {
        case "Tp": return (.cpu, "CPU core")
        case "Te": return (.cpu, "CPU efficiency core")
        case "TC": return (.cpu, "CPU")
        case "Tg", "TG": return (.gpu, "GPU")
        case "Tm", "TM": return (.memory, "Memory")
        case "TH": return (.ssd, "SSD")
        case "TB", "Tb": return (.battery, "Battery")
        case "Ts", "TS", "Th", "Td", "TR", "TP", "Tr", "TV", "Tz", "TW": return (.soc, "Chip")
        default: return (.board, "Board")
        }
    }
}

public extension Array where Element == TempSensor {
    func average(_ group: SensorGroup) -> Double? {
        let v = filter { $0.group == group }.map(\.celsius)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    func hottest(_ group: SensorGroup) -> Double? {
        filter { $0.group == group }.map(\.celsius).max()
    }
}
