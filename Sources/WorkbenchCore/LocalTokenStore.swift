import Foundation

/// 同步令牌手动填写，保存在本机数据库的 settings 表里（键 sync_token，和旧 Tauri 版在非 macOS 平台上的键相同）。
/// 不使用钥匙串：未签名的版本每次更新签名都会变，钥匙串会一遍遍弹出授权框。
/// settings 表不参与同步，也不在“导出数据”里，令牌不会离开这台电脑。
public final class LocalTokenStore: SyncTokenStore {
    static let key = "sync_token"
    private let repository: WorkbenchRepository

    public init(repository: WorkbenchRepository) { self.repository = repository }

    public func hasToken() -> Bool { repository.getSetting(Self.key) != nil }
    public func readToken() -> String? { repository.getSetting(Self.key) }
    public func writeToken(_ token: String?) throws { repository.setSetting(Self.key, token) }
}
