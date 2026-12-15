import SwiftUI
import VitalsCore

enum Fmt {
    static func temp(_ v: Double?) -> String { v.map { String(format: "%.0f°", $0) } ?? "—" }
    static func pct(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0) } ?? "—" }
    static func pct1(_ v: Double) -> String { String(format: v < 10 ? "%.1f" : "%.0f", v) }
    static func watts(_ v: Double?) -> String { v.map { String(format: $0 < 10 ? "%.1f W" : "%.0f W", $0) } ?? "—" }
    static func rpm(_ v: Double) -> String { String(format: "%.0f rpm", v) }

    static func bytes(_ b: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory)
    }

    /// Disk sizes in the decimal units Finder uses.
    static func disk(_ b: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
    }

    static func rate(_ bps: Double) -> String {
        bps < 1_000 ? "—" : ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s"
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

enum Heat {
    static func temp(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        switch v {
        case ..<65: return .green
        case ..<80: return .yellow
        case ..<95: return .orange
        default: return .red
        }
    }

    static func load(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        switch v {
        case ..<50: return .green
        case ..<75: return .yellow
        case ..<90: return .orange
        default: return .red
        }
    }

    static func thermal(_ s: ProcessInfo.ThermalState) -> Color {
        switch s {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        default: return .red
        }
    }

    static func pressure(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    static func disk(_ l: DiskSpace.Level) -> Color {
        switch l {
        case .ok: return .green
        case .low: return .orange
        case .critical: return .red
        }
    }

    static func insight(_ l: Insight.Level) -> (String, Color) {
        switch l {
        case .info: return ("info.circle.fill", .blue)
        case .warning: return ("exclamationmark.triangle.fill", .orange)
        case .alert: return ("flame.fill", .red)
        }
    }
}

/// A thin horizontal meter.
struct Meter: View {
    var value: Double   // 0...1
    var color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: height)
    }
}
