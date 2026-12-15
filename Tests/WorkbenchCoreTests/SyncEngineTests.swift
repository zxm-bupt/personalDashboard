import Foundation
import Testing
@testable import WorkbenchCore

/// 内存里的服务器，规则和 server/src/store.ts 相同（序号、只收更新的写入、分页、serverId）。
@MainActor
final class InMemoryServer: SyncTransport, @unchecked Sendable {
    private var rows: [String: (record: SyncRecord, seq: Int64)] = [:]
    private var seq: Int64 = 0
    let pageSize: Int
    private(set) var serverId = "server-1"

    init(pageSize: Int = 1000) { self.pageSize = pageSize }

    func rebuild() { rows = [:]; seq = 0; serverId = "server-2" }
    func get(_ kind: String, _ id: String) -> SyncRecord? { rows["\(kind)/\(id)"]?.record }

    nonisolated func ping() async throws -> JSONValue { .object(JSONObject()) }

    nonisolated func exchange(_ request: JSONValue) async throws -> JSONValue {
        await MainActor.run { self.handle(request) }
    }

    private func handle(_ request: JSONValue) -> JSONValue {
        let body = request.objectValue!
        for change in body["changes"]!.arrayValue! {
            let record = SyncProtocol.parse(change)!
            let key = "\(record.kind)/\(record.id)"
            if let existing = rows[key], !SyncProtocol.isNewer(record, than: existing.record) { continue }
            seq += 1
            rows[key] = (record, seq)
        }
        guard case .number(let c) = body["cursor"]! else { fatalError() }
        let cursor = Int64(c)
        let from = cursor > seq ? 0 : cursor
        var page = rows.values.filter { $0.seq > from }.sorted { $0.seq < $1.seq }
        let more = page.count > pageSize
        page = Array(page.prefix(pageSize))
        return .object(JSONObject([
            ("protocol", .number(1)), ("serverId", .str(serverId)), ("cursor", .number(Double(page.last?.seq ?? from))),
            ("changes", .array(page.map { SyncProtocol.toJSON($0.record) })), ("more", .bool(more)),
            ("serverTime", .str("2026-11-01T00:00:00.000Z")),
        ]))
    }
}

struct FixedTransport: SyncTransport {
    let response: JSONValue
    func ping() async throws -> JSONValue { response }
    func exchange(_ request: JSONValue) async throws -> JSONValue { response }
}

@MainActor
final class Device {
    let clock = FakeClock()  // 同一个时钟：服务用它盖修改时间，引擎用它算推送水位线
    let service: WorkbenchService
    let server: SyncTransport
    var confirmAnswer = true
    var confirmed: [Int] = []

    init(_ dir: TempDirectory, _ server: SyncTransport, _ name: String) throws {
        self.server = server
        service = try WorkbenchService(repository: SQLiteRepository(path: dir.path("\(name).sqlite3")), clock: clock, newId: sequentialIds(name))
    }

    func sync() async throws -> SyncOutcome {
        let service = self.service
        return try await SyncEngine(transport: server, getState: { service.state }, update: { service.apply($0) },
                                    confirmRemovals: { [self] count in confirmed.append(count); return confirmAnswer },
                                    clock: clock).run()
    }
}

@MainActor @Suite struct SyncEngineTests {
    let dir = TempDirectory()
    let server = InMemoryServer(pageSize: 300)

    @Test func recordsFlowBetweenDevicesAndDeletesDoNotComeBack() async throws {
        let a = try Device(dir, server, "a"), b = try Device(dir, server, "b")
        let task = a.service.createTask(taskInput("写周报"))
        #expect(try await a.sync() == .ok(pushed: 1, pulled: 1))
        _ = try await b.sync()
        #expect(b.service.live.tasks.map(\.title) == ["写周报"])

        // 删除要比创建晚：同一毫秒内按内容决定胜者（三端规则相同），新建的那条会赢
        a.clock.tick()
        a.service.deleteTask(task.id)
        _ = try await a.sync()
        _ = try await b.sync()
        _ = try await b.sync()
        _ = try await a.sync()
        #expect(a.service.live.tasks.isEmpty)
        #expect(b.service.live.tasks.isEmpty)
    }

