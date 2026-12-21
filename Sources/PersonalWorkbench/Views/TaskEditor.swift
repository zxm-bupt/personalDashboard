#if os(macOS)
import SwiftUI
import WorkbenchCore

/// 新建 / 编辑任务。DDL 用系统的日期时间选择器；资源可以是网页、文件或应用（文件和应用用“选择…”挑）。
struct TaskEditor: View {
    struct ResourceDraft: Identifiable {
        let id = UUID()
        var existingId: String?
        var kind = ResourceKinds.url
        var title = ""
        var target = ""
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: WorkTask?

    @State private var title = ""
    @State private var description = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var priority = Priorities.medium
    @State private var resources: [ResourceDraft] = []
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(task == nil ? "新建任务" : "编辑任务")
                .font(.title2.weight(.semibold))
                .padding([.horizontal, .top], 20)

            Form {
                TextField("标题", text: $title, prompt: Text("要做什么"))
                TextField("描述", text: $description, prompt: Text("补充说明（可选）"), axis: .vertical)
                    .lineLimit(2...5)
                Toggle("设置 DDL", isOn: $hasDue)
                if hasDue {
                    DatePicker("DDL", selection: $due, displayedComponents: [.date, .hourAndMinute])
                }
                Picker("重要程度", selection: $priority) {
                    ForEach(Priorities.all, id: \.self) { Text(Format.priorityLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)

                Section {
                    ForEach($resources) { $resource in
                        HStack(spacing: 8) {
                            Picker("类型", selection: $resource.kind) {
                                Text("网页链接").tag(ResourceKinds.url)
                                Text("文件").tag(ResourceKinds.file)
                                Text("应用").tag(ResourceKinds.app)
                            }
                            .labelsHidden()
                            .frame(width: 100)
                            TextField("名称", text: $resource.title, prompt: Text("名称"))
                                .labelsHidden()
                                .frame(width: 130)
                            TextField("地址", text: $resource.target,
                                      prompt: Text(resource.kind == ResourceKinds.url ? "https://…" : "点“选择…”挑一个文件或应用"))
                                .labelsHidden()
                            if resource.kind != ResourceKinds.url {
                                Button("选择…") {
                                    if let path = Panels.pickResource(kind: resource.kind) {
                                        resource.target = path
                                        if resource.title.isEmpty {
                                            resource.title = FileManager.default.displayName(atPath: path)
                                        }
                                    }
                                }
                            }
                            Button {
                                resources.removeAll { $0.id == resource.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("移除这条资源")
                        }
                    }
                    Button("添加资源", systemImage: "plus") { resources.append(ResourceDraft()) }
                } header: {
                    Text("资源")
                } footer: {
                    Text("网页在浏览器打开，文件和应用用默认方式打开。").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Text(error).foregroundStyle(.red).font(.callout)
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(task == nil ? "创建" : "保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
        .frame(width: 620)
        .frame(minHeight: 460)
        .onAppear { load() }
    }

    private func load() {
        guard let task else {
            due = defaultDue()
            return
        }
        title = task.title
        description = task.description
        priority = task.priority
        if let dueAt = task.dueAt {
            hasDue = true
            due = Date(timeIntervalSince1970: Double(Iso.ms(dueAt)) / 1000)
        } else {
            due = defaultDue()
        }
        resources = task.resources.map { ResourceDraft(existingId: $0.id, kind: $0.kind, title: $0.title, target: $0.target) }
    }

    /// 默认 DDL：今天 18:00
    private func defaultDue() -> Date {
        let today = DateKeys.today(model.workbench.clock)
        return DateKeys.combine(today, "18:00").map { Date(timeIntervalSince1970: Double(Iso.ms($0)) / 1000) } ?? Date()
    }

    private func save() {
        var inputs: [ResourceInput] = []
        for draft in resources {
            let name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var target = draft.target.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty && target.isEmpty { continue }
            guard !name.isEmpty, !target.isEmpty else {
                error = "资源的名称和地址都要填写。"
                return
            }
            if draft.kind == ResourceKinds.url {
                target = Summaries.normalizeUrl(target)
                guard !target.isEmpty else {
                    error = "「\(name)」不是有效的网页地址。"
                    return
                }
            }
            inputs.append(ResourceInput(id: draft.existingId, kind: draft.kind, title: name, target: target))
        }

        // DDL 精确到分钟：本地日期 + HH:mm，和另外两端一样
        var dueAt: String?
        if hasDue {
            let ms = Int64(due.timeIntervalSince1970 * 1000)
            let fields = TimeZone.current.localFields(ms)
            dueAt = DateKeys.combine(DateKeys.of(ms: ms), String(format: "%02ld:%02ld", fields.hour, fields.minute))
        }

        let input = TaskInput(title: title, description: description, dueAt: dueAt, priority: priority, resources: inputs)
        if let task {
            model.workbench.updateTask(task.id, input)
        } else {
            model.workbench.createTask(input)
        }
        dismiss()
    }
}
#endif
