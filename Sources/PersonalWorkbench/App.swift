#if os(macOS)
import AppKit
import SwiftUI
import WorkbenchCore

struct PersonalWorkbenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("个人工作台", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建任务") { model.editor = .newTask }
                    .keyboardShortcut("n")
                Button("补卡") { model.editor = .newCheckin }
            }
        }

        // 菜单栏图标：用 SF Symbol，系统自动按明暗菜单栏反色；旁边不显示文字
        MenuBarExtra {
            MenuBarContent()
                .environment(model)
        } label: {
            Image(systemName: "checkmark.circle")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 关闭窗口不退出：番茄钟、打卡计时和同步继续在菜单栏里跑。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 点击程序坞图标时把关掉的窗口重新打开。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { AppModel.shared.showMainWindow() }
        return true
    }
}
#endif
