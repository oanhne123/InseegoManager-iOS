import SwiftUI
import UIKit

struct VpnDnsView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var apiToken: String = KeychainStore.vpnDnsApiToken
    @State private var showTokenConfig = false

    @State private var isLoading = false
    @State private var isBusyAction = false
    @State private var pendingDnsId: String?
    @State private var optimisticDnsId: String?
    @State private var apiOnline = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    @State private var dnsCustom = ""
    @State private var dnsActive = ""
    @State private var customPrimary = ""
    @State private var customSecondary = ""

    @State private var vpnStatusRaw = "off"
    @State private var profiles: [String] = []
    @State private var hasAuth = false
    @State private var externalIp = ""

    @State private var warpInstalled = false
    @State private var warpRunning = false
    @State private var warpIp = ""
    @State private var warpColo = ""
    @State private var isTogglingWarp = false

    @State private var vpnGateCountries: [VpnGateCountryItem] = []
    @State private var isLoadingVpnGate = false

    @State private var authUser = ""
    @State private var authPass = ""
    @State private var showAuthEditor = false

    private var routerIp: String {
        appVM.session?.ip ?? KeychainStore.lastIp
    }

    private var vpnStateTuple: (label: String, detail: String, color: Color, isActiveOrConnecting: Bool) {
        let raw = vpnStatusRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("up:") {
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let name = parts.count > 1 && !parts[1].isEmpty ? parts[1] : "OpenVPN"
            let ip = parts.count > 3 ? parts[3] : ""
            return ("Đã kết nối (\(name))", ip.isEmpty ? "Đang định tuyến qua tun0" : "IP VPN: \(ip)", .green, true)
        } else if raw.hasPrefix("connecting") {
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let name = parts.count > 1 && !parts[1].isEmpty ? parts[1] : "VPN"
            return ("Đang kết nối (\(name))...", "Chờ khoảng 5-15 giây rồi bấm Làm mới", .orange, true)
        } else if raw.hasPrefix("error:") {
            let msg = String(raw.dropFirst("error:".count))
            return ("Lỗi kết nối VPN", msg, .red, false)
        }
        return ("Đã tắt", "Đang dùng mạng 4G/5G trực tiếp", .secondary, false)
    }

    var body: some View {
        Form {
            statusHeaderSection
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            if let infoMessage {
                Section {
                    Label(infoMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if apiOnline {
                warpSection
                dnsSection
                vpnStatusSection
                ovpnProfilesSection
                vpnGateSection
                vpnAuthSection
            }
        }
        .navigationTitle("Cấu hình VPN & DNS")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshStatus() }
                } label: {
                    if isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isLoading)
            }
        }
        .refreshable {
            await refreshStatus()
        }
        .task {
            await refreshStatus()
        }
    }

    // MARK: - Sections

    private var warpSection: some View {
        let isOn = warpRunning || vpnStatusRaw.hasPrefix("up:WARP-1.1.1.1")
        let isConnecting = vpnStatusRaw.hasPrefix("connecting:WARP-1.1.1.1")
        return Section {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "bolt.shield.fill" : "shield.lefthalf.filled")
                    .font(.title2)
                    .foregroundStyle(isOn ? .orange : .secondary)
                    .frame(width: 34, height: 34)
                    .background((isOn ? Color.orange : Color.secondary).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cloudflare WARP (1.1.1.1)")
                        .font(.subheadline.weight(.semibold))
                    if isConnecting || isTogglingWarp {
                        Text(isOn ? "Đang tắt WARP..." : "Đang kết nối WARP (3-5 giây)...")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if isOn {
                        let ipText = !warpIp.isEmpty ? warpIp : externalIp
                        let coloText = !warpColo.isEmpty ? " (\(warpColo))" : ""
                        Text(ipText.isEmpty ? "Đang bật • Toàn bộ Wi-Fi qua 1.1.1.1" : "Đang bật • IP: \(ipText)\(coloText)")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if !warpInstalled {
                        Text("Chưa cài trên M2000 (chạy mục 8 trong bộ cài)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Đang tắt • Miễn phí, nhanh, 0 MB RAM khi tắt")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if isTogglingWarp {
                    ProgressView()
                } else {
                    Toggle("", isOn: Binding(
                        get: { isOn },
                        set: { newValue in
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task { await toggleWarp(enable: newValue) }
                        }
                    ))
                    .labelsHidden()
                    .tint(.orange)
                    .disabled(!warpInstalled || isBusyAction)
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text("VPN Miễn phí 1.1.1.1 WARP")
        } footer: {
            Text("Khi bật, toàn bộ thiết bị kết nối Wi-Fi M2000 đi qua đường hầm Cloudflare WARP (WireGuard). Tắt đi sẽ dừng hẳn tiến trình, không tốn RAM/pin.")
        }
    }

    private var statusHeaderSection: some View {
        Section {
            HStack {
                Circle()
                    .fill(apiOnline ? Color.green : Color.orange)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(apiOnline ? "Wi-Fi API đã kết nối" : "Chưa kết nối Wi-Fi API")
                        .font(.subheadline.weight(.semibold))
                    Text("http://\(routerIp):\(VpnDnsApi.defaultPort)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(showTokenConfig ? "Ẩn Token" : "Token") {
                    showTokenConfig.toggle()
                }
                .font(.caption.weight(.medium))
            }

            if showTokenConfig {
                HStack {
                    Text("Token API")
                        .font(.subheadline)
                    Spacer()
                    TextField("m2000", text: $apiToken)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Button("Lưu Token & Kết nối lại") {
                    KeychainStore.vpnDnsApiToken = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await refreshStatus() }
                }
            }
        } header: {
            Text("Kết nối điều khiển qua Wi-Fi")
        } footer: {
            if !apiOnline {
                Text("Hãy đảm bảo đã cài Wi-Fi API (cai_vpndns_api.bat) lên M2000 và nhập đúng Token (mặc định: m2000).")
            }
        }
    }

    private var dnsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("DNS đang hoạt động")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(dnsActive.isEmpty ? "Chưa đọc được" : dnsActive)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }

            ForEach(DnsPresetItem.builtIn) { preset in
                let isSelected = isPresetActive(preset)
                let isPending = (pendingDnsId == preset.id)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    optimisticDnsId = preset.id
                    pendingDnsId = preset.id
                    Task { await applyDnsPreset(preset) }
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
                .disabled(isBusyAction)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("DNS tùy chỉnh (IPv4)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("DNS 1 (VD: 1.1.1.1)", text: $customPrimary)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                    TextField("DNS 2 (tùy chọn)", text: $customSecondary)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }
                Button {
                    Task { await applyCustomDns() }
                } label: {
                    Text("Áp dụng DNS tùy chỉnh")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isBusyAction || customPrimary.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Cấu hình DNS")
        } footer: {
            Text("Đổi DNS áp dụng ngay cho toàn bộ thiết bị kết nối Wi-Fi M2000 mà không cần khởi động lại máy.")
        }
    }

    private var vpnStatusSection: some View {
        let st = vpnStateTuple
        return Section("Trạng thái VPN") {
            HStack(spacing: 12) {
                Image(systemName: st.isActiveOrConnecting ? "lock.shield.fill" : "shield.slash")
                    .font(.title2)
                    .foregroundStyle(st.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(st.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(st.color)
                    Text(st.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 12) {
                Button {
                    Task { await checkExternalIp() }
                } label: {
                    Label(externalIp.isEmpty ? "Kiểm tra IP" : "IP: \(externalIp)", systemImage: "globe")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(isBusyAction)

                Spacer()

                if st.isActiveOrConnecting {
                    Button(role: .destructive) {
                        Task { await stopVpn() }
                    } label: {
                        Label("Ngắt VPN", systemImage: "stop.circle.fill")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(isBusyAction)
                }
            }
        }
    }

    private var ovpnProfilesSection: some View {
        Section {
            if profiles.isEmpty {
                Text("Chưa có file .ovpn nào trong /etc/clockd_vpn_ovpn trên M2000.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(profiles, id: \.self) { prof in
                    let isThisActive = vpnStatusRaw.hasPrefix("up:\(prof):") || vpnStatusRaw.hasPrefix("connecting:\(prof):")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(prof)
                                .font(.subheadline.weight(.medium))
                            if isThisActive {
                                Text(vpnStatusRaw.hasPrefix("up:") ? "Đang kết nối" : "Đang khởi tạo...")
                                    .font(.caption2)
                                    .foregroundStyle(vpnStatusRaw.hasPrefix("up:") ? .green : .orange)
                            }
                        }
                        Spacer()
                        Button(isThisActive ? "Kết nối lại" : "Kết nối") {
                            Task { await connectProfile(prof) }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption.weight(.semibold))
                        .disabled(isBusyAction)
                    }
                }
            }
        } header: {
            Text("Hồ sơ OpenVPN (.ovpn) có sẵn (\(profiles.count))")
        } footer: {
            Text("Chọn một hồ sơ có sẵn trong M2000 để bật/chuyển VPN ngay qua Wi-Fi.")
        }
    }

    private var vpnGateSection: some View {
        Section("VPNGate miễn phí") {
            HStack(spacing: 10) {
                Button {
                    Task { await connectVpnGate("ANY") }
                } label: {
                    Label("Tự chọn nhanh nhất", systemImage: "bolt.fill")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusyAction)

                Button {
                    Task { await loadVpnGate() }
                } label: {
                    if isLoadingVpnGate {
                        ProgressView()
                    } else {
                        Text("Tải quốc gia")
                            .font(.footnote.weight(.medium))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingVpnGate || isBusyAction)
            }

            if !vpnGateCountries.isEmpty {
                ForEach(vpnGateCountries.prefix(12)) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName)
                                .font(.subheadline)
                            Text("\(item.count) server • ping ~\(item.ping) ms")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Kết nối") {
                            Task { await connectVpnGate(item.code) }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(isBusyAction)
                    }
                }
            }
        }
    }

    private var vpnAuthSection: some View {
        Section {
            HStack {
                Text("Trạng thái tài khoản")
                    .font(.subheadline)
                Spacer()
                Text(hasAuth ? "Đã lưu trên M2000" : "Chưa cài")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hasAuth ? .green : .secondary)
            }

            Button(showAuthEditor ? "Ẩn ô nhập tài khoản" : "Cập nhật Username / Password OpenVPN") {
                showAuthEditor.toggle()
            }
            .font(.footnote)

            if showAuthEditor {
                TextField("OpenVPN Username", text: $authUser)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("OpenVPN Password", text: $authPass)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button("Lưu tài khoản") {
                        Task { await saveAuth() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusyAction || authUser.isEmpty || authPass.isEmpty)

                    Spacer()

                    if hasAuth {
                        Button("Xóa tài khoản", role: .destructive) {
                            Task { await clearAuth() }
                        }
                        .disabled(isBusyAction)
                    }
                }
            }
        } header: {
            Text("Tài khoản OpenVPN (Proton / Surfshark...)")
        }
    }

    // MARK: - Helpers & Actions

    private func isPresetActive(_ preset: DnsPresetItem) -> Bool {
        if let opt = optimisticDnsId {
            return opt == preset.id
        }
        let custom = dnsCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = dnsActive.trimmingCharacters(in: .whitespacesAndNewlines)
        if preset.isDefault {
            return custom.isEmpty
        }
        return custom.contains(preset.primary) || active.contains(preset.primary)
    }

    private func refreshStatus() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let st = try await VpnDnsApi.shared.getStatus(ip: routerIp, token: token)
            apiOnline = true
            dnsCustom = st.dns_custom ?? ""
            dnsActive = st.dns_active ?? ""
            optimisticDnsId = nil
            vpnStatusRaw = st.vpn_status ?? "off"
            hasAuth = st.has_auth ?? false
            profiles = (st.profiles ?? []).sorted()
            if let up = st.uptime_sec {
                appVM.uptimeSeconds = up
            }
            if let wst = try? await VpnDnsApi.shared.getWarpStatus(ip: routerIp, token: token) {
                warpInstalled = wst.installed
                warpRunning = wst.running
                warpIp = wst.ip ?? ""
                warpColo = wst.colo ?? ""
            }
        } catch {
            apiOnline = false
            errorMessage = error.localizedDescription
        }
    }

    private func toggleWarp(enable: Bool) async {
        isTogglingWarp = true
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        warpRunning = enable
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await VpnDnsApi.shared.setWarpEnabled(ip: routerIp, token: token, enabled: enable)
            if enable {
                vpnStatusRaw = "connecting:WARP-1.1.1.1:"
                infoMessage = "Đang bật Cloudflare WARP 1.1.1.1..."
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            } else {
                vpnStatusRaw = "off"
                warpIp = ""
                warpColo = ""
                infoMessage = "Đã tắt Cloudflare WARP 1.1.1.1 (0 MB RAM)."
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            await refreshStatus()
            if enable && warpRunning {
                let ipInfo = warpIp.isEmpty ? "" : " (IP: \(warpIp))"
                infoMessage = "Đã bật Cloudflare WARP 1.1.1.1\(ipInfo)."
            }
        } catch {
            warpRunning = !enable
            errorMessage = error.localizedDescription
        }
        isTogglingWarp = false
        isBusyAction = false
    }

    private func applyDnsPreset(_ preset: DnsPresetItem) async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer {
            isBusyAction = false
            pendingDnsId = nil
        }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if preset.isDefault {
                try await VpnDnsApi.shared.setDnsDefault(ip: routerIp, token: token)
                dnsCustom = ""
                infoMessage = "Đã khôi phục DNS mặc định của nhà mạng."
            } else {
                try await VpnDnsApi.shared.setDnsCustom(ip: routerIp, token: token, primary: preset.primary, secondary: preset.secondary)
                dnsCustom = "\(preset.primary) \(preset.secondary)"
                infoMessage = "Đã chuyển DNS sang \(preset.name)."
            }
            await refreshStatus()
        } catch {
            optimisticDnsId = nil
            errorMessage = error.localizedDescription
        }
    }

    private func applyCustomDns() async {
        let p1 = customPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
        let p2 = customSecondary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p1.isEmpty else { return }
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.setDnsCustom(ip: routerIp, token: token, primary: p1, secondary: p2)
            infoMessage = "Đã áp dụng DNS tùy chỉnh: \(p1)\(p2.isEmpty ? "" : " / \(p2)")."
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connectProfile(_ name: String) async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.connectProfile(ip: routerIp, token: token, profile: name)
            infoMessage = "Đang kết nối VPN hồ sơ \(name)... Chờ 5-10 giây để lên mạng."
            await refreshStatus()
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connectVpnGate(_ code: String) async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.connectVpnGate(ip: routerIp, token: token, country: code)
            infoMessage = "Đang kết nối VPNGate (\(code))... Chờ 5-15 giây."
            await refreshStatus()
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func stopVpn() async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.stopVpn(ip: routerIp, token: token)
            externalIp = ""
            infoMessage = "Đã ngắt kết nối VPN."
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadVpnGate() async {
        isLoadingVpnGate = true
        errorMessage = nil
        defer { isLoadingVpnGate = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            vpnGateCountries = try await VpnDnsApi.shared.getVpnGateCountries(ip: routerIp, token: token)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func checkExternalIp() async {
        isBusyAction = true
        errorMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let ip = try await VpnDnsApi.shared.getExternalIp(ip: routerIp, token: token)
            externalIp = ip.isEmpty ? "Không đọc được" : ip
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveAuth() async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.saveAuth(ip: routerIp, token: token, user: authUser, pass: authPass)
            infoMessage = "Đã lưu tài khoản OpenVPN lên M2000."
            showAuthEditor = false
            authPass = ""
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearAuth() async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await VpnDnsApi.shared.clearAuth(ip: routerIp, token: token)
            infoMessage = "Đã xóa tài khoản OpenVPN."
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
