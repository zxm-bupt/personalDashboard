import Foundation
import Observation

/// 持有完整数据（含墓碑）并提供所有修改操作，对应 Windows 版 WorkbenchService.cs。
/// 每次修改都经过 apply：算出新状态，找出变了的记录，只把它们和变化的设置写进数据库（同一个事务），
/// 然后更新 state（SwiftUI 观察它）并调用 onChanged。只在主线程使用。
@MainActor @Observable
public final class WorkbenchService {
    @ObservationIgnored private let repository: WorkbenchRepository
    @ObservationIgnored public let clock: WorkbenchClock
    @ObservationIgnored private let newId: () -> String
    /// 落盘失败时调用（界面提示用）。
    @ObservationIgnored public var onSaveError: ((Error) -> Void)?
    /// 记录列表变化后调用（自动同步监听这个）。
    @ObservationIgnored public var onChanged: (() -> Void)?

    /// 完整数据，含墓碑。同步用它。
    public private(set) var state: WorkbenchState
    /// 去掉墓碑后的视图，界面用它。随 state 一起更新，避免每次读取都重新过滤。
    public private(set) var live: WorkbenchState

    public init(repository: WorkbenchRepository, clock: WorkbenchClock = SystemClock.shared,
                newId: @escaping () -> String = { UUID().uuidString.lowercased() }) throws {
        self.repository = repository
        self.clock = clock
        self.newId = newId
        let loaded = try repository.load()
        state = loaded
        live = RecordOps.liveView(loaded)
        // 首次启动生成本机 id；旧数据里没有设备归属的文件/应用资源认领为本机资源
        let deviceId = loaded.sync.deviceId ?? newId()
        apply { s in
            var next = s
            next.tasks = Self.claimLegacyResources(s.tasks, deviceId: deviceId)
            next.sync.deviceId = deviceId
            return next
        }
    }

    public var deviceId: String { state.sync.deviceId ?? "" }

    private func now() -> String { Iso.now(clock) }

    /// 在最新数据上应用一次更新并落盘。结果和原来相同时什么都不做。
    public func apply(_ updater: (WorkbenchState) -> WorkbenchState) {
        let previous = state
        let next = updater(previous)
        guard next != previous else { return }
        do {
            try repository.save(Self.diff(previous, next))
        } catch {
            onSaveError?(error)
            return
        }
        state = next
        live = RecordOps.liveView(next)
        if next.tasks != previous.tasks || next.timeEntries != previous.timeEntries || next.checkins != previous.checkins {
            onChanged?()
        }
    }

    static func diff(_ before: WorkbenchState, _ after: WorkbenchState) -> StoreChanges {
        var changes = StoreChanges()
        changes.tasks = changed(before.tasks, after.tasks)
        changes.timeEntries = changed(before.timeEntries, after.timeEntries)
        changes.checkins = changed(before.checkins, after.checkins)
        if before.lastOpenedResourceId != after.lastOpenedResourceId {
            changes.settings.append((SQLiteRepository.keyLastOpenedResource, after.lastOpenedResourceId))
        }
        if before.sync != after.sync {
            changes.settings += [
                (SQLiteRepository.keyDeviceId, after.sync.deviceId),
                (SQLiteRepository.keyCursor, after.sync.cursor.map(String.init)),
                (SQLiteRepository.keyPushedUntil, after.sync.pushedUntil),
                (SQLiteRepository.keyLastSyncAt, after.sync.lastSyncAt),
                (SQLiteRepository.keyServerId, after.sync.serverId),
            ]
        }
        return changes
    }

    private static func changed<T: SyncedRecord>(_ before: [T], _ after: [T]) -> [T] {
        guard before != after else { return [] }
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return after.filter { old[$0.id] != $0 }
    }

    private static func claimLegacyResources(_ tasks: [WorkTask], deviceId: String) -> [WorkTask] {
        func unclaimed(_ r: TaskResource) -> Bool { r.kind != ResourceKinds.url && r.deviceId == nil }
        guard tasks.contains(where: { $0.resources.contains(where: unclaimed) }) else { return tasks }
        return tasks.map { task in
            guard task.resources.contains(where: unclaimed) else { return task }
            var claimed = task
            claimed.resources = task.resources.map { r in
                var copy = r
                if unclaimed(r) { copy.deviceId = deviceId }
                return copy
            }
            return claimed
        }
    }

