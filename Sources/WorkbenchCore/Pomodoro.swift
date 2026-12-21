import Foundation
import Observation

public enum PomodoroPhase: String, Sendable, CaseIterable {
    case focus, shortBreak, longBreak
}

public struct PomodoroSettings: Equatable, Sendable {
    public var focusMinutes: Int, shortBreakMinutes: Int, longBreakMinutes: Int
    public init(focusMinutes: Int = 25, shortBreakMinutes: Int = 5, longBreakMinutes: Int = 15) {
        self.focusMinutes = focusMinutes; self.shortBreakMinutes = shortBreakMinutes; self.longBreakMinutes = longBreakMinutes
    }

    /// 存进 settings 表的 JSON，字段名和 Windows 版（PomodoroSettings 记录序列化）相同。
    var json: String {
        JSON.serialize(.object(JSONObject([("FocusMinutes", .number(Double(focusMinutes))),
                                           ("ShortBreakMinutes", .number(Double(shortBreakMinutes))),
                                           ("LongBreakMinutes", .number(Double(longBreakMinutes)))])))
    }

    static func load(_ json: String?) -> PomodoroSettings {
        guard let json, let o = (try? JSON.parse(json))?.objectValue else { return PomodoroSettings() }
        func int(_ key: String, _ fallback: Int) -> Int {
            if case .number(let n)? = o[key], n == n.rounded(), n >= 1 { return Int(n) }
            return fallback
        }
        return PomodoroSettings(focusMinutes: int("FocusMinutes", 25), shortBreakMinutes: int("ShortBreakMinutes", 5),
                                longBreakMinutes: int("LongBreakMinutes", 15))
    }
}

/// 一个阶段自然走完（不是跳过或重置）时的信息，用来弹出提醒。
public struct PhaseCompleted: Equatable, Sendable {
    public var finished: PomodoroPhase
    public var next: PomodoroPhase
    public var nextMinutes: Int
    public init(finished: PomodoroPhase, next: PomodoroPhase, nextMinutes: Int) {
        self.finished = finished; self.next = next; self.nextMinutes = nextMinutes
    }

    /// 提醒文案，应用内弹窗和系统通知共用，保证两边说法一致。
    public func describe() -> (title: String, body: String, actionLabel: String) {
        finished == .focus
            ? ("专注完成", "辛苦了，接下来\(PomodoroTimer.phaseLabel(next)) \(nextMinutes) 分钟。", "开始休息")
            : ("休息结束", "准备开始下一个番茄，专注 \(nextMinutes) 分钟。", "开始专注")
    }
}

public struct FocusCompleted: Equatable, Sendable {
    public var taskId: String?
    public var startedAt: String
    public var endedAt: String
    public init(taskId: String?, startedAt: String, endedAt: String) {
        self.taskId = taskId; self.startedAt = startedAt; self.endedAt = endedAt
    }
}

/// 番茄钟状态机，对应 Windows 版 PomodoroTimer.cs。由界面定时（约 250ms）调用 tick()。
/// 结束时间按绝对时刻记录，所以计时器被系统暂停一会儿也不会走慢。
@MainActor @Observable
public final class PomodoroTimer {
    public nonisolated static let focusNote = "番茄钟"
    nonisolated static let settingsKey = "pomodoro_settings"

    @ObservationIgnored private let clock: WorkbenchClock
    @ObservationIgnored private let saveSetting: ((String, String?) -> Void)?
    @ObservationIgnored private var endAtMs: Int64?
    @ObservationIgnored private var focusStartedAtMs: Int64?
    @ObservationIgnored private var focusTaskId: String?

    public private(set) var settings: PomodoroSettings
    public private(set) var phase: PomodoroPhase = .focus
    /// 剩余秒数
    public private(set) var remaining: Int
    public private(set) var running = false
    public private(set) var completedSessions = 0
    /// 开始专注时要关联的任务（专注进行中不能改）。
    public var selectedTaskId: String?
    /// 专注开始后锁定关联任务（单独存一份让 SwiftUI 能观察到）
    public private(set) var focusLocked = false

    /// 专注阶段自然完成，需要记一条专注记录。
    @ObservationIgnored public var onFocusCompleted: ((FocusCompleted) -> Void)?
    /// 任意阶段自然完成（跳过和重置不会触发）。
    @ObservationIgnored public var onPhaseCompleted: ((PhaseCompleted) -> Void)?
    /// 开始专注前，要先结束其他正在进行的专注计时。
    @ObservationIgnored public var onStartingFocus: (() -> Void)?

    public init(clock: WorkbenchClock, loadSetting: ((String) -> String?)? = nil, saveSetting: ((String, String?) -> Void)? = nil) {
        self.clock = clock
        self.saveSetting = saveSetting
        let loaded = PomodoroSettings.load(loadSetting?(Self.settingsKey))
        settings = loaded
        remaining = Self.duration(.focus, loaded)
    }

