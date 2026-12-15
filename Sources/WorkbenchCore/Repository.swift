import Foundation

/// 一次落盘的改动：变化了的记录 + 要写入的设置（值为 nil 表示删除该键）。
public struct StoreChanges: Sendable {
    public var tasks: [WorkTask] = []
    public var timeEntries: [TimeEntry] = []
    public var checkins: [Checkin] = []
    public var settings: [(String, String?)] = []
    public var isEmpty: Bool { tasks.isEmpty && timeEntries.isEmpty && checkins.isEmpty && settings.isEmpty }
}

public protocol WorkbenchRepository: AnyObject {
    func load() throws -> WorkbenchState
    func save(_ changes: StoreChanges) throws
    func getSetting(_ key: String) -> String?
    func setSetting(_ key: String, _ value: String?)
}

/// SQLite 存储，**沿用旧 Tauri 版的表结构**（tasks / time_entries / checkins / settings，user_version = 1），
/// 所以新版直接打开原来的 workbench.sqlite3，退回旧版也能打开。规则和旧版 lib.rs 相同：
/// - 新库：建表 + MIGRATION_V1；旧库 user_version < 1：先 VACUUM INTO 备份再迁移，在一个事务里。
/// - settings.value 是 NOT NULL：写 nil 一律删除这个键（写 NULL 会让整个事务回滚——旧版丢数据的 bug）。
/// - 记录和设置（包括同步游标）在同一个事务里写入。
/// 和旧版的区别：保存从“整表删光再插入”改为只 upsert 变化的记录。
public final class SQLiteRepository: WorkbenchRepository {
    public static let keyLastOpenedResource = "last_opened_resource_id"
    public static let keyDeviceId = "device_id"
    public static let keyCursor = "sync_cursor"
    public static let keyPushedUntil = "sync_pushed_until"
    public static let keyLastSyncAt = "sync_last_at"
    public static let keyServerId = "sync_server_id"

    static let schemaVersion = 1

    /// 和 lib.rs 的 init_db 完全相同。新列不要加在这里，要加到新的迁移里。
    static let initSQL = """
        CREATE TABLE IF NOT EXISTS tasks (
            id TEXT PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL, due_at TEXT,
            priority TEXT NOT NULL, status TEXT NOT NULL, resources_json TEXT NOT NULL,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, completed_at TEXT
        );
        CREATE TABLE IF NOT EXISTS time_entries (
            id TEXT PRIMARY KEY, task_id TEXT, entry_type TEXT NOT NULL, started_at TEXT NOT NULL,
            ended_at TEXT, note TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS checkins (
            id TEXT PRIMARY KEY, date TEXT NOT NULL, clock_in_at TEXT NOT NULL, clock_out_at TEXT, note TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """

    /// 和 lib.rs 的 MIGRATION_V1 完全相同。
    static let migrationV1 = """
        ALTER TABLE tasks ADD COLUMN deleted_at TEXT;
        ALTER TABLE time_entries ADD COLUMN updated_at TEXT;
        ALTER TABLE time_entries ADD COLUMN deleted_at TEXT;
        ALTER TABLE checkins ADD COLUMN updated_at TEXT;
        ALTER TABLE checkins ADD COLUMN deleted_at TEXT;
        UPDATE time_entries SET updated_at = COALESCE(ended_at, started_at) WHERE updated_at IS NULL;
        UPDATE checkins SET updated_at = COALESCE(clock_out_at, clock_in_at) WHERE updated_at IS NULL;
        """

    private let db: SQLiteDatabase
    private let directory: URL

    public init(path: String) throws {
        directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        db = try SQLiteDatabase(path: path)
        _ = try db.scalar("PRAGMA journal_mode = WAL")
        try db.execute(Self.initSQL)
        try migrate()
    }

    private func migrate() throws {
        let version = Int(try db.scalar("PRAGMA user_version") ?? "0") ?? 0
        guard version < Self.schemaVersion else { return }
        let hasData = try db.scalar("""
            SELECT EXISTS(SELECT 1 FROM tasks) OR EXISTS(SELECT 1 FROM time_entries) OR EXISTS(SELECT 1 FROM checkins)
            """) == "1"
        if hasData {
            // WAL 模式下直接复制文件可能漏掉未合并的数据，用 VACUUM INTO 生成一致的副本
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = directory.appendingPathComponent("workbench.backup-schema\(Self.schemaVersion)-\(stamp).sqlite3").path
            try db.run("VACUUM INTO ?1", [backup])
        }
        try db.transaction {
            if version < 1 { try db.execute(Self.migrationV1) }
            try db.execute("PRAGMA user_version = \(Self.schemaVersion)")
        }
    }

