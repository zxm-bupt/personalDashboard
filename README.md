# 个人工作台（macOS）

本地优先的个人工作台，原生 SwiftUI 应用（macOS 15 及以上）：任务管理 + 时间记录（番茄钟、上下班打卡），
几台电脑通过你自己的服务器同步。Windows 版是另一个仓库（C# / WPF），和这里共用同一台同步服务器。

## 功能

### 任务
- 标题、描述、DDL、重要程度，状态：待办 / 进行中 / 已完成
- 每个任务可以关联多个资源：网页链接、本地文件、本地应用，点一下打开，也可以一键打开全部
- 打开时文件不存在会提示是否从任务里移除；别的电脑上添加的文件 / 应用只显示、不能打开
- 按状态筛选、按标题 / 描述 / 资源搜索

### 番茄钟
- 专注 / 短休息 / 长休息，时长可以在设置里改；可以关联任务，专注完成后自动记一条专注记录
- 应用在前台时弹出提醒；在后台时发系统通知，通知里带「开始休息 / 开始专注」按钮，点了直接开始下一阶段。
  按钮只在通知样式为「提醒」时显示，可以在「系统设置 → 通知 → 个人工作台」里调整

### 打卡
- 上 / 下班打卡，仪表盘、时间页和菜单栏实时显示今天的工作时长
- 补卡和订正历史记录（跨夜、不能填未来、不能和已有打卡重叠）
- 本月统计、打卡历史按年份 + 月份筛选；忘记打下班卡的那天不计入统计
- 按所选范围导出 CSV（Excel 直接打开），格式和 Windows 版完全一样

### 菜单栏
- 菜单栏图标里能看番茄钟倒计时、开始 / 暂停番茄钟、上 / 下班打卡、退出
- 关闭窗口只是关掉界面，计时和同步照常运行；只有菜单栏里的「退出」才会真正退出

### 多设备同步
- 自建服务器（`server/`，Node 24，只有公网 IP 也可以），HTTPS + 自建 CA，客户端只信任你粘贴的那张 CA
- 设置 → 多设备同步：填服务器地址、令牌（手动填写，保存在本机，不使用钥匙串）、CA 证书
- 启动时、每分钟、回到前台时、本地修改 5 秒后自动同步；一次要删除很多记录时会先问你
- 出问题时看同步日志：设置里的「在访达中显示同步日志」，
  或 `~/Library/Application Support/com.personal.workbench/logs/sync.log`（不包含令牌）
- 服务器的部署和证书见 [server/README.md](server/README.md)

### 数据
- 保存在 `~/Library/Application Support/com.personal.workbench/workbench.sqlite3`，
  和以前的 Tauri 版本是同一个文件、同一套表结构，升级后直接读到原来的数据
- 设置里可以导出 JSON 备份

## 开发

```bash
swift test                      # 业务层（WorkbenchCore）的测试，macOS 和 Linux 都能跑
swift build                     # macOS：编译整个应用；Linux 上只编译业务层
scripts/bundle-app.sh dist      # macOS：组装 .app 并打包 DMG
cd server && node --test "test/**/*.test.ts"   # 同步服务器的测试（Node 24）
```

- `Sources/WorkbenchCore`：业务规则、同步协议、SQLite 存储，不依赖界面
- `Sources/PersonalWorkbench`：SwiftUI 应用
- `App/Info.plist`：bundle id、**版本号**、通知样式等
- `server/`：同步服务器

## 发版

推送到 `main` 时 GitHub Actions 会测试并构建 DMG（在运行页面底部的 Artifacts 里下载），但不会发布。

发版时先把 `App/Info.plist` 里的 `CFBundleShortVersionString` 和 `CFBundleVersion` 改成新版本（和 Windows 版同号），
提交推送后打 tag：

```bash
git tag -a v0.9.1 -m "v0.9.1"
git push origin v0.9.1
```

Release 里会有一个 `personal-workbench_<版本>_macos-arm64.dmg`。tag 和 Info.plist 的版本号对不上时不会发布。

安装包没有签名：第一次打开时在应用上右键选「打开」，或到「系统设置 → 隐私与安全性」里允许。
