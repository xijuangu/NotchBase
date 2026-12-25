import Foundation
import Security

protocol AIQuotaVault: Sendable {
    func get(_ id: UUID) async throws -> Data?
    func put(_ id: UUID, data: Data) async throws
    func remove(_ id: UUID) async throws
}

extension AIQuotaVault {
    func key(for account: AIQuotaAccount) async throws -> String {
        guard account.auth != .none else { return "" }
        guard let data = try await get(account.id),
              let secret = try? JSONDecoder().decode(AIQuotaCredential.self, from: data),
              secret.matches(account) else { throw AIQuotaIssue.invalidKey }
        return secret.key
    }
}

/// 凭据与原始服务绑定。即使用户的偏好文件被替换，凭据也只对保存时的目标有效。
struct AIQuotaCredential: Codable {
    let id: UUID
    let provider: AIQuotaProvider
    let endpoint: String
    let auth: AIQuotaAuth
    let key: String

    init(_ account: AIQuotaAccount, key: String) {
        id = account.id
        provider = account.provider
        endpoint = account.endpoint
        auth = account.auth
        self.key = key
    }

    func matches(_ account: AIQuotaAccount) -> Bool {
        id == account.id && provider == account.provider && auth == account.auth && endpoint == account.endpoint
    }
}

/// macOS 登录钥匙串。账户名称、查询结果和错误信息都留在条目之外。
actor AIQuotaKeychain: AIQuotaVault {
    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.notchbase.ai-quota",
         kSecAttrAccount as String: id.uuidString]
    }

    func put(_ id: UUID, data: Data) throws {
        let match = query(id)
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrLabel as String: "NotchBase · AI 额度"]
        let item = match.merging(fields) { _, new in new }
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { status = SecItemUpdate(match as CFDictionary, fields as CFDictionary) }
        guard status == errSecSuccess else { throw AIQuotaIssue.keychain }
    }

    func get(_ id: UUID) throws -> Data? {
        var match = query(id)
        match[kSecReturnData as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &data)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let value = data as? Data else { throw AIQuotaIssue.keychain }
        return value
    }

    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AIQuotaIssue.keychain }
    }
}
