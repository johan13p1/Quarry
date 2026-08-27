import Foundation
import Security

/// Schmaler Keychain-Wrapper. API-Keys gehören hier hin, nicht in UserDefaults.
enum Keychain {
    private static let service = "com.johan.Quarry"

    enum Lookup {
        case found(String)
        case missing
        case failed(Failure)

        var value: String? {
            if case .found(let value) = self { return value }
            return nil
        }

        var failure: Failure? {
            if case .failed(let failure) = self { return failure }
            return nil
        }
    }

    struct Failure: Error, LocalizedError, Equatable {
        var status: OSStatus
        var codeStatus: OSStatus = errSecSuccess

        var requiresRestart: Bool {
            [errSecCSStaticCodeChanged, errSecCSInfoPlistFailed, errSecCSGuestInvalid].contains(codeStatus)
        }

        var errorDescription: String? {
            if requiresRestart {
                return "Quarry was rebuilt while it was running. Quit Quarry completely and open it again to restore Keychain access. Your saved keys have not been deleted."
            }
            switch status {
            case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
                return "macOS could not grant access to the Keychain (\(status)). Your key may still be stored. Unlock the login keychain or allow Quarry access, then try again."
            case errSecMissingEntitlement:
                return "This build cannot access the Keychain. Run a correctly signed build of Quarry. Saved keys have not been deleted."
            default:
                return "Keychain error \(status): \(Keychain.message(for: status))"
            }
        }
    }

    /// A small injectable boundary lets tests cover the actual save/read/error
    /// flow without using real credentials or substituting plaintext storage.
    struct Backend {
        var update: ([String: Any], [String: Any]) -> OSStatus
        var add: ([String: Any]) -> OSStatus
        var copy: ([String: Any]) -> (OSStatus, Data?)
        var delete: ([String: Any]) -> OSStatus
        var codeStatus: () -> OSStatus

        static var system: Backend {
            Backend(
                update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
                add: { SecItemAdd($0 as CFDictionary, nil) },
                copy: { query in
                    var value: CFTypeRef?
                    let status = SecItemCopyMatching(query as CFDictionary, &value)
                    return (status, value as? Data)
                },
                delete: { SecItemDelete($0 as CFDictionary) },
                codeStatus: {
                    var code: SecCode?
                    let status = SecCodeCopySelf([], &code)
                    guard status == errSecSuccess, let code else { return status }
                    return SecCodeCheckValidity(code, [], nil)
                })
        }
    }

    struct Store {
        var service: String
        var backend: Backend

        private func query(_ account: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: service,
             kSecAttrAccount as String: account]
        }

        func lookup(account: String) -> Lookup {
            var query = query(account)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            let (status, data) = backend.copy(query)
            if status == errSecSuccess {
                guard let data, let value = String(data: data, encoding: .utf8), !value.isEmpty else {
                    return .failed(Failure(status: errSecDecode))
                }
                return .found(value)
            }
            let failure = Failure(status: status, codeStatus: backend.codeStatus())
            if status == errSecItemNotFound, !failure.requiresRestart { return .missing }
            return .failed(failure)
        }

        func set(_ value: String, account: String) -> Failure? {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Failure(status: errSecParam)
            }
            // A stale running executable must not attempt any credential write.
            let codeStatus = backend.codeStatus()
            let identityFailure = Failure(status: codeStatus, codeStatus: codeStatus)
            guard !identityFailure.requiresRestart else { return identityFailure }

            let query = query(account)
            let data: [String: Any] = [kSecValueData as String: Data(value.utf8)]
            var status = backend.update(query, data)
            if status == errSecItemNotFound {
                status = backend.add(query.merging(data) { _, new in new })
                // Another window/process may have created the same item.
                if status == errSecDuplicateItem { status = backend.update(query, data) }
            }
            return status == errSecSuccess ? nil : Failure(status: status, codeStatus: backend.codeStatus())
        }

        func delete(account: String) -> Failure? {
            let codeStatus = backend.codeStatus()
            let identityFailure = Failure(status: codeStatus, codeStatus: codeStatus)
            guard !identityFailure.requiresRestart else { return identityFailure }
            let status = backend.delete(query(account))
            return status == errSecSuccess || status == errSecItemNotFound
                ? nil : Failure(status: status, codeStatus: backend.codeStatus())
        }
    }

    private static var store: Store { Store(service: service, backend: .system) }

    /// Legt einen Wert ab. Gibt `nil` bei Erfolg zurück, sonst den Fehlertext —
    /// ein stilles Fehlschlagen würde ein Modell ohne Key zurücklassen.
    @discardableResult
    static func set(_ value: String, account: String) -> String? {
        store.set(value, account: account)?.errorDescription
    }

    static func get(account: String) -> String? {
        lookup(account: account).value
    }

    static func lookup(account: String) -> Lookup { store.lookup(account: account) }

    @discardableResult
    static func delete(account: String) -> String? {
        store.delete(account: account)?.errorDescription
    }

    private static func message(for status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String?
        return text ?? "Keychain error \(status)"
    }
}