    @Test func massDeletesWaitForConfirmationAndARefusalChangesNothing() async throws {
        let a = try Device(dir, server, "a"), b = try Device(dir, server, "b")
        for i in 0..<25 { a.service.createTask(taskInput("任务 \(i)")) }
        _ = try await a.sync()
        _ = try await b.sync()
        let cursorBefore = b.service.state.sync.cursor

        a.clock.tick()
        a.service.clearTasks()
        _ = try await a.sync()

        b.confirmAnswer = false
        #expect(try await b.sync() == .paused(pendingRemovals: 25))
        #expect(b.service.live.tasks.count == 25)
        #expect(b.service.state.sync.cursor == cursorBefore)

        b.confirmAnswer = true
        guard case .ok = try await b.sync() else { Issue.record("expected ok"); return }
        #expect(b.service.live.tasks.isEmpty)
    }

    @Test func aRebuiltServerGetsEverythingPushedAgain() async throws {
        let a = try Device(dir, server, "a")
        let task = a.service.createTask(taskInput("很早以前的任务"))
        _ = try await a.sync()
        a.clock.tick(minutes: 10)
        _ = try await a.sync()
        server.rebuild()
        a.clock.tick(minutes: 10)
        guard case .ok = try await a.sync() else { Issue.record("expected ok"); return }
        #expect(server.get(SyncKinds.task, task.id) != nil)
        #expect(a.service.state.sync.serverId == "server-2")
    }

    @Test func largeHistoriesArePushedAndPulledInBatches() async throws {
        let a = try Device(dir, server, "a"), b = try Device(dir, server, "b")
        a.service.apply { s in
            var n = s
            for i in 0..<1234 {
                n.tasks.append(WorkTask(id: "t\(i)", title: "任务 \(i)", createdAt: "2026-11-01T01:00:00.000Z", updatedAt: "2026-11-01T01:00:00.000Z"))
            }
            return n
        }
        #expect(try await a.sync() == .ok(pushed: 1234, pulled: 1234))
        _ = try await b.sync()
        #expect(b.service.live.tasks.count == 1234)
    }

    @Test func aSyncWithNothingNewLeavesTheRecordsUntouched() async throws {
        let a = try Device(dir, server, "a")
        a.service.createTask(taskInput("一"))
        _ = try await a.sync()
        let tasks = a.service.state.tasks
        var changes = 0
        a.service.onChanged = { changes += 1 }
        a.clock.tick(minutes: 10)
        _ = try await a.sync()
        #expect(a.service.state.tasks == tasks)
        #expect(changes == 0)  // 不会触发下一次自动同步
    }

    @Test func aMalformedServerRecordRejectsTheWholeResponse() async throws {
        let a = try Device(dir, server, "a")
        let before = a.service.state
        let bad = FixedTransport(response: .object(JSONObject([
            ("protocol", .number(1)), ("serverId", .str("s")), ("cursor", .number(1)), ("more", .bool(false)),
            ("changes", .array([.object(JSONObject([("kind", .str("task")), ("id", .str("x"))]))])),
        ])))
        let service = a.service
        let engine = SyncEngine(transport: bad, getState: { service.state }, update: { service.apply($0) }, confirmRemovals: { _ in true })
        await #expect(throws: SyncError.self) { try await engine.run() }
        #expect(a.service.state == before)
    }

    /// 和 Windows / 旧 macOS 版写出的记录互通：同步数据的字段和 JSON 形状一致，规范 JSON 可以逐字节比较。
    @Test func recordsRoundTripThroughSyncJson() {
        let task = WorkTask(id: "t1", title: "写周报", dueAt: "2026-11-02T01:00:00.000Z",
                            resources: [TaskResource(id: "r1", kind: "file", title: "文档", target: "/a.pdf", deviceId: "mac-a")],
                            createdAt: "2026-11-01T00:00:00.000Z", updatedAt: "2026-11-01T00:00:00.000Z")
        #expect(JSON.canonicalString(task.json) ==
            #"{"completedAt":null,"createdAt":"2026-11-01T00:00:00.000Z","deletedAt":null,"description":"","dueAt":"2026-11-02T01:00:00.000Z","id":"t1","priority":"medium","resources":[{"deviceId":"mac-a","id":"r1","kind":"file","target":"/a.pdf","title":"文档"}],"status":"todo","title":"写周报","updatedAt":"2026-11-01T00:00:00.000Z"}"#)
        #expect(WorkTask(json: task.json) == task)
    }
}
