# ADR-001：独立 Swift 原生工程

状态：规划决策，来自 PRD/SDD §0、§4.1～4.3。

## 决策

工程根使用 `apps/mac-devpilot/`，内部保留 MacDevPilot.xcodeproj、Apps、Packages/DevPilotCore、Tools/DevPilotRunner、Tests、config、docs、scripts。最低 macOS 14，Swift 6 语言模式与 strict concurrency，arm64/x86_64 构建。

菜单栏采用 MenuBarExtra(.window)；设置为独立 Scene，LSUIElement=true。SwiftUI 提供内容，AppKit 仅处理必要桌面能力。现有 ToolDock Vue/Tauri 不是承载容器。

## 取舍

独立子目录使新应用可单独编译和回滚，不改变 pnpm/Tauri 入口。增加一个原生工程，但能维持轻量菜单栏、进程权限和原生可访问性要求。

初期直接维护 Xcode 工程，不隐式增加 XcodeGen 或 snapshot 库。Yams 是 PRD 明确指定的唯一候选第三方运行依赖，版本与许可证在 DP-02 落地前核验。

## 验证及后备

DP-01 覆盖 Debug/Release × arm64/x86_64；交叉编译和目标硬件运行分开记录。DP-07 若复现 MenuBarExtra 焦点/生命周期缺陷，增加 ADR 后切到 NSStatusItem + NSPopover，保留 SwiftUI 内容。

本地 Debug/ad-hoc 与正式签名公证分别报告，不从编译通过推断可分发。

## DP-01 实施细化（2026-11-09）

Core 测试放在 Packages/DevPilotCore/Tests 内并由 SPM testTarget 引用，避免 SwiftPM 禁止包外 target 路径的问题；根 Tests 保留 App/集成测试布局。此目录细化不改变测试覆盖或门禁。构建脚本和 CI 直接使用已签入的 Xcode 工程，不引入生成器。