    /// 文件/应用资源记下所属设备。编辑任务时类型和路径都没变就沿用原来的设备；改了路径说明指向本机上的新文件。
    private func normalizeResources(_ inputs: [ResourceInput], previous: [TaskResource] = []) -> [TaskResource] {
        inputs.compactMap { input in
            let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = input.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !target.isEmpty else { return nil }
            let old = previous.first { $0.id == input.id }
            let unchanged = old != nil && old!.kind == input.kind && old!.target == target
            return TaskResource(id: input.id ?? newId(), kind: input.kind, title: title, target: target,
                                deviceId: input.kind == ResourceKinds.url ? nil : unchanged ? old!.deviceId : deviceId)
        }
    }

    // MARK: - 修改操作（删除只打墓碑；修改通过 RecordOps.updateLive 自动盖修改时间）

    @discardableResult
    public func createTask(_ input: TaskInput) -> WorkTask {
        let at = now()
        let task = WorkTask(id: newId(), title: input.title.trimmingCharacters(in: .whitespacesAndNewlines),
                            description: input.description.trimmingCharacters(in: .whitespacesAndNewlines), dueAt: input.dueAt,
                            priority: input.priority, status: TaskStatuses.todo, resources: normalizeResources(input.resources),
                            createdAt: at, updatedAt: at)
        apply { s in var n = s; n.tasks.insert(task, at: 0); return n }
        return task
    }

    public func updateTask(_ id: String, _ input: TaskInput) {
        let at = now()
        apply { s in
            var n = s
            n.tasks = RecordOps.updateLive(s.tasks, at: at) { task in
                guard task.id == id else { return task }
                var t = task
                t.title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
                t.description = input.description.trimmingCharacters(in: .whitespacesAndNewlines)
                t.dueAt = input.dueAt
                t.priority = input.priority
                t.resources = normalizeResources(input.resources, previous: task.resources)
                return t
            }
            return n
        }
    }

    public func deleteTask(_ id: String) {
        let at = now()
        apply { s in
            var n = s
            n.tasks = RecordOps.tombstone(s.tasks, at: at) { $0.id == id }
            n.timeEntries = RecordOps.detachTimeEntries(s.timeEntries, taskIds: [id], at: at)
            return n
        }
    }

    public func toggleTaskDone(_ id: String) {
        let at = now()
        apply { s in
            let isDone = s.tasks.first { $0.id == id }?.status == TaskStatuses.done
            var n = s
            n.tasks = RecordOps.updateLive(s.tasks, at: at) { task in
                guard task.id == id else { return task }
                var t = task
                t.status = isDone ? TaskStatuses.todo : TaskStatuses.done
                t.completedAt = isDone ? nil : at
                return t
            }
            // 完成任务时结束正在进行的专注计时
            if !isDone { n.timeEntries = RecordOps.endOpenFocus(s.timeEntries, at: at) }
            return n
        }
    }

    public func startTask(_ id: String) {
        let at = now()
        apply { s in
            var n = s
            n.tasks = RecordOps.updateLive(s.tasks, at: at) { task in
                guard task.id == id, task.status == TaskStatuses.todo else { return task }
                var t = task; t.status = TaskStatuses.doing; return t
            }
            return n
        }
    }

    public func stopTimer() {
        let at = now()
        apply { s in var n = s; n.timeEntries = RecordOps.endOpenFocus(s.timeEntries, at: at); return n }
    }

    public func clockIn() {
        let at = now()
        let checkin = Checkin(id: newId(), date: DateKeys.of(at), clockInAt: at, updatedAt: at)
        // 同时只允许一段进行中的打卡：先结束之前没下班的那段
        apply { s in
            var n = s
            n.checkins = RecordOps.closeOpenCheckins(s.checkins, at: at)
            n.checkins.insert(checkin, at: 0)
            return n
        }
    }

    public func clockOut() {
        let at = now()
        apply { s in var n = s; n.checkins = RecordOps.closeOpenCheckins(s.checkins, at: at); return n }
    }

