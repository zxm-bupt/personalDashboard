#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchCore

struct TimeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let clock = model.workbench.clock
            Page(title: "时间", subtitle: Format.fullDate(ms: clock.nowMs)) {
                HStack(alignment: .top, spacing: 16) {
                    CheckinCard()
                    PomodoroCard()
                }
                .fixedSize(horizontal: false, vertical: true)
                FocusTodaySection()
                CheckinHistorySection()
            }
        }
    }
}

private struct CheckinCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let workbench = model.workbench
        let clock = workbench.clock
        let summary = Summaries.summarizeCheckins(workbench.live.checkins, clock: clock)
        let month = String(DateKeys.today(clock).prefix(7))
        // 本月统计只算已经打了下班卡的记录（忘记下班的不能无限累加）
        let completed = Summaries.summarizeCompleted(workbench.live.checkins.filter { $0.date.hasPrefix(month) }, clock: clock)

        VStack(alignment: .leading, spacing: 12) {
            Label("打卡", systemImage: "clock").font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(summary)).foregroundStyle(.secondary)
                Text(worked(summary))
                    .font(.system(size: 34, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail = detail(summary) {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(isWorking(summary) ? "下班打卡" : "上班打卡", systemImage: "clock") { model.toggleClock() }
                    .buttonStyle(.borderedProminent)
                Button("补卡", systemImage: "calendar.badge.plus") { model.editor = .newCheckin }
            }
            Text(completed.days == 0 ? "本月还没有完成的打卡" : "本月 \(completed.days) 天 · \(Format.duration(completed.totalSeconds))" as String)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card(padding: 20)
    }

    private func isWorking(_ s: CheckinSummary) -> Bool { if case .working = s { true } else { false } }

    private func title(_ s: CheckinSummary) -> String {
        switch s {
        case .working: "工作中"
        case .finished: "已下班"
        case .none: "今天还没开始打卡"
        }
    }

    private func worked(_ s: CheckinSummary) -> String {
        switch s {
        case .working(_, let seconds), .finished(_, _, let seconds): Format.duration(seconds)
        case .none: "—"
        }
    }

    private func detail(_ s: CheckinSummary) -> String? {
        switch s {
        case .working(let first, _): "上班 \(Format.time(first))"
        case .finished(let first, let last, _): "\(Format.time(first)) – \(Format.time(last))"
        case .none: nil
        }
    }
}

private struct PomodoroCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var pomodoro = model.pomodoro
        let workbench = model.workbench
        let pending = Summaries.sortTasks(workbench.live.tasks.filter { $0.status != TaskStatuses.done })
        let sessions = Summaries.pomodorosToday(workbench.live.timeEntries, clock: workbench.clock)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("番茄钟", systemImage: "timer").font(.headline)
                Spacer()
                Text("今天已完成 \(sessions) 个番茄").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(PomodoroTimer.phaseLabel(pomodoro.phase)).foregroundStyle(.secondary)
                Text(Format.clock(pomodoro.remaining))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                ProgressView(value: pomodoro.progress)
            }
            Picker("关联任务", selection: $pomodoro.selectedTaskId) {
                Text("不关联任务").tag(String?.none)
                ForEach(pending) { Text($0.title).tag(String?.some($0.id)) }
            }
            .disabled(pomodoro.focusLocked)
            .help("专注记录关联到哪个任务（专注开始后不能更改）")
            HStack {
                Button(pomodoro.actionLabel) { pomodoro.toggle() }
                    .buttonStyle(.borderedProminent)
                    .frame(minWidth: 80)
                Button("重置", systemImage: "arrow.counterclockwise") { pomodoro.reset() }
                Button("跳过", systemImage: "forward.end") { pomodoro.skip() }
            }
            Text(hint(pomodoro.phase)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card(padding: 20)
    }

    private func hint(_ phase: PomodoroPhase) -> String {
        phase == .focus ? "专心做一件事，计时结束会提醒你休息。" : "站起来活动一下，休息结束会提醒你继续。"
    }
}

private struct FocusTodaySection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let workbench = model.workbench
        let clock = workbench.clock
        let today = DateKeys.today(clock)
        let titles = Dictionary(workbench.live.tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let entries = Summaries.sortTimeEntries(workbench.live.timeEntries.filter {
            $0.type == TimeEntryTypes.focus && DateKeys.of($0.startedAt) == today
        })

        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("今日专注", detail: Format.duration(Summaries.focusSecondsToday(workbench.live.timeEntries, clock: clock)))
            if entries.isEmpty {
                EmptyNote(text: "今天还没有专注记录。")
            } else {
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        Grid(alignment: .leading, horizontalSpacing: 16) {
                            GridRow {
                                Text(entry.taskId.flatMap { titles[$0] }.map { $0.isEmpty ? "未命名任务" : $0 } ?? "未关联任务")
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(range(entry)).foregroundStyle(.secondary).monospacedDigit()
                                Text(entry.endedAt == nil ? "计时中" : Format.duration(Summaries.durationSeconds(entry.startedAt, entry.endedAt, clock: clock)))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(width: 100, alignment: .trailing)
                                Button {
                                    workbench.deleteTimeEntry(entry.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("删除这条记录")
                            }
                        }
                        .padding(.vertical, 8)
                        if entry.id != entries.last?.id { Divider() }
                    }
                }
                .card(padding: 12)
            }
        }
    }

    private func range(_ entry: TimeEntry) -> String {
        "\(Format.time(entry.startedAt)) – \(entry.endedAt.map { Format.time($0) } ?? "进行中")"
    }
}

