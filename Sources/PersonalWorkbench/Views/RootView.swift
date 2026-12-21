#if os(macOS)
import SwiftUI
import WorkbenchCore

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard, tasks, time, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: "仪表盘"
        case .tasks: "任务"
        case .time: "时间"
        case .settings: "设置"
        }
    }
    var icon: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .tasks: "checklist"
        case .time: "clock"
        case .settings: "gearshape"
        }
    }
}

/// 主窗口：系统原生的侧栏（可以收起），右边是当前页面。
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @SceneStorage("sidebar") private var selection: SidebarItem = .dashboard

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding(get: { selection }, set: { if let item = $0 { selection = item } })) {
                Section {
                    ForEach([SidebarItem.dashboard, .tasks, .time]) { item in
                        Label(item.title, systemImage: item.icon).tag(item)
                    }
                }
                Section {
                    Label(SidebarItem.settings.title, systemImage: SidebarItem.settings.icon).tag(SidebarItem.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
            .safeAreaInset(edge: .bottom) { SyncStatusFooter() }
        } detail: {
            switch selection {
            case .dashboard: DashboardView()
            case .tasks: TasksView()
            case .time: TimeView()
            case .settings: SettingsView()
            }
        }
        .onAppear {
            // 记下“打开主窗口”的动作：菜单栏、程序坞、通知都用它把关掉的窗口重新打开
            let openWindow = self.openWindow
            model.openMainWindow = { openWindow(id: "main") }
        }
        .sheet(item: $model.editor) { editor in
            switch editor {
            case .newTask: TaskEditor(task: nil)
            case .editTask(let task): TaskEditor(task: task)
            case .newCheckin: CheckinEditor(checkin: nil)
            case .editCheckin(let checkin): CheckinEditor(checkin: checkin)
            }
        }
        .alert(
            model.pendingAlert?.describe().title ?? "",
            isPresented: Binding(get: { model.pendingAlert != nil }, set: { if !$0 { model.pendingAlert = nil } }),
            presenting: model.pendingAlert
        ) { completed in
            Button(completed.describe().actionLabel) { model.startNextPhase(completed.next) }
                .keyboardShortcut(.defaultAction)
            Button("稍后", role: .cancel) { model.pendingAlert = nil }
        } message: { completed in
            Text(completed.describe().body)
        }
    }
}

/// 侧栏底部：同步状态 + 立即同步 + 版本号。
private struct SyncStatusFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                if model.sync.phase == .syncing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: statusIcon).foregroundStyle(statusColor)
                }
                Text(model.sync.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.sync.config.configured {
                    Button {
                        Task { await model.sync.syncNow(manual: true) }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderless)
                    .help("立即同步（也会解除批量删除导致的暂停）")
                    .disabled(model.sync.phase == .syncing)
                }
            }
            Text("版本 \(model.version)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var statusIcon: String {
        switch model.sync.phase {
        case .error: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        default: model.sync.config.configured ? "checkmark.icloud" : "icloud.slash"
        }
    }

    private var statusColor: Color {
        switch model.sync.phase {
        case .error: .red
        case .paused: .orange
        default: .secondary
        }
    }
}
#endif
