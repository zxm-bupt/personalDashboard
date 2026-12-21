import Foundation

public struct MergeResult: Equatable, Sendable {
    public var state: WorkbenchState
    public var applied: Int
    public var removesVisible: Int
}

/// 收集本机改动、合并远端记录，对应 Windows 版 Merge.cs / 旧 macOS 版 merge.ts。纯函数。
public enum Merge {
    /// 推送水位线往前多推一段，系统时间被往回调了一点也不会漏推；重复推送无害。
    public static let pushOverlapMs: Int64 = 60_000
    /// 一次同步要删除的本机可见记录超过这个数时，先让用户确认。
    public static let massDeleteThreshold = 20

    static func encode(kind: String, id: String, updatedAt: String, deletedAt: String?, json: JSONValue) -> SyncRecord {
        SyncRecord(kind: kind, id: id, updatedAt: updatedAt, deletedAt: deletedAt, data: json.objectValue!)
    }

    public static func toSync(_ task: WorkTask) -> SyncRecord {
        encode(kind: SyncKinds.task, id: task.id, updatedAt: task.updatedAt, deletedAt: task.deletedAt, json: task.json)
    }
    public static func toSync(_ entry: TimeEntry) -> SyncRecord {
        encode(kind: SyncKinds.timeEntry, id: entry.id, updatedAt: entry.updatedAt, deletedAt: entry.deletedAt, json: entry.json)
    }
    public static func toSync(_ checkin: Checkin) -> SyncRecord {
        encode(kind: SyncKinds.checkin, id: checkin.id, updatedAt: checkin.updatedAt, deletedAt: checkin.deletedAt, json: checkin.json)
    }

    /// 远端记录写回本地时，以外层的 updatedAt / deletedAt 为准。
    static func decodeData(_ remote: SyncRecord) -> JSONValue {
        var data = remote.data
        data["updatedAt"] = .str(remote.updatedAt)
        data["deletedAt"] = .optionalString(remote.deletedAt)
        return .object(data)
    }

    /// 需要推送的记录：修改时间不早于（水位线 − 重叠时间）的全部记录，包括墓碑。从没同步过时推送全部。
    public static func collectChanges(_ state: WorkbenchState, pushedUntil: String?) -> [SyncRecord] {
        let since = pushedUntil.map { Iso.ms($0) - pushOverlapMs } ?? Int64.min
        func due(_ updatedAt: String) -> Bool { Iso.ms(updatedAt) >= since }
        return state.tasks.filter { due($0.updatedAt) }.map(toSync)
            + state.timeEntries.filter { due($0.updatedAt) }.map(toSync)
            + state.checkins.filter { due($0.updatedAt) }.map(toSync)
    }

    /// 把服务器返回的记录合并进本地：按 id 对齐，远端更新才覆盖（和服务端同一条规则）。
    /// 解析失败时抛出（调用方整批拒绝，不写入半份数据）。
    public static func mergeRemote(_ state: WorkbenchState, _ remote: [SyncRecord]) throws -> MergeResult {
        var applied = 0, removesVisible = 0

        func mergeInto<T: SyncedRecord>(_ current: [T], kind: String, toSync: (T) -> SyncRecord,
                                        decode: (JSONValue) -> T?) throws -> [T] {
            let incoming = remote.filter { $0.kind == kind }
            guard !incoming.isEmpty else { return current }
            var list = current
            var index = [String: Int](minimumCapacity: list.count)
            for (i, record) in list.enumerated() { index[record.id] = i }
            for record in incoming {
                if let position = index[record.id] {
                    let local = toSync(list[position])
                    guard SyncProtocol.isNewer(record, than: local) else { continue }
                    if local.deletedAt == nil && record.deletedAt != nil { removesVisible += 1 }
                    guard let decoded = decode(decodeData(record)) else { throw SyncError("无法解析 \(record.kind) \(record.id)") }
                    list[position] = decoded
                } else {
                    guard let decoded = decode(decodeData(record)) else { throw SyncError("无法解析 \(record.kind) \(record.id)") }
                    index[record.id] = list.count
                    list.append(decoded)
                }
                applied += 1
            }
            return list
        }

        var next = state
        next.tasks = try mergeInto(state.tasks, kind: SyncKinds.task, toSync: toSync, decode: WorkTask.init(json:))
        next.timeEntries = try mergeInto(state.timeEntries, kind: SyncKinds.timeEntry, toSync: toSync, decode: TimeEntry.init(json:))
        next.checkins = try mergeInto(state.checkins, kind: SyncKinds.checkin, toSync: toSync, decode: Checkin.init(json:))
        return MergeResult(state: applied == 0 ? state : next, applied: applied, removesVisible: removesVisible)
    }

    /// 只统计、不合并：在真正删除之前先问用户。
    public static func countVisibleRemovals(_ state: WorkbenchState, _ remote: [SyncRecord]) throws -> Int {
        try mergeRemote(state, remote).removesVisible
    }
}
