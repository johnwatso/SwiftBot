import Foundation
import LocalAuthentication
import Synchronization
import OSLog

/// The only place SwiftBot touches the Keychain (`SecItem*`). Keep it that way:
/// the XCTest gate below only protects calls that come through here.
enum KeychainHelper {
    private static let service = "com.swiftbot.app"
    static let account = "discord-token"

    /// Tests are hosted by SwiftBot.app and share the login Keychain. Under
    /// XCTest `AppModel` skips loading settings, so a settings save sees every
    /// secret as changed to empty and deletes it: on 2026-09-15 a test run wiped
    /// the bot's real Discord, Cloudflare and WebUI secrets that way. Tests get
    /// an in-memory store instead and never reach `SecItem*`.
    nonisolated static let isRunningUnderXCTest: Bool =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil

    /// Screenshot demo mode uses the in-memory store too.
    nonisolated private static let usesInMemoryStore = isRunningUnderXCTest || ScreenshotDemo.isEnabled

    private static let testStore = Mutex<[String: Data]>([:])

    #if DEBUG
    /// Real `SecItem*` calls made by this process; `KeychainIsolationTests`
    /// asserts it stays 0 under XCTest.
    static let realKeychainAccessCount = Atomic<Int>(0)
    private static func noteRealAccess() { realKeychainAccessCount.add(1, ordering: .relaxed) }
    #else
    private static func noteRealAccess() {}
    #endif

    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
            return "Keychain error \(status) (\(reason))"
        }
    }

    enum Operation: Sendable { case read, write, delete }
    #if DEBUG
    @TaskLocal static var simulatedFailure: (@Sendable (Operation, String) -> OSStatus?)?
    #endif

    private static func check(_ operation: Operation, _ name: String) throws {
        #if DEBUG
        if usesInMemoryStore, let status = simulatedFailure?(operation, name) {
            throw Failure(status: status)
        }
        #endif
    }

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: name]
    }

    static func read(account name: String) throws -> String? {
        try check(.read, name)
        let bytes: Data
        if usesInMemoryStore {
            guard let data = testStore.withLock({ $0[name] }) else { return nil }
            bytes = data
        } else {
            noteRealAccess()
            var match = query(name)
            match[kSecReturnData as String] = true
            match[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(match as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw Failure(status: status) }
            guard let data = result as? Data else { throw Failure(status: errSecDecode) }
            bytes = data
        }
        guard let value = String(data: bytes, encoding: .utf8) else { throw Failure(status: errSecDecode) }
        return value
    }

    // In-place update keeps the old value if the item is locked. Add only on
    // an explicit not-found response. Never sync this device's credentials.
    static func write(_ data: Data, account name: String) throws {
        try check(.write, name)
        if usesInMemoryStore {
            testStore.withLock { $0[name] = data }
            return
        }
        noteRealAccess()
        let match = query(name)
        let fields: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(match as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(match.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func storeVerified(_ value: String, account name: String) throws {
        try write(Data(value.utf8), account: name)
        guard try read(account: name) == value else { throw Failure(status: errSecDecode) }
    }

    static func remove(account name: String) throws {
        try check(.delete, name)
        if usesInMemoryStore {
            testStore.withLock { $0[name] = nil }
            return
        }
        noteRealAccess()
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    // Compatibility for consumers with their own unavailable-credential UI.
    // Never log account identifiers, secret contents or request bodies.
    private static func attempt<T>(_ operation: () throws -> T) -> T? {
        do { return try operation() } catch {
            Logger().error("Keychain operation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func loadToken() -> String? { load(account: account) }
    static func load(account: String) -> String? { attempt { try read(account: account) }.flatMap { $0 } }
    @discardableResult static func saveToken(_ token: String) -> Bool { save(token, account: account) }
    @discardableResult static func save(_ value: String, account: String) -> Bool {
        attempt { try storeVerified(value, account: account) } != nil
    }
    @discardableResult static func update(_ data: Data, account: String) -> Bool {
        attempt { try write(data, account: account) } != nil
    }
    @discardableResult static func deleteToken() -> Bool { delete(account: account) }
    @discardableResult static func delete(account: String) -> Bool {
        attempt { try remove(account: account) } != nil
    }

    /// A setup indicator only. Do not request the secret or trigger an unlock prompt.
    static func contains(account: String) -> Bool {
        if usesInMemoryStore { return testStore.withLock { $0[account] != nil } }
        noteRealAccess()
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}
