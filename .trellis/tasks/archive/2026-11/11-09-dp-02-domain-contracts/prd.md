# DP-02 领域模型、状态机与配置契约

## 目标

冻结类型化领域与可注入接口，使用独立证据决定状态并为并行实现提供 mock。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-002, F-004, F-005, F-008, F-009。
- 前置依赖：DP-01。Core 技术基线已验证；按 ADR-005 与 DP-01 原生交互验收并行，父子链接不是执行排序。
- 贡献门禁证据：G-02, G-08, G-10。
- 既有核心用例：T-COL-03, T-COL-04, T-DSH-02, T-DSH-06, T-CONF-01。
- 本轮状态：completed；29 个 Core 用例、Swift 6 检查、Xcode 四组合与本地包回归通过，独立复核无剩余阻断项。

## 可观察验收标准

- [x] **Given** CLI 返回成功但真实探测失败；**When** 归约状态；**Then** 不能显示 Running；解析失败为 Unknown，证据保留。
- [x] **Given** 同一 service 并发 start/stop/restart；**When** 提交 10 个动作；**Then** 至多一个实际操作；冲突动作有明确忙碌结果，不排队静默重试。
- [x] **Given** 配置未知版本、未知 kind 或降低安全约束；**When** 校验配置；**Then** 拒绝执行和危险写入；载入不触发启动，重启进入只读协调。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
