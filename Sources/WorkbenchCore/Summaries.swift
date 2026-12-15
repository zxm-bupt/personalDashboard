import Foundation

/// 当天打卡状态：还没打卡 / 工作中 / 已下班。
public enum CheckinSummary: Equatable, Sendable {
    case none
    case working(firstClockInAt: String, workedSeconds: Int64)
    case finished(firstClockInAt: String, lastClockOutAt: String, workedSeconds: Int64)
}

public struct CompletedCheckins: Equatable, Sendable {
    public var checkins: [Checkin]
    public var totalSeconds: Int64
    public var days: Int
}

/// 打卡和任务的统计规则，对应 Windows 版 Summaries.cs / 旧 macOS 版 utils.ts。
///
/// 没有下班时间的打卡有两条刻意不同的规则，混用会重新引入已修复的 bug：
/// - 实时视角（仪表盘、时间页、菜单栏）用 summarizeCheckins：进行中的那段按“现在”实时累加，
///   包括跨夜还没关闭的那一段。
/// - 回顾性汇总（本月统计、打卡历史、导出）用 summarizeCompleted：没打下班卡的记录整条不算，
///   否则忘记下班的那一段会一直按“现在”累加下去。
public enum Summaries {
    public static func durationSeconds(_ startedAt: String, _ endedAt: String?, clock: WorkbenchClock) -> Int64 {
        let start = Iso.ms(startedAt)
        let end = endedAt.map(Iso.ms) ?? clock.nowMs
        // 和 JS 的 Math.round 一样：.5 向上取整（时长非负，和远离零一致）
        return max(0, Int64((Double(end - start) / 1000).rounded(.toNearestOrAwayFromZero)))
    }

    public static func summarizeCheckins(_ checkins: [Checkin], clock: WorkbenchClock, dateKey: String? = nil,
                                         zone: TimeZone = .current) -> CheckinSummary {
        let day = dateKey ?? DateKeys.today(clock, zone: zone)
        // 进行中的打卡可能是前一天开始的，按“当前这一段”一并算进来
        let relevant = checkins.filter { $0.date == day || $0.clockOutAt == nil }
        guard !relevant.isEmpty else { return .none }
        let worked = relevant.reduce(Int64(0)) { $0 + durationSeconds($1.clockInAt, $1.clockOutAt, clock: clock) }
        let first = relevant.min { Iso.ms($0.clockInAt) < Iso.ms($1.clockInAt) }!.clockInAt
        if relevant.contains(where: { $0.clockOutAt == nil }) { return .working(firstClockInAt: first, workedSeconds: worked) }
        let last = relevant.max { Iso.ms($0.clockOutAt!) < Iso.ms($1.clockOutAt!) }!.clockOutAt!
        return .finished(firstClockInAt: first, lastClockOutAt: last, workedSeconds: worked)
    }

    public static func summarizeCompleted(_ checkins: [Checkin], clock: WorkbenchClock) -> CompletedCheckins {
        let completed = checkins.filter { $0.clockOutAt != nil }
        let total = completed.reduce(Int64(0)) { $0 + durationSeconds($1.clockInAt, $1.clockOutAt, clock: clock) }
        return CompletedCheckins(checkins: completed, totalSeconds: total, days: Set(completed.map(\.date)).count)
    }

    /// 找出所有和其他记录时间重叠的打卡（通常来自两台设备第一次同步合并）。只负责标出来，
    /// 由用户决定保留哪条。首尾相接不算重叠，没有下班时间的视为延伸到无穷远。
    public static func findOverlappingCheckinIds(_ checkins: [Checkin]) -> Set<String> {
        let ranges = checkins
            .map { (id: $0.id, start: Iso.ms($0.clockInAt), end: $0.clockOutAt.map(Iso.ms) ?? Int64.max) }
            .sorted { $0.start < $1.start }
        var overlapping = Set<String>()
        var furthest: (id: String, end: Int64)?
        for range in ranges {
            if let f = furthest, range.start < f.end {
                overlapping.insert(range.id)
                overlapping.insert(f.id)
            }
            if furthest == nil || range.end > furthest!.end { furthest = (range.id, range.end) }
        }
        return overlapping
    }

