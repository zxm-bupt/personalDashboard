import Foundation
import Testing
@testable import WorkbenchCore

@MainActor @Suite struct WorkbenchServiceTests {
    let dir = TempDirectory()
    let clock = FakeClock()

    @Test func firstStartCreatesADeviceIdAndPersistsIt() throws {
        let id = try makeService(dir, clock).0.deviceId
        let reopened = try makeService(dir, clock, prefix: "other").0
        #expect(reopened.deviceId == id)
    }

    @Test func deleteWritesATombstoneAndHidesTheTaskFromTheLiveView() throws {
        let (service, _) = try makeService(dir, clock)
        let task = service.createTask(taskInput("写周报"))
        let deletedAt = clock.tick()
        service.deleteTask(task.id)
        #expect(service.state.tasks.count == 1)
        #expect(service.state.tasks[0].deletedAt == deletedAt)
        #expect(service.state.tasks[0].updatedAt == deletedAt)
        #expect(service.live.tasks.isEmpty)
    }

    @Test func everyEditStampsUpdatedAtAndTombstonesAreNotEditedAgain() throws {
        let (service, _) = try makeService(dir, clock)
        let task = service.createTask(taskInput("一"))
        let editedAt = clock.tick()
        service.toggleTaskDone(task.id)
        #expect(service.state.tasks[0].updatedAt == editedAt)
        #expect(service.state.tasks[0].status == TaskStatuses.done)
        service.deleteTask(task.id)
        let afterDelete = service.state.tasks[0]
        clock.tick()
        service.toggleTaskDone(task.id)
        #expect(service.state.tasks[0] == afterDelete)
    }

    @Test func clockInClosesAnyOpenShiftFirst() throws {
        let (service, _) = try makeService(dir, clock)
        service.clockIn()
        let second = clock.tick(minutes: 60)
        service.clockIn()
        #expect(service.live.checkins.filter { $0.clockOutAt == nil }.count == 1)
        #expect(service.live.checkins.first { $0.clockOutAt != nil }?.clockOutAt == second)
    }

    @Test func retroactiveCheckinDoesNotCloseTheCurrentShift() throws {
        let (service, _) = try makeService(dir, clock)
        service.clockIn()
        service.addCheckin(clockInAt: "2026-10-30T01:00:00.000Z", clockOutAt: "2026-10-30T09:00:00.000Z")
        #expect(service.live.checkins.count == 2)
        #expect(service.live.checkins.filter { $0.clockOutAt == nil }.count == 1)
        #expect(service.live.checkins.first { $0.clockOutAt != nil }?.note == "补卡")
    }

    @Test func deletingATaskDetachesItsTimeEntriesButKeepsThem() throws {
        let (service, _) = try makeService(dir, clock)
        let task = service.createTask(taskInput("一"))
        service.addFocusSession(taskId: task.id, startedAt: "2026-11-01T00:00:00.000Z", endedAt: "2026-11-01T00:25:00.000Z", note: "番茄钟")
        #expect(service.live.tasks[0].status == TaskStatuses.doing)
        service.deleteTask(task.id)
        #expect(service.live.timeEntries.count == 1)
        #expect(service.live.timeEntries[0].taskId == nil)
    }

    @Test func clearAllTombstonesEverythingInsteadOfRemovingIt() throws {
        let (service, _) = try makeService(dir, clock)
        service.createTask(taskInput("一"))
        service.clockIn()
        service.clearAll()
        #expect(service.live.tasks.isEmpty && service.live.checkins.isEmpty)
        #expect(service.state.tasks.allSatisfy { $0.deletedAt != nil })
        #expect(service.state.checkins.allSatisfy { $0.deletedAt != nil })
    }

    @Test func fileResourcesBelongToThisDeviceAndKeepTheirOwnerWhenUnchanged() throws {
        let (service, _) = try makeService(dir, clock)
        let task = service.createTask(taskInput("一", [
            ResourceInput(id: nil, kind: ResourceKinds.file, title: "文档", target: "/Users/me/a.pdf"),
            ResourceInput(id: nil, kind: ResourceKinds.url, title: "网页", target: "https://example.com/"),
        ]))
        #expect(task.resources[0].deviceId == service.deviceId)
        #expect(task.resources[1].deviceId == nil)

        // 模拟这个资源来自另一台设备
        service.apply { s in var n = s; n.tasks[0].resources = [s.tasks[0].resources[0]]; n.tasks[0].resources[0].deviceId = "mac-a"; return n }
        let resource = service.state.tasks[0].resources[0]
        service.updateTask(task.id, taskInput("一（改名）", [ResourceInput(id: resource.id, kind: resource.kind, title: "改个名字", target: resource.target)]))
        #expect(service.state.tasks[0].resources[0].deviceId == "mac-a")
        service.updateTask(task.id, taskInput("一", [ResourceInput(id: resource.id, kind: resource.kind, title: "文档", target: "/Users/me/b.pdf")]))
        #expect(service.state.tasks[0].resources[0].deviceId == service.deviceId)
    }

