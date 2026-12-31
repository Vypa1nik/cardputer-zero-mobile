import Foundation
import ZeroKit
import Security

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        String.localizedStringWithFormat(String(localized: "keychain.failure"), String(status))
    }
}

/// One non-syncing key per canonical host and port, scoped to this app.
enum KeychainStore {
    private static func query(_ address: ZeroAddress) throws -> [CFString: Any] {
        guard let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty else {
            throw KeychainError(status: errSecParam)
        }
        return [kSecClass: kSecClassGenericPassword,
                kSecAttrService: bundle + ".zerodesk",
                kSecAttrAccount: address.text,
                kSecAttrSynchronizable: false]
    }

    static func load(_ address: ZeroAddress) throws -> ZeroCredential? {
        var q = try query(address)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = out as? Data,
              let credential = try? JSONDecoder().decode(ZeroCredential.self, from: data),
              !credential.name.isEmpty, !credential.value.isEmpty else {
            throw KeychainError(status: errSecDecode)
        }
        return credential
    }

    static func save(_ credential: ZeroCredential, for address: ZeroAddress) throws {
        let q = try query(address)
        let attributes: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(credential),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        // Never delete a working key to make room for a replacement.
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = q.merging(attributes) { _, value in value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func delete(_ address: ZeroAddress) throws {
        let status = SecItemDelete(try query(address) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
