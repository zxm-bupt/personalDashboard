#if os(macOS)
import AppKit
import SwiftUI
import WorkbenchCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            SyncSection()
            PomodoroSection()
            Section("数据") {
                LabeledContent("数据保存在") {
                    Text(model.dataDirectory.path).font(.callout.monospaced()).textSelection(.enabled)
                }
                HStack {
                    Button("在访达中显示", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.dataDirectory])
                    }
                    Button("导出数据（JSON）", systemImage: "square.and.arrow.up") { model.exportBackup() }
                    Spacer()
                    Button("清空全部数据", systemImage: "trash", role: .destructive) {
                        if Panels.confirm("清空全部数据？", "任务、专注记录和打卡记录都会被删除，并同步到其他设备。", confirm: "清空", destructive: true) {
                            model.workbench.clearAll()
                        }
                    }
                }
                Text("删除只打墓碑，并会同步到其他设备，避免旧数据在下次同步时又出现。").font(.caption).foregroundStyle(.secondary)
            }
            Section("关于") {
                LabeledContent("版本", value: model.version)
                if let error = model.startupError ?? model.saveError {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, alignment: .leading)
        .navigationTitle("设置")
    }
}

private struct SyncSection: View {
    @Environment(AppModel.self) private var model
    @State private var serverUrl = ""
    @State private var token = ""
    @State private var caPem = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        let sync = model.sync
        Section {
            TextField("服务器地址", text: $serverUrl, prompt: Text("https://203.0.113.10:8443"))
            SecureField("令牌", text: $token, prompt: Text(sync.config.hasToken ? "已保存（留空则不修改）" : "至少 32 个字符"))
            VStack(alignment: .leading, spacing: 6) {
                Text("CA 证书（PEM，server/certs/ca.crt 的内容）")
                TextEditor(text: $caPem)
                    .font(.caption.monospaced())
                    .frame(height: 96)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                Text(caHint).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("保存并同步") { run { try sync.save(serverUrl: serverUrl, token: token, caPem: caPem); token = ""; caPem = "" ; return "已保存，正在同步…" } }
                    .buttonStyle(.borderedProminent)
                Button("测试连接") { run { try await sync.test(serverUrl: serverUrl, token: token, caPem: caPem); return "连接成功" } }
                Spacer()
                Button("清除同步配置", role: .destructive) {
                    guard Panels.confirm("清除同步配置？", "本机数据保留，只是不再同步。", confirm: "清除") else { return }
                    run { try sync.clear(); serverUrl = ""; return "已清除同步配置" }
                }
                .disabled(!sync.config.configured && sync.config.serverUrl == nil)
            }
            .disabled(busy)
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Button("在访达中显示同步日志", systemImage: "doc.text.magnifyingglass") {
                if FileManager.default.fileExists(atPath: SyncLog.url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([SyncLog.url])
                } else {
                    message = "还没有同步日志（同步或测试连接一次后生成）"
                }
            }
            .buttonStyle(.link)
        } header: {
            HStack {
                Text("多设备同步")
                Spacer()
                Text(sync.message).font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            Text("几台电脑通过你自己的服务器同步（macOS 和 Windows 版共用）。客户端只信任这里粘贴的 CA 证书，服务器必须是 HTTPS。令牌保存在本机的数据库里（不使用钥匙串），不会同步到其他设备。")
                .foregroundStyle(.secondary)
        }
        .onAppear { serverUrl = sync.config.serverUrl ?? "" }
    }

    private var caHint: String {
        if !caPem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PinnedHTTPSTransport.fingerprint(caPem).map { "指纹 \($0)，请和服务器上 gen-cert.sh 打印的核对" } ?? "没有找到证书"
        }
        guard let saved = model.sync.settings.caPem else { return "还没有保存证书" }
        return "已保存证书（留空则不修改），指纹 \(PinnedHTTPSTransport.fingerprint(saved) ?? "未知")"
    }

    private func run(_ action: @escaping @MainActor () async throws -> String) {
        busy = true
        message = ""
        Task {
            do {
                message = try await action()
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }
}

private struct PomodoroSection: View {
    @Environment(AppModel.self) private var model
    @State private var focus = 25
    @State private var shortBreak = 5
    @State private var longBreak = 15

    var body: some View {
        Section("番茄钟时长") {
            Stepper(value: $focus, in: 1...180) { LabeledContent("专注", value: "\(focus) 分钟") }
            Stepper(value: $shortBreak, in: 1...180) { LabeledContent("短休息", value: "\(shortBreak) 分钟") }
            Stepper(value: $longBreak, in: 1...180) { LabeledContent("长休息", value: "\(longBreak) 分钟") }
            HStack {
                Spacer()
                Button("保存") {
                    model.pomodoro.updateSettings(PomodoroSettings(focusMinutes: focus, shortBreakMinutes: shortBreak, longBreakMinutes: longBreak))
                }
                .disabled(PomodoroSettings(focusMinutes: focus, shortBreakMinutes: shortBreak, longBreakMinutes: longBreak) == model.pomodoro.settings)
            }
        }
        .onAppear {
            let s = model.pomodoro.settings
            focus = s.focusMinutes
            shortBreak = s.shortBreakMinutes
            longBreak = s.longBreakMinutes
        }
    }
}
#endif
