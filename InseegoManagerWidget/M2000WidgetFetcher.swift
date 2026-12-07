import Foundation

private struct WidgetLanResponse: Decodable {
    let ok: Bool?
    let tech: String?
    let band: String?
    let lte_band: String?
    let rsrp: Int?
    let batt_cap: Int?
    let batt_online: Int?
    let batt_ma: Int?
    let batt_temp_x10: Int?
    let dev_temp_raw: Int?
    let bypass80_active: Int?
    let today_bytes: Int64?
}

enum M2000WidgetFetcher {
    /// 1-shot fetch: ưu tiên LAN (<0.2s), nếu không có Wi-Fi M2000 thì gọi 1 gói EMQX Cloud rồi ngắt ngay!
    static func fetchLatestSnapshot() async -> WidgetSnapshot? {
        let cfg = WidgetSnapshotStore.loadConfig()

        if let lanSnap = await fetchViaLan(cfg: cfg) {
            WidgetSnapshotStore.saveSnapshot(lanSnap, reloadWidget: false)
            return lanSnap
        }

        if let cloudSnap = await fetchViaCloud(cfg: cfg) {
            WidgetSnapshotStore.saveSnapshot(cloudSnap, reloadWidget: false)
            return cloudSnap
        }

        return WidgetSnapshotStore.loadSnapshot()
    }

    private static func fetchViaLan(cfg: WidgetConnectionConfig) async -> WidgetSnapshot? {
        guard let url = URL(string: "http://\(cfg.routerIp):8899/api/widget") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        req.setValue(cfg.apiToken, forHTTPHeaderField: "X-Api-Token")

        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.timeoutIntervalForRequest = 2.0
        sessionCfg.timeoutIntervalForResource = 2.5
        let session = URLSession(configuration: sessionCfg)
        defer { session.invalidateAndCancel() }

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(WidgetLanResponse.self, from: data),
              decoded.ok == true else {
            return nil
        }

        return buildSnapshot(from: decoded, source: "LAN")
    }

    private static func fetchViaCloud(cfg: WidgetConnectionConfig) async -> WidgetSnapshot? {
        guard !cfg.mqttHost.isEmpty else { return nil }

        return await withCheckedContinuation { continuation in
            let client = SimpleMqttClient()
            let lock = NSLock()
            var finished = false
            var retainedSnap: WidgetSnapshot?
            var requestedRefresh = false

            func complete(_ snap: WidgetSnapshot?) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                client.disconnect()
                continuation.resume(returning: snap)
            }

            client.onStateChange = { state in
                switch state {
                case .connected:
                    if !requestedRefresh {
                        requestedRefresh = true
                        let cid = Int.random(in: 1000...9999)
                        client.publish(topic: "m2000/cmd", message: "\(cid)|refresh")
                    }
                case .failed:
                    complete(retainedSnap)
                default:
                    break
                }
            }

            client.onMessage = { topic, data in
                guard topic == "m2000/status",
                      let decoded = try? JSONDecoder().decode(WidgetLanResponse.self, from: data) else {
                    return
                }
                let snap = buildSnapshot(from: decoded, source: "Cloud")
                if retainedSnap == nil {
                    // Gói đầu có thể là retained cũ; chờ thêm tối đa 1.8s cho gói tươi vừa refresh
                    retainedSnap = snap
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.8) {
                        complete(retainedSnap)
                    }
                } else {
                    // Gói thứ 2 chắc chắn là gói tươi M2000 vừa trả về -> hoàn tất ngay!
                    complete(snap)
                }
            }

            client.connect(
                host: cfg.mqttHost,
                port: UInt16(cfg.mqttPort),
                username: cfg.mqttUser,
                password: cfg.mqttPass,
                subscriptions: ["m2000/status"]
            )

            // Timeout an toàn 5 giây để không bao giờ giữ kết nối tốn pin
            DispatchQueue.global().asyncAfter(deadline: .now() + 5.0) {
                complete(retainedSnap)
            }
        }
    }

    private static func buildSnapshot(from d: WidgetLanResponse, source: String) -> WidgetSnapshot {
        let tUpper = (d.tech ?? "").uppercased()
        let is5g = tUpper.contains("5G") || tUpper.contains("NR")
        let techDisp = is5g ? "5G NR" : (tUpper.contains("LTE") || tUpper.contains("4G") ? "4G LTE" : (tUpper.isEmpty ? "—" : tUpper))

        let b = (d.band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lb = (d.lte_band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bandDisp: String
        if !b.isEmpty && !lb.isEmpty && b != lb {
            let p1 = b.allSatisfy(\.isNumber) ? (is5g ? "n\(b)" : "B\(b)") : b
            let p2 = lb.allSatisfy(\.isNumber) ? "B\(lb)" : lb
            bandDisp = "\(p1) + \(p2)"
        } else if !b.isEmpty {
            bandDisp = b.allSatisfy(\.isNumber) ? (is5g ? "n\(b)" : "B\(b)") : b
        } else {
            bandDisp = "—"
        }

        let devC: Double? = {
            guard let raw = d.dev_temp_raw, raw != 0 else { return nil }
            return raw > 1000 ? Double(raw) / 1000.0 : Double(raw)
        }()
        let battC: Double? = {
            guard let raw = d.batt_temp_x10, raw != 0 else { return nil }
            return Double(raw) / 10.0
        }()

        let online = (d.batt_online ?? 0) > 0
        let bpActive = (d.bypass80_active ?? 0) > 0
        let cap = d.batt_cap ?? 0
        let isCharging = online && !bpActive && cap < 100
        let note: String
        if bpActive {
            note = "Bypass 0mA"
        } else if isCharging {
            note = "Đang sạc"
        } else if online {
            note = "Đầy nguồn"
        } else {
            note = "Dùng pin"
        }

        return WidgetSnapshot(
            tech: techDisp,
            band: bandDisp,
            rsrp: (d.rsrp ?? 0) != 0 ? d.rsrp : nil,
            batteryPct: max(0, cap),
            isCharging: isCharging,
            bypass80Active: bpActive,
            batteryNote: note,
            deviceTempC: devC,
            batteryTempC: battC,
            todayBytes: d.today_bytes ?? 0,
            source: source,
            updatedAt: Date()
        )
    }
}
