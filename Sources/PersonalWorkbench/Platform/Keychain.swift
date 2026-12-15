#if os(macOS)
import Foundation
import Security
import WorkbenchCore

/// 同步令牌存在钥匙串，条目和旧 Tauri 版相同（service com.personal.workbench.sync / account token），
/// 升级后不用重新填。只要求“有没有”时只查属性、不读内容，避免弹出钥匙串授权框。
final class KeychainTokenStore: SyncTokenStore {
    private let service = "com.personal.workbench.sync"
    private let account = "token"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func hasToken() -> Bool {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func readToken() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func writeToken(_ token: String?) throws {
        let deleted = SecItemDelete(baseQuery as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw SyncError("无法更新钥匙串里的令牌（错误 \(deleted)）")
        }
        guard let token else { return }
        var item = baseQuery
        item[kSecValueData as String] = Data(token.utf8)
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw SyncError("无法把令牌保存到钥匙串（错误 \(added)）") }
    }
}
#endif
