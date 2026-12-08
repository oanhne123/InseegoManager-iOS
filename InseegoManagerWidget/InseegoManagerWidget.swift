import WidgetKit
import SwiftUI
#if canImport(AppIntents)
import AppIntents
#endif

// MARK: - Interactive Manual Refresh Intent (iOS 17+, 0 background battery drain)

@available(iOS 17.0, *)
struct RefreshM2000WidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "Cập nhật thông số M2000"
    static var description = IntentDescription("Gửi 1 yêu cầu duy nhất để cập nhật sóng, pin, nhiệt độ và data M2000.")

    func perform() async throws -> some IntentResult {
        _ = await M2000WidgetFetcher.fetchLatestSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Timeline Provider (policy: .never -> 0 background requests!)

struct M2000WidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct M2000WidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> M2000WidgetEntry {
        M2000WidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (M2000WidgetEntry) -> Void) {
        let snap = WidgetSnapshotStore.loadSnapshot() ?? .placeholder
        completion(M2000WidgetEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<M2000WidgetEntry>) -> Void) {
        // Policy .never = KHÔNG tự chạy ngầm, KHÔNG tốn pin. Chỉ cập nhật khi mở app hoặc bấm nút ↻ trên Widget!
        let snap = WidgetSnapshotStore.loadSnapshot() ?? .placeholder
        let entry = M2000WidgetEntry(date: Date(), snapshot: snap)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

// MARK: - Widget Views

struct M2000WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: M2000WidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallLayout
            default:
                mediumLayout
            }
        }
        .m2000WidgetContainerBackground()
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 70 { return .green }
        if score >= 45 { return .orange }
        return .red
    }

    // MARK: Small (2x2)

    private var smallLayout: some View {
        let s = entry.snapshot
        let isLan = (s.source == "LAN")
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                HStack(spacing: 3) {
                    Circle()
                        .fill(isLan ? Color.green : Color.blue)
                        .frame(width: 6, height: 6)
                    Text(s.source)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isLan ? .green : .blue)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background((isLan ? Color.green : Color.blue).opacity(0.15))
                .clipShape(Capsule())

                Spacer(minLength: 2)
                refreshButton(compact: true)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(s.tech)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                    if let sc = s.signalScore {
                        Text("\(sc)/100")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(scoreColor(sc))
                            .lineLimit(1)
                    }
                }
                Text(s.band)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 1)

            HStack(spacing: 4) {
                Label("\(s.batteryPct)%", systemImage: s.bypass80Active ? "bolt.shield.fill" : (s.isCharging ? "battery.100.bolt" : "battery.75"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(s.batteryPct <= 25 ? .red : .green)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(tempCompact(s))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            HStack(spacing: 3) {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 9, weight: .bold))
                    Text(WidgetSnapshot.formatBytesCompact(s.todayBytes))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(.purple)
                .layoutPriority(1)
                Spacer(minLength: 2)
                Text(WidgetSnapshot.formatTimeShort(s.updatedAt))
                    .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(1)
    }

    // MARK: Medium (4x2)

    private var mediumLayout: some View {
        let s = entry.snapshot
        let isLan = (s.source == "LAN")
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isLan ? Color.green : Color.blue)
                    .frame(width: 8, height: 8)
                Text("Inseego M2000")
                    .font(.caption.weight(.bold))
                Text(s.source)
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((isLan ? Color.green : Color.blue).opacity(0.16))
                    .foregroundStyle(isLan ? .green : .blue)
                    .clipShape(Capsule())
                Spacer()
                Text(WidgetSnapshot.formatTimeShort(s.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                refreshButton(compact: false)
            }

            HStack(spacing: 8) {
                metricTile(
                    icon: "antenna.radiowaves.left.and.right",
                    tint: .blue,
                    title: s.signalScore.map { "Sóng \($0)/100" } ?? "Công nghệ",
                    value: s.tech,
                    sub: s.band
                )
                metricTile(
                    icon: s.bypass80Active ? "bolt.shield.fill" : (s.isCharging ? "battery.100.bolt" : "battery.75"),
                    tint: s.batteryPct <= 25 ? .red : .green,
                    title: "Pin",
                    value: "\(s.batteryPct)%",
                    sub: s.batteryNote
                )
            }

            HStack(spacing: 8) {
                metricTile(
                    icon: "thermometer.medium",
                    tint: .orange,
                    title: "Nhiệt độ",
                    value: s.deviceTempC.map { String(format: "%.1f°C", $0) } ?? "—",
                    sub: "Pin: \(s.batteryTempC.map { String(format: "%.1f°C", $0) } ?? "—")"
                )
                metricTile(
                    icon: "chart.bar.fill",
                    tint: .purple,
                    title: "Data hôm nay",
                    value: WidgetSnapshot.formatBytesCompact(s.todayBytes),
                    sub: s.rsrp.map { "\($0) dBm" } ?? "Hôm nay"
                )
            }
        }
    }

    private func metricTile(icon: String, tint: Color, title: String, value: String, sub: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(sub)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func refreshButton(compact: Bool) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: RefreshM2000WidgetIntent()) {
                if compact {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                        Text("Tải")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.blue.opacity(0.18))
                    .overlay(
                        Capsule().stroke(Color.blue.opacity(0.35), lineWidth: 0.8)
                    )
                    .foregroundStyle(.blue)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                        Text("Cập nhật")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.blue.opacity(0.18))
                    .overlay(
                        Capsule().stroke(Color.blue.opacity(0.35), lineWidth: 0.8)
                    )
                    .foregroundStyle(.blue)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func tempCompact(_ s: WidgetSnapshot) -> String {
        let d = s.deviceTempC.map { "\(Int($0.rounded()))°" } ?? "—"
        let b = s.batteryTempC.map { "\(Int($0.rounded()))°" } ?? "—"
        return "\(d)/\(b)"
    }
}

private extension View {
    @ViewBuilder
    func m2000WidgetContainerBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(.fill.tertiary, for: .widget)
        } else {
            self.padding(12).background(Color(.systemBackground))
        }
    }
}

// MARK: - Widget & Bundle Entrypoint

struct M2000StatusWidget: Widget {
    let kind: String = "M2000StatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: M2000WidgetProvider()) { entry in
            M2000WidgetView(entry: entry)
        }
        .configurationDisplayName("Inseego M2000")
        .description("Hiển thị sóng 5G/4G, điểm sóng /100, pin, nhiệt độ và data hôm nay. Không tự gọi nền — chỉ cập nhật khi bấm nút Tải.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct InseegoManagerWidgetBundle: WidgetBundle {
    var body: some Widget {
        M2000StatusWidget()
    }
}
