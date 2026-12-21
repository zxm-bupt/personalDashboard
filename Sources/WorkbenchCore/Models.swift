import Foundation

// 数据模型和旧 macOS 版 src/types.ts、Windows 版 Models/Records.cs 一一对应：JSON 字段名、取值、
// 时间格式都必须一致，因为三端通过同一台同步服务器交换这些记录。
// 时间一律是 ISO 8601 UTC 字符串（Iso.format / Iso.now 生成），不要自己拼。

public enum Priorities {
    public static let low = "low", medium = "medium", high = "high", urgent = "urgent"
    public static let all = [urgent, high, medium, low]
}

public enum TaskStatuses {
    public static let todo = "todo", doing = "doing", done = "done"
}

public enum ResourceKinds {
    public static let url = "url", file = "file", app = "app"
}

public enum TimeEntryTypes {
    public static let focus = "focus", checkin = "checkin"
}

public struct TaskResource: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var title: String
    public var target: String
    /// 添加这个文件/应用资源的设备。路径只在那台电脑上有效，别的设备不能打开，也不能“取消关联”。网页链接为 nil。
    public var deviceId: String?

    public init(id: String, kind: String, title: String, target: String, deviceId: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.target = target; self.deviceId = deviceId
    }
}

/// 参与同步的记录：updatedAt 判断谁更新，deletedAt 不为空表示已删除（墓碑）。
public protocol SyncedRecord: Equatable, Sendable, Identifiable where ID == String {
    var id: String { get }
    var updatedAt: String { get set }
    var deletedAt: String? { get set }
}

extension SyncedRecord {
    public var isLive: Bool { deletedAt == nil }
    public func withUpdatedAt(_ at: String) -> Self { var copy = self; copy.updatedAt = at; return copy }
    public func asDeleted(_ at: String) -> Self { var copy = self; copy.deletedAt = at; copy.updatedAt = at; return copy }
}

public struct WorkTask: SyncedRecord, Hashable {
    public var id: String
    public var title: String
    public var description: String = ""
    public var dueAt: String?
    public var priority: String = Priorities.medium
    public var status: String = TaskStatuses.todo
    public var resources: [TaskResource] = []
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var completedAt: String?

    public init(id: String, title: String, description: String = "", dueAt: String? = nil, priority: String = Priorities.medium,
                status: String = TaskStatuses.todo, resources: [TaskResource] = [], createdAt: String, updatedAt: String,
                deletedAt: String? = nil, completedAt: String? = nil) {
        self.id = id; self.title = title; self.description = description; self.dueAt = dueAt; self.priority = priority
        self.status = status; self.resources = resources; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.deletedAt = deletedAt; self.completedAt = completedAt
    }
}

public struct TimeEntry: SyncedRecord, Hashable {
    public var id: String
    public var taskId: String?
    public var type: String = TimeEntryTypes.focus
    public var startedAt: String
    public var endedAt: String?
    public var note: String = ""
    public var updatedAt: String
    public var deletedAt: String?

    public init(id: String, taskId: String? = nil, type: String = TimeEntryTypes.focus, startedAt: String, endedAt: String? = nil,
                note: String = "", updatedAt: String, deletedAt: String? = nil) {
        self.id = id; self.taskId = taskId; self.type = type; self.startedAt = startedAt; self.endedAt = endedAt
        self.note = note; self.updatedAt = updatedAt; self.deletedAt = deletedAt
    }
}

public struct Checkin: SyncedRecord, Hashable {
    public var id: String
    /// 上班时间所在的本地日期 yyyy-MM-dd
    public var date: String
    public var clockInAt: String
    public var clockOutAt: String?
    public var note: String = ""
    public var updatedAt: String
    public var deletedAt: String?

    public init(id: String, date: String, clockInAt: String, clockOutAt: String? = nil, note: String = "",
                updatedAt: String, deletedAt: String? = nil) {
        self.id = id; self.date = date; self.clockInAt = clockInAt; self.clockOutAt = clockOutAt
        self.note = note; self.updatedAt = updatedAt; self.deletedAt = deletedAt
    }
}

/// 只属于本机的同步状态，本身不参与同步。
public struct SyncMeta: Equatable, Sendable {
    public var deviceId: String?
    /// 已经从服务器拿到的最大序号；nil 表示还没同步过。
    public var cursor: Int64?
    /// 推送水位线：上次成功同步开始的时刻。
    public var pushedUntil: String?
    public var lastSyncAt: String?
    /// 上次同步的服务器数据库 id，变了说明服务器被重建，要全量重新同步。
    public var serverId: String?

    public init(deviceId: String? = nil, cursor: Int64? = nil, pushedUntil: String? = nil, lastSyncAt: String? = nil, serverId: String? = nil) {
        self.deviceId = deviceId; self.cursor = cursor; self.pushedUntil = pushedUntil; self.lastSyncAt = lastSyncAt; self.serverId = serverId
    }
}

/// 完整数据（含墓碑）。界面用 RecordOps.liveView 去掉墓碑后的视图。
public struct WorkbenchState: Equatable, Sendable {
    public var tasks: [WorkTask] = []
    public var timeEntries: [TimeEntry] = []
    public var checkins: [Checkin] = []
    public var lastOpenedResourceId: String?
    public var sync = SyncMeta()

