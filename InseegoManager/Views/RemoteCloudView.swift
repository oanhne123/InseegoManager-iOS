import SwiftUI

struct CloudM2000Status: Decodable, Sendable {
    let ok: Bool?
    let ts: String?
    let uptime_sec: Int?
    let batt_cap: Int?
    let batt_status: String?
    let batt_online: Int?
    let batt_ma: Int?
    let batt_volt_mv: Int?
    let batt_full_mah: Int?
    let batt_temp_x10: Int?
    let dev_temp_raw: Int?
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

    var bandDisplay: String {
        let b = (band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lb = (lte_band ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !b.isEmpty && !lb.isEmpty && b != lb {
            return "n\(b) + B\(lb)"
        }
        if !b.isEmpty {
            return (tech ?? "").uppercased().contains("5G") ? "n\(b)" : "B\(b)"
        }
        return "—"
    }
}

private struct CloudCmdResp: Decodable {
    let id: String?
    let action: String?
    let ok: Bool?
    let msg: String?
}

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

    private let client = SimpleMqttClient()
    private let prefix = "m2000"

    init() {
        client.onStateChange = { [weak self] st in
            Task { @MainActor in
                self?.connectionState = st
                if st == .connected {
                    self?.sendCommand("refresh")
                }
            }
        }
        client.onMessage = { [weak self] topic, data in
            Task { @MainActor in
                self?.handleIncoming(topic: topic, data: data)
            }
        }
    }

    var isConnected: Bool { connectionState == .connected }

    func saveAndConnect() {
        KeychainStore.mqttHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8883
        KeychainStore.mqttPort = Int(p)
        KeychainStore.mqttUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        KeychainStore.mqttPass = password

        lastBanner = nil
        client.connect(
            host: KeychainStore.mqttHost,
            port: p,
            username: KeychainStore.mqttUser,
            password: KeychainStore.mqttPass,
            subscriptions: [
                "\(prefix)/status",
                "\(prefix)/resp",
                "\(prefix)/rebootlog"
            ]
        )
    }

    func disconnect() {
        client.disconnect()
    }

    func sendCommand(_ action: String, arg1: String = "", arg2: String = "") {
        guard isConnected else { return }
        let cid = "\(Int.random(in: 1000...9999))"
        var payload = "\(cid)|\(action)"
        if !arg1.isEmpty || !arg2.isEmpty {
            payload += "|\(arg1)"
            if !arg2.isEmpty {
                payload += "|\(arg2)"
            }
        }
        if action == "rebootlog" {
            isLoadingLog = true
        }
        client.publish(topic: "\(prefix)/cmd", message: payload)
    }

    private func handleIncoming(topic: String, data: Data) {
        if topic == "\(prefix)/status" {
            if let decoded = try? JSONDecoder().decode(CloudM2000Status.self, from: data) {
                status = decoded
            }
        } else if topic == "\(prefix)/resp" {
            if let resp = try? JSONDecoder().decode(CloudCmdResp.self, from: data) {
                if resp.action == "ip", let ip = resp.msg, !ip.isEmpty {
                    externalIp = ip
                } else if let msg = resp.msg, !msg.isEmpty {
                    lastBanner = msg
                }
                if resp.action == "rebootlog" {
                    isLoadingLog = false
                }
            }
        } else if topic == "\(prefix)/rebootlog" {
            isLoadingLog = false
            if let resp = try? JSONDecoder().decode(RebootLogResponse.self, from: data) {
                rawRebootLog = resp.decodedLogText
                rebootEvents = RebootLogParser.parse(rawRebootLog)
            }
        }
    }
}

struct RemoteCloudView: View {
    @StateObject private var vm = RemoteCloudViewModel()
    @State private var showBrokerConfig = false
    @State private var showRebootLogSheet = false
    @State private var confirmReboot = false
    @State private var confirmShutdown = false

