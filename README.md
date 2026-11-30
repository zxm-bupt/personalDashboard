# 个人工作台 Web 版

一个本地优先的个人工作台 Web 原型，当前聚焦两个功能：

- 任务管理：任务标题、描述、DDL、重要程度、网页 URL / 本地文件 / 本地应用资源
- 时间记录：番茄钟、上下班打卡、任务专注计时

Web 版只支持 **网页 URL**。Tauri 桌面版支持本地文件、本地应用和网页 URL，并会在文件或应用不存在时提示是否取消与任务的关联。

## 功能

### 任务
- 添加、编辑、删除任务
- 任务标题、描述、DDL、重要程度
- 任务状态：待办 / 进行中 / 已完成
- 勾选完成时任务卡片向下滑出，再落入已完成分组（跟随系统的“减少动态效果”设置）
- 每个任务可关联多个资源：网页 URL / 本地文件 / 本地应用
- Dashboard 中直接点击打开资源
- 每个任务可以“一键打开全部”关联的网页、文件和本地应用
- 桌面端打开不存在的文件或应用时，提示并支持取消任务关联

### 番茄钟
- 时间到了弹出提醒并播放提示音，可一键开始下一阶段
- 应用不在前台时改发系统通知，点击通知回到应用（窗口收在托盘里也会被唤回）；如果收不到通知，到 macOS「系统设置 → 通知」里确认个人工作台已被允许
- 系统通知里带「开始休息 / 开始专注」按钮，点击后直接开始下一阶段，不用切回应用。按钮只在通知样式为「提醒」时显示，新安装默认就是「提醒」；从旧版本升级的话，需要在「系统设置 → 通知 → 个人工作台」里把样式从「横幅」改成「提醒」
- 默认 25 分钟专注 / 5 分钟短休息 / 15 分钟长休息
- 支持自定义时长
- 每完成 4 个番茄进入长休息
- 完整完成的番茄会写入时间明细
- 可关联具体任务

### 系统托盘（仅桌面端）
- macOS 使用单色模板图标，跟随菜单栏浅色 / 深色自动反色
- 图标旁不显示文字，点击展开菜单后才显示打卡时间和已工作时长
- 菜单内直接上下班打卡
- 菜单内开始 / 暂停 / 继续番茄钟，并显示当前阶段和剩余分钟
- 关闭主窗口只隐藏界面，计时继续，从托盘“显示主界面”恢复
- 通过托盘菜单“退出”彻底关闭应用

### 时间记录
- 上下班打卡，下班后仍显示当天的上下班时间和累计工作时长
- 忘记打卡可以补卡：补一条历史记录，或修改已有记录的上下班时间
- 补卡支持跨夜（下班时间早于上班时间自动顺延到第二天），并拒绝与已有记录重叠的时间段
- 本月统计不计入忘记打下班卡的那天（正在进行中的打卡在仪表盘、时间页和托盘仍实时显示）
- 任务专注计时
- 当前计时实时显示
- 最近时间明细
- 打卡历史
- 今日专注、今日番茄统计
- 本月打卡时长、打卡天数和平均每天统计

### 多台 Mac 同步（仅桌面端）
- 通过你自己的服务器同步任务、计时记录和打卡记录，服务器只需要公网 IP，不需要域名
- 只走 HTTPS：服务器用自建 CA 签发的证书，Mac 端只信任你粘贴的那张 CA，其他任何证书都会被拒绝
- 令牌鉴权，令牌保存在 macOS 钥匙串里
- 离线时照常使用，联网后自动同步：启动时、窗口回到前台时、改动后几秒、以及每分钟一次
- 两台 Mac 改了同一条记录时，以更晚的修改为准；删除也会同步到其他设备
- 两台 Mac 离线时各打了一次上班卡，同步后只保留较晚的那一段进行中
- 一次同步要删除超过 20 条记录时先询问，取消后暂停自动同步
- 文件、应用类资源只能在添加它的那台 Mac 上打开（路径只在那台机器上有效）
- 合并后时间重叠的打卡会标出“时间重叠”，由你决定保留哪条
- 服务器部署见 [server/README.md](server/README.md)

### 数据
- 浏览器 localStorage 持久化
- 支持导出 JSON
- 支持清空数据（同步时会把“清空”也同步到其他设备）

## 技术栈

