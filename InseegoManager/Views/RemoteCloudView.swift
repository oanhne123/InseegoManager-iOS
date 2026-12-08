import SwiftUI
import UIKit

// MARK: - Models

struct CloudM2000Status: Decodable, Sendable {
    let ok: Bool?
    let ts: String?
    let uptime_sec: Int?
    let today_bytes: Int64?
    let batt_cap: Int?
    let batt_status: String?
    let batt_online: Int?
    let batt_ma: Int?
    let batt_volt_mv: Int?
    let batt_full_mah: Int?
    let batt_temp_x10: Int?
    let dev_temp_raw: Int?
    let bh_enabled: Int?
    let bh_min: Int?
    let bh_max: Int?
    let bh_duration: Int?
    let bh_manual_stop: Int?
    let bh_suspended: Int?
    let bh_elapsed: Int?
    let bypass80_enabled: Int?
    let bypass80_active: Int?
    let bypass80_usb_ma: Int?
    let wifi_ssid: String?
    let wifi_enabled: Int?
    let deep_sleep_min: Int?
    let wifi_clients_count: Int?
    let wifi_clients: [WifiClientItem]?
    let wifi_blocked: [WifiBlockedItem]?
    let tech: String?
    let band: String?
    let lte_band: String?
    let carrier: String?
    let bars: Int?
    let rsrp: Int?
    let snr: Int?
    let dns_custom: String?
    let dns_active: String?
    let vpn_status: String?
    let profiles: [String]?
    let logger_status: String?
    let modem_level: String?
    let modem_crashes: Int?
    let wlan_crashes: Int?

    var batteryTelemetry: BatteryTelemetry? {
        guard let cap = batt_cap, cap >= 0 else { return nil }
        return BatteryTelemetry(
            capacity: cap,
            status: batt_status ?? "",
            isOnline: (batt_online ?? 0) > 0,
            currentMa: batt_ma ?? 0,
            voltageMv: batt_volt_mv ?? 0,
            fullMah: batt_full_mah ?? 4400
        )
    }

    var deviceTempC: Double? {
        guard let raw = dev_temp_raw, raw != 0 else { return nil }
        return raw > 1000 ? Double(raw) / 1000.0 : Double(raw)
    }

    var batteryTempC: Double? {
        guard let raw = batt_temp_x10, raw != 0 else { return nil }
        return Double(raw) / 10.0
    }

    var techDisplay: String {
        let t = (tech ?? "").uppercased()
        if t.contains("5G") || t.contains("NR") { return "5G NR" }
        if t.contains("LTE") || t.contains("4G") { return "4G LTE" }
        return t.isEmpty ? "—" : t
    }

