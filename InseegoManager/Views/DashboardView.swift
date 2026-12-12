import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var appVM: AppViewModel
    @State private var confirmRestart = false
    @State private var confirmShutdown = false
    @State private var cloudEnabled: Bool?
    @State private var cloudRunning: Bool = false
    @State private var isTogglingCloud = false

    private struct MenuItem: Identifiable {
        let id = UUID()
        let route: AppRoute
        let title: String
        let subtitle: String
        let icon: String
        let color: Color
    }

    private let menuItems: [MenuItem] = [
        MenuItem(route: .deviceInfo, title: "Thiết bị & Khóa băng", subtitle: "4G/5G NR, Quét băng, APN, TTL, IMEI", icon: "antenna.radiowaves.left.and.right", color: .blue),
        MenuItem(route: .cellLock, title: "Quét & Khóa Trạm (PCI)", subtitle: "Quét trạm khỏe tốt nhất, khóa cứng PCI & gỡ khóa", icon: "dot.radiowaves.left.and.right", color: .orange),
        MenuItem(route: .signalChart, title: "Biểu đồ sóng trực tiếp", subtitle: "RSRP, SNR & Nhiệt độ theo thời gian thực", icon: "chart.xyaxis.line", color: .green),
        MenuItem(route: .battery, title: "Pin & Chế độ nguồn", subtitle: "Battery Health, Sạc thủ công, Router 24/7", icon: "battery.75", color: .orange),
        MenuItem(route: .wifi, title: "Cài đặt Wi-Fi", subtitle: "Tên mạng (SSID), mật khẩu & chế độ ngủ Wi-Fi", icon: "wifi", color: .indigo),
        MenuItem(route: .dataUsage, title: "Dữ liệu đã dùng", subtitle: "Chu kỳ tháng, ngày reset, đặt mốc & lịch sử 14 ngày", icon: "chart.bar.fill", color: .purple),
        MenuItem(route: .vpnDns, title: "Cấu hình VPN & DNS", subtitle: "Đổi DNS chặn quảng cáo & bật/tắt OpenVPN qua Wi-Fi", icon: "shield.lefthalf.filled", color: .cyan),
        MenuItem(route: .rebootLog, title: "Nhật ký chống Reboot", subtitle: "Theo dõi crash 5G, tự hồi sóng & dịch lỗi Tiếng Việt", icon: "checkmark.shield.fill", color: .mint),
        MenuItem(route: .remoteCloud, title: "Điều khiển từ xa (Cloud)", subtitle: "Kết nối M2000 từ bất cứ đâu qua EMQX Cloud", icon: "icloud.fill", color: .blue),
        MenuItem(route: .lanIp, title: "Địa chỉ IP LAN", subtitle: "Xem hoặc đổi IP Gateway của máy", icon: "network", color: .teal),
        MenuItem(route: .sms, title: "Tin nhắn SMS", subtitle: "Đọc, gửi và xóa tin nhắn SIM", icon: "message.fill", color: .purple),
        MenuItem(route: .changePassword, title: "Đổi mật khẩu Admin", subtitle: "Cập nhật mật khẩu đăng nhập WebUI", icon: "key.fill", color: .pink),
        MenuItem(route: .debugLog, title: "Nhật ký gỡ lỗi", subtitle: "Xem lịch sử request CGI & sao chép log", icon: "terminal", color: .gray)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerCard
                telemetryGrid
                quickPowerCard
                cloudToggleCard
                menuSection
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Inseego Manager")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { await appVM.refreshDashboard() }
                } label: {
                    if appVM.isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Đăng xuất", role: .destructive) {
                    Task { await appVM.logout() }
                }
            }
        }
        .refreshable {
            await appVM.refreshDashboard()
            await loadCloudStatus()
        }
        .task {
            await loadCloudStatus()
            syncWidgetFromLan()
        }
        .onChange(of: appVM.signal?.rsrp) { _ in
            syncWidgetFromLan()
        }
        .onChange(of: appVM.dataUsage?.todayBytes) { _ in
            syncWidgetFromLan()
        }
        .task(id: appVM.isLiveEnabled) {
            guard appVM.isLiveEnabled else { return }
            while !Task.isCancelled && appVM.isLoggedIn && appVM.isLiveEnabled {
                await appVM.refreshTelemetryOnly()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .confirmationDialog("Khởi động lại thiết bị?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Khởi động lại ngay", role: .destructive) {
                Task { await appVM.powerAction(.restart) }
            }
            Button("Hủy", role: .cancel) {}
        }
        .confirmationDialog("Tắt nguồn thiết bị?", isPresented: $confirmShutdown, titleVisibility: .visible) {
            Button("Tắt nguồn ngay", role: .destructive) {
                Task { await appVM.powerAction(.shutdown) }
            }
            Button("Hủy", role: .cancel) {}
        }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image("InseegoLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(appVM.deviceTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text("IP: \(appVM.session?.ip ?? "—") • \(appVM.signal?.carrier.isEmpty == false ? appVM.signal!.carrier : "Đang đọc nhà mạng")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                    Text("Uptime: \(appVM.uptimeSeconds.map { VpnDnsApi.formatUptime($0) } ?? "—")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let batt = appVM.batteryTelemetry?.capacity ?? appVM.signal?.battery {
                let isCharging = appVM.batteryTelemetry?.isOnline == true && appVM.batteryTelemetry?.isFull == false
                VStack(alignment: .trailing, spacing: 4) {
                    Label("\(batt)%", systemImage: isCharging ? "battery.100.bolt" : "battery.75")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background((batt <= 20 ? Color.red : Color.green).opacity(0.12))
                        .foregroundStyle(batt <= 20 ? .red : .green)
                        .clipShape(Capsule())

                    if let est = appVM.batteryTelemetry?.shortEstimateLabel {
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

    private var telemetryGrid: some View {
        let sample = SignalSampler.buildSample(
            lte: appVM.signal,
            nr: appVM.nrInfo,
            temp: appVM.tempInfo,
            mode: .auto
        )
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            metricBox(
                title: "Công nghệ & Băng",
                value: sample.activeTech,
                sub: "Band: \(sample.activeBand)",
                icon: "cellularbars",
                tint: .blue
            )
            metricBox(
                title: "Sóng (RSRP / SNR)",
                value: sample.primaryRsrp.map { "\(Int($0)) dBm" } ?? "—",
                sub: "SNR: \(sample.primarySnr.map { "\(Int($0)) dB" } ?? "—") • \(SignalSampler.describeRsrpQuality(sample.primaryRsrp))",
                icon: "waveform.path.ecg",
                tint: .green
            )
            metricBox(
                title: "Nhiệt độ",
                value: appVM.tempInfo?.device.tempC.map { String(format: "%.1f°C", $0) } ?? "—",
                sub: "Pin: \(appVM.tempInfo?.battery.tempC.map { String(format: "%.1f°C", $0) } ?? "—")",
                icon: "thermometer.medium",
                tint: .orange
            )
            metricBox(
                title: "Lưu lượng hôm nay",
                value: appVM.dataUsage.map { AppViewModel.formatBytes($0.todayBytes) } ?? "—",
                sub: appVM.dataUsage?.date.isEmpty == false ? appVM.dataUsage!.date : "Hôm nay",
                icon: "arrow.up.arrow.down",
                tint: .purple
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

    private var quickPowerCard: some View {
        HStack(spacing: 12) {
            Button {
                confirmRestart = true
            } label: {
                Label("Khởi động lại", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .tint(.orange)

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
        }
    }

    private var cloudToggleCard: some View {
        HStack(spacing: 12) {
            Image(systemName: (cloudEnabled == true && cloudRunning) ? "icloud.fill" : "icloud.slash.fill")
                .font(.title3)
                .foregroundStyle((cloudEnabled == true && cloudRunning) ? .blue : .gray)
                .frame(width: 40, height: 40)
                .background(((cloudEnabled == true && cloudRunning) ? Color.blue : Color.gray).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("Kết nối Cloud từ xa (EMQX)")
                    .font(.subheadline.weight(.semibold))
                if let cloudEnabled {
                    Text(cloudEnabled && cloudRunning ? "Đang bật • Sẵn sàng nhận lệnh từ xa" : "Đã tắt hoàn toàn • 0 ping, 0 tốn pin")
                        .font(.caption)
                        .foregroundStyle(cloudEnabled && cloudRunning ? .green : .secondary)
                } else {
                    Text("Đang kiểm tra trạng thái trên M2000...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 6)

            if isTogglingCloud {
                ProgressView()
            } else {
                Toggle("", isOn: Binding(
                    get: { cloudEnabled ?? false },
                    set: { newVal in
                        Task { await toggleCloud(newVal) }
                    }
                ))
                .labelsHidden()
                .disabled(cloudEnabled == nil || isTogglingCloud)
            }
        }
        .padding(14)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func loadCloudStatus() async {
        guard let ip = appVM.session?.ip else { return }
        if let st = try? await VpnDnsApi.shared.getCloudServiceStatus(ip: ip, token: KeychainStore.vpnDnsApiToken) {
            cloudEnabled = st.enabled
            cloudRunning = st.running
        }
    }

    private func syncWidgetFromLan() {
        guard let ip = appVM.session?.ip else { return }
        WidgetSnapshotStore.saveConfig(WidgetConnectionConfig(
            routerIp: ip,
            apiToken: KeychainStore.vpnDnsApiToken,
            mqttHost: KeychainStore.mqttHost,
            mqttPort: KeychainStore.mqttPort,
            mqttUser: KeychainStore.mqttUser,
            mqttPass: KeychainStore.mqttPass
        ))
        let sample = SignalSampler.buildSample(
            lte: appVM.signal,
            nr: appVM.nrInfo,
            temp: appVM.tempInfo,
            mode: .auto
        )
        let batt = appVM.batteryTelemetry?.capacity ?? appVM.signal?.battery ?? 0
        let isCharging = appVM.batteryTelemetry?.isOnline == true && appVM.batteryTelemetry?.isFull == false
        let note = appVM.batteryTelemetry?.shortEstimateLabel ?? (isCharging ? "Đang sạc" : "Dùng pin")
        WidgetSnapshotStore.saveSnapshot(WidgetSnapshot(
            tech: sample.activeTech,
            band: sample.activeBand,
            rsrp: sample.primaryRsrp.map { Int($0) },
            batteryPct: batt,
            isCharging: isCharging,
            bypass80Active: false,
            batteryNote: note,
            deviceTempC: appVM.tempInfo?.device.tempC,
            batteryTempC: appVM.tempInfo?.battery.tempC,
            todayBytes: appVM.dataUsage?.todayBytes ?? 0,
            source: "LAN",
            updatedAt: Date()
        ))
    }

    private func toggleCloud(_ enabled: Bool) async {
        guard let ip = appVM.session?.ip else { return }
        isTogglingCloud = true
        defer { isTogglingCloud = false }
        do {
            let st = try await VpnDnsApi.shared.setCloudServiceEnabled(ip: ip, token: KeychainStore.vpnDnsApiToken, enabled: enabled)
            cloudEnabled = st.enabled
            cloudRunning = st.running
        } catch {
            appVM.handleError(error)
        }
    }

    private var menuSection: some View {
        VStack(spacing: 12) {
            ForEach(menuItems) { item in
                NavigationLink(value: item.route) {
                    HStack(spacing: 14) {
                        Image(systemName: item.icon)
                            .font(.title3)
                            .foregroundStyle(item.color)
                            .frame(width: 42, height: 42)
                            .background(item.color.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                .buttonStyle(.plain)
            }
        }
    }
}
