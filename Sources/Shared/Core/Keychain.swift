import Foundation
import Security

/// Minimal Keychain access for the device password (per host).
enum Keychain {
    private static let service = "dev.leber.nanokvm-client"
    /// Service name used before the bundle identifier changed. Passwords stored
    /// under it are moved to `service` the first time they are read.
    private static let legacyService = "dev.leber.nanokvm"

    static func save(password: String, for account: String) {
        save(password: password, for: account, service: service)
    }

    static func password(for account: String) -> String? {
        if let password = read(account: account, service: service) { return password }
        guard let legacy = read(account: account, service: legacyService) else { return nil }
        save(password: legacy, for: account, service: service)
        delete(account: account, service: legacyService)
        return legacy
    }

    private static func baseQuery(account: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func save(password: String, for account: String, service: String) {
        delete(account: account, service: service)
        var item = baseQuery(account: account, service: service)
        item[kSecValueData as String] = Data(password.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func read(account: String, service: String) -> String? {
        var query = baseQuery(account: account, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(account: String, service: String) {
        SecItemDelete(baseQuery(account: account, service: service) as CFDictionary)
    }
}
