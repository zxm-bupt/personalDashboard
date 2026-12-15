import Foundation
import Testing
@testable import WorkbenchCore

@Suite struct SummariesTests {
    private func shift(_ id: String, _ inAt: String, _ outAt: String?) -> Checkin {
        Checkin(id: id, date: DateKeys.of(inAt, zone: utc), clockInAt: inAt, clockOutAt: outAt, updatedAt: outAt ?? inAt)
    }

    @Test func aFinishedDayKeepsShowingItsSpanAndTotal() {
        let clock = FakeClock("2026-11-01T20:00:00.000Z")
        let summary = Summaries.summarizeCheckins(
            [shift("a", "2026-11-01T01:00:00.000Z", "2026-11-01T04:00:00.000Z"), shift("b", "2026-11-01T05:00:00.000Z", "2026-11-01T10:00:00.000Z")],
            clock: clock, zone: utc)
        guard case .finished(let first, let last, let worked) = summary else { Issue.record("\(summary)"); return }
        #expect(first == "2026-11-01T01:00:00.000Z")
        #expect(last == "2026-11-01T10:00:00.000Z")
        #expect(Format.duration(worked) == "8 小时")
    }

    @Test func anOpenShiftFromYesterdayStillCountsAsWorking() {
        let clock = FakeClock("2026-11-02T01:00:00.000Z")
        let summary = Summaries.summarizeCheckins([shift("a", "2026-11-01T22:00:00.000Z", nil)], clock: clock, zone: utc)
        #expect(summary == .working(firstClockInAt: "2026-11-01T22:00:00.000Z", workedSeconds: 3 * 3600))
    }

    @Test func monthlyTotalsIgnoreShiftsWithoutAClockOut() {
        let result = Summaries.summarizeCompleted([
            shift("a", "2026-11-02T01:00:00.000Z", "2026-11-02T10:00:00.000Z"),
            shift("b", "2026-11-03T01:00:00.000Z", "2026-11-03T09:00:00.000Z"),
            shift("forgot", "2026-11-04T01:00:00.000Z", nil),
        ], clock: FakeClock("2026-11-26T00:00:00.000Z"))
        #expect(result.days == 2)
        #expect(Format.duration(result.totalSeconds) == "17 小时")
    }

    @Test func overlappingCheckinsAreMarkedAndTouchingOnesAreNot() {
        let overlapping = Summaries.findOverlappingCheckinIds([
            shift("a", "2026-11-01T01:00:00.000Z", "2026-11-01T05:00:00.000Z"),
            shift("b", "2026-11-01T04:00:00.000Z", "2026-11-01T06:00:00.000Z"),
            shift("c", "2026-11-01T06:00:00.000Z", "2026-11-01T07:00:00.000Z"),
        ])
        #expect(overlapping == ["a", "b"])
    }

    @Test func retroactiveOverlapCheckIgnoresTheRecordBeingEdited() {
        let existing = [shift("a", "2026-11-01T01:00:00.000Z", "2026-11-01T05:00:00.000Z")]
        #expect(Summaries.findCheckinOverlap(existing, clockInAt: "2026-11-01T04:00:00.000Z", clockOutAt: "2026-11-01T06:00:00.000Z") != nil)
        #expect(Summaries.findCheckinOverlap(existing, clockInAt: "2026-11-01T05:00:00.000Z", clockOutAt: "2026-11-01T06:00:00.000Z") == nil)
        #expect(Summaries.findCheckinOverlap(existing, clockInAt: "2026-11-01T04:00:00.000Z", clockOutAt: "2026-11-01T06:00:00.000Z", ignoreId: "a") == nil)
    }

    @Test func dateAndTimeCombineInLocalTime() {
        #expect(DateKeys.combine("2026-10-15", "09:30", zone: shanghai) == "2026-10-15T01:30:00.000Z")
        #expect(DateKeys.combine("2026-10-15", "25:00", zone: shanghai) == nil)
        #expect(DateKeys.combine("2026-10-15", "9:3", zone: shanghai) == nil)
        #expect(DateKeys.combine("nope", "09:30", zone: shanghai) == nil)
        #expect(DateKeys.timeText("2026-10-15T01:30:00.000Z", zone: shanghai) == "09:30")
        // 本地 0 点 30 分属于前一天的 UTC 时间，但日期按本地算
        #expect(DateKeys.of("2026-10-14T16:30:00.000Z", zone: shanghai) == "2026-10-15")
    }

    @Test func daylightSavingGapsMoveForwardLikeJavaScript() {
        let ny = TimeZone(identifier: "America/New_York")!
        // 2026-03-08 02:30 在纽约不存在，JS 的 new Date(2026, 2, 8, 2, 30) 得到 03:30 EDT
        #expect(DateKeys.combine("2026-03-08", "02:30", zone: ny) == "2026-03-08T07:30:00.000Z")
        #expect(DateKeys.combine("2026-01-15", "09:00", zone: ny) == "2026-01-15T14:00:00.000Z")
    }

    @Test func isoFormatMatchesJavaScriptToISOString() {
        #expect(Iso.format(ms: Iso.parse("2026-11-01T01:02:03.004Z")!) == "2026-11-01T01:02:03.004Z")
        #expect(Iso.parse("2026-11-01T01:02:03.4Z") == Iso.parse("2026-11-01T01:02:03.400Z"))
        #expect(Iso.isValid("2026-11-01T01:02:03.004Z"))
        #expect(!Iso.isValid("2026-11-01 01:02"))
        #expect(!Iso.isValid("2026-02-30T01:02:03.004Z"))
        #expect(Iso.format(ms: 0) == "1970-01-01T00:00:00.000Z")
    }

    @Test func displayStringsMatchTheOtherApps() {
        #expect(Format.duration(45) == "45 秒")
        #expect(Format.duration(25 * 60) == "25 分钟")
        #expect(Format.duration(125 * 60) == "2 小时 5 分钟")
        #expect(Format.clock(187) == "03:07")
        #expect(Format.dateTime("2026-11-30T01:05:00.000Z", zone: shanghai) == "11月30日 09:05")
        #expect(Format.fullDate(ms: Iso.parse("2026-12-01T02:00:00.000Z")!, zone: shanghai) == "2026年12月1日星期二")
    }

    @Test func tasksSortLikeTheOtherApps() {
        func t(_ id: String, _ due: String?, _ priority: String = Priorities.medium, _ status: String = TaskStatuses.todo) -> WorkTask {
            WorkTask(id: id, title: id, dueAt: due, priority: priority, status: status,
                     createdAt: "2026-11-01T00:00:00.000Z", updatedAt: "2026-11-01T00:00:00.000Z")
        }
        let sorted = Summaries.sortTasks([
            t("done", "2026-11-01T00:00:00.000Z", Priorities.medium, TaskStatuses.done),
            t("no-due-low", nil, Priorities.low),
            t("later", "2026-11-05T00:00:00.000Z"),
            t("no-due-urgent", nil, Priorities.urgent),
            t("sooner", "2026-11-02T00:00:00.000Z"),
        ])
        #expect(sorted.map(\.id) == ["sooner", "later", "no-due-urgent", "no-due-low", "done"])
    }

    @Test(arguments: [("example.com", "https://example.com/"), ("http://a.b/c", "http://a.b/c"), ("ftp://a.b", ""), ("", "")])
    func urlsAreNormalized(input: String, expected: String) {
        #expect(Summaries.normalizeUrl(input) == expected)
    }
}
