#if os(macOS)
import Foundation
import UserNotifications
import WorkbenchCore

/// 番茄钟到点的系统通知（前台、后台都用；用户要求在通知里选择，不弹应用内窗口）。带一个“开始休息 / 开始专注”按钮：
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

    /// 发送通知；completion 回报是否真的能显示（没授权 / 关掉了通知时为 false，调用方退回应用内提醒，
    /// 否则这次到点用户什么都看不到）。
    func send(_ completed: PhaseCompleted, completion: @escaping @MainActor (Bool) -> Void) {
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            guard allowed, settings.alertSetting == .enabled else {
                completion(false)
                return
            }
            do {
                try await UNUserNotificationCenter.current().add(request(for: completed))
                completion(true)
            } catch {
                completion(false)
            }
        }
    }

    private func request(for completed: PhaseCompleted) -> UNNotificationRequest {
        let text = completed.describe()
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = completed.next == .focus ? Self.categoryToFocus : Self.categoryToBreak
        content.userInfo = [Self.phaseKey: PomodoroTimer.phaseToken(completed.next)]
        // 每次用新的 identifier：同一个 identifier 会替换掉通知中心里的旧通知，前台时可能不再弹出横幅
        return UNNotificationRequest(identifier: "pomodoro-\(UUID().uuidString)", content: content, trigger: nil)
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

    /// 应用在前台时也照常显示通知（默认前台不显示）。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
#endif
