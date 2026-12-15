import Foundation

// 同步协议。权威定义在 server/src/protocol.ts（服务器和旧 macOS 客户端共用），Windows 版 Protocol.cs 是它的镜像；
// 这里必须和它们逐条保持一致（记录格式、校验规则、冲突规则、规范 JSON），否则遇到同一个冲突会选出不同的胜者。

public enum SyncKinds {
    public static let task = "task", timeEntry = "timeEntry", checkin = "checkin"
    public static func isKnown(_ kind: String) -> Bool { kind == task || kind == timeEntry || kind == checkin }
}

/// 一条参与同步的记录。data 是完整记录本身。
public struct SyncRecord: Equatable, Sendable {
    public var kind: String
    public var id: String
    public var updatedAt: String
    public var deletedAt: String?
    public var data: JSONObject

    public init(kind: String, id: String, updatedAt: String, deletedAt: String?, data: JSONObject) {
        self.kind = kind; self.id = id; self.updatedAt = updatedAt; self.deletedAt = deletedAt; self.data = data
    }
}

public struct SyncError: Error, Equatable, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum SyncProtocol {
    public static let version = 1
    public static let maxPushPerRequest = 500
    public static let maxIdLength = 128
    public static let maxRecordBytes = 64 * 1024

    /// 冲突规则：updatedAt 更晚的胜出（删除也是一次修改）。时间相同时按内容的规范 JSON 比较（UTF-16 码元序），
    /// 只为让每一端都选出同一个胜者。a 比 b 新返回正数。
    public static func compare(_ a: SyncRecord, _ b: SyncRecord) -> Int {
        let ta = Iso.ms(a.updatedAt), tb = Iso.ms(b.updatedAt)
        if ta != tb { return ta < tb ? -1 : 1 }
        let ca = JSON.canonical(.object(JSONObject([("deletedAt", .optionalString(a.deletedAt)), ("data", .object(a.data))])))
        let cb = JSON.canonical(.object(JSONObject([("deletedAt", .optionalString(b.deletedAt)), ("data", .object(b.data))])))
        if ca == cb { return 0 }
        return ca.lexicographicallyPrecedes(cb) ? -1 : 1
    }

    public static func isNewer(_ incoming: SyncRecord, than existing: SyncRecord) -> Bool { compare(incoming, existing) > 0 }

    /// 校验来自网络的记录，规则和 protocol.ts 的 parseSyncRecord 相同；不合法返回 nil。
    public static func parse(_ value: JSONValue) -> SyncRecord? {
        guard let o = value.objectValue,
              let kind = o["kind"]?.stringValue, SyncKinds.isKnown(kind),
              let id = o["id"]?.stringValue, !id.isEmpty, id.utf16.count <= maxIdLength,
              let updatedAt = o["updatedAt"]?.stringValue, Iso.isValid(updatedAt)
        else { return nil }
        var deletedAt: String?
        if let raw = o["deletedAt"], !raw.isNull {
            guard let deleted = raw.stringValue, Iso.isValid(deleted) else { return nil }
            deletedAt = deleted
        }
        guard let data = o["data"]?.objectValue, data["id"]?.stringValue == id,
              JSON.canonical(.object(data)).count <= maxRecordBytes
        else { return nil }
        return SyncRecord(kind: kind, id: id, updatedAt: updatedAt, deletedAt: deletedAt, data: data)
    }

    public static func toJSON(_ record: SyncRecord) -> JSONValue {
        .object(JSONObject([("kind", .str(record.kind)), ("id", .str(record.id)), ("updatedAt", .str(record.updatedAt)),
                            ("deletedAt", .optionalString(record.deletedAt)), ("data", .object(record.data))]))
    }
}

/// 同步配置的校验规则：地址必须是 https、只有协议 + 主机 + 端口；令牌至少 32 个字符；CA 证书要能找到 PEM 块。
/// 证书的真正解析（DER）和指纹在 App 里用 Security 框架做。
public enum SyncConfigRules {
    public static let minTokenLength = 32

    public static func normalizeServerUrl(_ input: String) throws -> String {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme,
              let host = components.host, !host.isEmpty
        else { throw SyncError("服务器地址格式不正确，例如 https://1.2.3.4:8443") }
        guard scheme.lowercased() == "https" else { throw SyncError("服务器地址必须以 https:// 开头：令牌和数据不能明文传输") }
        guard components.path.isEmpty, components.query == nil, components.fragment == nil, components.user == nil
        else { throw SyncError("服务器地址只需要协议、IP 和端口，例如 https://1.2.3.4:8443") }
        return trimmed
    }

    /// 取出 PEM 里所有 CERTIFICATE 块的 DER 数据。找不到或 base64 不合法时抛出中文错误。
    public static func parseCertificates(_ pem: String) throws -> [Data] {
        var result: [Data] = []
        var rest = Substring(pem)
        let begin = "-----BEGIN CERTIFICATE-----", end = "-----END CERTIFICATE-----"
        while let start = rest.range(of: begin) {
            guard let stop = rest.range(of: end, range: start.upperBound..<rest.endIndex) else {
                throw SyncError("CA 证书格式不正确，请完整复制 ca.crt 的内容")
            }
            let body = rest[start.upperBound..<stop.lowerBound].filter { !$0.isWhitespace }
            guard let der = Data(base64Encoded: String(body)), !der.isEmpty else {
                throw SyncError("CA 证书格式不正确，请完整复制 ca.crt 的内容")
            }
            result.append(der)
            rest = rest[stop.upperBound...]
        }
        if result.isEmpty { throw SyncError("没有找到 CA 证书，请粘贴以 -----BEGIN CERTIFICATE----- 开头的内容") }
        return result
    }
}
