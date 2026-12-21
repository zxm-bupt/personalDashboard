import Foundation

/// 记录级操作，对应 Windows 版 RecordOps.cs / 旧 macOS 版 records.ts。两条规则缺一不可，否则同步会出错：
/// 1. 删除只打墓碑（deletedAt），不真正移除，否则另一台设备同步时会把它“复活”；
/// 2. 每次修改都要盖上新的 updatedAt（updateLive 会自动做），冲突时靠它判断谁更新。
public enum RecordOps {
    /// 只改动未删除的记录；fn 返回的记录和原来不同时自动盖上修改时间。
    public static func updateLive<T: SyncedRecord>(_ records: [T], at: String, _ fn: (T) -> T) -> [T] {
        records.map { record in
            guard record.isLive else { return record }
            let next = fn(record)
            return next == record ? record : next.withUpdatedAt(at)
        }
    }

    /// 给满足条件的未删除记录打墓碑。
    public static func tombstone<T: SyncedRecord>(_ records: [T], at: String, where predicate: (T) -> Bool) -> [T] {
        records.map { $0.isLive && predicate($0) ? $0.asDeleted(at) : $0 }
    }

    /// 界面用的视图：去掉墓碑。
    public static func liveView(_ state: WorkbenchState) -> WorkbenchState {
        var live = state
        live.tasks = state.tasks.filter(\.isLive)
        live.timeEntries = state.timeEntries.filter(\.isLive)
        live.checkins = state.checkins.filter(\.isLive)
        return live
    }

    /// 结束所有进行中的专注计时（同时只允许一段）。
    public static func endOpenFocus(_ entries: [TimeEntry], at: String) -> [TimeEntry] {
        updateLive(entries, at: at) { entry in
            guard entry.type == TimeEntryTypes.focus, entry.endedAt == nil else { return entry }
            var ended = entry; ended.endedAt = at; return ended
        }
    }

    /// 结束所有进行中的打卡（同时只允许一段）。
    public static func closeOpenCheckins(_ checkins: [Checkin], at: String) -> [Checkin] {
        updateLive(checkins, at: at) { checkin in
            guard checkin.clockOutAt == nil else { return checkin }
            var closed = checkin; closed.clockOutAt = at; return closed
        }
    }

    /// 删除任务时把引用它的计时记录解除关联，记录本身保留。
    public static func detachTimeEntries(_ entries: [TimeEntry], taskIds: Set<String>, at: String) -> [TimeEntry] {
        updateLive(entries, at: at) { entry in
            guard let taskId = entry.taskId, taskIds.contains(taskId) else { return entry }
            var detached = entry; detached.taskId = nil; return detached
        }
    }

    /// 文件/应用资源是否属于别的设备（本机打不开，也不该在本机取消关联）。
    public static func isRemoteResource(_ resource: TaskResource, localDeviceId: String?) -> Bool {
        resource.kind != ResourceKinds.url && resource.deviceId != nil && localDeviceId != nil && resource.deviceId != localDeviceId
    }
}
