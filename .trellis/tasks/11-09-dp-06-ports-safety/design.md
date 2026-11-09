# DP-06 技术设计

## 模块与边界

lsof 字段是否足以区分 FD/address family 必须在 macOS 验证，可扩展字段或系统 API。查询失败不得等同空列表。身份不足拒绝动作；托管端口优先走 Stop Service。检查与发信号仍有微小 TOCTOU 窗口，文档如实说明。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Infrastructure/PortInspector.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Security/ProcessIdentity.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Security/SafeTerminator.swift`
- `apps/mac-devpilot/Tests/CoreTests/`
- `apps/mac-devpilot/Tests/IntegrationTests/`

## 依赖与失败语义

前置：DP-03。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

关闭终止入口、保留只读扫描；只回收本次测试创建且身份未变的资源。
