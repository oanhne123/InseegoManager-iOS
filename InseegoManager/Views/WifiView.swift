import SwiftUI

struct WifiView: View {
    @EnvironmentObject private var appVM: AppViewModel

    @State private var ssid = ""
    @State private var password = ""
    @State private var isOpenNetwork = false
    @State private var isLoading = false

    @State private var deepSleep: DeepSleepOption = .min30
    @State private var deepSleepLoaded = false
    @State private var isSavingSleep = false

    var body: some View {
        Form {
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
        .task {
            await load()
        }
    }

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
