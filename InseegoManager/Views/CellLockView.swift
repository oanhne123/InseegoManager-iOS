import SwiftUI
import UIKit

struct CellLockView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var isLoading = false
    @State private var isBusyAction = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var needsReboot = false

    @State private var isLocked = false
    @State private var lockEarfcn = 0
    @State private var lockPci = 0
    @State private var nr5gPci = 0
    @State private var nr5gBand = 0
    @State private var nr5gRsrp = 0
    @State private var nr5gSnr = 0
    @State private var cells: [CellTowerItem] = []

    @State private var manualEarfcn = ""
    @State private var manualPci = ""

    @State private var pendingLockCell: CellTowerItem?
    @State private var confirmUnlock = false
    @State private var confirmReboot = false

    private var routerIp: String {
        appVM.session?.ip ?? KeychainStore.lastIp
    }

    private var apiToken: String {
        KeychainStore.vpnDnsApiToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Form {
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

            if needsReboot {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Cần khởi động lại M2000 để áp dụng khóa/gỡ khóa trạm!", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Button {
                            confirmReboot = true
                        } label: {
                            Label("Khởi động lại M2000 ngay", systemImage: "power")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(.vertical, 4)
                }
            }

            lockStatusSection
            nr5gSummarySection
            scannedCellsSection
            manualLockSection
        }
        .navigationTitle("Quét & Khóa Trạm (PCI)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await scanNow() }
                } label: {
                    if isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isLoading || isBusyAction)
            }
        }
        .refreshable {
            await scanNow()
        }
        .task {
            await scanNow()
        }
        .confirmationDialog(
            "Khóa cứng vào trạm PCI \(pendingLockCell?.pci ?? 0) (Band B\(pendingLockCell?.band ?? 0) • EARFCN \(pendingLockCell?.earfcn ?? 0))?",
            isPresented: Binding(
                get: { pendingLockCell != nil },
                set: { if !$0 { pendingLockCell = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Khóa trạm này") {
                if let cell = pendingLockCell {
                    pendingLockCell = nil
                    Task { await lockTo(earfcn: cell.earfcn, pci: cell.pci) }
                }
            }
            Button("Hủy", role: .cancel) {
                pendingLockCell = nil
            }
        } message: {
            Text("Sau khi khóa cần khởi động lại M2000 để áp dụng. Lưu ý: nếu mang cục phát ra khỏi khu vực phủ sóng của trạm này, hãy bấm Gỡ khóa trạm để bắt sóng bình thường.")
        }
        .confirmationDialog("Gỡ khóa trạm về chế độ Tự động?", isPresented: $confirmUnlock, titleVisibility: .visible) {
            Button("Gỡ khóa trạm ngay", role: .destructive) {
                Task { await unlockNow() }
            }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("File EFS pci_lock sẽ được xóa sạch. Khởi động lại M2000 để máy tự chọn trạm như mặc định.")
        }
        .confirmationDialog("Khởi động lại cục phát M2000?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Khởi động lại ngay", role: .destructive) {
                Task { await appVM.powerAction(.restart) }
            }
            Button("Để sau", role: .cancel) {}
        }
    }

    // MARK: - Sections

    private var lockStatusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: isLocked ? "lock.fill" : "antenna.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(isLocked ? .orange : .green)
                    .frame(width: 36, height: 36)
                    .background((isLocked ? Color.orange : Color.green).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(isLocked ? "Đang khóa trạm PCI \(lockPci)" : "Chế độ Tự động (Chưa khóa)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isLocked ? .orange : .primary)
                    Text(isLocked ? "EARFCN: \(lockEarfcn) • Ghi trực tiếp EFS SDX55" : "M2000 đang tự chọn trạm sóng xung quanh")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 2)

            if isLocked {
                Button(role: .destructive) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    confirmUnlock = true
                } label: {
                    Label("Gỡ khóa trạm (Trả về tự động)", systemImage: "lock.open.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isBusyAction)
            }
        } header: {
            Text("Trạng thái Khóa trạm (Cell Lock)")
        }
    }

    private var nr5gSummarySection: some View {
        Section("Sóng 5G NR đang kết hợp") {
            if nr5gBand > 0 {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("5G n\(nr5gBand) • PCI \(nr5gPci)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.blue)
                        Text("RSRP: \(nr5gRsrp) dBm • SNR: \(nr5gSnr) dB")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Đang kết nối")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.blue.opacity(0.14))
                        .foregroundStyle(.blue)
                        .clipShape(Capsule())
                }
            } else {
                Text("Chưa có sóng 5G NSA hoạt động lúc quét.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scannedCellsSection: some View {
        Section {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await scanNow() }
            } label: {
                HStack {
                    Spacer()
                    if isLoading {
                        ProgressView()
                            .padding(.trailing, 6)
                        Text("Đang quét các trạm quanh đây...")
                    } else {
                        Label("Quét trạm sóng quanh đây", systemImage: "dot.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                }
            }
            .disabled(isLoading || isBusyAction)

            if cells.isEmpty && !isLoading {
                Text("Chưa có dữ liệu trạm. Bấm Quét trạm sóng quanh đây.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(cells) { cell in
                    let isThisLocked = isLocked && lockPci == cell.pci && lockEarfcn == cell.earfcn
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("PCI \(cell.pci)")
                                    .font(.subheadline.weight(.bold))
                                Text("B\(cell.band)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.blue.opacity(0.14))
                                    .foregroundStyle(.blue)
                                    .clipShape(Capsule())
                                if cell.serving {
                                    Text("Đang bám")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.cyan.opacity(0.16))
                                        .foregroundStyle(.cyan)
                                        .clipShape(Capsule())
                                }
                            }
                            Text("EARFCN \(cell.earfcn) • \(cell.score)/100 điểm")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(String(format: "RSRP %.1f dBm • RSRQ %.1f dB", cell.rsrp, cell.rsrq))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(scoreColor(cell.score))
                        }

                        Spacer(minLength: 4)

                        VStack(alignment: .trailing, spacing: 5) {
                            if cell.best {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                    Text("Khỏe tốt nhất")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.18))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                            }

                            if isThisLocked {
                                Text("Đã khóa")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.18))
                                    .foregroundStyle(.orange)
                                    .clipShape(Capsule())
                            } else {
                                Button("Khóa") {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    pendingLockCell = cell
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderedProminent)
                                .tint(cell.best ? .green : .blue)
                                .controlSize(.small)
                                .disabled(isBusyAction)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(cell.best ? Color.green.opacity(0.07) : nil)
                }
            }
        } header: {
            Text("Các trạm LTE quanh đây (\(cells.count))")
        } footer: {
            Text("Danh sách đã tự xếp hạng theo độ mạnh (RSRP) và độ sạch (RSRQ). Trạm gắn nhãn \"★ Khỏe tốt nhất\" là trạm nên khóa khi đặt cố định ở phòng.")
        }
    }

    private var manualLockSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField("EARFCN (vd: 1700)", text: $manualEarfcn)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                TextField("PCI (vd: 241)", text: $manualPci)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
            }
            Button {
                guard let e = Int(manualEarfcn.trimmingCharacters(in: .whitespaces)),
                      let p = Int(manualPci.trimmingCharacters(in: .whitespaces)),
                      e > 0, e <= 65535, p >= 0, p <= 503 else {
                    errorMessage = "Vui lòng nhập EARFCN (1–65535) và PCI (0–503) hợp lệ."
                    return
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                Task { await lockTo(earfcn: e, pci: p) }
            } label: {
                Text("Khóa theo mã EARFCN & PCI nhập tay")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isBusyAction || manualEarfcn.isEmpty || manualPci.isEmpty)
        } header: {
            Text("Khóa thủ công (nếu đã nhớ mã trạm)")
        }
    }

    // MARK: - Helpers & Actions

    private func scoreColor(_ score: Int) -> Color {
        if score >= 65 { return .green }
        if score >= 40 { return .orange }
        return .red
    }

    private func scanNow() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let res = try await VpnDnsApi.shared.scanCells(ip: routerIp, token: apiToken)
            isLocked = res.locked ?? false
            lockEarfcn = res.lock_earfcn ?? 0
            lockPci = res.lock_pci ?? 0
            nr5gPci = res.nr5g_pci ?? 0
            nr5gBand = res.nr5g_band ?? 0
            nr5gRsrp = res.nr5g_rsrp ?? 0
            nr5gSnr = res.nr5g_snr ?? 0
            cells = res.cells ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func lockTo(earfcn: Int, pci: Int) async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        do {
            let res = try await VpnDnsApi.shared.lockCell(ip: routerIp, token: apiToken, earfcn: earfcn, pci: pci)
            isLocked = res.locked ?? true
            lockEarfcn = res.earfcn ?? earfcn
            lockPci = res.pci ?? pci
            needsReboot = res.needs_reboot ?? true
            infoMessage = "Đã ghi khóa trạm PCI \(lockPci) (EARFCN \(lockEarfcn)) vào EFS. Hãy khởi động lại M2000 để áp dụng!"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func unlockNow() async {
        isBusyAction = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusyAction = false }
        do {
            let res = try await VpnDnsApi.shared.unlockCell(ip: routerIp, token: apiToken)
            isLocked = res.locked ?? false
            lockEarfcn = 0
            lockPci = 0
            needsReboot = res.needs_reboot ?? true
            infoMessage = "Đã gỡ khóa trạm sóng (xóa sạch EFS pci_lock). Hãy khởi động lại M2000 để về tự động!"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
