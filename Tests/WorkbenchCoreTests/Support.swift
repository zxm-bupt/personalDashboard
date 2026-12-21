import Foundation
@testable import WorkbenchCore

/// 可以手动拨动的时钟。
final class FakeClock: WorkbenchClock, @unchecked Sendable {
    var nowMs: Int64
    init(_ start: String = "2026-11-01T01:00:00.000Z") { nowMs = Iso.parse(start)! }
    @discardableResult func tick(minutes: Double = 1) -> String {
        nowMs += Int64(minutes * 60_000)
        return Iso.format(ms: nowMs)
    }
    func advance(seconds: Double) { nowMs += Int64(seconds * 1000) }
}

/// 临时目录里的数据库，用完删除。
final class TempDirectory {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func path(_ name: String = "workbench.sqlite3") -> String { url.appendingPathComponent(name).path }
    deinit { try? FileManager.default.removeItem(at: url) }
}

func sequentialIds(_ prefix: String = "id") -> () -> String {
    var next = 0
    return { next += 1; return "\(prefix)-\(next)" }
}

@MainActor
func makeService(_ dir: TempDirectory, _ clock: FakeClock, name: String = "workbench.sqlite3", prefix: String = "id")
    throws -> (WorkbenchService, SQLiteRepository) {
    let repository = try SQLiteRepository(path: dir.path(name))
    return (try WorkbenchService(repository: repository, clock: clock, newId: sequentialIds(prefix)), repository)
}

func taskInput(_ title: String, _ resources: [ResourceInput] = []) -> TaskInput {
    TaskInput(title: title, description: "", dueAt: nil, priority: Priorities.medium, resources: resources)
}

let utc = TimeZone(identifier: "UTC")!
let shanghai = TimeZone(identifier: "Asia/Shanghai")!
