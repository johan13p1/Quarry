import Foundation
import Security

/// Standalone tests: the deterministic suite never opens a real keychain.
/// --native additionally uses a unique service and disposable, fake values.
@main
@MainActor
enum KeychainTests {
    private static var passed = 0
    private static let fixtureAccount = "model-fixture"
    private static let replacement = "quarry-regression-fixture-replacement"

    static func main() throws {
        let arguments = Swift.CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--verify-native" {
            // The child is the same executable with a fresh process lifetime.
            SecKeychainSetUserInteractionAllowed(false)
            let store = Keychain.Store(service: arguments[2], backend: .system)
            precondition(store.lookup(account: fixtureAccount).value == replacement)
            print("PASS native saved key remains readable after a process restart")
            return
        }

        test("new keys can be saved and read through a fresh store") {
            let fixture = Fixture()
            precondition(fixture.store.set("first", account: "one") == nil)
            precondition(fixture.calls == ["update:one", "add:one"])
            precondition(fixture.store.lookup(account: "one").value == "first")
        }
        test("replacing a key updates in place without deleting other keys") {
            let fixture = Fixture(values: ["one": "old", "two": "other"])
            precondition(fixture.store.set("new", account: "one") == nil)
            precondition(fixture.calls == ["update:one"])
            precondition(fixture.store.lookup(account: "one").value == "new")
            precondition(fixture.store.lookup(account: "two").value == "other")
        }
        test("failed updates preserve the original key and never fall back to deletion") {
            for status in [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled] {
                let fixture = Fixture(values: ["one": "old"])
                fixture.updateStatus = status
                precondition(fixture.store.set("new", account: "one")?.status == status)
                precondition(fixture.calls == ["update:one"])
                precondition(fixture.store.lookup(account: "one").value == "old")
            }
        }
        test("failed creation reports an error instead of claiming the key was saved") {
            let fixture = Fixture()
            fixture.addStatus = errSecInteractionNotAllowed
            precondition(fixture.store.set("new", account: "one")?.status == errSecInteractionNotAllowed)
            precondition(fixture.values.isEmpty)
            precondition(fixture.calls == ["update:one", "add:one"])
        }
        test("a concurrent key creation retries the update without deleting") {
            let fixture = Fixture()
            fixture.beforeAdd = { fixture.values["one"] = Data("concurrent".utf8) }
            precondition(fixture.store.set("new", account: "one") == nil)
            precondition(fixture.calls == ["update:one", "add:one", "update:one"])
            precondition(fixture.store.lookup(account: "one").value == "new")
            fixture.beforeAdd = nil
        }
        test("blank input cannot erase an existing key") {
            for value in ["", " \n\t"] {
                let fixture = Fixture(values: ["one": "old"])
                precondition(fixture.store.set(value, account: "one")?.status == errSecParam)
                precondition(fixture.calls.isEmpty)
                precondition(fixture.store.lookup(account: "one").value == "old")
            }
        }
        test("only item-not-found is presented as a missing key") {
            let fixture = Fixture()
            if case .missing = fixture.store.lookup(account: "one") {} else {
                preconditionFailure("An absent key must be distinguished from a blocked key")
            }
            for status in [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled,
                           errSecMissingEntitlement, errSecNotAvailable, errSecDecode] {
                fixture.copyStatus = status
                let result = fixture.store.lookup(account: "one")
                precondition(result.value == nil && result.failure?.status == status)
                precondition(result.failure?.errorDescription?.isEmpty == false)
            }
        }
        test("invalid or empty stored data is a decode error, not a missing key") {
            for data in [Data(), Data([0xFF, 0xFE])] {
                let fixture = Fixture()
                fixture.values["one"] = data
                precondition(fixture.store.lookup(account: "one").failure?.status == errSecDecode)
            }
            let fixture = Fixture()
            fixture.copyStatus = errSecSuccess
            precondition(fixture.store.lookup(account: "one").failure?.status == errSecDecode)
        }
        test("a stale running app reports the restart requirement instead of no key") {
            for status in [errSecItemNotFound, errSecAuthFailed, errSecInteractionNotAllowed] {
                let fixture = Fixture(values: ["one": "old"])
                fixture.copyStatus = status
                fixture.codeStatus = errSecCSStaticCodeChanged
                let error = fixture.store.lookup(account: "one").failure
                precondition(error?.status == status && error?.requiresRestart == true)
                precondition(error?.errorDescription?.contains("Quit Quarry completely") == true)
            }
        }
        test("a stale running app cannot overwrite, create or delete keys") {
            for status in [errSecCSStaticCodeChanged, errSecCSInfoPlistFailed, errSecCSGuestInvalid] {
                let fixture = Fixture(values: ["one": "old"])
                fixture.codeStatus = status
                precondition(fixture.store.set("new", account: "one")?.requiresRestart == true)
                precondition(fixture.store.set("new", account: "two")?.requiresRestart == true)
                precondition(fixture.store.delete(account: "one")?.requiresRestart == true)
                precondition(fixture.calls.isEmpty && fixture.values["one"] == Data("old".utf8))
            }
        }
        test("a blocked read never changes existing credentials") {
            let fixture = Fixture(values: ["one": "old"])
            fixture.copyStatus = errSecAuthFailed
            precondition(fixture.store.lookup(account: "one").failure != nil)
            precondition(fixture.calls == ["copy:one"])
            fixture.copyStatus = nil
            precondition(fixture.store.lookup(account: "one").value == "old")
        }
        test("deletion is scoped to the requested account and accepts an absent item") {
            let fixture = Fixture(values: ["one": "old", "two": "other"])
            precondition(fixture.store.delete(account: "one") == nil)
            precondition(fixture.store.delete(account: "one") == nil)
            precondition(fixture.store.lookup(account: "two").value == "other")
        }
        test("failed deletion reports the error and preserves the key") {
            let fixture = Fixture(values: ["one": "old"])
            fixture.deleteStatus = errSecAuthFailed
            precondition(fixture.store.delete(account: "one")?.status == errSecAuthFailed)
            precondition(fixture.store.lookup(account: "one").value == "old")
        }

