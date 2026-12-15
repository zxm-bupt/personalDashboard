// swift-tools-version: 6.0
// 个人工作台 macOS 原生版（SwiftUI）。
//
// - WorkbenchCore：平台无关的业务层（模型、打卡 / 番茄钟规则、SQLite 存储、同步协议与合并、CSV 导出）。
//   只依赖 Foundation 和系统 SQLite，在 Linux 上也能编译和跑测试。
// - PersonalWorkbench：SwiftUI 应用（macOS 15+），只在 macOS 上编译。CI 用 scripts/bundle-app.sh 打成 .app / DMG。
import PackageDescription

let package = Package(
    name: "PersonalWorkbench",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "WorkbenchCore", targets: ["WorkbenchCore"]),
        .executable(name: "PersonalWorkbench", targets: ["PersonalWorkbench"]),
    ],
    targets: [
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
        .target(
            name: "WorkbenchCore",
            dependencies: ["CSQLite"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PersonalWorkbench",
            dependencies: ["WorkbenchCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "WorkbenchCoreTests",
            dependencies: ["WorkbenchCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
