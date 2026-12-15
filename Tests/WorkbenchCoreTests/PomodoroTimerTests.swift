import Foundation
import Testing
@testable import WorkbenchCore

@MainActor @Suite struct PomodoroTimerTests {
    let clock = FakeClock()
    let timer: PomodoroTimer
    final class Log { var phases: [PhaseCompleted] = []; var focus: [FocusCompleted] = [] }
    let log = Log()

    init() {
        timer = PomodoroTimer(clock: clock)
        let log = self.log
        timer.onPhaseCompleted = { log.phases.append($0) }
        timer.onFocusCompleted = { log.focus.append($0) }
    }

    private func run(_ seconds: Double) {
        var s = 0.0
        while s < seconds {
            clock.advance(seconds: 0.25)
            timer.tick()
            s += 0.25
        }
    }

    @Test func focusRunsOutRecordsASessionAndMovesToAShortBreak() {
        timer.selectedTaskId = "t1"
        timer.toggle()
        run(25 * 60)
        #expect(log.focus.count == 1)
        #expect(log.focus.first?.taskId == "t1")
        #expect(log.focus.first?.startedAt == "2026-11-01T01:00:00.000Z")
        #expect(log.phases == [PhaseCompleted(finished: .focus, next: .shortBreak, nextMinutes: 5)])
        let text = log.phases[0].describe()
        #expect(text.title == "专注完成" && text.body == "辛苦了，接下来短休息 5 分钟。" && text.actionLabel == "开始休息")
        #expect(timer.phase == .shortBreak)
        #expect(!timer.running)
    }

    @Test func everyFourthFocusIsFollowedByALongBreak() {
        for i in 0..<4 {
            timer.toggle()
            run(Double(timer.totalSeconds))
            if i < 3 {
                timer.toggle()
                run(Double(timer.totalSeconds))
            }
        }
        #expect(timer.phase == .longBreak)
        #expect(log.focus.count == 4)
    }

    @Test func pausingKeepsTheRemainingTimeAndResumingContinuesFromIt() {
        timer.toggle()
        run(60)
        timer.toggle()
        #expect(timer.isPaused)
        #expect(timer.actionLabel == "继续")
        clock.advance(seconds: 3600)  // 暂停期间时间照常流逝
        timer.tick()
        #expect(timer.remaining == 24 * 60)
        timer.toggle()
        #expect(timer.actionLabel == "暂停")
        run(24 * 60)
        #expect(log.phases.count == 1)
    }

    @Test func skipAndResetNeverRaiseACompletion() {
        timer.toggle()
        run(10)
        timer.skip()
        timer.toggle()
        timer.reset()
        #expect(log.phases.isEmpty)
        #expect(log.focus.isEmpty)
    }

    @Test func aStaleNotificationButtonCannotStartTheWrongPhaseOrPauseARunningOne() {
        #expect(!timer.startIfStopped(at: .shortBreak))
        #expect(timer.startIfStopped(at: .focus))
        #expect(!timer.startIfStopped(at: .focus))
        #expect(timer.running)
    }

    @Test func settingsAreClampedSavedAndReloaded() {
        final class Store { var values: [String: String] = [:] }
        let store = Store()
        let saving = PomodoroTimer(clock: clock, loadSetting: { store.values[$0] }, saveSetting: { store.values[$0] = $1 })
        saving.updateSettings(PomodoroSettings(focusMinutes: 0, shortBreakMinutes: 300, longBreakMinutes: 10))
        #expect(saving.settings == PomodoroSettings(focusMinutes: 1, shortBreakMinutes: 180, longBreakMinutes: 10))
        let reloaded = PomodoroTimer(clock: clock, loadSetting: { store.values[$0] })
        #expect(reloaded.settings == saving.settings)
        #expect(reloaded.remaining == 60)
    }

    @Test func settingsWrittenByTheWindowsAppAreReadable() {
        let reloaded = PomodoroTimer(clock: clock, loadSetting: { _ in #"{"FocusMinutes":50,"ShortBreakMinutes":10,"LongBreakMinutes":20}"# })
        #expect(reloaded.settings == PomodoroSettings(focusMinutes: 50, shortBreakMinutes: 10, longBreakMinutes: 20))
    }
}
