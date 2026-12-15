#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import WorkbenchCore

/// 系统对话框：确认、提示、选择文件、保存文件。都在主线程同步弹出。
@MainActor
enum Panels {
    static func confirm(_ title: String, _ message: String, confirm: String = "确定", destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        let ok = alert.addButton(withTitle: confirm)
        ok.hasDestructiveAction = destructive
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func info(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    /// 选择文件或应用；应用默认从“应用程序”文件夹开始。
    static func pickResource(kind: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = kind == ResourceKinds.file
        panel.allowsMultipleSelection = false
        if kind == ResourceKinds.app {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.title = "选择应用"
        } else {
            panel.title = "选择文件"
        }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    /// 弹出保存对话框并写入文本（CSV 内容开头已带 BOM）。返回保存位置，取消返回 nil。
    static func save(_ text: String, suggestedName: String, type: UTType) throws -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
#endif
