import Foundation

/// 和服务器交换一次：发出请求，返回服务器的 JSON 响应。实现（URLSession + 只信任自建 CA）在 App 里。
public protocol SyncTransport: Sendable {
    func ping() async throws -> JSONValue
    func exchange(_ request: JSONValue) async throws -> JSONValue
}

public enum SyncOutcome: Equatable, Sendable {
    case ok(pushed: Int, pulled: Int)
    /// 用户拒绝了批量删除：什么都没写入，游标也没前进。
    case paused(pendingRemovals: Int)
}

/// 一次完整的同步：推送本机改动、拉取并合并其他设备的改动，直到双方都没有剩余。
/// 对应 Windows 版 SyncEngine.cs / 旧 macOS 版 engine.ts，规则相同：
/// - 推送分批，每批和拉取在同一个请求里完成；
/// - 合并结果和新游标在同一次更新里写入（同一个数据库事务）；
/// - 推送水位线只在全部完成后前进，中途失败下次重推（服务器去重，重推无害）；
/// - 服务器的 serverId 变了（数据被重建），从头全量同步一次；
/// - 一次要删除超过 Merge.massDeleteThreshold 条本机可见记录时先问用户。
@MainActor
public final class SyncEngine {
    /// 防止服务器异常（例如一直返回 more: true）时陷入死循环。
    static let maxRounds = 500

    private let transport: SyncTransport
    private let getState: @MainActor () -> WorkbenchState
    private let update: @MainActor ((WorkbenchState) -> WorkbenchState) -> Void
    private let confirmRemovals: @MainActor (Int) async -> Bool
    private let clock: WorkbenchClock

    public init(transport: SyncTransport, getState: @escaping @MainActor () -> WorkbenchState,
                update: @escaping @MainActor ((WorkbenchState) -> WorkbenchState) -> Void,
                confirmRemovals: @escaping @MainActor (Int) async -> Bool, clock: WorkbenchClock = SystemClock.shared) {
        self.transport = transport; self.getState = getState; self.update = update
        self.confirmRemovals = confirmRemovals; self.clock = clock
    }

    public func run() async throws -> SyncOutcome { try await sync(fromScratch: false) }

    private func sync(fromScratch: Bool) async throws -> SyncOutcome {
        let startedAt = Iso.now(clock)
        let saved = getState().sync
        let knownServerId = fromScratch ? nil : saved.serverId

        var pending = Merge.collectChanges(getState(), pushedUntil: fromScratch ? nil : saved.pushedUntil)[...]
        let pushed = pending.count
        var cursor = fromScratch ? 0 : (saved.cursor ?? 0)
        var removals = 0, removalsApproved = false, pulled = 0

        var round = 0
        while true {
            if round >= Self.maxRounds { throw SyncError("同步请求次数过多，已中止，请稍后重试") }
            round += 1

            let batch = pending.prefix(SyncProtocol.maxPushPerRequest)
            pending = pending.dropFirst(batch.count)
            let request = JSONValue.object(JSONObject([
                ("protocol", .number(Double(SyncProtocol.version))), ("cursor", .number(Double(cursor))),
                ("changes", .array(batch.map(SyncProtocol.toJSON))),
            ]))
            let response = try Self.parseResponse(try await transport.exchange(request))

            if let known = knownServerId, response.serverId != known {
                // 服务器数据被重建过：本机记录要全部重新推送，否则那些更早的改动再也不会上传
                if fromScratch { throw SyncError("服务器数据在同步过程中发生了变化，请重试") }
                return try await sync(fromScratch: true)
            }

            if !removalsApproved {
                removals += try Merge.countVisibleRemovals(getState(), response.records)
                if removals > Merge.massDeleteThreshold {
                    if !(await confirmRemovals(removals)) { return .paused(pendingRemovals: removals) }
                    removalsApproved = true
                }
            }

            // 先合并一次检查能不能解析，再在 update 里对最新状态合并（update 闭包不能抛出）
            _ = try Merge.mergeRemote(getState(), response.records)
            update { state in
                var merged = (try? Merge.mergeRemote(state, response.records).state) ?? state
                merged.sync.cursor = response.cursor
                merged.sync.serverId = response.serverId
                return merged
            }

            cursor = response.cursor
            pulled += response.records.count
            if !response.more && pending.isEmpty { break }
        }

        let finishedAt = Iso.now(clock)
        update { state in
            var next = state
            next.sync.pushedUntil = startedAt
            next.sync.lastSyncAt = finishedAt
            return next
        }
        return .ok(pushed: pushed, pulled: pulled)
    }

    struct Response {
        var serverId: String, cursor: Int64, more: Bool, records: [SyncRecord]
    }

    static func parseResponse(_ value: JSONValue) throws -> Response {
        guard let o = value.objectValue else { throw SyncError("服务器返回的内容无法识别") }
        guard case .number(let version)? = o["protocol"], version == Double(SyncProtocol.version) else {
            throw SyncError("客户端和服务器的同步协议版本不一致，请把两边升级到同一版本")
        }
        guard let serverId = o["serverId"]?.stringValue, !serverId.isEmpty else { throw SyncError("服务器没有返回 serverId") }
        guard case .number(let c)? = o["cursor"], c >= 0, c == c.rounded(), c <= 9_007_199_254_740_991 else {
            throw SyncError("服务器返回的游标不正确")
        }
        guard let changes = o["changes"]?.arrayValue, case .bool(let more)? = o["more"] else {
            throw SyncError("服务器返回的内容格式不正确")
        }
        // 任何一条不合法就整批拒绝，不把半份可疑数据写进本地
        let records = try changes.map { change -> SyncRecord in
            guard let record = SyncProtocol.parse(change) else { throw SyncError("服务器返回了格式不正确的记录") }
            return record
        }
        return Response(serverId: serverId, cursor: Int64(c), more: more, records: records)
    }
}
