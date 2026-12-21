#if os(macOS)
import Foundation
import Security
import WorkbenchCore

/// 服务器证书的校验。
///
/// 先用系统的 TLS 策略（只信任粘贴的 CA）。Apple 的 TLS 策略比 Windows / rustls 严格：自建 CA 签发、
/// 有效期很长之类“格式不完全规范”的证书会被它以“证书不符合规格”拒绝，而另外两端都接受。
/// 所以我们再按和 Windows 版、旧 Tauri 版**相同的规则**自己验证一遍：
///   - 从服务器证书开始，一级一级往上找签发者（用公钥验证签名），最终必须是你粘贴的那张 CA；
///   - 链上每张证书都在有效期内；
///   - 叶子证书里的地址（SAN 的 IP / 域名，没有 SAN 时看 CN）必须和服务器地址一致。
/// 任何一步不通过都拒绝连接，系统根证书始终不参与。
///
/// 自己验证通过后，要给这个 trust 对象登记“例外”（SecTrustCopyExceptions / SetExceptions）再交给 URLSession：
/// URLSession 会对返回的 trust 再评估一次，系统策略不通过就报 TLS 错误（-1200），即使代理已经接受了。
/// 常见原因是服务器证书有效期超过 825 天——gen-cert.sh 签的是 1825 天，Windows 和 rustls 不限制，Apple 限制。
enum CertificateVerification {
    /// 返回 nil 表示通过，否则是中文原因。
    static func check(trust: SecTrust, anchors: [SecCertificate], host: String) -> String? {
        // 1) 系统的 TLS 策略
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
        SecTrustSetAnchorCertificates(trust, anchors as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] {
            for (index, certificate) in chain.enumerated() { SyncLog.write("  证书[\(index)] \(summary(certificate))") }
        }
        var systemError: CFError?
        if SecTrustEvaluateWithError(trust, &systemError) {
            SyncLog.write("  系统校验通过")
            return nil
        }
        let systemReason = (systemError as Error?)?.localizedDescription ?? "未知原因"
        SyncLog.write("  系统校验不通过：\((systemError as Error?).map(SyncLog.describe) ?? "未知")")

        // 2) 自己验证（规则和另外两端相同）
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return "服务器没有提供证书"
        }
        if let failure = verifyChain(leaf: leaf, sent: Array(chain.dropFirst()), anchors: anchors) {
            SyncLog.write("  自己校验不通过：\(failure)")
            return failure
        }
        if let failure = checkHost(leaf: leaf, host: host) {
            SyncLog.write("  自己校验不通过：\(failure)")
            return failure
        }
        SyncLog.write("  自己校验通过（签名链连到粘贴的 CA、有效期内、地址一致），登记例外")

