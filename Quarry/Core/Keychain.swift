import Foundation
import Security

/// Schmaler Keychain-Wrapper. API-Keys gehören hier hin, nicht in UserDefaults.
enum Keychain {
    private static let service = "com.johan.Quarry"

    /// Legt einen Wert ab. Gibt `nil` bei Erfolg zurück, sonst den Fehlertext —
    /// ein stilles Fehlschlagen würde ein Modell ohne Key zurücklassen.
    @discardableResult
    static func set(_ value: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status != errSecSuccess else { return nil }
        return message(for: status)
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return value
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func message(for status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String?
        return text ?? "Keychain error \(status)"
    }
}