    public var totalSeconds: Int { Self.duration(phase, settings) }
    public var isPaused: Bool { !running && remaining < totalSeconds && remaining > 0 }
    /// 主按钮和菜单栏共用的动作文字。
    public var actionLabel: String { running ? "暂停" : isPaused ? "继续" : "开始" }
    public var progress: Double { totalSeconds > 0 ? min(max(1 - Double(remaining) / Double(totalSeconds), 0), 1) : 0 }

    public nonisolated static func phaseLabel(_ phase: PomodoroPhase) -> String {
        switch phase {
        case .focus: "专注"
        case .shortBreak: "短休息"
        case .longBreak: "长休息"
        }
    }

    public nonisolated static func phaseToken(_ phase: PomodoroPhase) -> String { phase.rawValue }
    public nonisolated static func parsePhaseToken(_ token: String?) -> PomodoroPhase? { token.flatMap(PomodoroPhase.init(rawValue:)) }

    private nonisolated static func duration(_ phase: PomodoroPhase, _ s: PomodoroSettings) -> Int {
        switch phase {
        case .focus: s.focusMinutes * 60
        case .shortBreak: s.shortBreakMinutes * 60
        case .longBreak: s.longBreakMinutes * 60
        }
    }

    private func secondsUntil(_ endAt: Int64) -> Int {
        let left = endAt - clock.nowMs
        return max(0, Int((Double(left) / 1000).rounded(.up)))
    }

    public func tick() {
        guard running, let endAt = endAtMs else { return }
        let next = secondsUntil(endAt)
        if next != remaining { remaining = next }
        if next <= 0 { completePhase() }
    }

    private func completePhase() {
        let now = clock.nowMs
        let finished = phase
        let nextPhase: PomodoroPhase
        if phase == .focus {
            let startedAt = focusStartedAtMs ?? now - Int64(Self.duration(.focus, settings)) * 1000
            onFocusCompleted?(FocusCompleted(taskId: focusTaskId, startedAt: Iso.format(ms: startedAt), endedAt: Iso.format(ms: now)))
            completedSessions += 1
            nextPhase = completedSessions % 4 == 0 ? .longBreak : .shortBreak
        } else {
            nextPhase = .focus
        }
        phase = nextPhase
        remaining = Self.duration(nextPhase, settings)
        running = false
        clearRun()
        onPhaseCompleted?(PhaseCompleted(finished: finished, next: nextPhase, nextMinutes: Self.duration(nextPhase, settings) / 60))
    }

    private func clearRun() {
        endAtMs = nil
        focusStartedAtMs = nil
        focusTaskId = nil
        focusLocked = false
    }

    /// 开始 / 暂停 / 继续
    public func toggle() {
        if running {
            if let endAt = endAtMs { remaining = secondsUntil(endAt) }
            endAtMs = nil
            running = false
            return
        }
        let nextRemaining = remaining <= 0 ? Self.duration(phase, settings) : remaining
        if phase == .focus {
            onStartingFocus?()
            if focusStartedAtMs == nil {
                focusStartedAtMs = clock.nowMs
                focusTaskId = (selectedTaskId?.isEmpty ?? true) ? nil : selectedTaskId
                focusLocked = true
            }
        }
        remaining = nextRemaining
        endAtMs = clock.nowMs + Int64(nextRemaining) * 1000
        running = true
    }

    /// 只有番茄钟确实停在这个阶段时才开始：通知中心里的旧通知点了不会开错阶段，也不会把计时暂停。
    @discardableResult
    public func startIfStopped(at phase: PomodoroPhase) -> Bool {
        guard self.phase == phase, !running else { return false }
        toggle()
        return true
    }

    public func reset() {
        running = false
        clearRun()
        remaining = Self.duration(phase, settings)
    }

    public func skip() {
        running = false
        clearRun()
        phase = phase == .focus ? (completedSessions % 4 == 3 ? .longBreak : .shortBreak) : .focus
        remaining = Self.duration(phase, settings)
    }

    public func updateSettings(_ new: PomodoroSettings) {
        func clamp(_ v: Int) -> Int { min(max(v, 1), 180) }
        let next = PomodoroSettings(focusMinutes: clamp(new.focusMinutes), shortBreakMinutes: clamp(new.shortBreakMinutes),
                                    longBreakMinutes: clamp(new.longBreakMinutes))
        guard next != settings else { return }
        settings = next
        saveSetting?(Self.settingsKey, next.json)
        if !running {
            remaining = Self.duration(phase, next)
            clearRun()
        }
    }
}
