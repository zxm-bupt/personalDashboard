import Foundation

/// 令牌的存取。App 里用钥匙串实现（service com.personal.workbench.sync / account token，和旧 Tauri 版相同），
/// 测试里用内存实现。
public protocol SyncTokenStore: AnyObject {
    /// 只判断有没有，不读取内容：钥匙串读取内容可能弹出授权框，界面显示状态时不该触发。
    func hasToken() -> Bool
    func readToken() -> String?
    func writeToken(_ token: String?) throws
}

/// 给界面看的配置。令牌保存后不再返回，只告诉界面“有没有”。
public struct SyncConfigView: Equatable, Sendable {
    public var configured: Bool
    public var serverUrl: String?
    public var hasToken: Bool
    public var hasCa: Bool
}

/// 同步服务器配置：地址和 CA 证书存在 settings 表（键和旧 Tauri 版相同），令牌在钥匙串。
@MainActor
public final class SyncSettings {
    static let keyServerUrl = "sync_server_url"
    static let keyCaPem = "sync_ca_pem"

    private let repository: WorkbenchRepository
    private let tokens: SyncTokenStore

    public init(repository: WorkbenchRepository, tokens: SyncTokenStore) {
        self.repository = repository
        self.tokens = tokens
    }

    public var serverUrl: String? { repository.getSetting(Self.keyServerUrl) }
    public var caPem: String? { repository.getSetting(Self.keyCaPem) }
    public var token: String? { tokens.readToken() }

    public func view() -> SyncConfigView {
        let url = serverUrl, ca = caPem, hasToken = tokens.hasToken()
        return SyncConfigView(configured: url != nil && ca != nil && hasToken, serverUrl: url, hasToken: hasToken, hasCa: ca != nil)
    }

    /// 保存配置。token / caPem 为空表示沿用已保存的值（界面上留空即不修改）。
    @discardableResult
    public func save(serverUrl: String, token: String?, caPem: String?) throws -> SyncConfigView {
        let url = try SyncConfigRules.normalizeServerUrl(serverUrl)
        let newToken = token?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let newCa = caPem?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        if let newToken, newToken.count < SyncConfigRules.minTokenLength {
            throw SyncError("令牌太短（至少 \(SyncConfigRules.minTokenLength) 个字符），请确认完整复制了")
        }
        guard let ca = newCa ?? self.caPem else { throw SyncError("请粘贴 CA 证书") }
        if newToken == nil && !tokens.hasToken() { throw SyncError("请填写令牌") }
        _ = try SyncConfigRules.parseCertificates(ca)

        if let newToken { try tokens.writeToken(newToken) }
        repository.setSetting(Self.keyServerUrl, url)
        repository.setSetting(Self.keyCaPem, ca)
        return view()
    }

    public func clear() throws {
        repository.setSetting(Self.keyServerUrl, nil)
        repository.setSetting(Self.keyCaPem, nil)
        try tokens.writeToken(nil)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
