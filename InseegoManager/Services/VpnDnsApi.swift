import Foundation

struct DnsPresetItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let primary: String
    let secondary: String
    let subtitle: String
    let isDefault: Bool

    static let builtIn: [DnsPresetItem] = [
        DnsPresetItem(id: "default", name: "Mặc định nhà mạng (Auto)", primary: "Auto", secondary: "", subtitle: "Khôi phục DNS gốc do SIM/nhà mạng cấp", isDefault: true),
        DnsPresetItem(id: "adguard", name: "AdGuard DNS — Chặn quảng cáo", primary: "94.140.14.14", secondary: "94.140.15.15", subtitle: "Chặn quảng cáo, banner & tracker cho mọi thiết bị", isDefault: false),
        DnsPresetItem(id: "adguard_family", name: "AdGuard Family — Chặn QC + 18+", primary: "94.140.14.15", secondary: "94.140.15.16", subtitle: "Chặn quảng cáo, SafeSearch & nội dung người lớn", isDefault: false),
        DnsPresetItem(id: "cloudflare", name: "Cloudflare DNS (1.1.1.1)", primary: "1.1.1.1", secondary: "1.0.0.1", subtitle: "Độ trễ thấp, phản hồi nhanh & riêng tư", isDefault: false),
        DnsPresetItem(id: "cloudflare_sec", name: "Cloudflare Bảo mật (1.1.1.2)", primary: "1.1.1.2", secondary: "1.0.0.2", subtitle: "Chặn tên miền chứa mã độc & lừa đảo", isDefault: false),
        DnsPresetItem(id: "google", name: "Google Public DNS (8.8.8.8)", primary: "8.8.8.8", secondary: "8.8.4.4", subtitle: "Ổn định cao, phổ biến toàn cầu", isDefault: false),
        DnsPresetItem(id: "quad9", name: "Quad9 Security (9.9.9.9)", primary: "9.9.9.9", secondary: "149.112.112.112", subtitle: "Chặn domain mã độc theo dữ liệu an ninh mạng", isDefault: false)
    ]
}

struct VpnDnsPingResponse: Decodable, Sendable {
    let ok: Bool
    let service: String?
    let version: String?
    let uptime_sec: Int?
    let batt_cap: Int?
    let batt_status: String?
    let batt_online: Int?
    let batt_ma: Int?
    let batt_volt_mv: Int?
    let batt_full_mah: Int?
}

struct BatteryTelemetry: Sendable {
    let capacity: Int
    let status: String
    let isOnline: Bool
    let currentMa: Int
    let voltageMv: Int
    let fullMah: Int

    var isFull: Bool {
        status.lowercased().hasPrefix("full") || (isOnline && capacity >= 100)
    }

    var voltageV: Double { Double(voltageMv) / 1000.0 }
    var powerW: Double { voltageV * Double(currentMa) / 1000.0 }

    /// Cong thuc giong het nguon/batt.inc tren clockd M2000
    var estimatedSeconds: Int? {
        guard capacity >= 0, fullMah > 0 else { return nil }
        if !isOnline {
            guard currentMa > 20 else { return nil }
            let remMah = Double(fullMah) * Double(capacity) / 100.0
            return Int((remMah / Double(currentMa)) * 3600.0)
        } else if isFull {
            return 0
        } else {
            guard currentMa > 30 else { return nil }
            let needMah = Double(fullMah) * Double(max(0, 100 - capacity)) / 100.0
            return Int((needMah / Double(currentMa)) * 3600.0 * 1.15)
        }
    }

    var shortEstimateLabel: String {
        if !isOnline {
            if let sec = estimatedSeconds, sec > 0 {
                return "Còn ~\(Self.formatShort(sec))"
            }
            return "Đang tính..."
        } else if isFull {
            return "Pin đầy"
        } else {
            if let sec = estimatedSeconds, sec > 0 {
                return "Đầy ~\(Self.formatShort(sec))"
            }
            return "Đang sạc"
        }
    }

    var fullEstimateLabel: String {
        if !isOnline {
            if let sec = estimatedSeconds, sec > 0 {
                return "Còn ~\(Self.formatLong(sec))"
            }
            return "Đang tính thời gian..."
        } else if isFull {
            return "Pin đầy"
        } else {
            if let sec = estimatedSeconds, sec > 0 {
                return "Đầy sau ~\(Self.formatLong(sec))"
            }
            return "Đang sạc..."
        }
    }

