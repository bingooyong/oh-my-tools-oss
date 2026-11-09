# DP-08 技术设计

## 模块与边界

将文件存储从原 DP-08 UI 后置位置提前，避免循环依赖；ADR-003/004 说明。未知 schema 保留字节，未知字段在 schema v1 拒绝编辑写回而不静默丢弃。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Infrastructure/ConfigRepository.swift`
- `apps/mac-devpilot/Tests/CoreTests/ConfigRepositoryTests.swift`
- `apps/mac-devpilot/config/devpilot.example.yaml`
- `apps/mac-devpilot/docs/CONFIG.md`

## 依赖与失败语义

前置：DP-02, DP-03。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

从保存前备份恢复已知兼容版本；未知/损坏文件保留只读。禁止将源码示例自动写入用户 Application Support。