    public init(tasks: [WorkTask] = [], timeEntries: [TimeEntry] = [], checkins: [Checkin] = [],
                lastOpenedResourceId: String? = nil, sync: SyncMeta = SyncMeta()) {
        self.tasks = tasks; self.timeEntries = timeEntries; self.checkins = checkins
        self.lastOpenedResourceId = lastOpenedResourceId; self.sync = sync
    }
}

public struct ResourceInput: Equatable, Sendable {
    public var id: String?
    public var kind: String
    public var title: String
    public var target: String
    public init(id: String?, kind: String, title: String, target: String) {
        self.id = id; self.kind = kind; self.title = title; self.target = target
    }
}

public struct TaskInput: Equatable, Sendable {
    public var title: String
    public var description: String
    public var dueAt: String?
    public var priority: String
    public var resources: [ResourceInput]
    public init(title: String, description: String, dueAt: String?, priority: String, resources: [ResourceInput]) {
        self.title = title; self.description = description; self.dueAt = dueAt; self.priority = priority; self.resources = resources
    }
}

// MARK: - JSON（同步数据和 tasks.resources_json 列）
// 字段和 Rust serde(rename_all = "camelCase") / C# [JsonPropertyName] 相同，null 字段照常输出。

extension TaskResource {
    public var json: JSONValue {
        .object(JSONObject([("id", .str(id)), ("kind", .str(kind)), ("title", .str(title)), ("target", .str(target)),
                            ("deviceId", .optionalString(deviceId))]))
    }

    public init?(json: JSONValue) {
        guard let o = json.objectValue, let id = o["id"]?.stringValue, let kind = o["kind"]?.stringValue,
              let title = o["title"]?.stringValue,
              // 很早的版本把 target 叫 url（Rust 端有同样的 alias）
              let target = o["target"]?.stringValue ?? o["url"]?.stringValue
        else { return nil }
        self.init(id: id, kind: kind, title: title, target: target, deviceId: o["deviceId"]?.stringValue)
    }
}

extension WorkTask {
    public var json: JSONValue {
        .object(JSONObject([
            ("id", .str(id)), ("title", .str(title)), ("description", .str(description)), ("dueAt", .optionalString(dueAt)),
            ("priority", .str(priority)), ("status", .str(status)), ("resources", .array(resources.map(\.json))),
            ("createdAt", .str(createdAt)), ("updatedAt", .str(updatedAt)), ("deletedAt", .optionalString(deletedAt)),
            ("completedAt", .optionalString(completedAt)),
        ]))
    }

    public init?(json: JSONValue) {
        guard let o = json.objectValue, let id = o["id"]?.stringValue, let title = o["title"]?.stringValue,
              let createdAt = o["createdAt"]?.stringValue, let updatedAt = o["updatedAt"]?.stringValue
        else { return nil }
        let resources = (o["resources"]?.arrayValue ?? []).compactMap(TaskResource.init(json:))
        self.init(id: id, title: title, description: o["description"]?.stringValue ?? "", dueAt: o["dueAt"]?.stringValue,
                  priority: o["priority"]?.stringValue ?? Priorities.medium, status: o["status"]?.stringValue ?? TaskStatuses.todo,
                  resources: resources, createdAt: createdAt, updatedAt: updatedAt,
                  deletedAt: o["deletedAt"]?.stringValue, completedAt: o["completedAt"]?.stringValue)
    }
}

extension TimeEntry {
    public var json: JSONValue {
        .object(JSONObject([
            ("id", .str(id)), ("taskId", .optionalString(taskId)), ("type", .str(type)), ("startedAt", .str(startedAt)),
            ("endedAt", .optionalString(endedAt)), ("note", .str(note)), ("updatedAt", .str(updatedAt)),
            ("deletedAt", .optionalString(deletedAt)),
        ]))
    }

    public init?(json: JSONValue) {
        guard let o = json.objectValue, let id = o["id"]?.stringValue, let startedAt = o["startedAt"]?.stringValue,
              let updatedAt = o["updatedAt"]?.stringValue
        else { return nil }
        self.init(id: id, taskId: o["taskId"]?.stringValue, type: o["type"]?.stringValue ?? TimeEntryTypes.focus,
                  startedAt: startedAt, endedAt: o["endedAt"]?.stringValue, note: o["note"]?.stringValue ?? "",
                  updatedAt: updatedAt, deletedAt: o["deletedAt"]?.stringValue)
    }
}

extension Checkin {
    public var json: JSONValue {
        .object(JSONObject([
            ("id", .str(id)), ("date", .str(date)), ("clockInAt", .str(clockInAt)), ("clockOutAt", .optionalString(clockOutAt)),
            ("note", .str(note)), ("updatedAt", .str(updatedAt)), ("deletedAt", .optionalString(deletedAt)),
        ]))
    }

    public init?(json: JSONValue) {
        guard let o = json.objectValue, let id = o["id"]?.stringValue, let date = o["date"]?.stringValue,
              let clockInAt = o["clockInAt"]?.stringValue, let updatedAt = o["updatedAt"]?.stringValue
        else { return nil }
        self.init(id: id, date: date, clockInAt: clockInAt, clockOutAt: o["clockOutAt"]?.stringValue,
                  note: o["note"]?.stringValue ?? "", updatedAt: updatedAt, deletedAt: o["deletedAt"]?.stringValue)
    }
}
