#if os(macOS)
import Foundation
import UserNotifications
import WorkbenchCore

/// 番茄钟到点的系统通知（应用在后台时用）。带一个“开始休息 / 开始专注”按钮：
/// 点按钮直接开始下一阶段、不打开窗口；点通知本体才打开窗口。
/// 按钮文字随方向不同，所以注册两个类别。只有通知样式为“提醒”时 macOS 才显示按钮（Info.plist 默认设为提醒）。
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let actionStartNext = "start-next"
    nonisolated static let categoryToBreak = "pomodoro.toBreak"
    nonisolated static let categoryToFocus = "pomodoro.toFocus"
    nonisolated static let phaseKey = "phase"

    var onStartNext: (@MainActor (PomodoroPhase) -> Void)?
    var onOpen: (@MainActor () -> Void)?

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryToBreak,
                                   actions: [UNNotificationAction(identifier: Self.actionStartNext, title: "开始休息", options: [])],
                                   intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.categoryToFocus,
                                   actions: [UNNotificationAction(identifier: Self.actionStartNext, title: "开始专注", options: [])],
                                   intentIdentifiers: [], options: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(_ completed: PhaseCompleted) {
        let text = completed.describe()
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = completed.next == .focus ? Self.categoryToFocus : Self.categoryToBreak
        content.userInfo = [Self.phaseKey: PomodoroTimer.phaseToken(completed.next)]
        let request = UNNotificationRequest(identifier: "pomodoro", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let phase = response.notification.request.content.userInfo[Self.phaseKey] as? String
        await MainActor.run {
            // 通知中心里可能还留着旧通知：只有番茄钟确实停在这个阶段时才开始（由 onStartNext 检查）
            if action == Self.actionStartNext, let next = PomodoroTimer.parsePhaseToken(phase) {
                onStartNext?(next)
            } else if action == UNNotificationDefaultActionIdentifier {
                onOpen?()
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
#endif
