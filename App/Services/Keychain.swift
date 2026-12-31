import Foundation
import Security

/// Small, blocking Keychain calls. macOS may stop to ask the person, so never call these on the main actor.
nonisolated enum Keychain {
    struct Failure: Error { let status: OSStatus }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func read(_ query: [CFString: Any]) throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return result as? Data
    }

    static func list(_ query: [CFString: Any]) throws -> [[CFString: Any]] {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            query.merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        return result as? [[CFString: Any]] ?? []
    }

    static func write(_ data: Data, _ query: [CFString: Any], label: String) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging([kSecValueData: data, kSecAttrLabel: label]) { $1 } as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func delete(_ query: [CFString: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