    var electricalSummary: String {
        let vStr = String(format: "%.2f V", voltageV)
        let pStr = String(format: "%.2f W", powerW)
        return "\(vStr) • \(currentMa) mA • \(pStr)"
    }

    private static func formatShort(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        if h >= 1 {
            return String(format: "%dg %02dp", h, m)
        }
        return "\(max(1, m))p"
    }

    private static func formatLong(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        if h >= 1 {
            return String(format: "%d giờ %02d phút", h, m)
        }
        return "\(max(1, m)) phút"
    }
}

struct VpnDnsStatusResponse: Decodable, Sendable {
    let ok: Bool
    let uptime_sec: Int?
    let dns_custom: String?
    let dns_active: String?
    let vpn_status: String?
    let has_auth: Bool?
    let profiles: [String]?
    let error: String?
}

struct VpnGateCountryItem: Identifiable, Decodable, Hashable, Sendable {
    var id: String { code }
    let code: String
    let count: Int
    let ping: Int

    var displayName: String {
        let names: [String: String] = [
            "JP": "Nhật Bản (JP)", "KR": "Hàn Quốc (KR)", "US": "Hoa Kỳ (US)",
            "SG": "Singapore (SG)", "VN": "Việt Nam (VN)", "TW": "Đài Loan (TW)",
            "HK": "Hồng Kông (HK)", "TH": "Thái Lan (TH)", "ID": "Indonesia (ID)",
            "MY": "Malaysia (MY)", "DE": "Đức (DE)", "GB": "Anh (GB)",
            "FR": "Pháp (FR)", "CA": "Canada (CA)", "AU": "Úc (AU)",
            "NL": "Hà Lan (NL)", "IN": "Ấn Độ (IN)", "RU": "Nga (RU)"
        ]
        return names[code.uppercased()] ?? code.uppercased()
    }
}

private struct VpnGateListResponse: Decodable {
    let ok: Bool
    let countries: [VpnGateCountryItem]?
    let error: String?
}

private struct VpnDnsActionResponse: Decodable {
    let ok: Bool
    let error: String?
    let ip: String?
}

struct RebootLogResponse: Decodable, Sendable {
    let ok: Bool
    let logger_status: String?
    let modem_level: String?
    let modem_crashes: Int?
    let wlan_level: String?
    let wlan_crashes: Int?
    let log_b64: String?
    let error: String?

    var decodedLogText: String {
        guard let b64 = log_b64, !b64.isEmpty,
              let data = Data(base64Encoded: b64) else {
            return ""
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }
}

enum VpnDnsApiError: LocalizedError {
    case invalidUrl
    case unauthorized
    case unreachable(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .invalidUrl:
            return "Địa chỉ API không hợp lệ."
        case .unauthorized:
            return "Sai Token API (mặc định là m2000)."
        case .unreachable(let detail):
            return "Không kết nối được Wi-Fi API (cổng 8899): \(detail)"
        case .serverError(let msg):
            return "Lỗi từ M2000 API: \(msg)"
        }
    }
}

