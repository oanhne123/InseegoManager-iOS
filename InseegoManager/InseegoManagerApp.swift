import SwiftUI

@main
struct InseegoManagerApp: App {
    @StateObject private var appVM = AppViewModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if appVM.isLoggedIn {
                    NavigationStack {
                        DashboardView()
                            .navigationDestination(for: AppRoute.self) { route in
                                switch route {
                                case .deviceInfo:
                                    DeviceInfoView()
                                case .cellLock:
                                    CellLockView()
                                case .signalChart:
                                    SignalChartView()
                                case .battery:
                                    BatteryView()
                                case .wifi:
                                    WifiView()
                                case .dataUsage:
                                    DataUsageView()
                                case .vpnDns:
                                    VpnDnsView()
                                case .rebootLog:
                                    RebootLogView()
                                case .remoteCloud:
                                    RemoteCloudView()
                                case .lanIp:
                                    LanIpView()
                                case .sms:
                                    SmsView()
                                case .changePassword:
                                    ChangePasswordView()
                                case .debugLog:
                                    DebugLogView()
                                }
                            }
                    }
                } else {
                    NavigationStack {
                        LoginView()
                            .navigationDestination(for: AppRoute.self) { route in
                                switch route {
                                case .debugLog:
                                    DebugLogView()
                                case .remoteCloud:
                                    RemoteCloudView()
                                default:
                                    EmptyView()
                                }
                            }
                    }
                }
            }
            .environmentObject(appVM)
            .alert(appVM.alertTitle ?? "Thông báo", isPresented: Binding(
                get: { appVM.alertMessage != nil },
                set: { if !$0 { appVM.alertMessage = nil } }
            )) {
                Button("Đóng", role: .cancel) {
                    appVM.alertMessage = nil
                }
            } message: {
                Text(appVM.alertMessage ?? "")
            }
        }
    }
}