    var bandDisplay: String {
        let b = (band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lb = (lte_band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !b.isEmpty && !lb.isEmpty && b != lb {
            return "n\(b) + B\(lb)"
        }
        if !b.isEmpty {
            return (tech ?? "").uppercased().contains("5G") || (tech ?? "").uppercased().contains("NR") ? "n\(b)" : "B\(b)"
        }
        return "—"
    }

    var isCharging: Bool {
        (batt_online ?? 0) > 0 && (batt_cap ?? 0) < 100 && (bh_manual_stop ?? 0) == 0 && (bh_suspended ?? 0) == 0
    }

    var deepSleepLabel: String {
        switch deep_sleep_min ?? -1 {
        case 0: return "Không bao giờ (Luôn bật)"
        case 5: return "Sau 5 phút"
        case 10: return "Sau 10 phút"
        case 15: return "Sau 15 phút"
        case 30: return "Sau 30 phút"
        case 60: return "Sau 60 phút"
        case let m where m > 0: return "Sau \(m) phút"
        default: return "—"
        }
    }
}

private struct CloudCmdResp: Decodable {
    let id: String?
    let action: String?
    let ok: Bool?
    let msg: String?
}

// MARK: - ViewModel

@MainActor
final class RemoteCloudViewModel: ObservableObject {
    @Published var host: String = KeychainStore.mqttHost
    @Published var portText: String = String(KeychainStore.mqttPort)
    @Published var username: String = KeychainStore.mqttUser
    @Published var password: String = KeychainStore.mqttPass

    @Published var connectionState: SimpleMqttClient.State = .disconnected
    @Published var status: CloudM2000Status?
    @Published var lastBanner: String?
    @Published var externalIp: String = ""
    @Published var rebootEvents: [ParsedRebootEvent] = []
    @Published var rawRebootLog: String = ""
    @Published var isLoadingLog = false
    @Published var dataUsage: DataUsageFullResponse?
    @Published var isLoadingDataUsage = false
    @Published var isRefreshing = false
    @Published var pendingActionKey: String?

    private let client = SimpleMqttClient()
    private let prefix = "m2000"

    init() {
        client.onStateChange = { [weak self] st in
            Task { @MainActor in
                self?.connectionState = st
                if st == .connected {
                    self?.sendCommand("refresh")
                } else {
                    self?.isRefreshing = false
                }
            }
        }
        client.onMessage = { [weak self] topic, data in
            Task { @MainActor in
                self?.handleIncoming(topic: topic, data: data)
            }
        }
    }

    deinit {
        client.disconnect()
    }

    var isConnected: Bool { connectionState == .connected }

    func saveAndConnect() {
        KeychainStore.mqttHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8883
        KeychainStore.mqttPort = Int(p)
        KeychainStore.mqttUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        KeychainStore.mqttPass = password

        WidgetSnapshotStore.saveConfig(WidgetConnectionConfig(
            routerIp: KeychainStore.lastIp,
            apiToken: KeychainStore.vpnDnsApiToken,
            mqttHost: KeychainStore.mqttHost,
            mqttPort: Int(p),
            mqttUser: KeychainStore.mqttUser,
            mqttPass: KeychainStore.mqttPass
        ))

        lastBanner = nil
        isRefreshing = true
        client.connect(
            host: KeychainStore.mqttHost,
            port: p,
            username: KeychainStore.mqttUser,
            password: KeychainStore.mqttPass,
            subscriptions: [
                "\(prefix)/status",
                "\(prefix)/resp",
                "\(prefix)/rebootlog",
                "\(prefix)/datausage"
            ]
        )
    }

    func disconnect() {
        isRefreshing = false
        client.disconnect()
    }

    func sendCommand(_ action: String, arg1: String = "", arg2: String = "", arg3: String = "", uiKey: String? = nil) {
        guard isConnected else { return }
        if action != "refresh" {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        if let uiKey {
            pendingActionKey = uiKey
        }
        let cid = "\(Int.random(in: 1000...9999))"
        var parts = [cid, action]
        if !arg3.isEmpty {
            parts.append(contentsOf: [arg1, arg2, arg3])
        } else if !arg2.isEmpty {
            parts.append(contentsOf: [arg1, arg2])
        } else if !arg1.isEmpty {
            parts.append(arg1)
        }
        let payload = parts.joined(separator: "|")

        if action == "rebootlog" {
            isLoadingLog = true
        } else if action == "datausage" || action == "datausage_set" {
            isLoadingDataUsage = true
        } else if action == "refresh" {
            isRefreshing = true
        }
        client.publish(topic: "\(prefix)/cmd", message: payload)
    }

    private func handleIncoming(topic: String, data: Data) {
        if topic == "\(prefix)/status" {
            isRefreshing = false
            pendingActionKey = nil
            if let decoded = try? JSONDecoder().decode(CloudM2000Status.self, from: data) {
                status = decoded
                let bpActive = (decoded.bypass80_active ?? 0) > 0
                let bNote = bpActive ? "Bypass 0mA" : (decoded.batteryTelemetry?.shortEstimateLabel ?? (decoded.isCharging ? "Đang sạc" : "Dùng pin"))
                WidgetSnapshotStore.saveSnapshot(WidgetSnapshot(
                    tech: decoded.techDisplay,
                    band: decoded.bandDisplay,
                    rsrp: decoded.rsrp,
                    batteryPct: decoded.batt_cap ?? 0,
                    isCharging: decoded.isCharging,
                    bypass80Active: bpActive,
                    batteryNote: bNote,
                    deviceTempC: decoded.deviceTempC,
                    batteryTempC: decoded.batteryTempC,
                    todayBytes: decoded.today_bytes ?? dataUsage?.today_bytes ?? 0,
                    source: "Cloud",
                    updatedAt: Date()
                ))
            }
        } else if topic == "\(prefix)/resp" {
            isRefreshing = false
            pendingActionKey = nil
            if let resp = try? JSONDecoder().decode(CloudCmdResp.self, from: data) {
                if resp.action == "ip", let ip = resp.msg, !ip.isEmpty {
                    externalIp = ip
                } else if let msg = resp.msg, !msg.isEmpty {
                    lastBanner = msg
                }
                if resp.action == "rebootlog" {
                    isLoadingLog = false
                } else if resp.action == "datausage" || resp.action == "datausage_set" {
                    isLoadingDataUsage = false
                }
            }
        } else if topic == "\(prefix)/rebootlog" {
            isLoadingLog = false
            if let resp = try? JSONDecoder().decode(RebootLogResponse.self, from: data) {
                rawRebootLog = resp.decodedLogText
                rebootEvents = RebootLogParser.parse(rawRebootLog)
            }
        } else if topic == "\(prefix)/datausage" {
            isLoadingDataUsage = false
            if let decoded = try? JSONDecoder().decode(DataUsageFullResponse.self, from: data) {
                dataUsage = decoded
            }
        }
    }
}

// MARK: - Main Remote Dashboard (LAN-like UI)

struct RemoteCloudView: View {
    @StateObject private var vm = RemoteCloudViewModel()
    @State private var confirmReboot = false
    @State private var confirmShutdown = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerCard

                if case .failed(let err) = vm.connectionState {
                    statusBanner(text: err, icon: "exclamationmark.triangle.fill", color: .red)
                } else if let banner = vm.lastBanner {
                    statusBanner(text: banner, icon: "checkmark.circle.fill", color: .green, dismissable: true)
                }

                telemetryGrid
                quickPowerCard
                menuSection

                if let ts = vm.status?.ts, !ts.isEmpty {
                    Text("Cập nhật lúc: \(ts) • Tiết kiệm pin (chỉ gửi khi mở app)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Điều khiển từ xa")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if vm.isConnected {
                        vm.sendCommand("refresh")
                    } else {
                        vm.saveAndConnect()
                    }
                } label: {
                    if vm.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .refreshable {
            if vm.isConnected {
                vm.sendCommand("refresh")
            } else {
                vm.saveAndConnect()
            }
        }
        .confirmationDialog("Khởi động lại M2000 từ xa?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Khởi động lại ngay", role: .destructive) {
                vm.sendCommand("reboot")
            }
            Button("Hủy", role: .cancel) {}
        }
        .confirmationDialog("Tắt nguồn M2000 từ xa?", isPresented: $confirmShutdown, titleVisibility: .visible) {
            Button("Tắt nguồn ngay", role: .destructive) {
                vm.sendCommand("shutdown")
            }
            Button("Hủy", role: .cancel) {}
        }
        .onAppear {
            if !vm.isConnected {
                vm.saveAndConnect()
            }
        }
    }

    // MARK: - Header Card (matches DashboardView)

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image("InseegoLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("Inseego M2000 (Từ xa)")
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text("\(statusSubtitle) • \(vm.status?.carrier?.isEmpty == false ? vm.status!.carrier! : "Đang đọc mạng")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                    Text("Uptime: \(vm.status?.uptime_sec.map { VpnDnsApi.formatUptime($0) } ?? "—")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let cap = vm.status?.batt_cap, cap >= 0 {
                let isCharging = vm.status?.isCharging == true
                VStack(alignment: .trailing, spacing: 4) {
                    Label("\(cap)%", systemImage: isCharging ? "battery.100.bolt" : "battery.75")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background((cap <= 20 ? Color.red : Color.green).opacity(0.12))
                        .foregroundStyle(cap <= 20 ? .red : .green)
                        .clipShape(Capsule())

                    if let est = vm.status?.batteryTelemetry?.shortEstimateLabel {
                        Text(est)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statusBanner(text: String, icon: String, color: Color, dismissable: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(text)
                .font(.footnote)
                .foregroundStyle(color)
            Spacer()
            if dismissable {
                Button {
                    vm.lastBanner = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 2x2 Telemetry Grid (matches DashboardView)

    private var telemetryGrid: some View {
        let st = vm.status
        let rsrpDouble = st?.rsrp.map { Double($0) }
        let crashes = st?.modem_crashes ?? 0
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            metricBox(
                title: "Công nghệ & Băng",
                value: st?.techDisplay ?? "—",
                sub: "Band: \(st?.bandDisplay ?? "—")",
                icon: "cellularbars",
                tint: .blue
            )
            metricBox(
                title: "Sóng (RSRP / SNR)",
                value: st?.rsrp.map { "\($0) dBm" } ?? "—",
                sub: "SNR: \(st?.snr.map { "\($0) dB" } ?? "—") • \(SignalSampler.describeRsrpQuality(rsrpDouble))",
                icon: "waveform.path.ecg",
                tint: .green
            )
            metricBox(
                title: "Nhiệt độ",
                value: st?.deviceTempC.map { String(format: "%.1f°C", $0) } ?? "—",
                sub: "Pin: \(st?.batteryTempC.map { String(format: "%.1f°C", $0) } ?? "—")",
                icon: "thermometer.medium",
                tint: .orange
            )
            metricBox(
                title: "Chống Reboot",
                value: crashes == 0 ? "An toàn (0)" : "Đã cứu \(crashes) lần",
                sub: "Modem: \(st?.modem_level ?? "—")",
                icon: "checkmark.shield.fill",
                tint: crashes == 0 ? .mint : .orange
            )
        }
    }

    private func metricBox(title: String, value: String, sub: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Quick Power Card (matches DashboardView)

    private var quickPowerCard: some View {
        HStack(spacing: 12) {
            Button {
                confirmReboot = true
            } label: {
                Label("Khởi động lại", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .disabled(!vm.isConnected)

            Button {
                confirmShutdown = true
            } label: {
                Label("Tắt nguồn", systemImage: "power")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(!vm.isConnected)
        }
    }

    // MARK: - Menu Cards (matches DashboardView)

    private var menuSection: some View {
        VStack(spacing: 12) {
            NavigationLink {
                RemoteBatteryView(vm: vm)
            } label: {
                menuCard(
                    title: "Pin & Chế độ nguồn",
                    subtitle: batteryMenuSubtitle,
                    icon: "battery.75",
                    color: .orange
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                RemoteWifiView(vm: vm)
            } label: {
                menuCard(
                    title: "Cài đặt Wi-Fi",
                    subtitle: wifiMenuSubtitle,
                    icon: "wifi",
                    color: .indigo
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                RemoteDataUsageView(vm: vm)
            } label: {
                menuCard(
                    title: "Dữ liệu đã dùng",
                    subtitle: dataUsageMenuSubtitle,
                    icon: "chart.bar.fill",
                    color: .purple
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                RemoteVpnDnsView(vm: vm)
            } label: {
                menuCard(
                    title: "Cấu hình VPN & DNS",
                    subtitle: vpnDnsMenuSubtitle,
                    icon: "shield.lefthalf.filled",
                    color: .cyan
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                RemoteRebootLogView(vm: vm)
            } label: {
                menuCard(
                    title: "Nhật ký chống Reboot",
                    subtitle: "Xem lịch sử crash 5G, tự hồi sóng & dịch Tiếng Việt",
                    icon: "checkmark.shield.fill",
                    color: .mint
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                RemoteBrokerSettingsView(vm: vm)
            } label: {
                menuCard(
                    title: "Cài đặt EMQX Cloud",
                    subtitle: "\(vm.host):\(vm.portText)",
                    icon: "icloud.fill",
                    color: .blue
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func menuCard(title: String, subtitle: String, icon: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 42, height: 42)
                .background(color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var batteryMenuSubtitle: String {
        guard let st = vm.status else { return "USB Bypass 80%, Battery Health, Ngắt sạc thủ công" }
        if (st.bypass80_active ?? 0) > 0 {
            return "USB Bypass 80%: Đang chạy nguồn ngoài (0 mA)"
        }
        if (st.bypass80_enabled ?? 0) > 0 {
            return "USB Bypass 80%: Đang bật (Tụt ≤ 70% tự sạc lại)"
        }
        let bh = (st.bh_enabled ?? 0) > 0 ? "Bảo vệ Pin: Bật (\(st.bh_min ?? 70)-\(st.bh_max ?? 80)%)" : "Bảo vệ Pin: Tắt"
        let ms = (st.bh_manual_stop ?? 0) > 0 ? " • Đang ngắt sạc" : ""
        return bh + ms
    }

    private var wifiMenuSubtitle: String {
        guard let st = vm.status else { return "Thiết bị kết nối, Kích/Chặn, Bật/tắt & Ngủ Wi-Fi" }
        let ssid = st.wifi_ssid?.isEmpty == false ? st.wifi_ssid! : "Wi-Fi"
        let state = (st.wifi_enabled ?? 1) > 0 ? "Đang bật" : "Đang tắt"
        let cnt = st.wifi_clients_count ?? (st.wifi_clients?.count ?? 0)
        return "\(ssid) (\(state)) • \(cnt) máy kết nối • Ngủ: \(st.deepSleepLabel)"
    }

    private var dataUsageMenuSubtitle: String {
        guard let du = vm.dataUsage else { return "Chu kỳ tháng, ngày reset, đặt mốc & lịch sử 14 ngày" }
        let usedStr = AppViewModel.formatBytes(du.usedBytes)
        if du.limitBytes > 0 {
            return "Chu kỳ: \(usedStr) / \(AppViewModel.formatBytes(du.limitBytes)) • Reset ngày \(du.reset_day ?? 1)"
        }
        return "Chu kỳ: \(usedStr) • Reset ngày \(du.reset_day ?? 1)"
    }

    private var vpnDnsMenuSubtitle: String {
        guard let st = vm.status else { return "Đổi DNS chặn quảng cáo & bật/tắt OpenVPN từ xa" }
        let dns = st.dns_custom?.isEmpty == false ? "DNS: \(st.dns_custom!)" : "DNS mặc định"
        let vpn = (st.vpn_status ?? "off").hasPrefix("up:") ? "VPN: Đang bật" : "VPN: Tắt"
        return "\(dns) • \(vpn)"
    }

    private var statusDotColor: Color {
        switch vm.connectionState {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        case .failed: return .red
        }
    }

    private var statusSubtitle: String {
        switch vm.connectionState {
        case .connected: return "Cloud Online"
        case .connecting: return "Đang kết nối..."
        case .disconnected: return "Chưa kết nối"
        case .failed: return "Lỗi kết nối"
        }
    }
}

// MARK: - Subview 1: Remote Battery & Power Modes

struct RemoteBatteryView: View {
    @ObservedObject var vm: RemoteCloudViewModel

    @State private var minPercent = 70
    @State private var maxPercent = 80
    @State private var durationHours = 16
    @State private var syncedInitial = false

    var body: some View {
        List {
            if let banner = vm.lastBanner {
                Section {
                    Label(banner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let st = vm.status {
                let bhEnabled = (st.bh_enabled ?? 0) > 0
                let manualStop = (st.bh_manual_stop ?? 0) > 0
                let suspended = (st.bh_suspended ?? 0) > 0
                let online = (st.batt_online ?? 0) > 0
                let bpEnabled = (st.bypass80_enabled ?? 0) > 0
                let bpActive = (st.bypass80_active ?? 0) > 0

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: bpActive ? "bolt.shield.fill" : "bolt.horizontal.circle.fill")
                            .font(.title3)
                            .foregroundStyle(bpEnabled ? .green : .secondary)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Duy trì 80% pin (Dùng nguồn ngoài)")
                                .font(.subheadline.weight(.semibold))
                            if bpActive {
                                Text("Đang chạy nguồn ngoài • Pin 0 mA • USB \(st.bypass80_usb_ma ?? 0) mA")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else if bpEnabled {
                                Text(online ? "Đang bật • Sẽ giữ ở 80% khi đạt ngưỡng" : "Đang bật • Chờ cắm nguồn ngoài")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text("Đang tắt • Sạc pin bình thường")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { bpEnabled },
                            set: { newVal in
                                vm.sendCommand("bypass80", arg1: newVal ? "1" : "0")
                            }
                        ))
                        .labelsHidden()
                    }
                } header: {
                    Text("USB Bypass 80% (Tách biệt với Bảo vệ Pin)")
                } footer: {
                    Text("Sạc đến 80% sẽ ngắt dòng sạc vào pin (0 mA) để máy chạy trực tiếp bằng nguồn ngoài. Nếu pin tụt xuống ≤ 70% sẽ tự động sạc lại lên 80%.")
                }

                Section("Trạng thái Pin hiện tại") {
                    row("Mức pin", st.batt_cap.map { "\($0)%" } ?? "—")
                    if let bt = st.batteryTelemetry {
                        row("Thời gian ước tính", bt.fullEstimateLabel)
                        row("Điện áp / Dòng / Công suất", bt.electricalSummary)
                    }
                    row("Nhiệt độ Pin", st.batteryTempC.map { String(format: "%.1f°C", $0) } ?? "—")
                    row("Nguồn ngoài (USB/Sạc)", online ? "Đang cắm nguồn" : "Dùng pin")
                    row("Bảo vệ Pin (Battery Health)", bhEnabled ? "Đang bật" : "Đang tắt")
                    row("Ngắt sạc thủ công", manualStop ? "Đang ngắt sạc" : "Không")
                    row("Trạng thái ngõ sạc", suspended ? "Đang tạm dừng nạp" : "Cho phép nạp")
                    row("Thời gian đã cắm", formatDuration(st.bh_elapsed ?? 0))
                }

                Section("Điều khiển nhanh từ xa") {
                    Button(manualStop ? "Tiếp tục sạc pin" : "Ngắt sạc thủ công (Dùng nguồn trực tiếp)") {
                        vm.sendCommand("batt_manual", arg1: manualStop ? "0" : "1")
                    }
                    Button(bhEnabled ? "Tắt chế độ bảo vệ Pin" : "Bật chế độ bảo vệ Pin") {
                        vm.sendCommand("batt_health", arg1: bhEnabled ? "0" : "1")
                    }
                    Button("Kích hoạt bảo vệ Pin ngay (~30 giây)") {
                        vm.sendCommand("batt_activate")
                    }
                    Button("Đặt lại bộ đếm thời gian cắm sạc") {
                        vm.sendCommand("batt_reset_timer")
                    }
                }

                Section("Ngưỡng bảo vệ Pin") {
                    Stepper("Sạc lại khi dưới (Min): \(minPercent)%", value: $minPercent, in: 20...95, step: 5)
                    Stepper("Dừng sạc ở mức (Max): \(maxPercent)%", value: $maxPercent, in: 30...100, step: 5)
                    Stepper("Chờ trước khi kích hoạt: \(durationHours) giờ", value: $durationHours, in: 1...72)
                    Button("Lưu ngưỡng bảo vệ Pin") {
                        let safeMin = min(minPercent, maxPercent - 5)
                        vm.sendCommand("batt_cap", arg1: "\(safeMin)", arg2: "\(maxPercent)", arg3: "\(durationHours)")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                Section {
                    Text("Đang đợi dữ liệu pin từ M2000...")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Pin & Chế độ nguồn")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { vm.sendCommand("refresh") } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .onAppear {
            syncFromStatus()
        }
        .onChange(of: vm.status?.ts) { _ in
            if !syncedInitial { syncFromStatus() }
        }
    }

    private func syncFromStatus() {
        guard let st = vm.status else { return }
        if let mn = st.bh_min, mn >= 20 { minPercent = mn }
        if let mx = st.bh_max, mx >= 30 { maxPercent = mx }
        if let dur = st.bh_duration, dur >= 3600 { durationHours = max(1, dur / 3600) }
        syncedInitial = true
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func formatDuration(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        return "\(h) giờ \(m) phút"
    }
}

// MARK: - Subview 2: Remote Wi-Fi Settings

struct RemoteWifiView: View {
    @ObservedObject var vm: RemoteCloudViewModel

    @State private var selectedSleepMin: Int = 30
    @State private var confirmDisableWifi = false
    @State private var pendingBlockClient: WifiClientItem?
    @State private var syncedInitial = false

    private let sleepOptions: [(min: Int, label: String)] = [
        (5, "Sau 5 phút"),
        (10, "Sau 10 phút"),
        (15, "Sau 15 phút"),
        (30, "Sau 30 phút"),
        (60, "Sau 60 phút"),
        (0, "Không bao giờ (Luôn bật)")
    ]

    var body: some View {
        Form {
            if let banner = vm.lastBanner {
                Section {
                    Label(banner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let st = vm.status {
                let wifiOn = (st.wifi_enabled ?? 1) > 0
                let clients = st.wifi_clients ?? []
                let blocked = st.wifi_blocked ?? []

                Section {
                    if clients.isEmpty {
                        Text("Hiện chưa có thiết bị nào đang kết nối Wi-Fi.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(clients) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top) {
                                    Image(systemName: "laptopcomputer.and.iphone")
                                        .foregroundStyle(.indigo)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName)
                                            .font(.subheadline.weight(.semibold))
                                        Text(item.detailLine)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }

                                let kickKey = "kick_\(item.mac)"
                                let blockKey = "block_\(item.mac)"
                                let isRowBusy = (vm.pendingActionKey == kickKey || vm.pendingActionKey == blockKey)
                                HStack(spacing: 10) {
                                    Button {
                                        vm.sendCommand("wifi_kick", arg1: item.mac, uiKey: kickKey)
                                    } label: {
                                        HStack(spacing: 5) {
                                            if vm.pendingActionKey == kickKey { ProgressView().scaleEffect(0.8) }
                                            Label(vm.pendingActionKey == kickKey ? "Đang kích..." : "Kích", systemImage: "eject.fill")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.orange)
                                    .disabled(isRowBusy)

                                    Button(role: .destructive) {
                                        pendingBlockClient = item
                                    } label: {
                                        HStack(spacing: 5) {
                                            if vm.pendingActionKey == blockKey { ProgressView().scaleEffect(0.8) }
                                            Label(vm.pendingActionKey == blockKey ? "Đang chặn..." : "Chặn", systemImage: "hand.raised.fill")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                    .disabled(isRowBusy)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Thiết bị đang kết nối Wi-Fi (\(clients.count))")
                } footer: {
                    Text("• Kích: đá thiết bị ra khỏi Wi-Fi ngay (không chặn).\n• Chặn: đá ra và khóa MAC không cho kết nối lại.")
                }

                Section("Danh sách đã chặn (\(blocked.count))") {
                    if blocked.isEmpty {
                        Text("Chưa có thiết bị nào bị chặn.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(blocked) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(.subheadline.weight(.medium))
                                    Text(item.mac.uppercased())
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Bỏ chặn") {
                                    vm.sendCommand("wifi_unblock", arg1: item.mac)
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(.green)
                            }
                        }
                    }
                }

                Section("Trạng thái Wi-Fi hiện tại") {
                    HStack {
                        Text("Tên Wi-Fi (SSID)").foregroundStyle(.secondary)
                        Spacer()
                        Text(st.wifi_ssid?.isEmpty == false ? st.wifi_ssid! : "—")
                            .fontWeight(.semibold)
                    }
                    HStack {
                        Text("Phát sóng Wi-Fi").foregroundStyle(.secondary)
                        Spacer()
                        Text(wifiOn ? "Đang bật" : "Đang tắt")
                            .fontWeight(.semibold)
                            .foregroundStyle(wifiOn ? .green : .red)
                    }
                    HStack {
                        Text("Chế độ ngủ hiện tại").foregroundStyle(.secondary)
                        Spacer()
                        Text(st.deepSleepLabel)
                    }
                }

                Section {
                    if wifiOn {
                        Button("Tắt phát Wi-Fi từ xa", role: .destructive) {
                            confirmDisableWifi = true
                        }
                    } else {
                        Button("Bật lại phát Wi-Fi từ xa") {
                            vm.sendCommand("wifi_toggle", arg1: "1")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } header: {
                    Text("Bật / Tắt sóng Wi-Fi")
                } footer: {
                    Text("Khi tắt Wi-Fi, các máy kết nối Wi-Fi M2000 sẽ ngắt mạng, nhưng kết nối 5G & Cloud MQTT vẫn chạy bình thường nên bạn vẫn bật lại từ xa được.")
                }

                Section {
                    Picker("Tự động ngủ (tắt Wi-Fi)", selection: $selectedSleepMin) {
                        ForEach(sleepOptions, id: \.min) { opt in
                            Text(opt.label).tag(opt.min)
                        }
                    }

                    Button {
                        vm.sendCommand("wifi_sleep", arg1: "\(selectedSleepMin)")
                    } label: {
                        Text("Lưu chế độ ngủ Wi-Fi")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } header: {
                    Text("Chế độ ngủ Wi-Fi (Deep Sleep)")
                } footer: {
                    Text("Chọn thời gian không hoạt động trước khi M2000 tắt Wi-Fi để tiết kiệm pin. Chọn \"Không bao giờ\" nếu muốn phát Wi-Fi liên tục 24/7.")
                }
            }
        }
        .navigationTitle("Cài đặt Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { vm.sendCommand("refresh") } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .confirmationDialog("Tắt phát sóng Wi-Fi trên M2000?", isPresented: $confirmDisableWifi, titleVisibility: .visible) {
            Button("Tắt Wi-Fi ngay", role: .destructive) {
                vm.sendCommand("wifi_toggle", arg1: "0")
            }
            Button("Hủy", role: .cancel) {}
        }
        .confirmationDialog(
            "Chặn thiết bị \"\(pendingBlockClient?.displayName ?? "")\" từ xa?",
            isPresented: Binding(
                get: { pendingBlockClient != nil },
                set: { if !$0 { pendingBlockClient = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Chặn & Ngắt kết nối ngay", role: .destructive) {
                if let target = pendingBlockClient {
                    pendingBlockClient = nil
                    vm.sendCommand("wifi_block", arg1: target.mac, arg2: target.displayName, uiKey: "block_\(target.mac)")
                }
            }
            Button("Hủy", role: .cancel) {
                pendingBlockClient = nil
            }
        } message: {
            Text("Thiết bị sẽ bị ngắt Wi-Fi ngay và không thể kết nối lại cho đến khi bạn bấm Bỏ chặn.")
        }
        .onAppear {
            syncFromStatus()
        }
        .onChange(of: vm.status?.ts) { _ in
            if !syncedInitial { syncFromStatus() }
        }
    }

    private func syncFromStatus() {
        guard let st = vm.status, let m = st.deep_sleep_min else { return }
        if sleepOptions.contains(where: { $0.min == m }) {
            selectedSleepMin = m
        }
        syncedInitial = true
    }
}

// MARK: - Subview 3: Remote VPN & DNS

struct RemoteVpnDnsView: View {
    @ObservedObject var vm: RemoteCloudViewModel

    @State private var customPrimary = ""
    @State private var customSecondary = ""
    @State private var optimisticDnsId: String?
    @State private var optimisticWarpOn: Bool?

    private func isPresetSelected(_ preset: DnsPresetItem, status st: CloudM2000Status) -> Bool {
        if let opt = optimisticDnsId {
            return opt == preset.id
        }
        let custom = (st.dns_custom ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let active = (st.dns_active ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if preset.isDefault {
            return custom.isEmpty
        }
        return custom.contains(preset.primary) || active.contains(preset.primary)
    }

    var body: some View {
        Form {
            if let banner = vm.lastBanner {
                Section {
                    Label(banner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let st = vm.status {
                Section("DNS chặn quảng cáo / tùy chỉnh") {
                    HStack {
                        Text("DNS đang dùng").foregroundStyle(.secondary)
                        Spacer()
                        Text(st.dns_custom?.isEmpty == false ? st.dns_custom! : "Mặc định nhà mạng")
                            .font(.footnote.monospaced())
                            .multilineTextAlignment(.trailing)
                    }
                    if let active = st.dns_active, !active.isEmpty {
                        HStack {
                            Text("DNS hệ thống").foregroundStyle(.secondary)
                            Spacer()
                            Text(active)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }

                    ForEach(DnsPresetItem.builtIn) { preset in
                        let isSelected = isPresetSelected(preset, status: st)
                        let key = "dns_\(preset.id)"
                        let isPending = (vm.pendingActionKey == key)
                        Button {
                            optimisticDnsId = preset.id
                            if preset.isDefault {
                                vm.sendCommand("dns_default", uiKey: key)
                            } else {
                                vm.sendCommand("dns_set", arg1: preset.primary, arg2: preset.secondary, uiKey: key)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .green : .primary)
                                    Text(preset.isDefault ? preset.subtitle : "\(preset.primary) / \(preset.secondary)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isPending {
                                    ProgressView()
                                } else if isSelected {
                                    HStack(spacing: 4) {
                                        Text("Đang dùng")
                                            .font(.caption2.weight(.semibold))
                                        Image(systemName: "checkmark.circle.fill")
                                    }
                                    .foregroundStyle(.green)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(isSelected ? Color.green.opacity(0.08) : nil)
                    }
                }

                Section("Nhập DNS tùy chỉnh") {
                    TextField("DNS Chính (vd: 94.140.14.14)", text: $customPrimary)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                    TextField("DNS Phụ (vd: 94.140.15.15)", text: $customSecondary)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                    Button("Áp dụng DNS tùy chỉnh") {
                        let p1 = customPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p2 = customSecondary.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !p1.isEmpty else { return }
                        vm.sendCommand("dns_set", arg1: p1, arg2: p2)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(customPrimary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section {
                    let serverWarpOn = (st.vpn_status ?? "").hasPrefix("up:WARP-1.1.1.1")
                    let serverWarpConnecting = (st.vpn_status ?? "").hasPrefix("connecting:WARP-1.1.1.1")
                    let isWarpOn = optimisticWarpOn ?? (serverWarpOn || serverWarpConnecting)
                    let isWarpPending = (vm.pendingActionKey == "warp_toggle")
                    HStack(spacing: 12) {
                        Image(systemName: isWarpOn ? "bolt.shield.fill" : "shield.lefthalf.filled")
                            .font(.title3)
                            .foregroundStyle(isWarpOn ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cloudflare WARP (1.1.1.1)")
                                .font(.subheadline.weight(.semibold))
                            if serverWarpConnecting || isWarpPending {
                                Text(isWarpOn ? "Đang bật WARP (3-5 giây)..." : "Đang tắt WARP...")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if serverWarpOn {
                                Text(vpnDisplay(st.vpn_status ?? "up:WARP-1.1.1.1"))
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else if isWarpOn {
                                Text("Đang chờ M2000 kết nối WARP...")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text("Đang tắt • Bật 1 chạm cho toàn bộ Wi-Fi M2000")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isWarpPending {
                            ProgressView()
                        } else {
                            Toggle("", isOn: Binding(
                                get: { isWarpOn },
                                set: { enable in
                                    optimisticWarpOn = enable
                                    vm.sendCommand("warp_set", arg1: enable ? "1" : "0", uiKey: "warp_toggle")
                                }
                            ))
                            .labelsHidden()
                            .tint(.orange)
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("VPN Miễn phí 1.1.1.1 WARP")
                } footer: {
                    Text("Bật/tắt đường hầm Cloudflare WARP 1.1.1.1 từ xa qua EMQX Cloud. Khi tắt tiến trình dừng hẳn (0 MB RAM).")
                }

                Section("OpenVPN & IP công cộng") {
                    HStack {
                        Text("Trạng thái VPN").foregroundStyle(.secondary)
                        Spacer()
                        Text(vpnDisplay(st.vpn_status ?? "off"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle((st.vpn_status ?? "").hasPrefix("up:") ? .green : .secondary)
                    }

                    if !vm.externalIp.isEmpty {
                        HStack {
                            Text("IP công cộng").foregroundStyle(.secondary)
                            Spacer()
                            Text(vm.externalIp)
                                .font(.footnote.monospaced().weight(.semibold))
                        }
                    }

                    HStack(spacing: 12) {
                        Button("Kiểm tra IP") {
                            vm.sendCommand("ip")
                        }
                        .buttonStyle(.bordered)

                        if (st.vpn_status ?? "off") != "off" {
                            Button("Ngắt VPN", role: .destructive) {
                                vm.sendCommand("vpn_stop")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if let profiles = st.profiles, !profiles.isEmpty {
                        ForEach(profiles, id: \.self) { prof in
                            Button {
                                vm.sendCommand("vpn_connect", arg1: prof)
                            } label: {
                                HStack {
                                    Image(systemName: "lock.shield.fill")
                                        .foregroundStyle(.cyan)
                                    Text(prof)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("Kết nối")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                    }

                    Button {
                        vm.sendCommand("vpn_vpngate", arg1: "ANY")
                    } label: {
                        Label("Kết nối nhanh VPNGate miễn phí (ANY)", systemImage: "globe.asia.australia.fill")
                    }
                }
            }
        }
        .navigationTitle("VPN & DNS từ xa")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: vm.status?.dns_custom) { _ in
            optimisticDnsId = nil
        }
        .onChange(of: vm.status?.vpn_status) { newVal in
            let v = newVal ?? "off"
            guard let target = optimisticWarpOn else { return }
            if target {
                // Chỉ xóa optimistic khi đã lên hẳn WARP hoặc có lỗi thật, không giật ngược khi đang connecting/off cũ
                if v.hasPrefix("up:WARP-1.1.1.1") || v.hasPrefix("error:") {
                    optimisticWarpOn = nil
                }
            } else {
                if v == "off" || !v.contains("WARP-1.1.1.1") {
                    optimisticWarpOn = nil
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { vm.sendCommand("refresh") } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }

    private func vpnDisplay(_ raw: String) -> String {
        if raw.hasPrefix("up:") {
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let name = parts.count > 1 && !parts[1].isEmpty ? parts[1] : "OpenVPN"
            let colo = parts.count > 2 ? parts[2] : ""
            let ip = parts.count > 3 ? parts[3] : ""
            var extras: [String] = []
            if !colo.isEmpty { extras.append(colo) }
            if !ip.isEmpty { extras.append(ip) }
            if !extras.isEmpty {
                return "Đang bật (\(name) • \(extras.joined(separator: " • ")))"
            }
            return "Đang bật (\(name))"
        }
        if raw.hasPrefix("connecting") { return "Đang kết nối..." }
        if raw.hasPrefix("error:") { return "Lỗi: \(raw.dropFirst(6))" }
        return "Đã tắt"
    }
}

// MARK: - Subview 4: Remote Anti-Reboot Log

struct RemoteRebootLogView: View {
    @ObservedObject var vm: RemoteCloudViewModel

    @State private var tab = 0
    @State private var confirmClear = false
    @State private var copiedToast = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Chế độ xem", selection: $tab) {
                Text("Tóm tắt Tiếng Việt").tag(0)
                Text("Log gốc (Raw)").tag(1)
            }
            .pickerStyle(.segmented)
            .padding()

            if vm.isLoadingLog {
                Spacer()
                ProgressView("Đang tải nhật ký từ M2000 qua Cloud...")
                Spacer()
            } else if tab == 0 {
                List {
                    if let st = vm.status {
                        Section("Trạng thái bảo vệ chống Reboot") {
                            HStack {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(.mint)
                                Text(st.logger_status ?? "Đang chạy")
                                    .font(.caption)
                            }
                            HStack {
                                Text("Modem SSR / Crash").foregroundStyle(.secondary)
                                Spacer()
                                Text("\(st.modem_level ?? "—") • \(st.modem_crashes ?? 0) lần")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }

                    Section("Sự kiện đã ghi nhận (\(vm.rebootEvents.count))") {
                        if vm.rebootEvents.isEmpty {
                            Text("Chưa có sự cố hoặc lần tự hồi nào trong nhật ký.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(vm.rebootEvents) { ev in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: ev.icon)
                                            .foregroundStyle(ev.color)
                                        Text(ev.title)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(ev.timeVn)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(ev.causeVi)
                                        .font(.footnote)
                                    if !ev.metrics.isEmpty {
                                        Text(ev.metrics)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            } else {
                ScrollView {
                    Text(vm.rawRebootLog.isEmpty ? "(Trống)" : vm.rawRebootLog)
                        .font(.caption2.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                }
            }
        }
        .navigationTitle("Nhật ký chống Reboot")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = vm.rawRebootLog
                    copiedToast = true
                } label: {
                    Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                }
                .disabled(vm.rawRebootLog.isEmpty)

                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Image(systemName: "trash")
                }

                Button {
                    vm.sendCommand("rebootlog")
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .confirmationDialog("Xóa sạch nhật ký chống Reboot trên M2000?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Xóa sạch ngay", role: .destructive) {
                vm.sendCommand("rebootlog_clear")
                vm.rawRebootLog = ""
                vm.rebootEvents = []
            }
            Button("Hủy", role: .cancel) {}
        }
        .onAppear {
            if vm.rawRebootLog.isEmpty && !vm.isLoadingLog {
                vm.sendCommand("rebootlog")
            }
        }
    }
}

// MARK: - Subview 5: EMQX Cloud Settings

struct RemoteBrokerSettingsView: View {
    @ObservedObject var vm: RemoteCloudViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Thông tin EMQX Cloud (TLS 8883)") {
                TextField("EMQX Host", text: $vm.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("TLS Port (8883)", text: $vm.portText)
                    .keyboardType(.numberPad)
                TextField("Username", text: $vm.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $vm.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section {
                Button {
                    vm.saveAndConnect()
                    dismiss()
                } label: {
                    Text("Lưu & Kết nối lại")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } footer: {
                Text("M2000 đã tắt gửi định kỳ 60 giây để tiết kiệm pin tối đa. M2000 chỉ gửi dữ liệu khi bạn mở màn hình Điều khiển từ xa hoặc bấm Làm mới.")
            }
        }
        .navigationTitle("Cài đặt EMQX Cloud")
        .navigationBarTitleDisplayMode(.inline)
    }
}
