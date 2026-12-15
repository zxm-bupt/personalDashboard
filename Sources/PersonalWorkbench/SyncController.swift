#if os(macOS)
import AppKit
import Foundation
import Observation
import WorkbenchCore

/// 自动同步的调度，时机和 Windows 版相同：启动时一次、每 60 秒一次、应用回到前台时一次（10 秒内同步过则跳过）、
/// 本地记录变化 5 秒后一次。批量删除被拒绝后暂停自动同步，直到手动同步一次。
@MainActor @Observable
final class SyncController {
    enum Phase: Equatable { case idle, syncing, error, paused }

    private(set) var phase: Phase = .idle
    private(set) var message = ""
    private(set) var config: SyncConfigView

    @ObservationIgnored let settings: SyncSettings
    @ObservationIgnored private let workbench: WorkbenchService
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    init(workbench: WorkbenchService, repository: WorkbenchRepository, tokens: SyncTokenStore) {
        self.workbench = workbench
        settings = SyncSettings(repository: repository, tokens: tokens)
        config = settings.view()
        message = config.configured ? lastSyncText : "未配置同步"
    }

    private var lastSyncText: String {
        workbench.state.sync.lastSyncAt.map { "上次同步 \(Format.time($0))" } ?? "尚未同步"
    }

    func start() {
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await self?.syncNow(manual: false)
            }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.appActivated() }
        }
        Task { await syncNow(manual: false) }
    }

    /// 本地记录变了：5 秒后推送（期间再变就重新计时）。
    func localChanged() {
        guard config.configured else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.syncNow(manual: false)
        }
    }

    private func appActivated() {
        guard Date().timeIntervalSince(lastAttempt) >= 10 else { return }
        Task { await syncNow(manual: false) }
    }

    /// 手动同步总是执行（也会解除批量删除导致的暂停）；自动同步在未配置或暂停时跳过。
    @discardableResult
    func syncNow(manual: Bool) async -> SyncOutcome? {
        guard config.configured else {
            if manual { message = "未配置同步" }
            return nil
        }
        guard !running, manual || !paused else { return nil }
        guard let url = settings.serverUrl, let ca = settings.caPem, let token = settings.token else {
            phase = .error
            message = "钥匙串里没有令牌，请在设置里重新填写"
            return nil
        }

        running = true
        lastAttempt = Date()
        phase = .syncing
        message = "正在同步…"
        defer { running = false }
        do {
            let transport = try PinnedHTTPSTransport(serverUrl: url, caPem: ca, token: token)
            defer { transport.close() }
            let workbench = self.workbench
            let engine = SyncEngine(
                transport: transport,
                getState: { workbench.state },
                update: { workbench.apply($0) },
                confirmRemovals: { count in
                    Panels.confirm("批量删除确认",
                                   "这次同步会删除本机 \(count) 条记录（是在另一台设备上删掉的）。\n\n继续同步吗？选择“取消”会保留这些记录，并暂停自动同步。",
                                   confirm: "继续同步", destructive: true)
                })
            let outcome = try await engine.run()
            if case .paused(let pending) = outcome {
                paused = true
                phase = .paused
                message = "有 \(pending) 条删除等待确认，自动同步已暂停"
            } else {
                paused = false
                phase = .idle
                message = lastSyncText
            }
            return outcome
        } catch {
            phase = .error
            message = (error as? LocalizedError)?.errorDescription ?? "同步失败"
            return nil
        }
    }

    /// 保存配置。服务器地址变了就清空同步游标，从头同步（旧服务器上的历史不能带过来）。
    func save(serverUrl: String, token: String, caPem: String) throws {
        let previous = settings.serverUrl
        try settings.save(serverUrl: serverUrl, token: token, caPem: caPem)
        if settings.serverUrl != previous {
            workbench.apply { state in
                var next = state
                next.sync.cursor = nil
                next.sync.pushedUntil = nil
                next.sync.serverId = nil
                next.sync.lastSyncAt = nil
                return next
            }
        }
        paused = false
        config = settings.view()
        Task { await syncNow(manual: true) }
    }

    /// 用界面上填的值试连（留空的令牌 / 证书用已保存的），不保存。
    func test(serverUrl: String, token: String, caPem: String) async throws {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let ca = caPem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let useToken = token.isEmpty ? settings.token : token else { throw SyncError("请填写令牌") }
        guard let useCa = ca.isEmpty ? settings.caPem : ca else { throw SyncError("请粘贴 CA 证书") }
        let transport = try PinnedHTTPSTransport(serverUrl: serverUrl, caPem: useCa, token: useToken)
        defer { transport.close() }
        _ = try await transport.ping()
    }

    func clear() throws {
        try settings.clear()
        config = settings.view()
        phase = .idle
        message = "未配置同步"
    }
}
#endif
