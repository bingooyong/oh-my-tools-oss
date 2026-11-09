# DP-04 技术设计

## 模块与边界

profile 名称视为数据并用 argv 传递；实际版本的 JSON 结构由 DP-00 确认。不提供 delete、force stop 或自动修复。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Adapters/ColimaAdapter.swift`
- `apps/mac-devpilot/Tests/AdapterTests/`
- `apps/mac-devpilot/Tests/Fixtures/Colima/`

## 依赖与失败语义

前置：DP-03。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

禁用适配器动作并保留只读诊断；不为回滚关闭虚拟机。
