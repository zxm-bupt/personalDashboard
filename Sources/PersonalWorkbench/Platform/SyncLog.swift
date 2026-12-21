#if os(macOS)
import Foundation
import os

/// 同步诊断日志：~/Library/Application Support/com.personal.workbench/logs/sync.log
/// 记录每次连接的地址、证书链（主题、签发者、有效期）、系统校验和自己校验的结果、网络错误的完整信息。
/// **从不记录令牌。** 超过 512 KB 时清空重写，只保留最近的记录。
enum SyncLog {
    private static let lock = OSAllocatedUnfairLock()

    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.personal.workbench/logs/sync.log")
    }

    static func write(_ message: String) {
        let line = "\(Date.now.formatted(.iso8601)) \(message)\n"
        lock.withLock {
            let file = url
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            if size > 512 * 1024 { try? FileManager.default.removeItem(at: file) }
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }

    /// NSError 的完整信息，包括底层错误链（TLS 失败时真正的原因在 NSUnderlyingError / _kCFStreamErrorCodeKey 里）。
    static func describe(_ error: Error) -> String {
        var parts: [String] = []
        var current: NSError? = error as NSError
        var depth = 0
        while let e = current, depth < 5 {
            let keys = e.userInfo
                .filter { $0.key != NSUnderlyingErrorKey && $0.key != "NSErrorPeerCertificateChainKey" && $0.key != NSURLErrorFailingURLPeerTrustErrorKey }
                .map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined(separator: "; ")
            parts.append("[\(e.domain) \(e.code)] \(e.localizedDescription) {\(keys)}")
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return parts.joined(separator: " <- ")
    }
}
#endif
