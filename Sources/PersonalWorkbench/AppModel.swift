#if os(macOS)
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchCore

/// 正在打开的编辑窗口（任务 / 补卡）。
enum Editor: Identifiable {
    case newTask
    case editTask(WorkTask)
    case newCheckin
    case editCheckin(Checkin)

    var id: String {
        switch self {
        case .newTask: "new-task"
        case .editTask(let task): "task-\(task.id)"
        case .newCheckin: "new-checkin"
        case .editCheckin(let checkin): "checkin-\(checkin.id)"
        }
    }
}

/// 应用级单例：数据、番茄钟、同步、通知、菜单栏都挂在这里，窗口关掉也一直在。
/// 关闭窗口只是关掉界面（界面占的内存随之释放），计时和同步照常运行；退出只有菜单栏的“退出”。
@MainActor @Observable
final class AppModel {
    static let shared: AppModel = {
        let model = AppModel()
        model.start()
        return model
    }()

    @ObservationIgnored let workbench: WorkbenchService
    @ObservationIgnored let pomodoro: PomodoroTimer
    @ObservationIgnored let sync: SyncController
    @ObservationIgnored let dataDirectory: URL
    @ObservationIgnored private let notifications = NotificationManager()
    @ObservationIgnored var openMainWindow: (@MainActor () -> Void)?
    @ObservationIgnored private var napActivity: NSObjectProtocol?

    var editor: Editor?
    /// 番茄钟阶段走完后的应用内提醒
    var pendingAlert: PhaseCompleted?
    /// 每 30 秒加一，菜单栏读取它来刷新“已工作 X 小时”这类随时间变化的文字
    private(set) var heartbeat = 0
    private(set) var startupError: String?
    private(set) var saveError: String?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // 和旧 Tauri 版同一个目录（app_data_dir = Application Support/<bundle id>），直接沿用原来的数据
        dataDirectory = support.appendingPathComponent("com.personal.workbench", isDirectory: true)

        var repository: SQLiteRepository
        var service: WorkbenchService
        var failure: String?
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            repository = try SQLiteRepository(path: dataDirectory.appendingPathComponent("workbench.sqlite3").path)
            service = try WorkbenchService(repository: repository)
        } catch {
            // 打不开数据库时不崩溃：用内存数据库启动并提示，避免覆盖原来的文件
            failure = "打开数据库失败：\(error)。本次运行的改动不会保存。"
            repository = try! SQLiteRepository(path: ":memory:")
            service = try! WorkbenchService(repository: repository)
        }
        workbench = service
        pomodoro = PomodoroTimer(clock: SystemClock.shared,
                                 loadSetting: { [repository] in repository.getSetting($0) },
                                 saveSetting: { [repository] in repository.setSetting($0, $1) })
        sync = SyncController(workbench: service, repository: repository, tokens: LocalTokenStore(repository: repository))
        startupError = failure
    }

    private func start() {
        let workbench = self.workbench
        pomodoro.onFocusCompleted = { completed in
            workbench.addFocusSession(taskId: completed.taskId, startedAt: completed.startedAt, endedAt: completed.endedAt,
                                      note: PomodoroTimer.focusNote)
        }
        // 开始专注前先结束别的正在进行的计时（同时只有一段）
        pomodoro.onStartingFocus = { workbench.stopTimer() }
        pomodoro.onPhaseCompleted = { [weak self] completed in self?.phaseCompleted(completed) }
        workbench.onChanged = { [weak self] in self?.sync.localChanged() }
        workbench.onSaveError = { [weak self] error in self?.saveError = "保存失败：\(error)" }

        notifications.onStartNext = { [weak self] phase in self?.pomodoro.startIfStopped(at: phase) }
        notifications.onOpen = { [weak self] in self?.showMainWindow() }
        notifications.setUp()

        Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                self.pomodoro.tick()
                self.keepTimerAwake()
                ticks += 1
                if ticks % 120 == 0 { self.heartbeat += 1 }
            }
        }
        sync.start()
    }

    /// 番茄钟运行时关掉 App Nap：窗口关着时系统会大幅推迟定时器，到点提醒会晚很久才出来。
    private func keepTimerAwake() {
        if pomodoro.running, napActivity == nil {
            napActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                               reason: "番茄钟计时")
        } else if !pomodoro.running, let activity = napActivity {
            ProcessInfo.processInfo.endActivity(activity)
            napActivity = nil
        }
    }

    /// 前台（窗口可见、是当前活动应用）弹应用内提醒并响一声；后台发系统通知。两种情况都留着应用内提醒，
    /// 回到窗口时可以一键开始下一阶段。文案都来自 PhaseCompleted.describe()。
    private func phaseCompleted(_ completed: PhaseCompleted) {
        pendingAlert = completed
        if isForeground {
            NSSound(named: "Glass")?.play()
        } else {
            notifications.send(completed)
        }
    }

    var isForeground: Bool {
        guard NSApp.isActive, let window = NSApp.keyWindow else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    func showMainWindow() {
        openMainWindow?()
        NSApp.activate()
    }

    func startNextPhase(_ phase: PomodoroPhase) {
        pendingAlert = nil
        pomodoro.startIfStopped(at: phase)
    }

    func toggleClock() {
        if case .working = Summaries.summarizeCheckins(workbench.live.checkins, clock: workbench.clock) {
            workbench.clockOut()
        } else {
            workbench.clockIn()
        }
    }

    // MARK: - 资源

    /// 打开任务资源。别的电脑上添加的文件 / 应用打不开（路径只在那台电脑有效），也不提示移除；
    /// 本机的文件不存在了，问用户要不要从任务里移除。
    func open(_ resource: TaskResource, of task: WorkTask) {
        if RecordOps.isRemoteResource(resource, localDeviceId: workbench.deviceId) {
            Panels.info("在另一台电脑上添加的资源", "「\(resource.title)」的路径只在添加它的那台电脑上有效。")
            return
        }
        if resource.kind == ResourceKinds.url {
            let normalized = Summaries.normalizeUrl(resource.target)
            guard let url = URL(string: normalized), !normalized.isEmpty else {
                Panels.info("网页地址不正确", resource.target)
                return
            }
            NSWorkspace.shared.open(url)
        } else {
            let path = (resource.target as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else {
                if Panels.confirm("找不到「\(resource.title)」", "\(resource.target) 已经不存在了。要把它从任务里移除吗？",
                                  confirm: "移除", destructive: true) {
                    workbench.removeResources(taskId: task.id, resourceIds: [resource.id])
                }
                return
            }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
        workbench.markResourceOpened(resource.id)
    }

    func canOpen(_ resource: TaskResource) -> Bool {
        !RecordOps.isRemoteResource(resource, localDeviceId: workbench.deviceId)
    }

    // MARK: - 导出

    /// 导出给人看的备份：不含墓碑和本机同步状态，字段和旧版“导出数据”相同。
    func exportBackup() {
        let live = workbench.live
        let json = JSONValue.object(JSONObject([
            ("tasks", .array(live.tasks.map(\.json))),
            ("timeEntries", .array(live.timeEntries.map(\.json))),
            ("checkins", .array(live.checkins.map(\.json))),
            ("lastOpenedResourceId", .optionalString(live.lastOpenedResourceId)),
        ]))
        let today = DateKeys.today(workbench.clock)
        do {
            _ = try Panels.save(JSON.serialize(json), suggestedName: "personal-workbench-\(today).json", type: .json)
        } catch {
            Panels.info("导出失败", error.localizedDescription)
        }
    }

    var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "开发版"
    }
}
#endif
