import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

struct WidgetSnapshot: Codable, Sendable {
    var tech: String
    var band: String
    var rsrp: Int?
    var snr: Int? = nil
    var batteryPct: Int
    var isCharging: Bool
    var bypass80Active: Bool
    var batteryNote: String
    var deviceTempC: Double?
    var batteryTempC: Double?
    var todayBytes: Int64
    var source: String // "LAN" or "Cloud"
    var updatedAt: Date

    /// Điểm chất lượng sóng 0..100 (đồng nhất công thức với biểu đồ sóng trực tiếp SignalSampler)
    var signalScore: Int? {
        guard let rsrp, rsrp != 0 else { return nil }
        let rsrpNorm = min(max((Double(rsrp) - (-125.0)) / ((-55.0) - (-125.0)), 0.0), 1.0)
        if let snr {
            let snrNorm = min(max((Double(snr) - (-5.0)) / (25.0 - (-5.0)), 0.0), 1.0)
            return Int(((rsrpNorm * 80.0) + (snrNorm * 20.0)).rounded())
        }
        return Int((rsrpNorm * 100.0).rounded())
    }

    static let placeholder = WidgetSnapshot(
        tech: "5G NR",
        band: "n41 + B3",
        rsrp: -82,
        snr: 19,
        batteryPct: 80,
        isCharging: false,
        bypass80Active: true,
        batteryNote: "Bypass 0mA",
        deviceTempC: 44.5,
        batteryTempC: 39.2,
        todayBytes: 5_800_000_000,
        source: "LAN",
        updatedAt: Date()
    )

    static func formatBytesCompact(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        let gb = b / 1_073_741_824.0
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        if gb >= 10 { return String(format: "%.1f GB", gb) }
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = b / 1_048_576.0
        if mb >= 1 { return String(format: "%.0f MB", mb) }
        return "0 MB"
    }

    static func formatTimeShort(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

struct WidgetConnectionConfig: Codable, Sendable {
    var routerIp: String
    var apiToken: String
    var mqttHost: String
    var mqttPort: Int
    var mqttUser: String
    var mqttPass: String
}

enum WidgetSnapshotStore {
    static let appGroupId = "group.com.inseegomanager.ios"
    private static let snapshotKey = "m2000_widget_snapshot_v1"
    private static let configKey = "m2000_widget_conn_cfg_v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupId) ?? .standard
    }

    static func saveSnapshot(_ snap: WidgetSnapshot, reloadWidget: Bool = true) {
        if let data = try? JSONEncoder().encode(snap) {
            defaults.set(data, forKey: snapshotKey)
            defaults.synchronize()
        }
        #if canImport(WidgetKit)
        if reloadWidget {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }

    static func loadSnapshot() -> WidgetSnapshot? {
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func saveConfig(_ cfg: WidgetConnectionConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            defaults.set(data, forKey: configKey)
            defaults.synchronize()
        }
    }

    static func loadConfig() -> WidgetConnectionConfig {
        if let data = defaults.data(forKey: configKey),
           let cfg = try? JSONDecoder().decode(WidgetConnectionConfig.self, from: data) {
            return cfg
        }
        return WidgetConnectionConfig(
            routerIp: "192.168.1.1",
            apiToken: "m2000",
            mqttHost: "zcb2121d.ala.asia-southeast1.emqxsl.com",
            mqttPort: 8883,
            mqttUser: "m2000",
            mqttPass: "M2000Emqx9482"
        )
    }
}