        if arguments.contains("--native") { try nativeLifecycle() }
        print("\(passed) keychain regression tests passed.")
    }

    private static func test(_ name: String, _ body: () -> Void) {
        body()
        passed += 1
        print("PASS \(name)")
    }

    private static func nativeLifecycle() throws {
        // Disable prompts: only this executable's own disposable items are used.
        SecKeychainSetUserInteractionAllowed(false)
        let service = "com.johan.Quarry.keychain-tests.\(UUID().uuidString)"
        let store = Keychain.Store(service: service, backend: .system)
        defer {
            precondition(store.delete(account: fixtureAccount) == nil, "Could not remove test fixture")
            precondition(store.delete(account: "unrelated-fixture") == nil, "Could not remove test fixture")
        }
        test("native keychain saves and reads a new key") {
            precondition(store.set("quarry-regression-fixture-original", account: fixtureAccount) == nil)
            precondition(store.lookup(account: fixtureAccount).value == "quarry-regression-fixture-original")
        }
        test("native replacement preserves a different account") {
            precondition(store.set("quarry-regression-fixture-other", account: "unrelated-fixture") == nil)
            precondition(store.set(replacement, account: fixtureAccount) == nil)
            precondition(store.lookup(account: fixtureAccount).value == replacement)
            precondition(store.lookup(account: "unrelated-fixture").value == "quarry-regression-fixture-other")
        }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: Swift.CommandLine.arguments[0])
        child.arguments = ["--verify-native", service]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0, "Persisted key was not readable in a new process")
        passed += 1
        test("native delete removes only the disposable target") {
            precondition(store.delete(account: fixtureAccount) == nil)
            if case .missing = store.lookup(account: fixtureAccount) {} else {
                preconditionFailure("Deleted test key is still present")
            }
            precondition(store.lookup(account: "unrelated-fixture").value != nil)
        }
    }

    private final class Fixture {
        var values: [String: Data]
        var calls: [String] = []
        var updateStatus: OSStatus?
        var addStatus: OSStatus?
        var copyStatus: OSStatus?
        var deleteStatus: OSStatus?
        var codeStatus: OSStatus = errSecSuccess
        var beforeAdd: (() -> Void)?
        private let service = "quarry-keychain-unit-fixture"

        init(values: [String: String] = [:]) { self.values = values.mapValues { Data($0.utf8) } }

        var store: Keychain.Store {
            Keychain.Store(service: service, backend: Keychain.Backend(
                update: { query, attributes in
                    let account = self.account(in: query, operation: "update")
                    precondition(attributes.count == 1)
                    if let status = self.updateStatus { return status }
                    guard self.values[account] != nil else { return errSecItemNotFound }
                    self.values[account] = attributes[kSecValueData as String] as? Data
                    return errSecSuccess
                },
                add: { query in
                    let account = self.account(in: query, operation: "add")
                    self.beforeAdd?()
                    if let status = self.addStatus { return status }
                    guard self.values[account] == nil else { return errSecDuplicateItem }
                    self.values[account] = query[kSecValueData as String] as? Data
                    return errSecSuccess
                },
                copy: { query in
                    let account = self.account(in: query, operation: "copy")
                    precondition(query[kSecReturnData as String] as? Bool == true)
                    precondition(query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
                    if let status = self.copyStatus { return (status, nil) }
                    guard let value = self.values[account] else { return (errSecItemNotFound, nil) }
                    return (errSecSuccess, value)
                },
                delete: { query in
                    let account = self.account(in: query, operation: "delete")
                    if let status = self.deleteStatus { return status }
                    return self.values.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
                },
                codeStatus: { self.codeStatus }))
        }

        private func account(in query: [String: Any], operation: String) -> String {
            precondition(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
            precondition(query[kSecAttrService as String] as? String == service)
            guard let account = query[kSecAttrAccount as String] as? String, !account.isEmpty else {
                preconditionFailure("Every keychain operation must target exactly one account")
            }
            if operation == "update" || operation == "delete" { precondition(query.count == 3) }
            calls.append("\(operation):\(account)")
            return account
        }
    }
}
