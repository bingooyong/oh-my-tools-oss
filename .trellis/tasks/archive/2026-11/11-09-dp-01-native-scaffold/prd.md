# DP-01 Swift 原生工程与构建基建

## 目标

在 apps/mac-devpilot 建立与 ToolDock 隔离的 macOS 原生应用、Core Package 和 Runner target。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-001。
- 前置依赖：DP-00。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-01, G-12。
- 既有核心用例：以本任务 Given/When/Then 验收。
- 本轮状态：in_progress。原生骨架、构建与启动 smoke 已通过；菜单/设置实际交互待验证。

## 可观察验收标准

- [x] **Given** 目标 Mac 有合格 Xcode；**When** 运行 Debug/Release 双架构构建；**Then** 每个组合都有退出码和日志，Swift 6 并发检查启用。
- [ ] **Given** 启动空 App；**When** 显示菜单栏并打开设置；**Then** LSUIElement 不显示 Dock，启动过程没有真实服务写操作。
- [x] **Given** Runner 随 App 构建；**When** 检查 bundle 内容与执行权限；**Then** helper 路径稳定且可发现，不依赖开发者绝对目录。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。

验证记录：apps/mac-devpilot/docs/ACCEPTANCE.md。第二条 UI 交互验收未勾选：XCUITest 启动与 accessory activationPolicy 断言已通过；匹配到的 DevPilot MenuBarItem 尺寸为 0×0、无法点击，设置交互未通过。详见 build/evidence/native-ui.json，不能推断为权限问题。
