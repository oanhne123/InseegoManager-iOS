import SwiftUI

struct ParsedRebootEvent: Identifiable, Sendable {
    enum Kind: Sendable {
        case modemCrash
        case recoveryOk
        case recoveryFail
        case watchdogAlert
        case overheat
        case boot
        case shutdown
    }

    let id = UUID()
    let kind: Kind
    let timeVn: String
    let title: String
    let causeVi: String
    let metrics: String
    let rawSnippet: String

    var icon: String {
        switch kind {
        case .modemCrash: return "exclamationmark.triangle.fill"
        case .recoveryOk: return "checkmark.shield.fill"
        case .recoveryFail: return "xmark.shield.fill"
        case .watchdogAlert: return "clock.badge.exclamationmark"
        case .overheat: return "flame.fill"
        case .boot: return "power.circle.fill"
        case .shutdown: return "arrow.clockwise.circle.fill"
        }
    }

    var color: Color {
        switch kind {
        case .modemCrash: return .orange
        case .recoveryOk: return .green
        case .recoveryFail: return .red
        case .watchdogAlert: return .red
        case .overheat: return .red
        case .boot: return .blue
        case .shutdown: return .purple
        }
    }
}

enum RebootLogParser {
    static func parse(_ raw: String) -> [ParsedRebootEvent] {
        let lines = raw.components(separatedBy: .newlines)
        var events: [ParsedRebootEvent] = []
        var i = 0
        var lastWatchdogKey = ""

        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("[SSR_ALERT]") {
                let ts = extractTimestampVn(from: line)
                let metrics = extractMetrics(from: line)
                var detailLines: [String] = []
                var j = i + 1
                while j < lines.count {
                    let nxt = lines[j].trimmingCharacters(in: .whitespaces)
                    if nxt.hasPrefix("[") || nxt.hasPrefix("====") || nxt.hasPrefix("****") || nxt.hasPrefix("----") {
                        break
                    }
                    if !nxt.isEmpty { detailLines.append(nxt) }
                    j += 1
                }
                let joined = detailLines.joined(separator: " ")

                // Chi lay cac dong chua nguyen nhan chinh (tranh trung lap 5-6 dong SSR cho 1 lan crash)
                if joined.contains("failure reason:") || joined.contains("Kernel panic") || joined.contains("Out of memory") || joined.contains("dog bite") {
                    let cause = translateCause(joined)
                    events.append(ParsedRebootEvent(
                        kind: .modemCrash,
                        timeVn: ts,
                        title: "Lỗi Modem / Hệ thống (Đã chặn reboot)",
                        causeVi: cause,
                        metrics: metrics,
                        rawSnippet: detailLines.last ?? joined
                    ))
                }
                i = j
                continue
            }

            if line.hasPrefix("[SSR_RECOVERY_OK]") {
                let ts = extractTimestampVn(from: line)
                let metrics = extractMetrics(from: line)
                let stage = extractMatch(in: line, pattern: #"stage=(\d+)"#) ?? "1"
                let ping = extractMatch(in: line, pattern: #"ping_8888=([A-Z]+)"#)
                var ipAddr = ""
                var j = i + 1
                while j < lines.count {
                    let nxt = lines[j].trimmingCharacters(in: .whitespaces)
                    if nxt.hasPrefix("****") || nxt.hasPrefix("[") { break }
                    if nxt.hasPrefix("inet "), let firstIp = nxt.split(separator: " ").dropFirst().first {
                        ipAddr = String(firstIp)
                    }
                    j += 1
                }
                var detail = "Tool v3.3 đã tự khởi động lại dịch vụ mạng thành công ở Stage \(stage) — KHÔNG reboot máy, giữ nguyên Wi-Fi."
                if let ping {
                    detail += ping == "YES" ? " Ping 8.8.8.8 thông mạng." : " Đang chờ định tuyến."
                }
                if !ipAddr.isEmpty {
                    detail += " IP mới: \(ipAddr)."
                }
                events.append(ParsedRebootEvent(
                    kind: .recoveryOk,
                    timeVn: ts,
                    title: "Tự hồi mạng 5G thành công",
                    causeVi: detail,
                    metrics: metrics,
                    rawSnippet: line
                ))
                i = j
                continue
            }

            if line.hasPrefix("[SSR_RECOVERY_FAIL]") {
                let ts = extractTimestampVn(from: line)
                let metrics = extractMetrics(from: line)
                events.append(ParsedRebootEvent(
                    kind: .recoveryFail,
                    timeVn: ts,
                    title: "Tự hồi mạng chưa thành công",
                    causeVi: "Cả Stage 1 và Stage 2 đều chưa lấy lại được IP/route cho rmnet_data0. Xem tab Log gốc để kiểm tra chi tiết.",
                    metrics: metrics,
                    rawSnippet: line
                ))
                i += 1
                continue
            }

            if line.hasPrefix("[ALERT]") {
                let ts = extractTimestampVn(from: line)
                let metrics = extractMetrics(from: line)
                let detail = (i + 1 < lines.count) ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
                let low = detail.lowercased()

                if low.contains("initiating reboot") {
                    events.append(ParsedRebootEvent(
                        kind: .watchdogAlert,
                        timeVn: ts,
                        title: "Watchdog ép khởi động lại máy",
                        causeVi: "Một tiến trình hệ thống không phản hồi quá 120 giây nên mifi_watchdogd đã chủ động gọi reboot để cứu máy.",
                        metrics: metrics,
                        rawSnippet: detail
                    ))
                } else if low.contains("possible app") {
                    let appName = extractMatch(in: detail, pattern: #"\(([^)]+)\)"#) ?? "không rõ"
                    let key = "\(ts.prefix(16))-\(appName)"
                    if key != lastWatchdogKey {
                        lastWatchdogKey = key
                        events.append(ParsedRebootEvent(
                            kind: .watchdogAlert,
                            timeVn: ts,
                            title: "Tiến trình bị treo: \(appName)",
                            causeVi: "Dịch vụ \(appName) bị kẹt không gửi tín hiệu sống cho Watchdog (thường do modem reset mà dịch vụ chưa kịp khởi động lại).",
                            metrics: metrics,
                            rawSnippet: detail
                        ))
                    }
                } else if low.contains("overheat") || low.contains("thermal") || low.contains("critical temp") {
                    events.append(ParsedRebootEvent(
                        kind: .overheat,
                        timeVn: ts,
                        title: "Cảnh báo quá nhiệt thiết bị",
                        causeVi: "Nhiệt độ thiết bị vượt ngưỡng an toàn.",
                        metrics: metrics,
                        rawSnippet: detail
                    ))
                }
                i += 2
                continue
            }

            if line.hasPrefix("[BOOT_EVENT]") {
                let ts = extractTimestampVn(from: line)
                var metrics = ""
                var cause = "Khởi động máy hoặc khởi chạy lại dịch vụ chống reboot."
                var j = i + 1
                while j < lines.count {
                    let nxt = lines[j].trimmingCharacters(in: .whitespaces)
                    if nxt.hasPrefix("====") { break }
                    if nxt.contains("batt=") {
                        metrics = extractMetrics(from: nxt)
                    } else if nxt.hasPrefix("power_on_cause:") {
                        if nxt.contains("power_on_cause = reboot") {
                            cause = "Máy vừa khởi động lại (power_on_cause = reboot)."
                        } else if nxt.contains("power_on_cause = power_key") {
                            cause = "Bật máy bằng nút nguồn."
                        } else if nxt.contains("chua_co_trong_debug_log") {
                            cause = "Khởi chạy lại dịch vụ bảo vệ v3.3 (máy không bị reboot)."
                        }
                    }
                    j += 1
                }
                events.append(ParsedRebootEvent(
                    kind: .boot,
                    timeVn: ts,
                    title: cause.contains("không bị reboot") ? "Khởi chạy dịch vụ bảo vệ" : "Máy khởi động lại",
                    causeVi: cause,
                    metrics: metrics,
                    rawSnippet: line
                ))
                i = j
                continue
            }

            i += 1
        }

        // Moi nhat len tren cung
        return events.reversed()
    }

    private static func translateCause(_ text: String) -> String {
        let low = text.lowercased()
        if low.contains("fw_vpev6_err.c") || low.contains("vpev6") {
            return "Lỗi phần mềm lõi DSP 5G (VPEv6 0 — fw_vpev6_err.c:114) trên chip modem Qualcomm SDX55 khi kéo tải / chuyển trạng thái 5G NSA."
        }
        if low.contains("wlan") {
            return "Lỗi firmware chip Wi-Fi (subsys2) — kernel đã tự khởi động lại riêng Wi-Fi."
        }
        if low.contains("kernel panic") {
            return "Lỗi nhân Linux (Kernel Panic)."
        }
        if low.contains("out of memory") || low.contains("oom-killer") {
            return "Thiết bị bị hết RAM (Out of Memory)."
        }
        if low.contains("dog bite") || low.contains("wdog") {
            return "Chip modem bị treo cứng (Modem Watchdog Bite)."
        }
        if let idx = text.range(of: "failure reason:") {
            let reason = String(text[idx.upperBound...]).trimmingCharacters(in: .whitespaces)
            return "Modem báo lỗi nội bộ: \(reason)"
        }
        return text
    }

    private static func extractTimestampVn(from line: String) -> String {
        // Format: 2026-11-29 16:43:48 EET  hoac  2026-11-29 23:22:04 ICT  hoac  1970-01-01 14:06:16 MSK
        guard let rawTs = extractMatch(in: line, pattern: #"(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [A-Z]{2,5})"#) else {
            return "Không rõ thời gian"
        }
        if rawTs.hasPrefix("1970-") {
            return "Lúc mới bật máy (chưa đồng bộ giờ)"
        }
        let parts = rawTs.split(separator: " ")
        guard parts.count == 3 else { return rawTs }
        let dateTimeStr = "\(parts[0]) \(parts[1])"
        let tz = String(parts[2])

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"

        if tz == "ICT" {
            df.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
            if let d = df.date(from: dateTimeStr) {
                let out = DateFormatter()
                out.locale = Locale(identifier: "en_US_POSIX")
                out.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
                out.dateFormat = "HH:mm:ss • dd/MM/yyyy"
                return out.string(from: d)
            }
            return "\(parts[1]) • \(parts[0])"
        }

        // Quy doi tu EET (UTC+2) / EEST (UTC+3) / UTC / MSK (UTC+3) sang gio VN (UTC+7)
        let srcOffset: Int
        switch tz {
        case "EET": srcOffset = 2 * 3600
        case "EEST", "MSK": srcOffset = 3 * 3600
        case "UTC", "GMT": srcOffset = 0
        default: srcOffset = 7 * 3600
        }
        df.timeZone = TimeZone(secondsFromGMT: srcOffset)
        if let d = df.date(from: dateTimeStr) {
            let out = DateFormatter()
            out.locale = Locale(identifier: "en_US_POSIX")
            out.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
            out.dateFormat = "HH:mm:ss • dd/MM/yyyy"
            return out.string(from: d) + " (VN)"
        }
        return rawTs
    }

    private static func extractMetrics(from line: String) -> String {
        var out: [String] = []
        if let batt = extractMatch(in: line, pattern: #"batt=(\d+%)"#) {
            out.append("Pin \(batt)")
        }
        if let btempRaw = extractMatch(in: line, pattern: #"btemp=(\d+)"#), let bt = Double(btempRaw) {
            out.append(String(format: "Pin %.1f°C", bt / 10.0))
        }
        if let tz0Raw = extractMatch(in: line, pattern: #"tz0=(\d+)"#), let ct = Double(tz0Raw) {
            out.append(String(format: "CPU %.0f°C", ct / 1000.0))
        }
        return out.joined(separator: " • ")
    }

    private static func extractMatch(in text: String, pattern: String) -> String? {
        guard let reg = try? NSRegularExpression(pattern: pattern),
              let m = reg.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              m.numberOfRanges > 1 else {
            return nil
        }
        return (text as NSString).substring(with: m.range(at: 1))
    }
}

struct RebootLogView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loggerStatus = ""
    @State private var modemLevel = ""
    @State private var modemCrashes = 0
    @State private var wlanCrashes = 0
    @State private var rawLog = ""
    @State private var events: [ParsedRebootEvent] = []
    @State private var selectedTab = 0
    @State private var confirmClear = false
    @State private var copiedToast = false

    private var routerIp: String {
        appVM.session?.ip ?? KeychainStore.lastIp
    }

    private var isToolRunning: Bool {
        loggerStatus.uppercased().hasPrefix("RUNNING")
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Chế độ xem", selection: $selectedTab) {
                Text("Tóm tắt Tiếng Việt (\(events.count))").tag(0)
                Text("Log gốc (Raw)").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(Color(.systemGroupedBackground))

            if selectedTab == 0 {
                summaryListView
            } else {
                rawLogView
            }
        }
        .navigationTitle("Nhật ký chống Reboot")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = rawLog
                    copiedToast = true
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(rawLog.isEmpty)

                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(isLoading)

                Button {
                    Task { await loadLog() }
                } label: {
                    if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(isLoading)
            }
        }
        .confirmationDialog("Xóa toàn bộ nhật ký /data/reboot_diag.log trên M2000?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Xóa sạch nhật ký", role: .destructive) {
                Task { await clearLog() }
            }
            Button("Hủy", role: .cancel) {}
        }
        .alert("Đã sao chép", isPresented: $copiedToast) {
            Button("Đóng", role: .cancel) {}
        } message: {
            Text("Đã sao chép toàn bộ nội dung log vào bộ nhớ tạm.")
        }
        .task {
            await loadLog()
        }
    }

    private var summaryListView: some View {
        List {
            Section("Trạng thái bảo vệ trên M2000") {
                HStack {
                    Circle()
                        .fill(isToolRunning ? Color.green : Color.orange)
                        .frame(width: 10, height: 10)
                    Text(isToolRunning ? "Tool chống Reboot đang chạy" : "Chưa chạy / Chưa cài")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(modemLevel.isEmpty ? "—" : "SSR: \(modemLevel)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((modemLevel == "RELATED" ? Color.green : Color.orange).opacity(0.15))
                        .foregroundStyle(modemLevel == "RELATED" ? .green : .orange)
                        .clipShape(Capsule())
                }
                HStack {
                    Text("Số lần Modem crash (từ lúc bật)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(modemCrashes)")
                        .fontWeight(.semibold)
                        .foregroundStyle(modemCrashes > 0 ? .orange : .green)
                }
                HStack {
                    Text("Số lần Wi-Fi crash")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(wlanCrashes)")
                        .fontWeight(.semibold)
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Lịch sử sự kiện (mới nhất ở trên)") {
                if events.isEmpty && !isLoading {
                    Text("Chưa ghi nhận sự kiện lỗi hay reboot nào.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events) { ev in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: ev.icon)
                                    .foregroundStyle(ev.color)
                                    .font(.headline)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ev.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(ev.timeVn)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.blue)
                                }
                            }
                            Text(ev.causeVi)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                            if !ev.metrics.isEmpty {
                                Text(ev.metrics)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .refreshable {
            await loadLog()
        }
    }

    private var rawLogView: some View {
        ScrollView {
            Text(rawLog.isEmpty ? "Log trống." : rawLog)
                .font(.system(.caption2, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding()
        }
        .background(Color(.systemBackground))
    }

    private func loadLog() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let token = KeychainStore.vpnDnsApiToken
        do {
            let resp = try await VpnDnsApi.shared.getRebootLog(ip: routerIp, token: token)
            loggerStatus = resp.logger_status ?? ""
            modemLevel = resp.modem_level ?? ""
            modemCrashes = resp.modem_crashes ?? 0
            wlanCrashes = resp.wlan_crashes ?? 0
            rawLog = resp.decodedLogText
            events = RebootLogParser.parse(rawLog)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearLog() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let token = KeychainStore.vpnDnsApiToken
        do {
            try await VpnDnsApi.shared.clearRebootLog(ip: routerIp, token: token)
            await loadLog()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
