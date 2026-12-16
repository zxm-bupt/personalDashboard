import Foundation
import Testing
@testable import WorkbenchCore

final class MemoryTokens: SyncTokenStore {
    var token: String?
    var reads = 0
    func hasToken() -> Bool { token != nil }
    func readToken() -> String? { reads += 1; return token }
    func writeToken(_ token: String?) throws { self.token = token }
}

@MainActor @Suite struct SyncSettingsTests {
    let dir = TempDirectory()
    static let pem = "-----BEGIN CERTIFICATE-----\nAQID\n-----END CERTIFICATE-----"

    @Test func saveValidatesKeepsBlankFieldsAndNeverReadsTheTokenForStatus() throws {
        let repository = try SQLiteRepository(path: dir.path())
        let tokens = MemoryTokens()
        let settings = SyncSettings(repository: repository, tokens: tokens)
        #expect(!settings.view().configured)
        #expect(throws: SyncError.self) { try settings.save(serverUrl: "https://1.2.3.4:8443", token: "short", caPem: Self.pem) }
        #expect(throws: SyncError.self) { try settings.save(serverUrl: "https://1.2.3.4:8443", token: nil, caPem: Self.pem) }

        let token = String(repeating: "k", count: 32)
        let view = try settings.save(serverUrl: " https://1.2.3.4:8443/ ", token: token, caPem: Self.pem)
        #expect(view == SyncConfigView(configured: true, serverUrl: "https://1.2.3.4:8443", hasToken: true, hasCa: true))
        // 留空表示沿用已保存的令牌和证书
        try settings.save(serverUrl: "https://5.6.7.8:8443", token: "", caPem: nil)
        #expect(tokens.token == token)
        #expect(settings.caPem == Self.pem)
        #expect(tokens.reads == 0)
        // 键名和旧 Tauri 版相同
        #expect(repository.getSetting("sync_server_url") == "https://5.6.7.8:8443")

        try settings.clear()
        #expect(settings.view() == SyncConfigView(configured: false, serverUrl: nil, hasToken: false, hasCa: false))
    }
}

@MainActor @Suite struct LocalTokenStoreTests {
    let dir = TempDirectory()

    @Test func tokenIsStoredInTheSettingsTableAndSurvivesReopening() throws {
        let token = String(repeating: "t", count: 40)
        do {
            let repository = try SQLiteRepository(path: dir.path())
            let settings = SyncSettings(repository: repository, tokens: LocalTokenStore(repository: repository))
            try settings.save(serverUrl: "https://1.2.3.4:8443", token: token, caPem: SyncSettingsTests.pem)
        }
        let reopened = try SQLiteRepository(path: dir.path())
        #expect(reopened.getSetting("sync_token") == token)
        let settings = SyncSettings(repository: reopened, tokens: LocalTokenStore(repository: reopened))
        #expect(settings.view().configured)
        try settings.clear()
        #expect(reopened.getSetting("sync_token") == nil)
    }
}
