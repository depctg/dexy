import DexyCore
import Foundation
import Security

struct TargetKeychain: Sendable {
    var service = "com.depctg.dexy.target-credentials"

    func read(for target: TargetServer) throws -> TargetCredentials {
        var query = attributes(for: target)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return TargetCredentials() }
        try check(status)
        guard let data = item as? Data,
              let credentials = try? JSONDecoder().decode(TargetCredentials.self, from: data) else {
            throw KeychainFailure()
        }
        return credentials
    }

    func save(_ credentials: TargetCredentials, for target: TargetServer) throws {
        if credentials.isEmpty {
            try remove(for: target)
            return
        }

        let data = try JSONEncoder().encode(credentials)
        var item = attributes(for: target)
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(item as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(SecItemAdd(item as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    func remove(for target: TargetServer) throws {
        try remove(matching: attributes(for: target))
    }

    func removeAll(for id: UUID) throws {
        try remove(matching: serviceAttributes(for: id))
    }

    private func remove(matching query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func attributes(for target: TargetServer) -> [String: Any] {
        var query = serviceAttributes(for: target.id)
        query[kSecAttrAccount as String] = target.endpoint.absoluteString
        return query
    }

    private func serviceAttributes(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(service).\(id.uuidString)"
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw KeychainFailure() }
    }
}

private struct KeychainFailure: LocalizedError {
    var errorDescription: String? { "Dexy couldn’t access this server’s Keychain credentials." }
}
