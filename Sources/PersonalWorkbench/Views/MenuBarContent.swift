#if os(macOS)
import AppKit
import SwiftUI
import WorkbenchCore

/// 菜单栏图标的下拉菜单：番茄钟状态和开关、打卡状态和上 / 下班打卡、打开主窗口、退出。
/// 这是唯一的“退出”入口——关窗口只是关掉界面，计时继续。
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let pomodoro = model.pomodoro
        let workbench = model.workbench
        let _ = model.heartbeat  // 每 30 秒刷新一次“已工作”时长
        let summary = Summaries.summarizeCheckins(workbench.live.checkins, clock: workbench.clock)

        Button("打开个人工作台") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Divider()
        Text("\(PomodoroTimer.phaseLabel(pomodoro.phase)) \(Format.clock(pomodoro.remaining))\(pomodoro.running ? "" : "（未开始）")")
        Button("\(pomodoro.actionLabel)\(PomodoroTimer.phaseLabel(pomodoro.phase))") { pomodoro.toggle() }
        Divider()
        switch summary {
        case .working(let first, let worked):
            Text("工作中 · 上班 \(Format.time(first)) · 已工作 \(Format.duration(worked))")
            Button("下班打卡") { workbench.clockOut() }
        case .finished(_, _, let worked):
            Text("已下班 · 今天 \(Format.duration(worked))")
            Button("上班打卡") { workbench.clockIn() }
        case .none:
            Text("今天还没开始打卡")
            Button("上班打卡") { workbench.clockIn() }
        }
        Divider()
        Button("退出个人工作台") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
#endif
