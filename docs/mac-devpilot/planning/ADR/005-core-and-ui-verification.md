# ADR-005：Core 实施与原生交互验收分离

状态：2026-11-09 实施决策。

DP-01 的 Core 单测、四组合 App/Runner 构建、bundle 校验与 App 启动 smoke 已通过。菜单点击和设置窗口仍需原生交互证据；当前正在尝试 XCUITest。外部 osascript 的 AX 权限不足不能替代 XCUITest 的实际结果。

允许 DP-02 的纯 Core 类型、状态归约和配置校验在原生交互验证期间实施。其技术前置为已验证的 Swift Package/Swift 6 构建基线，不依赖菜单、Dock 或设置窗口。DP-01 在原验收满足前仍为 in_progress，不能由该并行安排标记完成。

不改变 G-11 或 DP-07/DP-09 的交互、VoiceOver、键盘和焦点门禁。若 XCUITest 被环境阻断，记录实际命令与错误，保留未验证项；后续 UI 交付仍必须补验。编译资源串行使用，Xcode 工程由 UI 验证负责人独占，Core 文件由 DP-02 负责人管理。

此决策仅解除纯 Core 实施对无关交互验收的等待，不放宽服务执行、所有权、配置安全或真实服务操作授权。