        // 3) 登记例外：只对这一份已经验证过的证书链生效（证书变了例外就失效），让系统评估也通过
        guard let exceptions = SecTrustCopyExceptions(trust), SecTrustSetExceptions(trust, exceptions) else {
            return "无法接受服务器证书（系统原因：\(systemReason)）"
        }
        var retryError: CFError?
        guard SecTrustEvaluateWithError(trust, &retryError) else {
            SyncLog.write("  登记例外后系统校验仍不通过：\((retryError as Error?).map(SyncLog.describe) ?? "未知")")
            return "无法接受服务器证书（系统原因：\(systemReason)）"
        }
        SyncLog.write("  登记例外后系统校验通过")
        return nil
    }

    /// 证书摘要：主题、签发者、有效期和有效天数（写日志用）。
    private static func summary(_ certificate: SecCertificate) -> String {
        let subject = SecCertificateCopySubjectSummary(certificate) as String? ?? "?"
        var error: Unmanaged<CFError>?
        let values = SecCertificateCopyValues(certificate, [kSecOIDX509V1ValidityNotBefore, kSecOIDX509V1ValidityNotAfter] as CFArray,
                                              &error) as? [String: Any]
        func date(_ key: CFString) -> Date? { (values?[key as String] as? [String: Any])?["value"] as? Date }
        guard let start = date(kSecOIDX509V1ValidityNotBefore), let end = date(kSecOIDX509V1ValidityNotAfter) else {
            return subject
        }
        let days = Int(end.timeIntervalSince(start) / 86_400)
        return "\(subject)，有效期 \(start.formatted(date: .numeric, time: .omitted)) – \(end.formatted(date: .numeric, time: .omitted))（\(days) 天）"
    }

    // MARK: - 证书链

    private static func verifyChain(leaf: SecCertificate, sent: [SecCertificate], anchors: [SecCertificate]) -> String? {
        let anchorData = Set(anchors.map { SecCertificateCopyData($0) as Data })
        var current = leaf
        var visited = Set<Data>()
        for depth in 0..<8 {
            let currentData = SecCertificateCopyData(current) as Data
            if anchorData.contains(currentData) {
                return depth == 0 ? nil : validity(current).map { "CA 证书\($0)" }
            }
            guard visited.insert(currentData).inserted else { return "证书链出现了循环" }
            if let problem = validity(current) { return "证书\(problem)" }

            let candidates = sent.filter { (SecCertificateCopyData($0) as Data) != currentData } + anchors
            guard let parsed = Certificate(currentData), let issuer = candidates.first(where: { parsed.verify(signatureFrom: $0) }) else {
                return "证书链没有连到粘贴的 CA（找不到签发者，或者签名对不上）"
            }
            current = issuer
        }
        return "证书链太长"
    }

    /// 有效期；在有效期内返回 nil。
    private static func validity(_ certificate: SecCertificate) -> String? {
        var error: Unmanaged<CFError>?
        guard let values = SecCertificateCopyValues(certificate,
                                                    [kSecOIDX509V1ValidityNotBefore, kSecOIDX509V1ValidityNotAfter] as CFArray,
                                                    &error) as? [String: Any] else { return nil }
        func date(_ key: CFString) -> Date? {
            (values[key as String] as? [String: Any])?["value"] as? Date
        }
        let now = Date()
        if let start = date(kSecOIDX509V1ValidityNotBefore), start > now {
            return "还没到生效时间（\(start.formatted(date: .abbreviated, time: .shortened))）"
        }
        if let end = date(kSecOIDX509V1ValidityNotAfter), end < now {
            return "已过期（\(end.formatted(date: .abbreviated, time: .shortened))）"
        }
        return nil
    }

    // MARK: - 地址

    private static func checkHost(leaf: SecCertificate, host: String) -> String? {
        var entries: [(label: String, value: String)] = []
        var error: Unmanaged<CFError>?
        if let values = SecCertificateCopyValues(leaf, [kSecOIDSubjectAltName] as CFArray, &error) as? [String: Any],
           let raw = (values[kSecOIDSubjectAltName as String] as? [String: Any])?["value"] as? [[String: Any]] {
            for entry in raw {
                if let label = entry["label"] as? String, let value = entry["value"] as? String {
                    entries.append((label, value))
                }
            }
        }
        if entries.isEmpty,  // 没有 SAN：退回看 CN（和 Windows 的行为一致）
           let values = SecCertificateCopyValues(leaf, [kSecOIDCommonName] as CFArray, &error) as? [String: Any],
           let raw = (values[kSecOIDCommonName as String] as? [String: Any])?["value"] as? [[String: Any]] {
            for entry in raw {
                if let value = entry["value"] as? String { entries.append(("Common Name", value)) }
            }
        }

        for entry in entries {
            if matches(entry, host: host) { return nil }
        }
        let shown = entries.map(\.value).joined(separator: "、")
        return shown.isEmpty ? "证书里没有地址" : "证书里的地址（\(shown)）和服务器地址 \(host) 不一致"
    }

    private static func matches(_ entry: (label: String, value: String), host: String) -> Bool {
        let value = entry.value.lowercased()
        let host = host.lowercased()
        if entry.label.localizedCaseInsensitiveContains("IP") { return value == host }
        // 和 RFC 6125 一样支持通配符：*.example.com 只匹配一级子域名
        if value.hasPrefix("*.") {
            guard let dot = host.firstIndex(of: ".") else { return false }
            return host[dot...] == value.dropFirst() && host.firstIndex(of: ".") != host.startIndex
        }
        return value == host
    }
}

