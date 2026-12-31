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

## 导入、导出与迁移

v1 是首个 schema，不虚构不存在的历史版本。建立 MigrationPlan/版本分派接口；旧版本只有明确迁移规则才可写回，否则保持原文件只读。未来每条升级规则必须先生成原始备份，再原子替换，并提供恢复路径；不能用猜测规则降级未知新版本。
配置导出由 ConfigRepository 的可移植导出模型负责，DP-07 提供预览/文件保存入口。排除 ownership/state/nonce/信任凭据和日志；敏感 env 使用占位值并说明替换项，导出模板可重新解析但导入后不自动信任或启动。原始配置不因导出被改写。