    @Test func everythingSurvivesAReloadIncludingNilSettings() throws {
        let (service, _) = try makeService(dir, clock)
        let task = service.createTask(taskInput("写周报", [ResourceInput(id: nil, kind: ResourceKinds.url, title: "网页", target: "https://a.b/")]))
        service.markResourceOpened("r1")
        service.clearAll()  // 把 lastOpenedResourceId 置空：要删除这个键，而不是写入 NULL
        service.apply { s in var n = s; n.sync.cursor = 42; n.sync.serverId = "srv"; return n }

        let reloaded = try SQLiteRepository(path: dir.path()).load()
        #expect(reloaded.tasks.count == 1)
        #expect(reloaded.tasks[0].id == task.id)
        #expect(reloaded.tasks[0].deletedAt != nil)
        #expect(reloaded.tasks[0].resources == service.state.tasks[0].resources)
        #expect(reloaded.lastOpenedResourceId == nil)
        #expect(reloaded.sync.cursor == 42)
        #expect(reloaded.sync.serverId == "srv")
        #expect(reloaded == service.state)
    }

    /// 旧 Tauri 版建的数据库：完全照 lib.rs 的建表语句 + MIGRATION_V1，用原始 SQL 写入数据，新版要能直接读出来。
    @Test func aDatabaseCreatedByTheTauriAppLoadsInPlace() throws {
        let path = dir.path("tauri.sqlite3")
        do {
            let db = try SQLiteDatabase(path: path)
            try db.execute(SQLiteRepository.initSQL)
            try db.execute(SQLiteRepository.migrationV1)
            try db.execute("PRAGMA user_version = 1")
            try db.run("INSERT INTO tasks VALUES ('t1','写周报','描述',NULL,'high','doing',?1,'2026-11-01T00:00:00.000Z','2026-11-02T00:00:00.000Z',NULL,NULL)",
                       [#"[{"id":"r1","kind":"file","title":"文档","target":"/a.pdf","deviceId":"mac-a"},{"id":"r2","kind":"url","title":"旧","url":"https://old.example/"}]"#])
            try db.run("INSERT INTO time_entries VALUES ('e1','t1','focus','2026-11-01T01:00:00.000Z','2026-11-01T01:25:00.000Z','番茄钟',NULL,NULL)")
            try db.run("INSERT INTO checkins VALUES ('c1','2026-11-01','2026-11-01T01:00:00.000Z','2026-11-01T10:00:00.000Z','补卡',NULL,NULL)")
            try db.run("INSERT INTO settings VALUES ('device_id','mac-a'),('sync_cursor','7'),('sync_server_id','srv')")
        }
        let state = try SQLiteRepository(path: path).load()
        #expect(state.tasks.first?.priority == "high")
        #expect(state.tasks.first?.resources.map(\.target) == ["/a.pdf", "https://old.example/"])
        #expect(state.timeEntries.first?.updatedAt == "2026-11-01T01:25:00.000Z")  // COALESCE 回填
        #expect(state.checkins.first?.updatedAt == "2026-11-01T10:00:00.000Z")
        #expect(state.sync == SyncMeta(deviceId: "mac-a", cursor: 7, serverId: "srv"))

        // 打开它的服务认领本机 id，不会生成新的
        let service = try WorkbenchService(repository: SQLiteRepository(path: path), clock: clock, newId: sequentialIds())
        #expect(service.deviceId == "mac-a")
    }

    /// 迁移前的旧库（user_version = 0，没有 updated_at / deleted_at 列）：先备份再迁移，旧数据补上修改时间。
    @Test func anUnmigratedDatabaseIsBackedUpAndMigrated() throws {
        let path = dir.path("old.sqlite3")
        do {
            let db = try SQLiteDatabase(path: path)
            try db.execute(SQLiteRepository.initSQL)
            try db.run("INSERT INTO checkins VALUES ('c1','2026-11-01','2026-11-01T01:00:00.000Z',NULL,'')")
        }
        let state = try SQLiteRepository(path: path).load()
        #expect(state.checkins.first?.updatedAt == "2026-11-01T01:00:00.000Z")
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix("workbench.backup-schema1-") }
        #expect(backups.count == 1)
    }
}
