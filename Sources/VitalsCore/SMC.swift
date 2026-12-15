import Foundation
import CVitals

/// Reads the System Management Controller: fans, temperatures, power.
/// Not thread-safe: use from the sampler's queue only.
public final class SMC {
    public static let shared = SMC()

    private struct KeyInfo { let type: String; let size: UInt32 }
    private var info: [String: KeyInfo] = [:]
    private var missing: Set<String> = []

    private init() {}

    /// Every key this Mac's SMC has.
    public func allKeys() -> [String] {
        var count: UInt32 = 0
        guard vitals_smc_key_count(&count) == 0 else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for i in 0..<count {
            var buf = [CChar](repeating: 0, count: 5)
            if vitals_smc_key_at(i, &buf) == 0 { keys.append(String(cString: buf)) }
        }
        return keys
    }

    /// The key's value as a number, or nil when this Mac has no such key or
    /// its type is not numeric.
    public func read(_ key: String) -> Double? {
        guard key.utf8.count == 4, !missing.contains(key) else { return nil }
        let ki: KeyInfo
        if let cached = info[key] {
            ki = cached
        } else {
            var type: UInt32 = 0, size: UInt32 = 0
            guard vitals_smc_key_info(key, &type, &size) == 0, size > 0 else {
                missing.insert(key)
                return nil
            }
            ki = KeyInfo(type: fourCC(type), size: size)
            info[key] = ki
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard vitals_smc_read_bytes(key, ki.size, &bytes) == 0 else { return nil }
        return decode(type: ki.type, bytes: bytes, size: Int(ki.size))
    }

    private func decode(type: String, bytes: [UInt8], size: Int) -> Double? {
        func be(_ n: Int) -> UInt64 { bytes.prefix(n).reduce(0) { $0 << 8 | UInt64($1) } }
        switch type {
        case "flt ":
            guard size >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : nil
        case "fpe2": return Double(be(2)) / 4
        case "sp78": return Double(Int16(bitPattern: UInt16(be(2)))) / 256
        case "ui8 ": return Double(bytes[0])
        case "ui16": return Double(be(2))
        case "ui32": return Double(be(4))
        default: return nil
        }
    }

    private func fourCC(_ t: UInt32) -> String {
        let b = [UInt8(t >> 24 & 0xff), UInt8(t >> 16 & 0xff), UInt8(t >> 8 & 0xff), UInt8(t & 0xff)]
        return String(bytes: b, encoding: .ascii) ?? "????"
    }
}