final class VpnDnsApi {
    static let shared = VpnDnsApi()
    static let defaultPort = 8899

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
    }

    private func makeUrl(ip: String, path: String, query: [(String, String)] = []) throws -> URL {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        comps.port = Self.defaultPort
        comps.path = path
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        guard let url = comps.url else { throw VpnDnsApiError.invalidUrl }
        return url
    }

    private func send<T: Decodable>(
        ip: String,
        token: String?,
        method: String = "GET",
        path: String,
        query: [(String, String)] = [],
        timeout: TimeInterval = 12
    ) async throws -> T {
        let url = try makeUrl(ip: ip, path: path, query: query)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let token, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-Api-Token")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw VpnDnsApiError.unreachable(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                throw VpnDnsApiError.unauthorized
            }
            if !(200..<300).contains(http.statusCode) {
                let raw = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                throw VpnDnsApiError.serverError(raw)
            }
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw VpnDnsApiError.serverError("Phản hồi JSON không hợp lệ: \(error.localizedDescription)")
        }
    }

    func ping(ip: String) async -> VpnDnsPingResponse? {
        try? await send(ip: ip, token: nil, method: "GET", path: "/api/ping", timeout: 2.5)
    }

    func getStatus(ip: String, token: String) async throws -> VpnDnsStatusResponse {
        let resp: VpnDnsStatusResponse = try await send(ip: ip, token: token, method: "GET", path: "/api/status", timeout: 8)
        if !resp.ok {
            throw VpnDnsApiError.serverError(resp.error ?? "unknown")
        }
        return resp
    }

    func setDnsDefault(ip: String, token: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/dns/set",
            query: [("mode", "default")]
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "dns_set_failed") }
    }

    func setDnsCustom(ip: String, token: String, primary: String, secondary: String) async throws {
        var q: [(String, String)] = [("primary", primary)]
        if !secondary.isEmpty {
            q.append(("secondary", secondary))
        }
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/dns/set", query: q
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "dns_set_failed") }
    }

    func connectProfile(ip: String, token: String, profile: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/connect",
            query: [("profile", profile)], timeout: 15
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "vpn_connect_failed") }
    }

    func connectVpnGate(ip: String, token: String, country: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/connect",
            query: [("vpngate", country)], timeout: 20
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "vpngate_failed") }
    }

    func stopVpn(ip: String, token: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/stop", timeout: 15
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "vpn_stop_failed") }
    }

    func getVpnGateCountries(ip: String, token: String) async throws -> [VpnGateCountryItem] {
        let resp: VpnGateListResponse = try await send(
            ip: ip, token: token, method: "GET", path: "/api/vpn/vpngate", timeout: 20
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "vpngate_list_failed") }
        return resp.countries ?? []
    }

    func saveAuth(ip: String, token: String, user: String, pass: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/auth",
            query: [("user", user), ("pass", pass)]
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "save_auth_failed") }
    }

    func clearAuth(ip: String, token: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/auth",
            query: [("clear", "1")]
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "clear_auth_failed") }
    }

    func deleteProfile(ip: String, token: String, name: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/vpn/delete",
            query: [("name", name)]
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "delete_failed") }
    }

    func getExternalIp(ip: String, token: String) async throws -> String {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "GET", path: "/api/ip", timeout: 12
        )
        return resp.ip ?? ""
    }

    func getRebootLog(ip: String, token: String) async throws -> RebootLogResponse {
        let resp: RebootLogResponse = try await send(
            ip: ip, token: token, method: "GET", path: "/api/rebootlog", timeout: 12
        )
        if !resp.ok {
            throw VpnDnsApiError.serverError(resp.error ?? "rebootlog_failed")
        }
        return resp
    }

    func clearRebootLog(ip: String, token: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/rebootlog/clear", timeout: 10
        )
        if !resp.ok {
            throw VpnDnsApiError.serverError(resp.error ?? "clear_failed")
        }
    }

    // MARK: - Wi-Fi Clients (List / Kick / Block / Unblock)

    func getWifiClients(ip: String, token: String) async throws -> WifiClientsResponse {
        let resp: WifiClientsResponse = try await send(
            ip: ip, token: token, method: "GET", path: "/api/wifi/clients", timeout: 8
        )
        if !resp.ok {
            throw VpnDnsApiError.serverError("wifi_clients_failed")
        }
        return resp
    }

    func kickWifiClient(ip: String, token: String, mac: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/wifi/kick",
            query: [("mac", mac)], timeout: 8
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "wifi_kick_failed") }
    }

    func blockWifiClient(ip: String, token: String, mac: String, name: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/wifi/block",
            query: [("mac", mac), ("name", name)], timeout: 8
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "wifi_block_failed") }
    }

    func unblockWifiClient(ip: String, token: String, mac: String) async throws {
        let resp: VpnDnsActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/wifi/unblock",
            query: [("mac", mac)], timeout: 8
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "wifi_unblock_failed") }
    }

    // MARK: - Cloud MQTT Service ON/OFF (LAN only)

    func getCloudServiceStatus(ip: String, token: String) async throws -> CloudServiceStatus {
        let resp: CloudServiceStatus = try await send(
            ip: ip, token: token, method: "GET", path: "/api/cloud/status", timeout: 6
        )
        if !resp.ok { throw VpnDnsApiError.serverError("cloud_status_failed") }
        return resp
    }

    func setCloudServiceEnabled(ip: String, token: String, enabled: Bool) async throws -> CloudServiceStatus {
        let resp: CloudServiceStatus = try await send(
            ip: ip, token: token, method: "POST", path: "/api/cloud/set",
            query: [("enabled", enabled ? "1" : "0")], timeout: 10
        )
        if !resp.ok { throw VpnDnsApiError.serverError("cloud_set_failed") }
        return resp
    }

    // MARK: - Data Usage (Cycle, Reset Day, Limit, Offset & History)

    func getDataUsageFull(ip: String, token: String) async throws -> DataUsageFullResponse {
        let resp: DataUsageFullResponse = try await send(
            ip: ip, token: token, method: "GET", path: "/api/datausage", timeout: 10
        )
        if !resp.ok { throw VpnDnsApiError.serverError("datausage_failed") }
        return resp
    }

    func setDataUsageConfig(ip: String, token: String, resetDay: Int, limitMb: Int, setUsedMb: Double?) async throws -> DataUsageFullResponse {
        var q: [(String, String)] = [
            ("reset_day", "\(resetDay)"),
            ("limit_mb", "\(limitMb)")
        ]
        if let setUsedMb {
            q.append(("set_used_mb", String(format: "%.2f", setUsedMb)))
        }
        let resp: DataUsageFullResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/datausage/config",
            query: q, timeout: 10
        )
        if !resp.ok { throw VpnDnsApiError.serverError("datausage_config_failed") }
        return resp
    }

    // MARK: - USB Bypass 80% (Hardware CHG_DISABLE — Independent of Battery Health)

    func getBypass80Status(ip: String, token: String) async throws -> Bypass80Status {
        let resp: Bypass80Status = try await send(
            ip: ip, token: token, method: "GET", path: "/api/bypass80/status", timeout: 6
        )
        if !resp.ok { throw VpnDnsApiError.serverError("bypass80_status_failed") }
        return resp
    }

    func setBypass80Enabled(ip: String, token: String, enabled: Bool) async throws -> Bypass80Status {
        let resp: Bypass80Status = try await send(
            ip: ip, token: token, method: "POST", path: "/api/bypass80/set",
            query: [("enabled", enabled ? "1" : "0")], timeout: 8
        )
        if !resp.ok { throw VpnDnsApiError.serverError("bypass80_set_failed") }
        return resp
    }

    func getWarpStatus(ip: String, token: String) async throws -> WarpStatus {
        let resp: WarpStatus = try await send(ip: ip, token: token, path: "/api/warp/status", timeout: 6)
        if !resp.ok { throw VpnDnsApiError.serverError("warp_status_failed") }
        return resp
    }

    func setWarpEnabled(ip: String, token: String, enabled: Bool) async throws -> WarpActionResponse {
        let resp: WarpActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/warp/set",
            query: [("enabled", enabled ? "1" : "0")], timeout: 8
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "warp_set_failed") }
        return resp
    }

    func scanCells(ip: String, token: String) async throws -> CellScanResponse {
        let resp: CellScanResponse = try await send(ip: ip, token: token, path: "/api/cell/scan", timeout: 12)
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "cell_scan_failed") }
        return resp
    }

    func lockCell(ip: String, token: String, earfcn: Int, pci: Int) async throws -> CellLockActionResponse {
        let resp: CellLockActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/cell/lock",
            query: [("earfcn", "\(earfcn)"), ("pci", "\(pci)")], timeout: 10
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "cell_lock_failed") }
        return resp
    }

    func unlockCell(ip: String, token: String) async throws -> CellLockActionResponse {
        let resp: CellLockActionResponse = try await send(
            ip: ip, token: token, method: "POST", path: "/api/cell/unlock", timeout: 10
        )
        if !resp.ok { throw VpnDnsApiError.serverError(resp.error ?? "cell_unlock_failed") }
        return resp
    }

    static func formatUptime(_ seconds: Int) -> String {
        guard seconds >= 0 else { return "—" }
        let d = seconds / 86400
        let h = (seconds % 86400) / 3600
        let m = (seconds % 3600) / 60
        if d > 0 {
            return "\(d)n \(h)g \(m)p"
        } else if h > 0 {
            return "\(h)g \(m)p"
        } else {
            return "\(m)p \(seconds % 60)s"
        }
    }
}

