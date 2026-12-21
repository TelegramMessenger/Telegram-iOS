import Foundation
import Security

public enum DatabaseKeychainAddResult: Equatable {
    case added
    case duplicate
    case failed(status: Int32)
}

/// The keychain item that holds the database key.
public protocol DatabaseKeychain: AnyObject {
    func read() -> DatabaseKeychainRead
    func add(_ bytes: Data) -> DatabaseKeychainAddResult
    /// Returns an OSStatus.
    func update(_ bytes: Data) -> Int32
}

/// The real item: a generic password in the app group's access group, available after the first unlock, never synchronized.
/// Needs the app's entitlements, so it is compiled but not unit-tested; every rule is tested through a fake.
public final class SystemDatabaseKeychain: DatabaseKeychain {
    private let accessGroup: String

    public init(baseAppBundleId: String) {
        self.accessGroup = "group.\(baseAppBundleId)"
    }

    private func query() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.telegram.database-key.v1",
            kSecAttrAccount as String: "database-key",
            kSecAttrAccessGroup as String: self.accessGroup,
            kSecAttrSynchronizable as String: false
        ]
    }

    public func read() -> DatabaseKeychainRead {
        var query = self.query()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            if let data = result as? Data {
                return .found(data)
            } else {
                return .failed(status: errSecInternalError)
            }
        } else if status == errSecItemNotFound {
            return .notFound
        } else {
            return .failed(status: status)
        }
    }

    public func add(_ bytes: Data) -> DatabaseKeychainAddResult {
        var query = self.query()
        query[kSecValueData as String] = bytes
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            return .added
        } else if status == errSecDuplicateItem {
            return .duplicate
        } else {
            return .failed(status: status)
        }
    }

    public func update(_ bytes: Data) -> Int32 {
        let attributes: [String: Any] = [
            kSecValueData as String: bytes
        ]
        return SecItemUpdate(self.query() as CFDictionary, attributes as CFDictionary)
    }
}
