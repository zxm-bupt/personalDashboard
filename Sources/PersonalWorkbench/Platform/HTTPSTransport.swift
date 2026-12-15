#if os(macOS)
import CryptoKit
import Foundation
import os
import Security
import WorkbenchCore

/// 同步请求的 HTTPS 传输。证书校验只信任用户粘贴的那张自建 CA，系统根证书一概不用：
/// 只有这张 CA 签发、并且证书里的 IP / 域名和服务器地址一致的证书才能通过。
/// 和旧 Tauri 版 sync_client.rs（reqwest tls_certs_only）、Windows 版 HttpSyncTransport 的规则相同。
final class PinnedHTTPSTransport: NSObject, SyncTransport, URLSessionDelegate, @unchecked Sendable {
    private let base: URL
    private let host: String
    private let token: String
    private let anchors: [SecCertificate]
    private let problem = OSAllocatedUnfairLock<String?>(initialState: nil)
    private var session: URLSession!

    init(serverUrl: String, caPem: String, token: String) throws {
        let normalized = try SyncConfigRules.normalizeServerUrl(serverUrl)
        guard let base = URL(string: normalized + "/"), let host = base.host() else {
            throw SyncError("服务器地址格式不正确，例如 https://1.2.3.4:8443")
        }
        let anchors = try SyncConfigRules.parseCertificates(caPem).map { der -> SecCertificate in
            guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
                throw SyncError("CA 证书格式不正确，请完整复制 ca.crt 的内容")
            }
            return certificate
        }
        self.base = base
        self.host = host
        self.token = token
        self.anchors = anchors
        super.init()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.connectionProxyDictionary = [:]  // 不走系统代理，和另外两端一样
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// 会话强引用着 delegate（self），用完必须关掉，否则对象不会释放。
    func close() { session.finishTasksAndInvalidate() }

    func ping() async throws -> JSONValue {
        try await send(URLRequest(url: base.appendingPathComponent("v1/ping")))
    }

    func exchange(_ request: JSONValue) async throws -> JSONValue {
        var message = URLRequest(url: base.appendingPathComponent("v1/sync"))
        message.httpMethod = "POST"
        message.setValue("application/json", forHTTPHeaderField: "Content-Type")
        message.httpBody = Data(JSON.serialize(request).utf8)
        return try await send(message)
    }

    private func send(_ request: URLRequest) async throws -> JSONValue {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("personal-workbench-macos/1", forHTTPHeaderField: "User-Agent")
        problem.withLock { $0 = nil }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if let detail = problem.withLock({ $0 }) { throw SyncError("服务器证书校验失败：\(detail)") }
            switch error.code {
            case .timedOut: throw SyncError("连接服务器超时")
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                throw SyncError("服务器证书校验失败：\(error.localizedDescription)")
            default: throw SyncError("连接不上服务器：\(error.localizedDescription)")
            }
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSON.parse(data)
        let serverMessage = json?.objectValue?["message"]?.stringValue ?? ""
        switch status {
        case 200:
            guard let json else { throw SyncError("服务器返回的内容不是 JSON") }
            return json
        case 401: throw SyncError("令牌不正确")
        case 429: throw SyncError("请求过于频繁或令牌错误次数过多，请稍后再试")
        case 409: throw SyncError(serverMessage)
        default: throw SyncError("服务器返回错误 \(status)：\(serverMessage)")
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else { return (.performDefaultHandling, nil) }

        // 只用粘贴的 CA 作为根，系统根证书不参与；主机名（IP）必须和证书一致
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
        SecTrustSetAnchorCertificates(trust, anchors as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) {
            return (.useCredential, URLCredential(trust: trust))
        }
        let reason = (error as Error?)?.localizedDescription ?? "未知原因"
        problem.withLock { $0 = "证书不是由你粘贴的 CA 签发，或者证书里的地址和服务器地址不一致（\(reason)）" }
        return (.cancelAuthenticationChallenge, nil)
    }

    /// SHA-256 指纹，大写冒号分隔，和 openssl x509 -fingerprint -sha256 的输出一致，给用户核对。
    static func fingerprint(_ pem: String) -> String? {
        guard let der = try? SyncConfigRules.parseCertificates(pem).first else { return nil }
        return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
#endif