/// 打卡历史：年份 + 月份筛选。同一个范围既决定列表显示什么，也决定导出什么。
private struct CheckinHistorySection: View {
    @Environment(AppModel.self) private var model
    @State private var year: Int? = TimeZone.current.localFields(SystemClock.shared.nowMs).year
    @State private var month: Int? = TimeZone.current.localFields(SystemClock.shared.nowMs).month
    @State private var exportMessage = ""

    var body: some View {
        let workbench = model.workbench
        let clock = workbench.clock
        let all = workbench.live.checkins
        let period = CheckinExport.period(year: year, month: year == nil ? nil : month)
        let rows = CheckinExport.filter(all, period: period).sorted { Iso.ms($0.clockInAt) > Iso.ms($1.clockInAt) }
        let stats = Summaries.summarizeCompleted(rows, clock: clock)
        // 重叠按全部记录判断，和导出一致
        let overlapping = Summaries.findOverlappingCheckinIds(all)
        let label = CheckinExport.periodLabel(period)
        let summary = stats.days == 0 ? "\(label) 共 \(rows.count) 条"
            : "\(label) 共 \(rows.count) 条 · \(stats.days) 天 \(Format.duration(stats.totalSeconds))"

        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "打卡历史", detail: summary) {
                if !exportMessage.isEmpty {
                    Text(exportMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Picker("年份", selection: $year) {
                    ForEach(CheckinExport.years(all, clock: clock), id: \.self) { Text(verbatim: "\($0) 年").tag(Int?.some($0)) }
                    Text("全部年份").tag(Int?.none)
                }
                .labelsHidden()
                .fixedSize()
                Picker("月份", selection: $month) {
                    Text("全年").tag(Int?.none)
                    ForEach(1...12, id: \.self) { Text(verbatim: "\($0) 月").tag(Int?.some($0)) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(year == nil)
                Button("导出 CSV", systemImage: "square.and.arrow.up") { export(all, period) }
                    .help("导出为 CSV，可用 Excel 打开")
                Menu {
                    Button("清空打卡记录", role: .destructive) {
                        if Panels.confirm("清空所有打卡记录？", "会同步到其他设备。", confirm: "清空", destructive: true) {
                            workbench.clearCheckins()
                        }
                    }
                    Button("清空专注记录", role: .destructive) {
                        if Panels.confirm("清空所有专注记录？", "会同步到其他设备。", confirm: "清空", destructive: true) {
                            workbench.clearTimeEntries()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if rows.isEmpty {
                EmptyNote(text: all.isEmpty ? "还没有打卡记录。" : "\(label)没有打卡记录。")
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { checkin in
                        Grid(alignment: .leading, horizontalSpacing: 16) {
                            GridRow {
                                Text(Format.date(checkin.clockInAt)).fontWeight(.semibold).frame(width: 80, alignment: .leading)
                                HStack(spacing: 8) {
                                    Text("\(Format.time(checkin.clockInAt)) – \(checkin.clockOutAt.map { Format.time($0) } ?? "进行中")")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if checkin.note == "补卡" { Badge(text: "补卡") }
                                    if overlapping.contains(checkin.id) { Badge(text: "时间重叠", color: .red) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(checkin.clockOutAt == nil ? "未打下班卡"
                                     : Format.duration(Summaries.durationSeconds(checkin.clockInAt, checkin.clockOutAt, clock: clock)))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(width: 110, alignment: .trailing)
                                HStack(spacing: 2) {
                                    Button { model.editor = .editCheckin(checkin) } label: { Image(systemName: "pencil") }
                                        .help("订正时间")
                                    Button {
                                        if Panels.confirm("删除这条打卡记录？", "\(Format.date(checkin.clockInAt)) \(Format.time(checkin.clockInAt))",
                                                          confirm: "删除", destructive: true) {
                                            workbench.deleteCheckin(checkin.id)
                                        }
                                    } label: { Image(systemName: "trash") }
                                        .help("删除")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 8)
                        if checkin.id != rows.last?.id { Divider() }
                    }
                }
                .card(padding: 12)
            }
        }
    }

    private func export(_ all: [Checkin], _ period: String?) {
        do {
            if let url = try Panels.save(CheckinExport.toCsv(all, period: period), suggestedName: CheckinExport.fileName(period),
                                         type: .commaSeparatedText) {
                exportMessage = "已导出\(CheckinExport.periodLabel(period))的打卡记录：\(url.lastPathComponent)"
            }
        } catch {
            exportMessage = "导出失败：\(error.localizedDescription)"
        }
    }
}
#endif
