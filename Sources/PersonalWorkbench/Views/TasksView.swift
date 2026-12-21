#if os(macOS)
import SwiftUI
import WorkbenchCore

struct TasksView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", todo = "待办", doing = "进行中", done = "已完成"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var filter: Filter = .all
    @State private var keyword = ""

    var body: some View {
        let all = model.workbench.live.tasks
        let unfinished = all.filter { $0.status != TaskStatuses.done }.count
        let items = Summaries.sortTasks(all.filter { matches($0) })

        Page(title: "任务", subtitle: "共 \(all.count) 项 · 未完成 \(unfinished) 项") {
            Button("新建任务", systemImage: "plus") { model.editor = .newTask }
                .buttonStyle(.borderedProminent)
        } content: {
            HStack(spacing: 12) {
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField("搜索标题、描述或资源", text: $keyword)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
            }
            if items.isEmpty {
                EmptyNote(text: emptyText(total: all.count))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(items) { TaskRow(task: $0) }
                }
            }
        }
    }

    private func matches(_ task: WorkTask) -> Bool {
        switch filter {
        case .all: break
        case .todo: guard task.status == TaskStatuses.todo else { return false }
        case .doing: guard task.status == TaskStatuses.doing else { return false }
        case .done: guard task.status == TaskStatuses.done else { return false }
        }
        let word = keyword.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return true }
        return task.title.localizedCaseInsensitiveContains(word)
            || task.description.localizedCaseInsensitiveContains(word)
            || task.resources.contains { $0.title.localizedCaseInsensitiveContains(word) || $0.target.localizedCaseInsensitiveContains(word) }
    }

    private func emptyText(total: Int) -> String {
        if !keyword.trimmingCharacters(in: .whitespaces).isEmpty { return "没有找到匹配的任务。" }
        switch filter {
        case .all: return total == 0 ? "还没有任务，先新建一个吧。" : "没有任务。"
        case .todo: return "没有待办任务。"
        case .doing: return "没有进行中的任务。"
        case .done: return "还没有完成的任务。"
        }
    }
}
#endif
