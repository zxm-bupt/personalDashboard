# CLAUDE.md

本文件给在这个仓库里工作的 Claude Code 提供指引。

## 项目

个人工作台的 macOS 版：原生 SwiftUI 应用（macOS 15+）+ 自建同步服务器（`server/`）。
v0.9.1 起取代原来的 Tauri + React 版本（那套代码已删除，历史在 git 里，最后一版是 v0.9.0），不再有网页版。
Windows 版是另一个仓库（C# / WPF），和这里共用同一台同步服务器。
界面文字、注释、README 用中文。

## 命令

```bash
swift test                     # WorkbenchCore 的测试（macOS 或 Linux）
swift build                    # macOS 上编译整个 App；Linux 上只编译 Core（App 代码在 #if os(macOS) 里）
scripts/bundle-app.sh dist     # macOS：组装 .app + DMG（CI 用）
cd server && node --test "test/**/*.test.ts"      # 同步服务器测试（Node 24，直接跑 .ts）
cd server && npx -p typescript@~6.0.2 -p @types/node@^24 tsc -p tsconfig.json   # 服务器类型检查
```

Linux 上需要 Swift 工具链和 sqlite3 头文件；这个工作区的 Linux 机器上：
`. /tmp/swiftenv.sh && swift test $SWIFT_SQLITE_FLAGS`（工具链在 `~/.local/swift`，头文件在 `~/.local/sqlite-dev`，无需 root）。
**App 代码只能在 macOS（CI）上编译**：推到 `main` 会触发 `build-macos.yml`（Linux 上测服务器；macOS 上测 Core、
编 App、打 DMG 作为 artifact）。改了 App 代码就等 CI 结果，不要假设能编译。

## 结构

- `WorkbenchCore`（库，平台无关）：`Models`、`Time`（ISO / 日期键 / 中文格式）、`RecordOps`、`Summaries`、`CheckinExport`、
  `Pomodoro`、`SyncProtocol` / `Merge` / `SyncEngine` / `SyncSettings`、`SQLite` + `Repository`、`WorkbenchService`、`JSON`。
  业务规则从 Windows 版 C# Core 逐条翻译（它又是从旧 TS 版翻译并对过向量的），测试一并移植。
- `PersonalWorkbench`（App）：`App.swift`（Window + MenuBarExtra）、`AppModel`（应用级单例）、`SyncController`、
  `Platform/`（只信任自建 CA 的 HTTPS、同步日志、系统通知、系统对话框）、`Views/`。

## 必须守住的规则

- **三端一致**：同步协议、冲突规则、规范 JSON、打卡统计、补卡、番茄钟、CSV 导出都和 Windows 版、服务器 `server/src/protocol.ts`
  逐条一致。改规则三边一起改；测试用同一组向量（`Tests/WorkbenchCoreTests/Fixtures/canonical-json-vectors.json`、CSV 期望字符串）。
- **JSON 字符串按 UTF-16 存**（`JSString`）：JS 允许孤立代理项，Swift `String` 存不下；冲突决胜比较的是规范 JSON 的 UTF-16 序列。
  不要用 `JSONSerialization` / `Codable` 处理同步数据，它们的数字和转义格式和 JS 不同。
- **时间**：全部用 Unix 毫秒 `Int64` + `Iso.format`（和 `toISOString()` 一致），日期键用本地时区（`DateKeys`）。
  不用 `DateFormatter` / `ISO8601DateFormatter`，避免区域设置影响。
- **数据和旧 Tauri 版共用**：同一个 bundle id、`~/Library/Application Support/com.personal.workbench/workbench.sqlite3`、
  同一套表结构和 settings 键。`SQLiteRepository` 的建表语句和迁移照抄自旧版 `src-tauri/src/lib.rs`（v0.9.0），
  这样退回旧版也能打开；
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
  会对 trust 再评估一次、系统策略不通过就报 TLS 错误（-1200）。服务器证书有效期必须 ≤ 825 天（Apple 的硬性规定）。
