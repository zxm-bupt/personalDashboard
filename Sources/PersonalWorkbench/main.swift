// 入口。SwiftUI 只在 macOS 上有；Linux 上只编译 WorkbenchCore 和测试，这里留一个空入口让整个包能编译。
#if os(macOS)
import SwiftUI

PersonalWorkbenchApp.main()
#else
print("个人工作台的界面只能在 macOS 上运行")
#endif