struct WifiClientItem: Decodable, Identifiable, Hashable, Sendable {
    let mac: String
    let ip: String?
    let name: String?
    let iface: String?
    let signal: Int?
    let connected_sec: Int?

    var id: String { mac }

    var displayName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "Thiết bị Wi-Fi" : n
    }

    var detailLine: String {
        var parts: [String] = []
        if let ip, !ip.isEmpty { parts.append(ip) }
        parts.append(mac.uppercased())
        if let sig = signal, sig < 0 { parts.append("\(sig) dBm") }
        if let sec = connected_sec, sec > 0 { parts.append(VpnDnsApi.formatUptime(sec)) }
        return parts.joined(separator: " • ")
    }
}

struct WifiBlockedItem: Decodable, Identifiable, Hashable, Sendable {
    let mac: String
    let name: String?

    var id: String { mac }

    var displayName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "Thiết bị đã chặn" : n
    }
}

struct WifiClientsResponse: Decodable, Sendable {
    let ok: Bool
    let count: Int?
    let clients: [WifiClientItem]?
    let blocked: [WifiBlockedItem]?
}

struct CloudServiceStatus: Decodable, Sendable {
    let ok: Bool
    let enabled: Bool
    let running: Bool
    let msg: String?
}

struct DailyUsageItem: Decodable, Identifiable, Hashable, Sendable {
    let date: String
    let tx: Int64
    let rx: Int64
    let total: Int64

