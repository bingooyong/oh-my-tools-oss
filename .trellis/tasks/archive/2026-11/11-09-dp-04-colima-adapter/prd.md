# DP-04 Colima 多 profile 发现与生命周期

## 目标

通过 fixture 契约和只读实机探测验证多 profile 适配器，不将 CLI 退出码当作运行状态。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-002, F-003。
- 前置依赖：DP-03。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-02, G-09, G-10。
- 既有核心用例：T-COL-01, T-COL-02, T-COL-03, T-COL-04。
- 本轮状态：completed；使用固定版本源码研究和合成 fixtures 验证，未执行真实 Colima 生命周期操作。

## 可观察验收标准

- [x] **Given** 多个 profile；**When** 刷新或操作单一 profile；**Then** 状态和锁按 profile 隔离。
- [x] **Given** start 或 stop 退出码为零但状态未改变；**When** 再次探测；**Then** 不误报 Running/Stopped；timeout 为 Unknown 并再次探测。
- [x] **Given** CLI 缺失、坏 JSON、broken 或未知字段；**When** 发现并显示状态；**Then** 有可诊断 NotInstalled/Broken/Unknown，不触发安装、delete 或 force stop。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
