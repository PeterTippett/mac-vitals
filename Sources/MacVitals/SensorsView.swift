import SwiftUI
import VitalsCore

/// Every sensor, grouped, each placed on a bar against what is normal for it.
struct SensorsView: View {
    @EnvironmentObject var monitor: Monitor

    var body: some View {
        let s = monitor.latest
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                OverallStatus(snapshot: s)
                Legend()

                ForEach(SensorGroup.allCases, id: \.self) { group in
                    let items = s.sensors.filter { $0.group == group }.sorted { $0.celsius > $1.celsius }
                    if !items.isEmpty {
                        GroupCard(group: group, sensors: items, seen: monitor.seen)
                    }
                }

                if !s.fans.isEmpty {
                    Card(title: "Fans", guide: Fan.guide,
                         status: s.fans.map { $0.range.status($0.rpm) }.max() ?? .normal,
                         summary: s.fans.map { "Fan \($0.id + 1) \(Fmt.rpm($0.rpm))" }.joined(separator: " · ")) {
                        ForEach(s.fans) { f in
                            SensorRow(name: "Fan \(f.id + 1)", value: f.rpm, range: f.range,
                                      seen: monitor.seen["fan\(f.id)"],
                                      valueText: Fmt.rpm(f.rpm),
                                      note: String(format: "min %.0f · max %.0f rpm", f.minRPM, f.maxRPM))
                        }
                    }
                }

                if let w = s.systemPower {
                    Card(title: "Power draw", guide: PowerGuide.guide, status: PowerGuide.range.status(w),
                         summary: Fmt.watts(w)) {
                        SensorRow(name: "Whole Mac", value: w, range: PowerGuide.range,
                                  seen: monitor.seen["power"], valueText: Fmt.watts(w), note: nil)
                    }
                }

                Text("The ranges are general guides for Apple Silicon Macs, not limits Apple publishes per sensor. macOS protects the hardware itself by slowing the chip down when it gets too hot. The grey line on each bar is the lowest-to-highest reading since Mac Vitals started.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
    }
}

// MARK: - Status colours

extension HealthStatus {
    var color: Color {
        switch self {
        case .normal: return .green
        case .warm: return .yellow
        case .hot: return .orange
        case .critical: return .red
        }
    }
}

// MARK: - Overall

private struct OverallStatus: View {
    let snapshot: Snapshot

