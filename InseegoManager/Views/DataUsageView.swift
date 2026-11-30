import SwiftUI

// MARK: - Shared Reusable Data Usage UI (Used by both LAN and EMQX Cloud)

struct DataUsageContentView: View {
    let data: DataUsageFullResponse?
    let isLoading: Bool
    let bannerMessage: String?
    let onRefresh: () -> Void
    let onSaveConfig: (_ resetDay: Int, _ limitMb: Int, _ setUsedMb: Double?) -> Void
    let onResetToZero: (_ resetDay: Int, _ limitMb: Int) -> Void

    @State private var resetDay: Int = 1
    @State private var limitGbText: String = ""
    @State private var setUsedGbText: String = ""
    @State private var syncedInitial = false
    @State private var confirmResetZero = false

    var body: some View {
        Form {
            if let bannerMessage, !bannerMessage.isEmpty {
                Section {
                    Label(bannerMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if isLoading && data == nil {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Đang đọc dữ liệu sử dụng từ M2000...")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let d = data {
                cycleSummarySection(d)
                liveSessionSection(d)
                configSection(d)
                dailyHistorySection(d)
            }
        }
        .navigationTitle("Dữ liệu đã dùng")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onRefresh) {
                    if isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .refreshable {
            onRefresh()
        }
        .confirmationDialog("Đặt mốc dữ liệu chu kỳ về 0 GB?", isPresented: $confirmResetZero, titleVisibility: .visible) {
            Button("Đặt về 0 GB ngay", role: .destructive) {
                let limMb = parsedLimitMb()
                onResetToZero(resetDay, limMb)
                setUsedGbText = ""
            }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Dung lượng đã dùng trong chu kỳ hiện tại sẽ được đưa về 0 GB và bắt đầu đếm lại từ thời điểm này.")
        }
        .onAppear {
            syncFromData()
        }
        .onChange(of: data?.reset_day) { _ in
            if !syncedInitial { syncFromData() }
        }
        .onChange(of: data?.limit_mb) { _ in
            if !syncedInitial { syncFromData() }
        }
    }

    // MARK: - Sections

    private func cycleSummarySection(_ d: DataUsageFullResponse) -> some View {
        let used = d.usedBytes
        let limit = d.limitBytes
        let pct = d.usedProgress
        let barColor: Color = pct >= 0.9 ? .red : (pct >= 0.75 ? .orange : .blue)
        let daysLeft = max(1, d.days_left ?? 1)

        return Section("Chu kỳ tháng hiện tại") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(AppViewModel.formatBytes(used))
                        .font(.title2.bold())
                    if limit > 0 {
                        Text("/ \(AppViewModel.formatBytes(limit))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if limit > 0 {
                        Text("\(Int(round(pct * 100)))%")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(barColor.opacity(0.14))
                            .foregroundStyle(barColor)
                            .clipShape(Capsule())
                    }
                }

                if limit > 0 {
                    ProgressView(value: pct)
                        .tint(barColor)

                    HStack {
                        Text("Còn lại: \(AppViewModel.formatBytes(d.remainingBytes))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(barColor)
                        Spacer()
                        let perDay = d.remainingBytes / Int64(daysLeft)
                        Text("~\(AppViewModel.formatBytes(perDay))/ngày")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                HStack {
                    Label("Chu kỳ: \(shortDate(d.cycle_start)) → \(shortDate(d.cycle_end))", systemImage: "calendar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Còn \(d.days_left ?? 0) ngày reset")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                }

                if let off = d.offset_bytes, off != 0 {
                    let sign = off > 0 ? "+" : "-"
                    Text("Đang áp dụng mốc hiệu chỉnh: \(sign)\(AppViewModel.formatBytes(abs(off))) (M2000 đếm gốc: \(AppViewModel.formatBytes(d.cycle_raw_bytes ?? 0)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func liveSessionSection(_ d: DataUsageFullResponse) -> some View {
        Section("Phiên hiện tại (Realtime) & Hôm nay") {
            row("Hôm nay (\(shortDate(d.today)))", AppViewModel.formatBytes(d.today_bytes ?? 0), bold: true)
            row("Phiên kết nối đang chạy", AppViewModel.formatBytes(d.session_total ?? 0), bold: true)
            HStack {
                Text("Chi tiết phiên").foregroundStyle(.secondary)
                Spacer()
                Text("↓ \(AppViewModel.formatBytes(d.session_rx ?? 0))  •  ↑ \(AppViewModel.formatBytes(d.session_tx ?? 0))")
                    .font(.caption.monospaced())
            }
            row("Thời lượng phiên", VpnDnsApi.formatUptime(d.session_sec ?? 0))
        }
    }

    private func configSection(_ d: DataUsageFullResponse) -> some View {
        Section {
            Picker("Ngày bắt đầu reset hàng tháng", selection: $resetDay) {
                ForEach(1...28, id: \.self) { day in
                    Text("Ngày \(day) hàng tháng").tag(day)
                }
            }

            HStack {
                Text("Hạn mức gói (GB)")
                Spacer()
                TextField("0 = Không giới hạn", text: $limitGbText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
            }

            HStack {
                Text("Đặt mốc đã dùng (GB)")
                Spacer()
                TextField("Để trống = giữ nguyên", text: $setUsedGbText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
            }

            Button {
                let limMb = parsedLimitMb()
                let usedMb = parsedSetUsedMb()
                onSaveConfig(resetDay, limMb, usedMb)
                setUsedGbText = ""
            } label: {
                Text("Lưu cài đặt & Mốc dữ liệu")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                confirmResetZero = true
            } label: {
                Text("Đặt mốc về 0 GB (Reset chu kỳ ngay)")
                    .frame(maxWidth: .infinity)
            }
        } header: {
            Text("Cài đặt chu kỳ & Hiệu chỉnh Data đã dùng")
        } footer: {
            Text("• Nhập số GB đang có trên My MobiFone vào \"Đặt mốc đã dùng\" để M2000 cộng tiếp chính xác từ mốc đó.\n• Đúng ngày reset hàng tháng, mốc hiệu chỉnh cũ sẽ tự hủy và đếm mới lại từ 0 GB.")
        }
    }

    private func dailyHistorySection(_ d: DataUsageFullResponse) -> some View {
        let items = d.daily ?? []
        let maxBytes = max(1, items.map(\.total).max() ?? 1)

        return Section("Lịch sử theo ngày (14 ngày gần nhất)") {
            if items.isEmpty {
                Text("Chưa có dữ liệu lịch sử.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(shortDate(item.date))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(AppViewModel.formatBytes(item.total))
                                .font(.subheadline.weight(.semibold))
                        }

                        GeometryReader { geo in
                            let ratio = min(1.0, max(0.03, Double(item.total) / Double(maxBytes)))
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.secondary.opacity(0.15))
                                Capsule()
                                    .fill(Color.purple.gradient)
                                    .frame(width: geo.size.width * ratio)
                            }
                        }
                        .frame(height: 6)

                        Text("↓ Tải xuống: \(AppViewModel.formatBytes(item.rx))  •  ↑ Tải lên: \(AppViewModel.formatBytes(item.tx))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: - Helpers

    private func row(_ title: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(bold ? .semibold : .regular)
        }
    }

    private func syncFromData() {
        guard let d = data else { return }
        resetDay = min(28, max(1, d.reset_day ?? 1))
        let limMb = d.limit_mb ?? 0
        if limMb > 0 {
            let gb = Double(limMb) / 1024.0
            limitGbText = gb == floor(gb) ? String(format: "%.0f", gb) : String(format: "%.1f", gb)
        } else {
            limitGbText = ""
        }
        syncedInitial = true
    }

    private func parsedLimitMb() -> Int {
        let cleaned = limitGbText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let gb = Double(cleaned), gb > 0 else { return 0 }
        return Int(round(gb * 1024.0))
    }

    private func parsedSetUsedMb() -> Double? {
        let cleaned = setUsedGbText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let gb = Double(cleaned), gb >= 0 else { return nil }
        return gb * 1024.0
    }

    private func shortDate(_ iso: String?) -> String {
        guard let iso, iso.count >= 10 else { return "—" }
        let parts = iso.prefix(10).split(separator: "-")
        guard parts.count == 3 else { return iso }
        return "\(parts[2])/\(parts[1])/\(parts[0])"
    }
}

// MARK: - LAN Wrapper

struct DataUsageView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var data: DataUsageFullResponse?
    @State private var isLoading = false
    @State private var banner: String?

    var body: some View {
        DataUsageContentView(
            data: data,
            isLoading: isLoading,
            bannerMessage: banner,
            onRefresh: { Task { await load() } },
            onSaveConfig: { rday, limMb, usedMb in
                Task { await save(resetDay: rday, limitMb: limMb, setUsedMb: usedMb) }
            },
            onResetToZero: { rday, limMb in
                Task { await save(resetDay: rday, limitMb: limMb, setUsedMb: 0) }
            }
        )
        .task {
            await load()
        }
    }

    private func load() async {
        guard let ip = appVM.session?.ip else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            data = try await VpnDnsApi.shared.getDataUsageFull(ip: ip, token: KeychainStore.vpnDnsApiToken)
        } catch {
            appVM.handleError(error)
        }
    }

    private func save(resetDay: Int, limitMb: Int, setUsedMb: Double?) async {
        guard let ip = appVM.session?.ip else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            data = try await VpnDnsApi.shared.setDataUsageConfig(
                ip: ip,
                token: KeychainStore.vpnDnsApiToken,
                resetDay: resetDay,
                limitMb: limitMb,
                setUsedMb: setUsedMb
            )
            banner = "Đã lưu cài đặt dữ liệu & chu kỳ (Reset ngày \(resetDay))."
        } catch {
            appVM.handleError(error)
        }
    }
}

// MARK: - EMQX Cloud Wrapper

struct RemoteDataUsageView: View {
    @ObservedObject var vm: RemoteCloudViewModel

    var body: some View {
        DataUsageContentView(
            data: vm.dataUsage,
            isLoading: vm.isLoadingDataUsage,
            bannerMessage: vm.lastBanner,
            onRefresh: { vm.sendCommand("datausage") },
            onSaveConfig: { rday, limMb, usedMb in
                let usedStr = usedMb.map { String(format: "%.2f", $0) } ?? "-1"
                vm.sendCommand("datausage_set", arg1: "\(rday)", arg2: "\(limMb)", arg3: usedStr)
            },
            onResetToZero: { rday, limMb in
                vm.sendCommand("datausage_set", arg1: "\(rday)", arg2: "\(limMb)", arg3: "0")
            }
        )
        .onAppear {
            if vm.dataUsage == nil && !vm.isLoadingDataUsage {
                vm.sendCommand("datausage")
            }
        }
    }
}
