# CLAUDE.md（swiftui 分支）

**这个分支正在把 macOS 版从 Tauri + React 改成原生 SwiftUI。** 新代码在 `Package.swift` / `Sources/` / `Tests/` / `App/` /
`scripts/bundle-app.sh` / `.github/workflows/build-swiftui.yml`；`src/`、`src-tauri/` 等 Tauri 代码在 Mac 上验证通过后删除，
之前不要改它们。整体方案和进度见工作区的 `plan/swiftui-rewrite.md`。下面只写 SwiftUI 版；旧版说明在 main 分支的 CLAUDE.md。

界面文字、注释用中文。最低 macOS 15，不再有网页版。

## 命令

```bash
swift test                     # WorkbenchCore 的测试（macOS 或 Linux）
swift build                    # macOS 上编译整个 App；Linux 上只编译 Core（App 代码在 #if os(macOS) 里）
scripts/bundle-app.sh dist     # macOS：组装 .app + DMG（CI 用）
```

Linux 上需要 Swift 工具链和 sqlite3 头文件；这个工作区的 Linux 机器上：
`. /tmp/swiftenv.sh && swift test $SWIFT_SQLITE_FLAGS`（工具链在 `~/.local/swift`，头文件在 `~/.local/sqlite-dev`，无需 root）。
**App 代码只能在 macOS（CI）上编译**，推到 `swiftui` 分支会触发 `build-swiftui.yml`：测 Core、编 App、打 DMG（artifact）。

## 结构

- `WorkbenchCore`（库，平台无关）：`Models`、`Time`（ISO / 日期键 / 中文格式）、`RecordOps`、`Summaries`、`CheckinExport`、
  `Pomodoro`、`SyncProtocol` / `Merge` / `SyncEngine` / `SyncSettings`、`SQLite` + `Repository`、`WorkbenchService`、`JSON`。
  业务规则从 Windows 版 C# Core 逐条翻译（它又是从旧 TS 版翻译并对过向量的），测试一并移植。
- `PersonalWorkbench`（App）：`App.swift`（Window + MenuBarExtra）、`AppModel`（应用级单例）、`SyncController`、
  `Platform/`（钥匙串、只信任自建 CA 的 HTTPS、系统通知、系统对话框）、`Views/`。

## 必须守住的规则

- **三端一致**：同步协议、冲突规则、规范 JSON、打卡统计、补卡、番茄钟、CSV 导出都和 Windows 版、服务器 `server/src/protocol.ts`
  逐条一致。改规则三边一起改；测试用同一组向量（`Tests/WorkbenchCoreTests/Fixtures/canonical-json-vectors.json`、CSV 期望字符串）。
- **JSON 字符串按 UTF-16 存**（`JSString`）：JS 允许孤立代理项，Swift `String` 存不下；冲突决胜比较的是规范 JSON 的 UTF-16 序列。
  不要用 `JSONSerialization` / `Codable` 处理同步数据，它们的数字和转义格式和 JS 不同。
- **时间**：全部用 Unix 毫秒 `Int64` + `Iso.format`（和 `toISOString()` 一致），日期键用本地时区（`DateKeys`）。
  不用 `DateFormatter` / `ISO8601DateFormatter`，避免区域设置影响。
- **数据直接沿用旧 Tauri 版**：同一个 bundle id、`~/Library/Application Support/com.personal.workbench/workbench.sqlite3`、
  同一套表结构和 settings 键。`SQLiteRepository` 的建表语句和迁移和 `src-tauri/src/lib.rs` 逐字相同；
  新列只能加在新的迁移里、必须可空；settings 写 nil 一律删除键（value 是 NOT NULL）。
- **删除只打墓碑、修改盖 updatedAt**（`RecordOps.updateLive` / `tombstone`），所有修改经过 `WorkbenchService.apply`。
- **打卡两条规则**：实时视角用 `summarizeCheckins`，回顾统计 / 历史 / 导出用 `summarizeCompleted`（没下班的记 0）。
- 关窗口不退出（`applicationShouldTerminateAfterLastWindowClosed` 返回 false），退出只在菜单栏；番茄钟运行时
  `beginActivity` 关掉 App Nap，否则窗口关着时到点提醒会推迟。
- **服务器证书校验**：先走系统的 TLS 策略；Apple 比 Windows / rustls 严格，自建 CA 签发的证书常被它以“证书不符合规格”拒绝，
  所以不通过时由 `CertificateVerification` 按和另外两端**相同**的规则再验证（逐级验证签名、有效期、最终必须连到粘贴的 CA、
  地址必须匹配），系统根证书始终不参与。改这里时三种用户场景都要想：Windows C#、旧 Tauri（rustls）、新 Swift。
- **不使用钥匙串**（用户明确要求）：同步令牌手动填写，存在本机 settings 表 `sync_token`（`LocalTokenStore`）。
  未签名版本每次更新签名都会变，钥匙串会反复弹授权框。不要再加回 Keychain。
- **证书例外**：自己验证通过后必须 `SecTrustCopyExceptions` + `SecTrustSetExceptions` 再交给 URLSession，否则 URLSession
  会对 trust 再评估一次、系统策略不通过就报 TLS 错误（-1200）。gen-cert.sh 签发的服务器证书有效期 1825 天，超过 Apple 的 825 天上限。
- **ATS 已关闭**（Info.plist `NSAllowsArbitraryLoads`）：服务器只有 IP + 自建 CA，ATS 的例外不支持 IP。证书校验全部由
  `CertificateVerification` 负责（只信任粘贴的 CA）。以后加任何别的网络请求都要自己保证走 HTTPS。
- 通知按钮：只有番茄钟停在那个阶段才开始（`startIfStopped(at:)`），防止旧通知开错阶段。

## 版本

版本号在 `App/Info.plist` 的 `CFBundleShortVersionString`（和 Windows 版同号）。