    var id: String { date }
}

struct DataUsageFullResponse: Decodable, Sendable {
    let ok: Bool
    let today: String?
    let today_bytes: Int64?
    let cycle_start: String?
    let cycle_end: String?
    let next_reset: String?
    let days_left: Int?
    let reset_day: Int?
    let limit_mb: Int?
    let cycle_raw_bytes: Int64?
    let offset_bytes: Int64?
    let cycle_used_bytes: Int64?
    let session_rx: Int64?
    let session_tx: Int64?
    let session_total: Int64?
    let session_sec: Int?
    let daily: [DailyUsageItem]?

    var limitBytes: Int64 {
        Int64(limit_mb ?? 0) * 1_048_576
    }

    var usedBytes: Int64 {
        cycle_used_bytes ?? 0
    }

    var usedProgress: Double {
        guard limitBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(limitBytes)))
    }

    var remainingBytes: Int64 {
        max(0, limitBytes - usedBytes)
    }
}

struct Bypass80Status: Decodable, Sendable {
    let ok: Bool
    let enabled: Bool
    let active: Bool
    let cap: Int?
    let status: String?
    let batt_ma: Int?
    let usb_ma: Int?
    let usb_online: Int?
    let hold_pct: Int?
    let resume_pct: Int?
}

struct WarpStatus: Decodable, Sendable {
    let ok: Bool
    let installed: Bool
    let running: Bool
    let ip: String?
    let colo: String?
}

struct WarpActionResponse: Decodable, Sendable {
    let ok: Bool
    let enabled: Bool?
    let action: String?
    let error: String?
}

struct CellTowerItem: Decodable, Identifiable, Hashable, Sendable {
    let pci: Int
    let earfcn: Int
    let band: Int
    let rsrp: Double
    let rsrq: Double
    let score: Int
    let serving: Bool
    let best: Bool

    var id: String { "\(pci)_\(earfcn)" }
}

struct CellScanResponse: Decodable, Sendable {
    let ok: Bool
    let locked: Bool?
    let lock_earfcn: Int?
    let lock_pci: Int?
    let lock_hex: String?
    let nr5g_pci: Int?
    let nr5g_band: Int?
    let nr5g_rsrp: Int?
    let nr5g_snr: Int?
    let cells: [CellTowerItem]?
    let error: String?
}

struct CellLockActionResponse: Decodable, Sendable {
    let ok: Bool
    let locked: Bool?
    let earfcn: Int?
    let pci: Int?
    let hex: String?
    let needs_reboot: Bool?
    let error: String?
}
