import Foundation

/// 打卡记录导出成 CSV（Excel 直接打开）。
///
/// 格式和 Windows 版 CheckinExport.cs、旧 macOS 版 checkinExport.ts 逐字节一致，三边的测试用同一组输入和期望输出：
/// - UTF-8 带 BOM（否则 Excel 按 GBK 打开，中文乱码），CRLF 换行，RFC 4180 转义。
/// - 列：日期, 上班时间, 下班时间, 时长（小时）, 补卡, 时间重叠, 备注
/// - 时间是本地时区的 yyyy-MM-dd HH:mm。
/// - 时长和“本月统计”同一条规则：没打下班卡的记录时长 0，备注写“未下班”。时长 = 整秒数 / 3600，两位小数，中间值进位。
/// - 时间重叠按全部打卡记录判断（和打卡历史里的标记一致）。
/// - 按上班时间升序；最后一行“合计”。
///
/// 范围（period）：nil = 全部，"yyyy" = 某年，"yyyy-MM" = 某月，按打卡记录的 date 筛选。
/// 时间页的打卡历史列表和导出用同一个 period，看到的就是导出的。
public enum CheckinExport {
    public static let header = ["日期", "上班时间", "下班时间", "时长（小时）", "补卡", "时间重叠", "备注"]

    /// 年份 + 月份（nil 表示不限）合成 period。
    public static func period(year: Int?, month: Int?) -> String? {
        guard let year else { return nil }
        guard let month else { return String(format: "%04ld", year) }
        return String(format: "%04ld-%02ld", year, month)
    }

    public static func filter(_ checkins: [Checkin], period: String?) -> [Checkin] {
        guard let period else { return checkins }
        return checkins.filter { $0.date.hasPrefix(period + "-") }
    }

    public static func toCsv(_ allLiveCheckins: [Checkin], period: String?, zone: TimeZone = .current) -> String {
        let overlapping = Summaries.findOverlappingCheckinIds(allLiveCheckins)
        let selected = filter(allLiveCheckins, period: period).enumerated()
            .sorted { Iso.ms($0.element.clockInAt) != Iso.ms($1.element.clockInAt)
                ? Iso.ms($0.element.clockInAt) < Iso.ms($1.element.clockInAt) : $0.offset < $1.offset }
            .map(\.element)

        var totalSeconds: Int64 = 0
        var days = Set<String>()
        var lines = [header]
        for checkin in selected {
            let done = checkin.clockOutAt != nil
            let seconds = done ? Summaries.durationSeconds(checkin.clockInAt, checkin.clockOutAt, clock: SystemClock.shared) : 0
            if done {
                totalSeconds += seconds
                days.insert(checkin.date)
            }
            lines.append([
                checkin.date,
                localDateTime(checkin.clockInAt, zone),
                checkin.clockOutAt.map { localDateTime($0, zone) } ?? "",
                hours(seconds),
                checkin.note == "补卡" ? "是" : "",
                overlapping.contains(checkin.id) ? "是" : "",
                done ? "" : "未下班",
            ])
        }
        lines.append(["合计", "", "", hours(totalSeconds), "", "", "\(days.count) 天"])
        return "\u{FEFF}" + lines.map { $0.map(escape).joined(separator: ",") + "\r\n" }.joined()
    }

    /// 有打卡记录的年份（新的在前），再加上今年。
    public static func years(_ allLiveCheckins: [Checkin], clock: WorkbenchClock, zone: TimeZone = .current) -> [Int] {
        var years = Set(allLiveCheckins.compactMap { Int($0.date.prefix(4)) })
        years.insert(Int(DateKeys.today(clock, zone: zone).prefix(4))!)
        return years.sorted(by: >)
    }

    public static func fileName(_ period: String?) -> String { "打卡记录_\(period ?? "全部").csv" }

    /// 全部 / 2026 年 / 2026 年 11 月
    public static func periodLabel(_ period: String?) -> String {
        guard let period else { return "全部" }
        if period.count == 4 { return "\(period) 年" }
        return "\(period.prefix(4)) 年 \(Int(period.suffix(2))!) 月"
    }

    /// 两位小数，和 JS toFixed(2)、.NET "0.00" 一致：对 Double(seconds) / 3600 这个双精度值的**精确**十进制展开
    /// 四舍五入（中间值进位）。不能用整数算分数：例如 54 秒 = 0.015 小时，双精度值略小于 0.015，两边都输出 0.01。
    /// printf 默认对恰好的中间值“四舍六入五成双”，所以先取足够多位的精确展开，再自己进位。
    static func hours(_ seconds: Int64) -> String {
        let exact = String(format: "%.60f", Double(seconds) / 3600)  // 双精度值的十进制展开是有限的，60 位足够
        let parts = exact.split(separator: ".")
        var integer = Array(parts[0]), fraction = Array(parts[1])
        let roundUp = fraction[2] >= "5"
        fraction = Array(fraction.prefix(2))
        if roundUp {
            var digits = integer + fraction
            var i = digits.count - 1
            while i >= 0 {
                if digits[i] == "9" { digits[i] = "0"; i -= 1 } else { digits[i] = Character(String(digits[i].wholeNumberValue! + 1)); break }
            }
            if i < 0 { digits.insert("1", at: 0) }
            integer = Array(digits.dropLast(2)); fraction = Array(digits.suffix(2))
        }
        return String(integer) + "." + String(fraction)
    }

    private static func localDateTime(_ iso: String, _ zone: TimeZone) -> String {
        let f = zone.localFields(Iso.ms(iso))
        return String(format: "%04ld-%02ld-%02ld %02ld:%02ld", f.year, f.month, f.day, f.hour, f.minute)
    }

    private static func escape(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" || $0 == "\r\n" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
