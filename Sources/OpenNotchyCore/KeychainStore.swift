import Foundation
import Security

public enum KeychainError: Error, LocalizedError, Equatable {
    case unhandledStatus(OSStatus)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unhandledStatus(let status):
            return "Keychain error with OSStatus \(status)"
        case .encodingFailed:
            return "Failed to encode value for Keychain storage"
        }
    }
}

/// Protocol for secure key-value storage so modules can be unit-tested without touching the system Keychain.
public protocol SecureStoreProtocol: Sendable {
    func saveData(_ data: Data, service: String, account: String) throws
    func loadData(service: String, account: String) throws -> Data?
    func delete(service: String, account: String) throws
}

public extension SecureStoreProtocol {
    func saveString(_ value: String, service: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try saveData(data, service: service, account: account)
    }

    func loadString(service: String, account: String) throws -> String? {
        guard let data = try loadData(service: service, account: account) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

/// macOS Keychain-backed secure store for API keys and on-device Face Unlock prints.
public final class KeychainStore: SecureStoreProtocol, @unchecked Sendable {
    public static let shared = KeychainStore()
    public static let defaultService = "dev.opennotchy.app"

    public init() {}

    public func saveData(_ data: Data, service: String = KeychainStore.defaultService, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandledStatus(status)
        }
    }

    public func loadData(service: String = KeychainStore.defaultService, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledStatus(status)
        }
        return result as? Data
    }

    public func delete(service: String = KeychainStore.defaultService, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandledStatus(status)
        }
    }
}

/// Thread-safe in-memory secure store for unit testing.
public final class InMemorySecureStore: SecureStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    public init() {}

    private func key(service: String, account: String) -> String {
        "\(service)::\(account)"
    }

    public func saveData(_ data: Data, service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key(service: service, account: account)] = data
    }

    public func loadData(service: String, account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key(service: service, account: account)]
    }

    public func delete(service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: key(service: service, account: account))
    }
}
