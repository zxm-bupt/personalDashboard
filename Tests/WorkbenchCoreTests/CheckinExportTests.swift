import Foundation
import Testing
@testable import WorkbenchCore

/// 和 Windows 版 CheckinExportTests.cs、旧 macOS 版 checkinExport.test.ts 同一组数据、同一份期望输出（逐字节一致）。
@Suite struct CheckinExportTests {
    static let header = "\u{FEFF}日期,上班时间,下班时间,时长（小时）,补卡,时间重叠,备注\r\n"
    static let november =
        "2026-11-03,2026-11-03 09:00,2026-11-03 18:30,9.50,,,\r\n" +
        "2026-11-04,2026-11-04 22:00,2026-11-05 02:15,4.25,是,,\r\n" +
        "2026-11-10,2026-11-10 08:00,2026-11-10 10:00,2.00,,是,\r\n" +
        "2026-11-10,2026-11-10 09:00,,0.00,,是,未下班\r\n" +
        "2026-11-20,2026-11-20 12:00,2026-11-20 12:07,0.13,,是,\r\n"

    static func local(_ zone: TimeZone, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> String {
        DateKeys.combine(String(format: "%04d-%02d-%02d", y, mo, d), String(format: "%02d:%02d", h, mi), zone: zone)
            .map { Iso.format(ms: Iso.ms($0) + Int64(s) * 1000) }!
    }

    static func shift(_ id: String, _ date: String, _ inAt: String, _ outAt: String?, _ note: String = "") -> Checkin {
        Checkin(id: id, date: date, clockInAt: inAt, clockOutAt: outAt, note: note, updatedAt: inAt)
    }

    // c 没打下班卡，按现有规则视为延伸到无穷远，所以和之后的 d、e、f 都算时间重叠
    static func data(_ z: TimeZone) -> [Checkin] {
        [
            shift("e", "2026-12-01", local(z, 2026, 12, 1, 9, 0), local(z, 2026, 12, 1, 17, 0)),
            shift("c", "2026-11-10", local(z, 2026, 11, 10, 9, 0), nil),
            shift("a", "2026-11-03", local(z, 2026, 11, 3, 9, 0), local(z, 2026, 11, 3, 18, 30)),
            shift("b", "2026-11-04", local(z, 2026, 11, 4, 22, 0), local(z, 2026, 11, 5, 2, 15), "补卡"),
            shift("d", "2026-11-10", local(z, 2026, 11, 10, 8, 0), local(z, 2026, 11, 10, 10, 0)),
            // 7 分 30 秒 = 0.125 小时，正好是舍入的中间值：三端都要进位成 0.13
            shift("f", "2026-11-20", local(z, 2026, 11, 20, 12, 0), local(z, 2026, 11, 20, 12, 7, 30)),
        ]
    }

    static let zones = ["Asia/Shanghai", "America/Los_Angeles", "UTC"]

    @Test(arguments: zones) func exportsOneMonth(zoneId: String) {
        let zone = TimeZone(identifier: zoneId)!
        #expect(CheckinExport.toCsv(Self.data(zone), period: "2026-11", zone: zone) == Self.header + Self.november + "合计,,,15.88,,,4 天\r\n")
    }

    @Test(arguments: zones) func exportsAll(zoneId: String) {
        let zone = TimeZone(identifier: zoneId)!
        #expect(CheckinExport.toCsv(Self.data(zone), period: nil, zone: zone) ==
            Self.header + Self.november + "2026-12-01,2026-12-01 09:00,2026-12-01 17:00,8.00,,是,\r\n" + "合计,,,23.88,,,5 天\r\n")
    }

    @Test func emptyMonthHasHeaderAndTotalOnly() {
        #expect(CheckinExport.toCsv(Self.data(utc), period: "2026-10", zone: utc) == Self.header + "合计,,,0.00,,,0 天\r\n")
    }

    @Test func exportsOneYear() {
        #expect(CheckinExport.toCsv(Self.data(utc), period: "2026", zone: utc) ==
            Self.header + Self.november + "2026-12-01,2026-12-01 09:00,2026-12-01 17:00,8.00,,是,\r\n" + "合计,,,23.88,,,5 天\r\n")
        #expect(CheckinExport.toCsv(Self.data(utc), period: "2025", zone: utc) == Self.header + "合计,,,0.00,,,0 天\r\n")
    }

    @Test func periodFromYearAndMonthFiltersList() {
        #expect(CheckinExport.period(year: nil, month: nil) == nil)
        #expect(CheckinExport.period(year: nil, month: 11) == nil)
        #expect(CheckinExport.period(year: 2026, month: nil) == "2026")
        #expect(CheckinExport.period(year: 2026, month: 3) == "2026-03")
        let data = Self.data(utc)
        #expect(CheckinExport.filter(data, period: "2026-11").map(\.id).sorted() == ["a", "b", "c", "d", "f"])
        #expect(CheckinExport.filter(data, period: "2026-12").map(\.id) == ["e"])
        #expect(CheckinExport.filter(data, period: "2026").count == 6)
        #expect(CheckinExport.filter(data, period: nil).count == 6)
    }

    @Test func yearsIncludeCurrentYearNewestFirst() {
        #expect(CheckinExport.years(Self.data(utc), clock: FakeClock("2027-01-15T12:00:00.000Z"), zone: utc) == [2027, 2026])
        #expect(CheckinExport.years([], clock: FakeClock("2026-12-01T12:00:00.000Z"), zone: utc) == [2026])
    }

    @Test func fileNamesAndLabels() {
        #expect(CheckinExport.fileName("2026-11") == "打卡记录_2026-11.csv")
        #expect(CheckinExport.fileName(nil) == "打卡记录_全部.csv")
        #expect(CheckinExport.periodLabel("2026-03") == "2026 年 3 月")
        #expect(CheckinExport.periodLabel("2026") == "2026 年")
        #expect(CheckinExport.periodLabel(nil) == "全部")
    }

    /// 两位小数要和 JS 的 (seconds / 3600).toFixed(2) 一致（值来自 node 实际运行）。
    @Test(arguments: [(0, "0.00"), (18, "0.01"), (54, "0.01"), (450, "0.13"), (1800, "0.50"), (34200, "9.50"),
                      (3599, "1.00"), (36054, "10.02"), (86399, "24.00")] as [(Int64, String)])
    func hoursMatchJavaScriptToFixed(seconds: Int64, expected: String) {
        #expect(CheckinExport.hours(seconds) == expected)
    }
}