- React 19
- TypeScript
- Vite
- Tauri 2
- Rust
- SQLite / rusqlite
- 浏览器模式使用 `localStorage`
- Oxlint

## 本地运行

### 方式一：nix-shell

```bash
nix-shell
pnpm install
pnpm dev:host
```

### 方式二：已有 Node / pnpm

```bash
pnpm install
pnpm dev
```

## Tauri 桌面端

当前项目已经接入 Tauri 2。

- Web 方式运行：继续使用 localStorage
- Tauri 方式运行：使用 SQLite 本地数据库

### 本地 Tauri 开发

```bash
nix-shell
pnpm install
pnpm tauri dev
```

注意：NixOS 当前没有 GUI 时，Tauri 窗口无法直接显示。可以在有图形界面的 Linux/macOS 机器上运行，或者只通过 CI 构建 macOS、Windows 安装包。

### 构建 Linux 桌面端

```bash
nix-shell
pnpm tauri:build
```

### 构建 macOS / Windows 安装包与发版

GitHub Actions 里有三个工作流：

| 工作流 | 何时运行 | 做什么 |
|---|---|---|
| `Build macOS` | 推送到 `main`，或手动运行 | 构建 macOS ARM64 的 `.dmg` |
| `Build Windows` | 推送到 `main`，或手动运行 | 构建 Windows x64 的 `.msi` 和 `-setup.exe` |
| `Release` | 推送 `v*` tag | 同时构建两个平台，都成功后一起发布到 Release |

平时推送到 `main` 构建出的安装包在 Actions 页面对应运行的底部下载，不会发布到 Release。

发版时，先把三个版本号文件（`package.json`、`src-tauri/tauri.conf.json`、`src-tauri/Cargo.toml`）
改成同一个新版本，提交推送后再打 tag：

```bash
git tag -a v0.8.1 -m "v0.8.1"
git push origin v0.8.1
```

Release 里会有三个文件：

- `personal-workbench_<版本>_macos-arm64.dmg`：macOS
- `personal-workbench_<版本>_windows-x64-setup.exe`：Windows，推荐
- `personal-workbench_<版本>_windows-x64.msi`：Windows，适合需要 MSI 的场合

tag 和版本号文件不一致，或者任一平台构建失败，都不会发布。安装包都没有签名：macOS 第一次打开时需要
在「系统设置 → 隐私与安全性」里允许，Windows 第一次运行时会出现 SmartScreen 提示。

### SQLite 存储位置

Tauri 版数据保存在系统应用数据目录：

- macOS：`~/Library/Application Support/com.personal.workbench/workbench.sqlite3`
- Linux：通常是 `~/.local/share/com.personal.workbench/workbench.sqlite3`
- Windows：`%APPDATA%/com.personal.workbench/workbench.sqlite3`

前端页面在浏览器中运行时仍然使用 localStorage；只有在 Tauri 窗口中运行时才会自动切换到 SQLite。

## NixOS 无 GUI 下查看前端

在 NixOS 上启动开发服务器：

```bash
pnpm dev:host
```

然后在有图形界面的另一台机器上使用 SSH 端口转发：

```bash
ssh -N -L 5173:127.0.0.1:5173 user@nixos-arm
```

本地浏览器访问：

```text
http://localhost:5173
```

也可以使用 headless Chromium 截图：

```bash
nix-shell -p chromium --run \
  'chromium --headless --disable-gpu --screenshot=ui.png --window-size=1440,900 http://localhost:5173'
```

## 构建

```bash
pnpm build
pnpm preview
```

## 数据存储

现在有两套存储模式：

- 浏览器运行：`localStorage`
- Tauri 运行：SQLite

浏览器模式 key：

```text
personal-workbench:v1
```

Tauri 模式数据库文件：

```text
workbench.sqlite3
```

保存在系统应用数据目录中。可以通过页面右上角“导出数据”备份为 JSON 文件。

数据库结构升级时，应用会先在同一目录下自动备份一份完整副本
（`workbench.backup-schema<版本>-<时间>.sqlite3`）。升级之后不要再装回旧版本：旧版本不认识
删除标记，会把已删除的记录重新显示出来；如果确实要退回，先用这份备份恢复。

## 后续扩展

- Web 端后续可以迁移到 IndexedDB / Dexie
- 配置 macOS 签名和公证
- 增加 Windows / Linux 打包流程
