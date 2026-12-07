import SwiftUI
import UIKit

struct WifiView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var ssid = ""
    @State private var password = ""
    @State private var isOpenNetwork = false
    @State private var isLoading = false

    @State private var deepSleep: DeepSleepOption = .min30
    @State private var deepSleepLoaded = false
    @State private var isSavingSleep = false

    @State private var clients: [WifiClientItem] = []
    @State private var blocked: [WifiBlockedItem] = []
    @State private var isLoadingClients = false
    @State private var busyMac: String?
    @State private var busyMacLabel: String = ""
    @State private var actionNotice: String?
    @State private var pendingBlockClient: WifiClientItem?

    var body: some View {
        Form {
            if let notice = actionNotice {
                Section {
                    HStack {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                        Spacer()
                        Button { actionNotice = nil } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            connectedClientsSection
            blockedClientsSection

            Section("Cấu hình Wi-Fi chính") {
                TextField("Tên Wi-Fi (SSID)", text: $ssid)
                    .autocorrectionDisabled()
                SecureField(isOpenNetwork ? "Mạng đang mở (để trống nếu giữ nguyên)" : "Mật khẩu Wi-Fi mới (để trống nếu giữ nguyên)", text: $password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    Task { await saveWifi() }
                } label: {
                    HStack {
                        if isLoading { ProgressView() }
                        Text("Lưu tên & mật khẩu Wi-Fi")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isLoading || ssid.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Section {
                Picker("Tự động ngủ (tắt Wi-Fi)", selection: $deepSleep) {
                    ForEach(DeepSleepOption.allCases) { opt in
                        Text(opt.label).tag(opt)
                    }
                }
                .disabled(!deepSleepLoaded && isLoading)

                Button {
                    Task { await saveDeepSleep() }
                } label: {
                    HStack {
                        if isSavingSleep { ProgressView() }
                        Text("Lưu chế độ ngủ Wi-Fi")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isSavingSleep || isLoading)
            } header: {
                Text("Chế độ ngủ Wi-Fi (Sleep)")
            } footer: {
                Text("Chọn thời gian không hoạt động trước khi M2000 chuyển sang chế độ ngủ (tắt Wi-Fi). Chọn \"Không bao giờ\" để Wi-Fi luôn bật liên tục.")
            }
        }
        .navigationTitle("Cài đặt Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    if isLoading || isLoadingClients {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .refreshable {
            await load()
        }
        .confirmationDialog(
            "Chặn thiết bị \"\(pendingBlockClient?.displayName ?? "")\"?",
            isPresented: Binding(
                get: { pendingBlockClient != nil },
                set: { if !$0 { pendingBlockClient = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Chặn & Ngắt kết nối ngay", role: .destructive) {
                if let target = pendingBlockClient {
                    pendingBlockClient = nil
                    Task { await blockClient(target) }
                }
            }
            Button("Hủy", role: .cancel) {
                pendingBlockClient = nil
            }
        } message: {
            Text("Thiết bị sẽ bị ngắt Wi-Fi ngay và không thể kết nối lại cho đến khi bạn bấm Bỏ chặn.")
        }
        .task {
            await load()
        }
    }

    // MARK: - Connected & Blocked Sections

    private var connectedClientsSection: some View {
        Section {
            if isLoadingClients && clients.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Đang quét thiết bị kết nối Wi-Fi...")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if clients.isEmpty {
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

                        let isRowBusy = (busyMac == item.mac)
                        HStack(spacing: 10) {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                Task { await kickClient(item) }
                            } label: {
                                HStack(spacing: 5) {
                                    if isRowBusy && busyMacLabel == "kick" { ProgressView().scaleEffect(0.8) }
                                    Label(isRowBusy && busyMacLabel == "kick" ? "Đang kích..." : "Kích", systemImage: "eject.fill")
                                }
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .disabled(isRowBusy)

                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                pendingBlockClient = item
                            } label: {
                                HStack(spacing: 5) {
                                    if isRowBusy && busyMacLabel == "block" { ProgressView().scaleEffect(0.8) }
                                    Label(isRowBusy && busyMacLabel == "block" ? "Đang chặn..." : "Chặn", systemImage: "hand.raised.fill")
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
            Text("• Kích: đá thiết bị ra khỏi Wi-Fi ngay lập tức (không chặn, vẫn có thể tự kết nối lại).\n• Chặn: đá ra và khóa MAC không cho kết nối lại.")
        }
    }

    private var blockedClientsSection: some View {
        Section {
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
                            Task { await unblockClient(item) }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(.green)
                    }
                }
            }
        } header: {
            Text("Danh sách đã chặn (\(blocked.count))")
        }
    }

    // MARK: - Actions

    private func load() async {
        guard let session = appVM.session else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let info = try await NvtlApi.shared.getWifiInfo(session: session)
            ssid = info.ssid
            isOpenNetwork = info.isOpen
        } catch {
            appVM.handleError(error)
        }

        if let rawSleep = try? await NvtlApi.shared.getDeepSleep(session: session) {
            deepSleep = DeepSleepOption(rawValue: rawSleep.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .min30
            deepSleepLoaded = true
        }

        await refreshClients()
    }

    private func refreshClients() async {
        guard let ip = appVM.session?.ip else { return }
        isLoadingClients = true
        defer { isLoadingClients = false }
        if let resp = try? await VpnDnsApi.shared.getWifiClients(ip: ip, token: KeychainStore.vpnDnsApiToken) {
            clients = resp.clients ?? []
            blocked = resp.blocked ?? []
        }
    }

    private func kickClient(_ item: WifiClientItem) async {
        guard let ip = appVM.session?.ip else { return }
        busyMac = item.mac
        busyMacLabel = "kick"
        defer { busyMac = nil; busyMacLabel = "" }
        do {
            try await VpnDnsApi.shared.kickWifiClient(ip: ip, token: KeychainStore.vpnDnsApiToken, mac: item.mac)
            clients.removeAll { $0.mac == item.mac }
            actionNotice = "Đã kích \(item.displayName) (\(item.mac.uppercased())) ra khỏi Wi-Fi (tạm nghỉ 15s)."
            await refreshClients()
        } catch {
            appVM.handleError(error)
        }
    }

    private func blockClient(_ item: WifiClientItem) async {
        guard let ip = appVM.session?.ip else { return }
        busyMac = item.mac
        busyMacLabel = "block"
        defer { busyMac = nil; busyMacLabel = "" }
        do {
            try await VpnDnsApi.shared.blockWifiClient(ip: ip, token: KeychainStore.vpnDnsApiToken, mac: item.mac, name: item.displayName)
            clients.removeAll { $0.mac == item.mac }
            actionNotice = "Đã chặn \(item.displayName) (\(item.mac.uppercased()))."
            await refreshClients()
        } catch {
            appVM.handleError(error)
        }
    }

    private func unblockClient(_ item: WifiBlockedItem) async {
        guard let ip = appVM.session?.ip else { return }
        busyMac = item.mac
        busyMacLabel = "unblock"
        defer { busyMac = nil; busyMacLabel = "" }
        do {
            try await VpnDnsApi.shared.unblockWifiClient(ip: ip, token: KeychainStore.vpnDnsApiToken, mac: item.mac)
            blocked.removeAll { $0.mac == item.mac }
            actionNotice = "Đã bỏ chặn \(item.displayName) (\(item.mac.uppercased()))."
            await refreshClients()
        } catch {
            appVM.handleError(error)
        }
    }

    private func saveWifi() async {
        guard let session = appVM.session else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await NvtlApi.shared.setWifi(
                session: session,
                newSsid: ssid.trimmingCharacters(in: .whitespacesAndNewlines),
                newPassword: password.isEmpty ? nil : password
            )
            appVM.alertTitle = "Cập nhật Wi-Fi"
            appVM.alertMessage = res == .sentConnectionLost
                ? "Đã gửi cấu hình Wi-Fi mới (thiết bị đã áp dụng và khởi động lại Wi-Fi)."
                : "Đã lưu cấu hình Wi-Fi thành công."
        } catch {
            appVM.handleError(error)
        }
    }

    private func saveDeepSleep() async {
        guard let session = appVM.session else { return }
        isSavingSleep = true
        defer { isSavingSleep = false }
        do {
            let res = try await NvtlApi.shared.setDeepSleep(session: session, value: deepSleep.rawValue)
            appVM.alertTitle = "Chế độ ngủ Wi-Fi"
            appVM.alertMessage = res == .rejected
                ? "Thiết bị từ chối lưu cài đặt chế độ ngủ Wi-Fi."
                : "Đã lưu chế độ ngủ Wi-Fi: \(deepSleep.label)."
        } catch {
            appVM.handleError(error)
        }
    }
}
