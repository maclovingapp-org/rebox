import Foundation
import Security

/// Where API keys are kept.
public protocol KeyStore: Sendable {
    func key(for account: UUID) -> String?
    func set(_ key: String, for account: UUID) throws
    func remove(_ account: UUID)
}

public struct KeychainStore: KeyStore {
    public struct Failure: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? {
            "The API key couldn’t be saved in your Keychain. \(SecCopyErrorMessageString(status, nil) as String? ?? "")"
        }
    }

    private let service: String

    public init(service: String = "com.macloving.rebox.resend") { self.service = service }

    private func query(_ account: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account.uuidString]
    }

    public func key(for account: UUID) -> String? {
        var query = query(account)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ key: String, for account: UUID) throws {
        let data = Data(key.utf8)
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(account)
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Rebox: Resend API key"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func remove(_ account: UUID) { SecItemDelete(query(account) as CFDictionary) }
}

/// For tests and sample data.
public final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: String] = [:]

    public init() {}
    public func key(for account: UUID) -> String? { lock.withLock { keys[account] } }
    public func set(_ key: String, for account: UUID) { lock.withLock { keys[account] = key } }
    public func remove(_ account: UUID) { lock.withLock { keys[account] = nil } }
}
