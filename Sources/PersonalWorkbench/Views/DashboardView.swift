#if os(macOS)
import SwiftUI
import WorkbenchCore

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // 每秒刷新一次：工作时长、专注时长随时间增长
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            content
        }
    }

    private var content: some View {
        let clock = model.workbench.clock
        let live = model.workbench.live
        let tasks = live.tasks
        let today = Summaries.sortTasks(tasks.filter {
            $0.status != TaskStatuses.done && (Summaries.isToday($0.dueAt, clock: clock) || $0.status == TaskStatuses.doing)
        }).prefix(6)
        let todayIds = Set(today.map(\.id))
        let dueSoon = Summaries.sortTasks(tasks.filter {
            $0.status != TaskStatuses.done && !todayIds.contains($0.id) && Summaries.isDueSoon($0.dueAt, clock: clock, days: 7)
        }).prefix(5)
        var seen = Set<String>()
        let resources = tasks.filter { $0.status != TaskStatuses.done }
            .flatMap { task in task.resources.map { ResourceRef(task: task, resource: $0) } }
            .filter { seen.insert($0.id).inserted }
            .prefix(8)

        return Page(title: greeting(clock), subtitle: Format.fullDate(ms: clock.nowMs)) {
            HStack(spacing: 16) {
                stat("今日待办", "checklist", "\(tasks.filter { $0.status != TaskStatuses.done && Summaries.isToday($0.dueAt, clock: clock) }.count) 项")
                stat("已逾期", "exclamationmark.triangle", "\(tasks.filter { Summaries.isOverdue($0, clock: clock) }.count) 项", tint: .red)
                stat("今日专注", "timer", Format.duration(Summaries.focusSecondsToday(live.timeEntries, clock: clock)))
                checkinStat(live.checkins, clock)
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "今天要做的") {
                        Button("新建任务", systemImage: "plus") { model.editor = .newTask }
                            .buttonStyle(.borderedProminent)
                    }
                    if today.isEmpty {
                        EmptyNote(text: "今天没有安排任务。")
                    } else {
                        ForEach(Array(today)) { TaskRow(task: $0) }
                    }
                }
                .frame(minWidth: 340, maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader("即将到期")
                    if dueSoon.isEmpty {
                        EmptyNote(text: "未来一周没有到期的任务。")
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(dueSoon)) { task in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.title).lineLimit(1)
                                    Text(Format.dueLabel(task.dueAt, done: false, clock: clock)).font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { model.editor = .editTask(task) }
                                if task.id != dueSoon.last?.id { Divider() }
                            }
                        }
                        .card(padding: 12)
                    }

                    SectionHeader("常用资源").padding(.top, 12)
                    if resources.isEmpty {
                        EmptyNote(text: "任务里还没有添加资源。")
                    } else {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(resources)) { ref in
                                ResourceChip(resource: ref.resource, task: ref.task)
                            }
                        }
                        .card(padding: 12)
                    }
                }
                .frame(width: 300)
            }
        }
    }

    private func greeting(_ clock: WorkbenchClock) -> String {
        let hour = TimeZone.current.localFields(clock.nowMs).hour
        switch hour {
        case ..<6: return "夜深了，早点休息。"
        case ..<11: return "早上好，今天想先完成什么？"
        case ..<14: return "中午好，先看看待办。"
        case ..<19: return "下午好，保持节奏。"
        default: return "晚上好，收个尾。"
        }
    }

    private func stat(_ title: String, _ icon: String, _ value: String, tint: Color = .accentColor, detail: String = "") -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .labelStyle(TintedIconLabel(tint: tint))
            Text(value)
                .font(.title.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func checkinStat(_ checkins: [Checkin], _ clock: WorkbenchClock) -> some View {
        switch Summaries.summarizeCheckins(checkins, clock: clock) {
        case .working(let first, let worked):
            stat("工作中", "clock", Format.duration(worked), detail: "上班 \(Format.time(first))")
        case .finished(let first, let last, let worked):
            stat("已下班", "clock", Format.duration(worked), detail: "\(Format.time(first)) – \(Format.time(last))")
        case .none:
            stat("今天还没开始打卡", "clock", "—")
        }
    }
}

struct ResourceRef: Identifiable {
    let task: WorkTask
    let resource: TaskResource
    var id: String { resource.id }
}

/// 图标单独着色，文字保持次要颜色。
struct TintedIconLabel: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}
#endif