- **ATS 已关闭**（Info.plist `NSAllowsArbitraryLoads`）：服务器只有 IP + 自建 CA，ATS 的例外不支持 IP；证书合规时
  URLSession 仍报 TLS 错误（-1200），关掉 ATS 后才通（v0.9.1 的修复，原因在 `logs/sync.log` 里可查）。证书校验全部由
  `CertificateVerification` 负责（只信任粘贴的 CA）。以后加任何别的网络请求都要自己保证走 HTTPS。
- 通知按钮：只有番茄钟停在那个阶段才开始（`startIfStopped(at:)`），防止旧通知开错阶段。

## 同步服务器（server/）

- **`server/src/protocol.ts`**：线上格式和冲突规则的权威定义。Swift 的 `SyncProtocol.swift` 和 Windows 的 `Protocol.cs`
  是它的镜像，三边测试共用规范 JSON 向量（`Tests/WorkbenchCoreTests/Fixtures/canonical-json-vectors.json`），改规则三边一起改。
- Node 24，零第三方依赖（`node:https`、`node:sqlite`），直接运行 `.ts`。`store.ts` 每条记录一行；`app.ts` 是 HTTP 处理
  （和 TLS 无关，测试走明文 HTTP）；`main.ts` 没有 TLS 拒绝启动。脚本：`gen-cert.sh`、`install.sh`、`deploy.sh`、`backup.sh`，
  见 `server/README.md`。
- **冲突**：记录级 last-writer-wins（比较 `updatedAt`），墓碑也是一次写入；同一时刻按内容的规范 JSON 决胜，保证所有端选同一个。
- **“改了什么”用服务器的 `seq`，不用设备时钟**；客户端保存 `cursor`。推送用水位线 `pushedUntil` 减 60 秒，重推无害。
- `serverId` 每个服务器数据库随机生成，变了说明服务器重建，客户端从头全量同步。
- **不变量修复只在服务器做**（`invariants.ts`）：两段同时进行的打卡 / 专注（两台设备离线时都打了卡）保留最晚开始的，
  其余在它开始时结束；修复写入的 `updatedAt` 取 `max(现在, 相关记录 + 1ms)`。
- 批量删除保护（一次删除 > 20 条本机可见记录先问用户）、响应里有任何一条不合法就整批拒绝——都在客户端引擎里。
- **证书**：自建 CA（10 年）+ 服务器证书（**825 天**，macOS 不接受更长的；`install.sh` 发现更长的会自动重签，CA 不变）。
  `gen-cert.sh` 用自己的 OpenSSL 配置（系统默认会给证书加 CA:TRUE，rustls 拒绝）。令牌 ≥ 32 字符，服务器用
  `timingSafeEqual` 比较 SHA-256 摘要、按 IP 限流、从不记录。

## CI 和发版

- `build-macos.yml`：推送 main / 手动 / 被 release.yml 调用。`release.yml`：只在 `v*` tag 上运行，先调用 build-macos.yml，
  通过后由 `.github/scripts/collect-release-assets.sh` 检查 tag 和 `App/Info.plist` 版本一致、正好一个 DMG，再发布。
- **版本号只在 `App/Info.plist`**（`CFBundleShortVersionString` 和 `CFBundleVersion`，和 Windows 版同号）。
- runner 标签固定（`macos-26`、`ubuntu-24.04`）。镜像被淘汰时 job 会在几秒内被取消、没有任何步骤运行，
  原因只在 check-run 的注解里（`The configuration '…' is not supported`），重试前先看注解。
- 发布中途失败会留下 tag：重打之前先删远端 tag（`git push origin :refs/tags/vX.Y.Z`）和不完整的 Release。
- 测试失败时 CI 把失败的断言写成注解（日志需要登录才能看），用 API 读注解定位。