    var body: some View {
        Form {
            connectionSection

            if let banner = vm.lastBanner {
                Section {
                    Label(banner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let st = vm.status {
                overviewSection(st)
                dnsRemoteSection(st)
                vpnRemoteSection(st)
                protectionRemoteSection(st)
                powerRemoteSection
            } else if vm.isConnected {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Đang đợi M2000 gửi dữ liệu từ xa...")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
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
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showRebootLogSheet) {
            remoteRebootLogSheet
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
            vm.saveAndConnect()
        }
        .onDisappear {
            vm.disconnect()
        }
    }

    // MARK: - Sections

    private var connectionSection: some View {
        Section {
            HStack {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                    Text("\(vm.host):\(vm.portText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(showBrokerConfig ? "Ẩn" : "Cài đặt") {
                    showBrokerConfig.toggle()
                }
                .font(.caption.weight(.medium))
            }

            if case .failed(let msg) = vm.connectionState {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if showBrokerConfig {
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
                Button("Lưu & Kết nối lại") {
                    vm.saveAndConnect()
                    showBrokerConfig = false
                }
                .buttonStyle(.borderedProminent)
            }
        } header: {
            Text("Kết nối Cloud MQTT (Không cần Wi-Fi M2000)")
        }
    }

    private func overviewSection(_ st: CloudM2000Status) -> some View {
        Section("Trạng thái M2000 trực tiếp") {
            kvRow("Cập nhật lúc", st.ts ?? "—")
            kvRow("Uptime", st.uptime_sec.map { VpnDnsApi.formatUptime($0) } ?? "—")
            if let bt = st.batteryTelemetry {
                kvRow("Pin", "\(bt.capacity)% • \(bt.shortEstimateLabel)")
                kvRow("Nguồn / Dòng", "\(bt.isOnline ? "Đang cắm nguồn" : "Dùng pin") • \(bt.electricalSummary)")
            }
            kvRow("Mạng & Băng tần", "\(st.carrier ?? "—") • \(st.tech ?? "—") (\(st.bandDisplay))")
            kvRow("Tín hiệu", "\(st.bars ?? 0)/5 vạch • RSRP \(st.rsrp ?? 0) dBm • SNR \(st.snr ?? 0) dB")
            if let dt = st.deviceTempC {
                let btStr = st.batteryTempC.map { String(format: "%.1f°C", $0) } ?? "—"
                kvRow("Nhiệt độ", String(format: "Thiết bị %.1f°C • Pin %@", dt, btStr))
            }
        }
    }

    private func dnsRemoteSection(_ st: CloudM2000Status) -> some View {
        Section("Đổi DNS từ xa") {
            VStack(alignment: .leading, spacing: 2) {
                Text("DNS đang dùng")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text((st.dns_custom?.isEmpty == false ? st.dns_custom : st.dns_active) ?? "Mặc định")
                    .font(.caption.monospaced())
            }
            ForEach(DnsPresetItem.builtIn) { preset in
                let active = preset.isDefault
                    ? (st.dns_custom ?? "").isEmpty
                    : (st.dns_custom ?? "").contains(preset.primary)
                Button {
                    if preset.isDefault {
                        vm.sendCommand("dns_default")
                    } else {
                        vm.sendCommand("dns_set", arg1: preset.primary, arg2: preset.secondary)
                    }
                } label: {
                    HStack {
                        Text(preset.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        if active {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
        }
    }

    private func vpnRemoteSection(_ st: CloudM2000Status) -> some View {
        let raw = st.vpn_status ?? "off"
        let isUpOrConn = raw.hasPrefix("up:") || raw.hasPrefix("connecting")
        return Section("Điều khiển VPN từ xa") {
            kvRow("Trạng thái VPN", raw == "off" ? "Đã tắt" : raw)

            HStack {
                Button {
                    vm.sendCommand("ip")
                } label: {
                    Label(vm.externalIp.isEmpty ? "Kiểm tra IP" : "IP: \(vm.externalIp)", systemImage: "globe")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)

                Spacer()

                if isUpOrConn {
                    Button("Ngắt VPN", role: .destructive) {
                        vm.sendCommand("vpn_stop")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }

            ForEach((st.profiles ?? []).sorted(), id: \.self) { prof in
                HStack {
                    Text(prof)
                        .font(.subheadline)
                    Spacer()
                    Button("Kết nối") {
                        vm.sendCommand("vpn_connect", arg1: prof)
                    }
                    .buttonStyle(.bordered)
                    .font(.caption.weight(.semibold))
                }
            }

            Button {
                vm.sendCommand("vpn_vpngate", arg1: "ANY")
            } label: {
                Label("Kết nối VPNGate nhanh nhất (ANY)", systemImage: "bolt.fill")
                    .font(.footnote.weight(.medium))
            }
        }
    }

    private func protectionRemoteSection(_ st: CloudM2000Status) -> some View {
        Section("Chống Reboot & Nhật ký từ xa") {
            kvRow("Chế độ SSR Modem", st.modem_level ?? "—")
            kvRow("Modem / Wi-Fi crash", "\(st.modem_crashes ?? 0) / \(st.wlan_crashes ?? 0)")
            Button {
                vm.sendCommand("rebootlog")
                showRebootLogSheet = true
            } label: {
                Label("Đọc Nhật ký chống Reboot (Tiếng Việt)", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.medium))
            }
        }
    }

    private var powerRemoteSection: some View {
        Section("Nguồn thiết bị từ xa") {
            Button("Khởi động lại M2000") {
                confirmReboot = true
            }
            .foregroundStyle(.orange)

            Button("Tắt nguồn M2000", role: .destructive) {
                confirmShutdown = true
            }
        }
    }

    private var remoteRebootLogSheet: some View {
        NavigationStack {
            List {
                if vm.isLoadingLog {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Đang tải nhật ký từ M2000 qua EMQX Cloud...")
                            .font(.footnote)
                    }
                } else if vm.rebootEvents.isEmpty {
                    Text("Chưa có sự kiện nào trong nhật ký.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.rebootEvents) { ev in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Image(systemName: ev.icon)
                                    .foregroundStyle(ev.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ev.title)
                                        .font(.subheadline.weight(.semibold))
                                    Text(ev.timeVn)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.blue)
                                }
                            }
                            Text(ev.causeVi)
                                .font(.footnote)
                            if !ev.metrics.isEmpty {
                                Text(ev.metrics)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("Nhật ký từ xa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng") { showRebootLogSheet = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        vm.sendCommand("rebootlog")
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private func kvRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(v)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
        }
    }

    private var statusDotColor: Color {
        switch vm.connectionState {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var statusTitle: String {
        switch vm.connectionState {
        case .connected: return "Đã kết nối EMQX Cloud (Singapore)"
        case .connecting: return "Đang kết nối EMQX Cloud..."
        case .failed: return "Kết nối thất bại"
        case .disconnected: return "Đã ngắt kết nối"
        }
    }
}
