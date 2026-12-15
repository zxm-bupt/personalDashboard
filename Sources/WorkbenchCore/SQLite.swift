import CSQLite
import Foundation

/// 最小的 SQLite 封装（不引入第三方库）。只在主线程使用。
public struct SQLiteError: Error, CustomStringConvertible {
    public let description: String
}

final class SQLiteDatabase {
    private var handle: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(handle)
            throw SQLiteError(description: "打开数据库失败：\(message)")
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw SQLiteError(description: message)
        }
    }

    /// 执行一条带参数的语句；参数 nil 绑定为 NULL。
    func run(_ sql: String, _ params: [String?] = []) throws {
        try prepare(sql, params) { statement in
            let code = sqlite3_step(statement)
            guard code == SQLITE_DONE || code == SQLITE_ROW else { throw lastError() }
        }
    }

    /// 查询，每行交给 row（列按下标取字符串，NULL 为 nil）。
    func query(_ sql: String, _ params: [String?] = [], row: ([String?]) throws -> Void) throws {
        try prepare(sql, params) { statement in
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { return }
                guard code == SQLITE_ROW else { throw lastError() }
                let count = sqlite3_column_count(statement)
                var values: [String?] = []
                for i in 0..<count {
                    if sqlite3_column_type(statement, i) == SQLITE_NULL {
                        values.append(nil)
                    } else {
                        values.append(String(cString: sqlite3_column_text(statement, i)))
                    }
                }
                try row(values)
            }
        }
    }

    func scalar(_ sql: String, _ params: [String?] = []) throws -> String? {
        var result: String?
        try query(sql, params) { if result == nil { result = $0.first ?? nil } }
        return result
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ params: [String?], _ body: (OpaquePointer?) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        // SQLITE_TRANSIENT：让 SQLite 自己复制字符串
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, param) in params.enumerated() {
            if let param {
                sqlite3_bind_text(statement, Int32(i + 1), param, -1, transient)
            } else {
                sqlite3_bind_null(statement, Int32(i + 1))
            }
        }
        try body(statement)
    }

    private func lastError() -> SQLiteError { SQLiteError(description: String(cString: sqlite3_errmsg(handle))) }
}
