#if os(macOS)
import SwiftUI
import WorkbenchCore

/// 任务卡片：[优先级色条][完成][标题 / 描述 / 状态 · 优先级 · DDL / 资源][操作]
struct TaskRow: View {
    @Environment(AppModel.self) private var model
    let task: WorkTask

    private var done: Bool { task.status == TaskStatuses.done }

    var body: some View {
        let clock = model.workbench.clock
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Style.priorityColor(task.priority))
                .frame(width: 3)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 2)

            Button {
                withAnimation(.snappy) { model.workbench.toggleTaskDone(task.id) }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(done ? "取消完成" : "标记完成")

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.body.weight(.semibold))
                    .strikethrough(done)
                    .foregroundStyle(done ? Color.secondary : Color.primary)
                if !task.description.isEmpty {
                    Text(task.description).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(Format.statusLabel(task.status))
                    Text("·")
                    Text("优先级 \(Format.priorityLabel(task.priority))")
                    Label(Format.dueLabel(task.dueAt, done: done, clock: clock), systemImage: "calendar")
                        .foregroundStyle(dueColor(clock))
                        .padding(.leading, 6)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if !task.resources.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(task.resources) { resource in
                            ResourceChip(resource: resource, task: task)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 8)

            HStack(spacing: 2) {
                if task.status == TaskStatuses.todo {
                    iconButton("play", "开始（标记为进行中）") { model.workbench.startTask(task.id) }
                }
                if task.resources.contains(where: { model.canOpen($0) }) {
                    iconButton("arrow.up.forward.app", "打开全部资源") {
                        for resource in task.resources where model.canOpen(resource) { model.open(resource, of: task) }
                    }
                }
                iconButton("pencil", "编辑") { model.editor = .editTask(task) }
                iconButton("trash", "删除") {
                    if Panels.confirm("删除任务「\(task.title)」？", "关联的专注记录会保留。", confirm: "删除", destructive: true) {
                        model.workbench.deleteTask(task.id)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card(padding: 12)
    }

    private func dueColor(_ clock: WorkbenchClock) -> Color {
        if Summaries.isOverdue(task, clock: clock) { return .red }
        if !done, Summaries.isDueSoon(task.dueAt, clock: clock, days: 2) { return .orange }
        return .secondary
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// 资源小标签：点一下打开。别的电脑上添加的文件 / 应用显示为不可用。
struct ResourceChip: View {
    @Environment(AppModel.self) private var model
    let resource: TaskResource
    let task: WorkTask

    var body: some View {
        let available = model.canOpen(resource)
        Button {
            model.open(resource, of: task)
        } label: {
            Label(resource.title, systemImage: Style.resourceIcon(resource.kind))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!available)
        .help(available ? resource.target : "在另一台电脑上添加，路径只在那台电脑有效")
    }
}
#endif