    /// 补卡时找出和给定区间重叠的记录（不含 ignoreId 自己）。
    public static func findCheckinOverlap(_ checkins: [Checkin], clockInAt: String, clockOutAt: String?,
                                          ignoreId: String? = nil) -> Checkin? {
        let start = Iso.ms(clockInAt)
        let end = clockOutAt.map(Iso.ms) ?? Int64.max
        return checkins.first { c in
            guard c.id != ignoreId else { return false }
            let otherEnd = c.clockOutAt.map(Iso.ms) ?? Int64.max
            return start < otherEnd && Iso.ms(c.clockInAt) < end
        }
    }

    public static func isToday(_ iso: String?, clock: WorkbenchClock, zone: TimeZone = .current) -> Bool {
        guard let iso else { return false }
        return DateKeys.of(iso, zone: zone) == DateKeys.today(clock, zone: zone)
    }

    public static func isOverdue(_ task: WorkTask, clock: WorkbenchClock) -> Bool {
        guard let dueAt = task.dueAt else { return false }
        return task.status != TaskStatuses.done && Iso.ms(dueAt) < clock.nowMs
    }

    public static func isDueSoon(_ iso: String?, clock: WorkbenchClock, days: Int = 7) -> Bool {
        guard let iso else { return false }
        let due = Iso.ms(iso)
        return due >= clock.nowMs && due <= clock.nowMs + Int64(days) * 86_400_000
    }

    /// 未完成在前；都有 DDL 按 DDL 升序；有 DDL 的在前；否则按优先级高到低。稳定排序。
    public static func sortTasks(_ tasks: [WorkTask]) -> [WorkTask] {
        tasks.enumerated().sorted { lhs, rhs in
            let order = compareTasks(lhs.element, rhs.element)
            return order != 0 ? order < 0 : lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func compareTasks(_ a: WorkTask, _ b: WorkTask) -> Int {
        let aDone = a.status == TaskStatuses.done, bDone = b.status == TaskStatuses.done
        if aDone != bDone { return aDone ? 1 : -1 }
        if let ad = a.dueAt, let bd = b.dueAt { return compare(Iso.ms(ad), Iso.ms(bd)) }
        if a.dueAt != nil { return -1 }
        if b.dueAt != nil { return 1 }
        return compare(Format.priorityRank(b.priority), Format.priorityRank(a.priority))
    }

    private static func compare<T: Comparable>(_ a: T, _ b: T) -> Int { a < b ? -1 : a > b ? 1 : 0 }

    public static func sortTimeEntries(_ entries: [TimeEntry]) -> [TimeEntry] {
        entries.enumerated().sorted { lhs, rhs in
            let a = Iso.ms(lhs.element.startedAt), b = Iso.ms(rhs.element.startedAt)
            return a != b ? a > b : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 当天的专注总时长（所有 focus 记录，含正在进行的）。
    public static func focusSecondsToday(_ entries: [TimeEntry], clock: WorkbenchClock, zone: TimeZone = .current) -> Int64 {
        let today = DateKeys.today(clock, zone: zone)
        return entries
            .filter { $0.type == TimeEntryTypes.focus && DateKeys.of($0.startedAt, zone: zone) == today }
            .reduce(0) { $0 + durationSeconds($1.startedAt, $1.endedAt, clock: clock) }
    }

    /// 当天完整完成的番茄数（note 为“番茄钟”的专注记录）。
    public static func pomodorosToday(_ entries: [TimeEntry], clock: WorkbenchClock, zone: TimeZone = .current) -> Int {
        let today = DateKeys.today(clock, zone: zone)
        return entries.filter {
            $0.type == TimeEntryTypes.focus && $0.note == PomodoroTimer.focusNote && DateKeys.of($0.startedAt, zone: zone) == today
        }.count
    }

    /// 补全 http(s)://，不合法或不是网页地址时返回空字符串。
    public static func normalizeUrl(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let hasScheme = trimmed.range(of: "^[a-zA-Z][a-zA-Z\\d+.-]*:", options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = components.host, !host.isEmpty,
              var url = components.url?.absoluteString
        else { return "" }
        // 和 .NET Uri.AbsoluteUri / WHATWG URL 一样，只有主机名时补上结尾的 /
        if components.path.isEmpty && components.query == nil && components.fragment == nil { url += "/" }
        return url
    }
}
