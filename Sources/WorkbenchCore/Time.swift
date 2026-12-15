import Foundation

/// 可替换的时钟（测试里用固定时间）。时刻一律用 Unix 毫秒，避免 Double 秒带来的舍入误差。
public protocol WorkbenchClock: Sendable {
    var nowMs: Int64 { get }
}

public struct SystemClock: WorkbenchClock {
    public static let shared = SystemClock()
    public init() {}
    public var nowMs: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
}

/// 本地日历字段（按某个时区换算后的年月日时分秒）。
public struct LocalFields: Equatable, Sendable {
    public var year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, millisecond: Int
    /// 0 = 星期日
    public var weekday: Int
}

enum Civil {
    /// 1970-01-01 起的天数 → 年月日（Howard Hinnant 的 civil_from_days）。
    static func fromDays(_ z0: Int64) -> (Int, Int, Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (Int(m <= 2 ? y + 1 : y), Int(m), Int(d))
    }

    static func toDays(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let m = Int64(month)
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func fields(ms: Int64) -> LocalFields {
        let days = ms >= 0 ? ms / 86_400_000 : (ms - 86_399_999) / 86_400_000
        let rest = ms - days * 86_400_000
        let (y, m, d) = fromDays(days)
        let weekday = Int(((days % 7) + 11) % 7)  // 1970-01-01 是星期四
        return LocalFields(
            year: y, month: m, day: d,
            hour: Int(rest / 3_600_000), minute: Int(rest / 60_000 % 60), second: Int(rest / 1000 % 60),
            millisecond: Int(rest % 1000), weekday: weekday)
    }
}

extension TimeZone {
    func offsetMs(at ms: Int64) -> Int64 {
        Int64(secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000))) * 1000
    }

    public func localFields(_ ms: Int64) -> LocalFields { Civil.fields(ms: ms + offsetMs(at: ms)) }
}

/// ISO 8601 时间戳，格式和 JavaScript 的 toISOString() 一致：2026-12-01T08:30:00.000Z。
/// macOS 旧版、Windows 版和同步服务器都按这个格式校验和比较。
public enum Iso {
    public static func format(ms: Int64) -> String {
        let f = Civil.fields(ms: ms)
        return String(format: "%04ld-%02ld-%02ldT%02ld:%02ld:%02ld.%03ldZ", f.year, f.month, f.day, f.hour, f.minute, f.second, f.millisecond)
    }

    public static func now(_ clock: WorkbenchClock) -> String { format(ms: clock.nowMs) }

    /// 和服务器 protocol.ts 的 isIsoTimestamp 相同：yyyy-MM-ddTHH:mm:ss(.f{1,3})?Z，并且是合法日期。
    public static func isValid(_ value: String?) -> Bool { value.flatMap(parse) != nil }

    public static func parse(_ value: String) -> Int64? {
        let u = Array(value.utf8)
        guard u.count >= 20, u.last == UInt8(ascii: "Z") else { return nil }
        func num(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= u.count else { return nil }
            var n = 0
            for b in u[from..<from + count] {
                guard b >= 48, b <= 57 else { return nil }
                n = n * 10 + Int(b - 48)
            }
            return n
        }
        guard u[4] == UInt8(ascii: "-"), u[7] == UInt8(ascii: "-"), u[10] == UInt8(ascii: "T"),
              u[13] == UInt8(ascii: ":"), u[16] == UInt8(ascii: ":"),
              let year = num(0, 4), let month = num(5, 2), let day = num(8, 2),
              let hour = num(11, 2), let minute = num(14, 2), let second = num(17, 2)
        else { return nil }
        var millis = 0
        if u.count > 20 {
            let digits = u.count - 21
            guard u[19] == UInt8(ascii: "."), (1...3).contains(digits), let fraction = num(20, digits) else { return nil }
            millis = fraction * [100, 10, 1][digits - 1]
        }
        guard (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
        let days = Civil.toDays(year, month, day)
        guard Civil.fromDays(days) == (year, month, day) else { return nil }
        return days * 86_400_000 + Int64(hour) * 3_600_000 + Int64(minute) * 60_000 + Int64(second) * 1000 + Int64(millis)
    }

    /// 只用于已知合法的时间戳（来自本机或已校验的同步记录）。
    public static func ms(_ value: String) -> Int64 { parse(value) ?? 0 }

    public static func addDays(_ iso: String, _ days: Int) -> String { format(ms: ms(iso) + Int64(days) * 86_400_000) }
}

/// 按本地时区取日期（yyyy-MM-dd），和旧 macOS 版 toDateKey 一样不是 UTC 日期。
public enum DateKeys {
    public static func of(ms: Int64, zone: TimeZone = .current) -> String {
        let f = zone.localFields(ms)
        return String(format: "%04ld-%02ld-%02ld", f.year, f.month, f.day)
    }

