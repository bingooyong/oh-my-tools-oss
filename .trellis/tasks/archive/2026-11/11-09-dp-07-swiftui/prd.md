# DP-07 原生菜单栏、设置与安全确认 UI

## 目标

将视觉合同映射为 SwiftUI 原生视图，完整表现业务状态及危险动作的确认流程。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-001, F-004, F-005, F-006, F-007, F-008, F-009, F-010(P0基础部分)。
- 前置依赖：DP-02, DP-04, DP-05, DP-06, DP-08。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-10, G-11。
- 既有核心用例：T-UX-01, T-DSH-07。
- 本轮状态：planning，尚未执行本机审计、产品实现或测试。

## 可观察验收标准

- [ ] **Given** 从菜单栏关闭状态开始；**When** 点击图标并切换目标 tab；**Then** 两次点击内见缓存/Loading 和明确状态；不得把未刷新数据画成已实测。
- [ ] **Given** 操作正在进行或归属未知；**When** 尝试重复/危险操作；**Then** 控件按真实状态禁用；不靠颜色或 hover 表达安全语义。
- [ ] **Given** popover 反复显隐、刷新或切换主题；**When** 执行 UI/可访问性检查；**Then** 主线程无同步 CLI，焦点可恢复、VoiceOver 可读、窄版按钮可达。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。

## 打开 Web 验收补充

- [ ] **Given** 已验证受管 Running dsh；**When** 点击 Open；**Then** 只用系统 URL opener 打开配置中的合法 loopback HTTP/HTTPS 地址（X-UI-02）。
- [ ] **Given** Unhealthy/External/Conflict/Unknown 或非法 scheme/远端 URL；**When** 查看或触发 Open；**Then** 动作禁用或安全拒绝，浏览器 opener 零调用且解释原因。