/// 只解析证书里验证签名需要的部分：TBS 证书的原始字节、签名值、签名算法。
struct Certificate {
    let der: Data
    let tbs: Data
    let signature: Data
    let algorithm: SecKeyAlgorithm?

    init?(_ der: Data) {
        self.der = der
        let bytes = [UInt8](der)
        guard let outer = DER.child(bytes, at: 0), outer.tag == 0x30,
              let tbs = DER.child(bytes, at: outer.contentStart), tbs.tag == 0x30,
              let algorithmType = DER.child(bytes, at: tbs.end), algorithmType.tag == 0x30,
              let signature = DER.child(bytes, at: algorithmType.end), signature.tag == 0x03,
              signature.length > 1
        else { return nil }
        self.tbs = Data(bytes[tbs.start..<tbs.end])
        // BIT STRING 的第一个字节是未用位数，固定为 0
        self.signature = Data(bytes[(signature.contentStart + 1)..<signature.end])
        self.algorithm = DER.child(bytes, at: algorithmType.contentStart).flatMap { Self.signatureAlgorithm(oid: $0, bytes: bytes) }
    }

    /// 用签发者证书的公钥验证本证书的签名。
    func verify(signatureFrom issuer: SecCertificate) -> Bool {
        guard let algorithm, let key = SecCertificateCopyKey(issuer) else { return false }
        var error: Unmanaged<CFError>?
        return SecKeyVerifySignature(key, algorithm, tbs as CFData, signature as CFData, &error)
    }

    private static func signatureAlgorithm(oid: DER.Node, bytes: [UInt8]) -> SecKeyAlgorithm? {
        guard oid.tag == 0x06 else { return nil }
        // OID 的每个分段是 base-128 变长编码（840、113549、10045 都占多个字节），
        // 第一个字节同时表示前两段：40 * 第一段 + 第二段
        var parts: [String] = []
        var value = 0
        for byte in bytes[oid.contentStart..<oid.end] {
            value = (value << 7) | Int(byte & 0x7F)
            guard byte & 0x80 == 0 else { continue }
            if parts.isEmpty {
                parts.append(String(min(value / 40, 2)))
                parts.append(String(value - 40 * min(value / 40, 2)))
            } else {
                parts.append(String(value))
            }
            value = 0
        }
        let dotted = parts.joined(separator: ".")
        switch dotted {
        case "1.2.840.113549.1.1.5": return .rsaSignatureMessagePKCS1v15SHA1
        case "1.2.840.113549.1.1.11": return .rsaSignatureMessagePKCS1v15SHA256
        case "1.2.840.113549.1.1.12": return .rsaSignatureMessagePKCS1v15SHA384
        case "1.2.840.113549.1.1.13": return .rsaSignatureMessagePKCS1v15SHA512
        case "1.2.840.10045.4.1": return .ecdsaSignatureMessageX962SHA1
        case "1.2.840.10045.4.3.2": return .ecdsaSignatureMessageX962SHA256
        case "1.2.840.10045.4.3.3": return .ecdsaSignatureMessageX962SHA384
        case "1.2.840.10045.4.3.4": return .ecdsaSignatureMessageX962SHA512
        default: return nil
        }
    }

    /// 最小 DER 解析：给定偏移处一个 TLV 的标签、内容范围、整体结束位置。
    enum DER {
        struct Node {
            let tag: UInt8
            let contentStart: Int
            let end: Int
            var length: Int { end - contentStart }
            let start: Int
        }

        static func child(_ bytes: [UInt8], at offset: Int) -> Node? {
            guard offset >= 0, offset + 2 <= bytes.count else { return nil }
            let tag = bytes[offset]
            var index = offset + 1
            var length = Int(bytes[index])
            index += 1
            if length & 0x80 != 0 {
                let count = length & 0x7F
                guard count >= 1, count <= 4, index + count <= bytes.count else { return nil }
                length = 0
                for _ in 0..<count {
                    length = (length << 8) | Int(bytes[index])
                    index += 1
                }
            }
            guard index + length <= bytes.count else { return nil }
            return Node(tag: tag, contentStart: index, end: index + length, start: offset)
        }
    }
}
#endif
