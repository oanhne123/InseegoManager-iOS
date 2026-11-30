import Foundation
import Security

enum KeychainStore {
    private static let service = "com.inseegomanager.ios"
    private static let ipKey = "inseego_last_ip"
    private static let savePassKey = "inseego_save_password"
    private static let apiTokenKey = "inseego_vpndns_api_token"
    private static let mqttHostKey = "inseego_mqtt_host"
    private static let mqttPortKey = "inseego_mqtt_port"
    private static let mqttUserKey = "inseego_mqtt_user"
    private static let mqttPassKey = "inseego_mqtt_pass"
    private static let passAccount = "admin_password"

    static var lastIp: String {
        get { UserDefaults.standard.string(forKey: ipKey) ?? "192.168.1.1" }
        set { UserDefaults.standard.set(newValue, forKey: ipKey) }
    }

    static var mqttHost: String {
        get {
            let v = UserDefaults.standard.string(forKey: mqttHostKey) ?? "zcb2121d.ala.asia-southeast1.emqxsl.com"
            return v.isEmpty ? "zcb2121d.ala.asia-southeast1.emqxsl.com" : v
        }
        set { UserDefaults.standard.set(newValue, forKey: mqttHostKey) }
    }

    static var mqttPort: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: mqttPortKey)
            return v > 0 ? v : 8883
        }
        set { UserDefaults.standard.set(newValue, forKey: mqttPortKey) }
    }

    static var mqttUser: String {
        get {
            let v = UserDefaults.standard.string(forKey: mqttUserKey) ?? "m2000"
            return v.isEmpty ? "m2000" : v
        }
        set { UserDefaults.standard.set(newValue, forKey: mqttUserKey) }
    }

    static var mqttPass: String {
        get {
            let v = UserDefaults.standard.string(forKey: mqttPassKey) ?? "M2000Emqx9482"
            return v.isEmpty ? "M2000Emqx9482" : v
        }
        set { UserDefaults.standard.set(newValue, forKey: mqttPassKey) }
    }

    static var vpnDnsApiToken: String {
        get {
            let v = UserDefaults.standard.string(forKey: apiTokenKey) ?? "m2000"
            return v.isEmpty ? "m2000" : v
        }
        set { UserDefaults.standard.set(newValue, forKey: apiTokenKey) }
    }

    static var savePasswordEnabled: Bool {
        get { UserDefaults.standard.object(forKey: savePassKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: savePassKey) }
    }

    static func savePassword(_ password: String) {
        guard let data = password.data(using: .utf8) else { return }
        deletePassword()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: passAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func loadPassword() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: passAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func deletePassword() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: passAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
