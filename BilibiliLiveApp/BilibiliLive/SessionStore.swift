import Foundation
import Security

/// Minimal Keychain storage for the Bilibili cookie string.
enum KeychainStore {
    private static let service = "com.tara.bilibililive"
    private static let account = "bilibili-cookie"

    static func save(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var user: BiliUser?
    @Published private(set) var cookie: String

    var isLoggedIn: Bool { cookie.contains("SESSDATA=") }

    init() {
        cookie = KeychainStore.load() ?? ""
    }

    func setCookie(_ value: String) {
        cookie = value
        if value.isEmpty {
            KeychainStore.clear()
            user = nil
        } else {
            KeychainStore.save(value)
        }
    }

    func setUser(_ value: BiliUser?) {
        user = value
    }

    func logout() {
        setCookie("")
    }
}