    /// 补卡：插入一条历史打卡。和上班打卡不同，不会结束当前进行中的那段。
    public func addCheckin(clockInAt: String, clockOutAt: String?, note: String = "补卡") {
        let checkin = Checkin(id: newId(), date: DateKeys.of(clockInAt), clockInAt: clockInAt, clockOutAt: clockOutAt,
                              note: note, updatedAt: now())
        apply { s in var n = s; n.checkins.insert(checkin, at: 0); return n }
    }

    /// 订正打卡时间。日期跟着上班时间重新计算。
    public func updateCheckin(_ id: String, clockInAt: String, clockOutAt: String?) {
        let at = now()
        apply { s in
            var n = s
            n.checkins = RecordOps.updateLive(s.checkins, at: at) { c in
                guard c.id == id else { return c }
                var u = c
                u.date = DateKeys.of(clockInAt)
                u.clockInAt = clockInAt
                u.clockOutAt = clockOutAt
                return u
            }
            return n
        }
    }

    /// 番茄钟完成一个专注阶段：记一条专注记录，关联的待办任务变为进行中。
    public func addFocusSession(taskId: String?, startedAt: String, endedAt: String, note: String) {
        let at = now()
        let entry = TimeEntry(id: newId(), taskId: taskId, type: TimeEntryTypes.focus, startedAt: startedAt, endedAt: endedAt,
                              note: note, updatedAt: at)
        apply { s in
            var n = s
            n.timeEntries.insert(entry, at: 0)
            if let taskId {
                n.tasks = RecordOps.updateLive(s.tasks, at: at) { task in
                    guard task.id == taskId, task.status == TaskStatuses.todo else { return task }
                    var t = task; t.status = TaskStatuses.doing; return t
                }
            }
            return n
        }
    }

    public func removeResources(taskId: String, resourceIds: Set<String>) {
        let at = now()
        apply { s in
            var n = s
            n.tasks = RecordOps.updateLive(s.tasks, at: at) { task in
                guard task.id == taskId else { return task }
                var t = task; t.resources.removeAll { resourceIds.contains($0.id) }; return t
            }
            return n
        }
    }

    public func deleteTimeEntry(_ id: String) {
        let at = now()
        apply { s in var n = s; n.timeEntries = RecordOps.tombstone(s.timeEntries, at: at) { $0.id == id }; return n }
    }

    public func deleteCheckin(_ id: String) {
        let at = now()
        apply { s in var n = s; n.checkins = RecordOps.tombstone(s.checkins, at: at) { $0.id == id }; return n }
    }

    // 清空也是打墓碑：直接清掉的话，另一台设备同步回来时这些记录又会出现
    public func clearTasks() {
        let at = now()
        apply { s in
            let cleared = Set(s.tasks.filter(\.isLive).map(\.id))
            var n = s
            n.tasks = RecordOps.tombstone(s.tasks, at: at) { _ in true }
            n.timeEntries = RecordOps.detachTimeEntries(s.timeEntries, taskIds: cleared, at: at)
            return n
        }
    }

    public func clearTimeEntries() {
        let at = now()
        apply { s in var n = s; n.timeEntries = RecordOps.tombstone(s.timeEntries, at: at) { _ in true }; return n }
    }

    public func clearCheckins() {
        let at = now()
        apply { s in var n = s; n.checkins = RecordOps.tombstone(s.checkins, at: at) { _ in true }; return n }
    }

    public func clearAll() {
        let at = now()
        apply { s in
            var n = s
            n.tasks = RecordOps.tombstone(s.tasks, at: at) { _ in true }
            n.timeEntries = RecordOps.tombstone(s.timeEntries, at: at) { _ in true }
            n.checkins = RecordOps.tombstone(s.checkins, at: at) { _ in true }
            n.lastOpenedResourceId = nil
            return n
        }
    }

    /// 只属于本机，不改修改时间，也不参与同步。
    public func markResourceOpened(_ resourceId: String) {
        apply { s in var n = s; n.lastOpenedResourceId = resourceId; return n }
    }

    /// 当前进行中的专注计时（同时最多一段）。
    public var activeTimer: TimeEntry? {
        live.timeEntries.first { $0.type == TimeEntryTypes.focus && $0.endedAt == nil }
    }

    /// 本机设置（番茄钟时长、同步配置、界面偏好）。
    public func setting(_ key: String) -> String? { repository.getSetting(key) }
    public func setSetting(_ key: String, _ value: String?) { repository.setSetting(key, value) }
}