    var body: some View {
        let flagged = snapshot.sensors
            .map { ($0, $0.group.range.status($0.celsius)) }
            .filter { $0.1 >= .hot }
        let counts = Dictionary(grouping: snapshot.sensors) { $0.group.range.status($0.celsius) }.mapValues(\.count)
        let worst = flagged.map(\.1).max() ?? (counts[.warm] ?? 0 > 0 ? .warm : .normal)

        HStack(alignment: .top, spacing: 12) {
            Image(systemName: worst >= .hot ? "thermometer.high" : "checkmark.seal.fill")
                .font(.title)
                .foregroundStyle(worst.color)
            VStack(alignment: .leading, spacing: 4) {
                if flagged.isEmpty {
                    Text(worst == .warm ? "All sensors within range — some running warm" : "All sensors are where they should be")
                        .font(.headline)
                } else {
                    Text("\(flagged.count) sensor\(flagged.count == 1 ? " is" : "s are") hot").font(.headline)
                    let groups = Set(flagged.map(\.0.group)).map(\.rawValue).sorted().joined(separator: ", ")
                    Text("In: \(groups)").foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    ForEach([HealthStatus.normal, .warm, .hot, .critical], id: \.self) { st in
                        Label("\(counts[st] ?? 0) \(st.label.lowercased())", systemImage: "circle.fill")
                            .foregroundStyle(st.color)
                    }
                }
                .font(.caption.monospacedDigit())
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

private struct Legend: View {
    var body: some View {
        HStack(spacing: 16) {
            ForEach([HealthStatus.normal, .warm, .hot, .critical], id: \.self) { st in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(st.color.opacity(0.45)).frame(width: 18, height: 8)
                    Text(st.label)
                }
            }
            HStack(spacing: 5) {
                Capsule().fill(.secondary).frame(width: 18, height: 2)
                Text("range since start")
            }
            HStack(spacing: 5) {
                Capsule().fill(.primary).frame(width: 3, height: 12)
                Text("now")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Cards

private struct GroupCard: View {
    let group: SensorGroup
    let sensors: [TempSensor]
    let seen: [String: ClosedRange<Double>]
    @State private var expanded = false

    var body: some View {
        let range = group.range
        let avg = sensors.map(\.celsius).reduce(0, +) / Double(sensors.count)
        let hottest = sensors[0]
        Card(title: group.rawValue, guide: group.guide, status: range.status(hottest.celsius),
             summary: "avg \(Fmt.temp(avg)) · hottest \(Fmt.temp(hottest.celsius)) · \(sensors.count) sensor\(sensors.count == 1 ? "" : "s")") {
            // Every sensor in the group as a tick on one bar.
            VStack(alignment: .leading, spacing: 4) {
                ZoneBar(range: range, values: sensors.map(\.celsius), seen: nil, height: 18)
                Scale(range: range)
            }

            DisclosureGroup(isExpanded: $expanded) {
                VStack(spacing: 6) {
                    ForEach(sensors) { t in
                        SensorRow(name: t.name, value: t.celsius, range: range, seen: seen[t.id],
                                  valueText: String(format: "%.1f°", t.celsius), note: nil)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text(expanded ? "Hide sensors" : "Show each sensor").font(.callout)
            }
        }
    }
}

private struct Card<Content: View>: View {
    let title: String
    let guide: String
    let status: HealthStatus
    let summary: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.bold())
                StatusChip(status: status)
                Spacer()
                Text(summary).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(guide)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

private struct StatusChip: View {
    let status: HealthStatus

    var body: some View {
        Text(status.label)
            .font(.caption.bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(status.color.opacity(0.25)))
            .foregroundStyle(status == .warm ? Color.primary : status.color)
    }
}

// MARK: - Rows and bars

private struct SensorRow: View {
    let name: String
    let value: Double
    let range: HealthRange
    let seen: ClosedRange<Double>?
    let valueText: String
    let note: String?

    var body: some View {
        let st = range.status(value)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 230, alignment: .leading)
            ZoneBar(range: range, values: [value], seen: seen, height: 12)
            Text(valueText)
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Text(st.label)
                .font(.caption.bold())
                .foregroundStyle(st == .warm ? Color.primary : st.color)
                .frame(width: 58, alignment: .leading)
            Text(headroom(st))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
        }
        .help(seen.map { String(format: "Since start: %.1f – %.1f %@", $0.lowerBound, $0.upperBound, range.unit) } ?? "")
    }

    /// How far below the top of "normal", or how far past it.
    private func headroom(_ st: HealthStatus) -> String {
        let fmt = range.unit == "°C" ? "%.0f°" : (range.unit == "W" ? "%.0f W" : "%.0f rpm")
        if st == .normal { return String(format: fmt, range.normal - value) + " below warm" }
        return String(format: fmt, value - range.normal) + " over normal"
    }
}

/// The bar: four coloured zones, an optional grey line for the range seen so
/// far, and a marker for each current value.
private struct ZoneBar: View {
    let range: HealthRange
    let values: [Double]
    let seen: ClosedRange<Double>?
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (v: Double) in range.position(v) * w }
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    zone(.normal, from: range.scaleMin, to: range.normal, w: w)
                    zone(.warm, from: range.normal, to: range.warm, w: w)
                    zone(.hot, from: range.warm, to: range.hot, w: w)
                    zone(.critical, from: range.hot, to: range.scaleMax, w: w)
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))

                if let seen {
                    Capsule()
                        .fill(Color.secondary)
                        .frame(width: max(x(seen.upperBound) - x(seen.lowerBound), 2), height: 2)
                        .offset(x: x(seen.lowerBound))
                }

                ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                    Capsule()
                        .fill(range.status(v).color)
                        .overlay(Capsule().stroke(Color.primary.opacity(0.7), lineWidth: 0.5))
                        .frame(width: 3, height: height + 4)
                        .offset(x: min(max(x(v) - 1.5, 0), w - 3))
                }
            }
            .frame(height: height + 4)
        }
        .frame(height: height + 4)
    }

    private func zone(_ st: HealthStatus, from: Double, to: Double, w: CGFloat) -> some View {
        Rectangle()
            .fill(st.color.opacity(0.28))
            .frame(width: max((range.position(to) - range.position(from)) * w, 0), height: height)
    }
}

/// Labels under a group bar at the zone boundaries.
private struct Scale: View {
    let range: HealthRange

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ForEach([range.scaleMin, range.normal, range.warm, range.hot, range.scaleMax], id: \.self) { v in
                Text(String(format: "%.0f°", v))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: min(max(range.position(v) * w, 10), w - 10), y: 6)
            }
        }
        .frame(height: 12)
    }
}