    public static func of(_ iso: String, zone: TimeZone = .current) -> String { of(ms: Iso.ms(iso), zone: zone) }

    public static func today(_ clock: WorkbenchClock, zone: TimeZone = .current) -> String { of(ms: clock.nowMs, zone: zone) }

    /// 本地日期 + HH:mm 合成 ISO 时间；格式不合法返回 nil。
    public static func combine(_ dateKey: String, _ time: String, zone: TimeZone = .current) -> String? {
        let d = dateKey.split(separator: "-")
        guard d.count == 3, d[0].count == 4, d[1].count == 2, d[2].count == 2,
              let year = Int(d[0]), let month = Int(d[1]), let day = Int(d[2]),
              (1...12).contains(month), Civil.fromDays(Civil.toDays(year, month, day)) == (year, month, day)
        else { return nil }
        let t = time.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard t.count == 2, t[1].count == 2, !t[0].isEmpty, t[0].allSatisfy(\.isNumber), t[1].allSatisfy(\.isNumber),
              let hours = Int(t[0]), let minutes = Int(t[1]), hours <= 23, minutes <= 59
        else { return nil }

        var wall = Civil.toDays(year, month, day) * 86_400_000 + Int64(hours) * 3_600_000 + Int64(minutes) * 60_000
        for _ in 0..<2 {
            let guess = wall - zone.offsetMs(at: wall)
            let utc = wall - zone.offsetMs(at: guess)
            if utc + zone.offsetMs(at: utc) == wall { return Iso.format(ms: utc) }
            // 夏令时跳过的那一段本地时间不存在，按 JavaScript Date 的行为顺延一小时
            wall += 3_600_000
        }
        return nil
    }

    /// ISO 时间转成本地 HH:mm，给时间输入框用。
    public static func timeText(_ iso: String, zone: TimeZone = .current) -> String {
        let f = zone.localFields(Iso.ms(iso))
        return String(format: "%02ld:%02ld", f.hour, f.minute)
    }
}

/// 界面上的中文时间和时长文字，措辞和旧 macOS 版、Windows 版一致。
public enum Format {
    private static let weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]

    public static func priorityLabel(_ priority: String) -> String {
        switch priority {
        case Priorities.urgent: "紧急"
        case Priorities.high: "高"
        case Priorities.low: "低"
        default: "中"
        }
    }

    public static func priorityRank(_ priority: String) -> Int {
        switch priority {
        case Priorities.urgent: 4
        case Priorities.high: 3
        case Priorities.low: 1
        default: 2
        }
    }

    public static func statusLabel(_ status: String) -> String {
        switch status {
        case TaskStatuses.done: "已完成"
        case TaskStatuses.doing: "进行中"
        default: "待办"
        }
    }

    /// 09:05
    public static func time(_ iso: String, zone: TimeZone = .current) -> String { DateKeys.timeText(iso, zone: zone) }

    /// 11月30日
    public static func date(_ iso: String?, zone: TimeZone = .current) -> String {
        guard let iso else { return "未设置" }
        let f = zone.localFields(Iso.ms(iso))
        return "\(f.month)月\(f.day)日"
    }

    /// 11月30日 09:05
    public static func dateTime(_ iso: String?, zone: TimeZone = .current) -> String {
        guard let iso else { return "未设置 DDL" }
        return "\(date(iso, zone: zone)) \(time(iso, zone: zone))"
    }

    /// 2026年12月1日星期二
    public static func fullDate(ms: Int64, zone: TimeZone = .current) -> String {
        let f = zone.localFields(ms)
        return "\(f.year)年\(f.month)月\(f.day)日\(weekdays[f.weekday])"
    }

    /// 番茄钟倒计时 mm:ss
    public static func clock(_ seconds: Int) -> String {
        let safe = max(0, seconds)
        return String(format: "%02ld:%02ld", safe / 60, safe % 60)
    }

    /// 45 秒 / 25 分钟 / 2 小时 / 2 小时 5 分钟
    public static func duration(_ seconds: Int64) -> String {
        if seconds < 60 { return "\(max(0, seconds)) 秒" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60, rest = minutes % 60
        return rest > 0 ? "\(hours) 小时 \(rest) 分钟" : "\(hours) 小时"
    }

    public static func dueLabel(_ dueAt: String?, done: Bool, clock: WorkbenchClock, zone: TimeZone = .current) -> String {
        guard let dueAt else { return "无 DDL" }
        if done { return "完成于 \(date(dueAt, zone: zone))" }
        if Iso.ms(dueAt) < clock.nowMs { return "已逾期 \(date(dueAt, zone: zone))" }
        if DateKeys.of(dueAt, zone: zone) == DateKeys.today(clock, zone: zone) { return "今天 \(time(dueAt, zone: zone))" }
        return dateTime(dueAt, zone: zone)
    }
}