    public func load() throws -> WorkbenchState {
        var state = WorkbenchState()
        try db.query("""
            SELECT id, title, description, due_at, priority, status, resources_json, created_at, updated_at, completed_at, deleted_at
            FROM tasks ORDER BY created_at DESC
            """) { r in
            let resources = ((try? JSON.parse(r[6] ?? "[]"))?.arrayValue ?? []).compactMap(TaskResource.init(json:))
            state.tasks.append(WorkTask(id: r[0]!, title: r[1]!, description: r[2] ?? "", dueAt: r[3], priority: r[4]!, status: r[5]!,
                                        resources: resources, createdAt: r[7]!, updatedAt: r[8]!, deletedAt: r[10], completedAt: r[9]))
        }
        try db.query("""
            SELECT id, task_id, entry_type, started_at, ended_at, note, COALESCE(updated_at, ended_at, started_at), deleted_at
            FROM time_entries ORDER BY started_at DESC
            """) { r in
            state.timeEntries.append(TimeEntry(id: r[0]!, taskId: r[1], type: r[2]!, startedAt: r[3]!, endedAt: r[4], note: r[5] ?? "",
                                               updatedAt: r[6]!, deletedAt: r[7]))
        }
        try db.query("""
            SELECT id, date, clock_in_at, clock_out_at, note, COALESCE(updated_at, clock_out_at, clock_in_at), deleted_at
            FROM checkins ORDER BY clock_in_at DESC
            """) { r in
            state.checkins.append(Checkin(id: r[0]!, date: r[1]!, clockInAt: r[2]!, clockOutAt: r[3], note: r[4] ?? "",
                                          updatedAt: r[5]!, deletedAt: r[6]))
        }
        state.lastOpenedResourceId = getSetting(Self.keyLastOpenedResource)
        state.sync = SyncMeta(deviceId: getSetting(Self.keyDeviceId), cursor: getSetting(Self.keyCursor).flatMap { Int64($0) },
                              pushedUntil: getSetting(Self.keyPushedUntil), lastSyncAt: getSetting(Self.keyLastSyncAt),
                              serverId: getSetting(Self.keyServerId))
        return state
    }

    public func save(_ changes: StoreChanges) throws {
        guard !changes.isEmpty else { return }
        try db.transaction {
            for task in changes.tasks {
                try db.run("""
                    INSERT INTO tasks (id, title, description, due_at, priority, status, resources_json, created_at, updated_at,
                                       completed_at, deleted_at)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                    ON CONFLICT (id) DO UPDATE SET title = excluded.title, description = excluded.description,
                        due_at = excluded.due_at, priority = excluded.priority, status = excluded.status,
                        resources_json = excluded.resources_json, created_at = excluded.created_at,
                        updated_at = excluded.updated_at, completed_at = excluded.completed_at, deleted_at = excluded.deleted_at
                    """, [task.id, task.title, task.description, task.dueAt, task.priority, task.status,
                          JSON.serialize(.array(task.resources.map(\.json))), task.createdAt, task.updatedAt,
                          task.completedAt, task.deletedAt])
            }
            for entry in changes.timeEntries {
                try db.run("""
                    INSERT INTO time_entries (id, task_id, entry_type, started_at, ended_at, note, updated_at, deleted_at)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                    ON CONFLICT (id) DO UPDATE SET task_id = excluded.task_id, entry_type = excluded.entry_type,
                        started_at = excluded.started_at, ended_at = excluded.ended_at, note = excluded.note,
                        updated_at = excluded.updated_at, deleted_at = excluded.deleted_at
                    """, [entry.id, entry.taskId, entry.type, entry.startedAt, entry.endedAt, entry.note, entry.updatedAt, entry.deletedAt])
            }
            for checkin in changes.checkins {
                try db.run("""
                    INSERT INTO checkins (id, date, clock_in_at, clock_out_at, note, updated_at, deleted_at)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                    ON CONFLICT (id) DO UPDATE SET date = excluded.date, clock_in_at = excluded.clock_in_at,
                        clock_out_at = excluded.clock_out_at, note = excluded.note, updated_at = excluded.updated_at,
                        deleted_at = excluded.deleted_at
                    """, [checkin.id, checkin.date, checkin.clockInAt, checkin.clockOutAt, checkin.note, checkin.updatedAt, checkin.deletedAt])
            }
            for (key, value) in changes.settings { try writeSetting(key, value) }
        }
    }

    public func getSetting(_ key: String) -> String? {
        try? db.scalar("SELECT value FROM settings WHERE key = ?1", [key])
    }

    public func setSetting(_ key: String, _ value: String?) {
        try? writeSetting(key, value)
    }

    /// 值为 nil 时删除这个键。settings.value 是 NOT NULL，不能写 NULL。
    private func writeSetting(_ key: String, _ value: String?) throws {
        if let value {
            try db.run("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT (key) DO UPDATE SET value = excluded.value",
                       [key, value])
        } else {
            try db.run("DELETE FROM settings WHERE key = ?1", [key])
        }
    }
}
