# MacDevPilot V2.0–V2.4 规划入口

- Date: 2026-11-14
- Status: planning / awaiting review; no implementation started

已将来源完整包复制并解压到docs，保留下载原文件。38个Markdown含清单，37项hash全部通过；导入原文未改动。ZIP SHA256：`feebca19ea164a9741d52e2390b71631ab04c07ac821b66354ff6e1d9adfe018`。

## Read the source

- [原始文档包](../Oh-My-Tools-V2.0-Complete-Documentation.zip)
- [文档目录](../Oh-My-Tools-V2.0-Documentation/README.md)
- [版本路线图](../Oh-My-Tools-V2.0-Documentation/docs/00-总纲/03-版本路线图.md)

## Review the local plan

- [MacDevPilot 模块功能与验收](MACDEVPILOT-MODULES.md)
- [CPU、内存与生命周期资源验收](RESOURCE-ACCEPTANCE.md)
- [整体PRD](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md)
- [增量架构与待审ADR](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/design.md)
- [15工作包/依赖DAG/阶段验收](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/implement.md)
- [46个来源ID与待执行Test ID追溯](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/traceability.md)
- [当前仓库基线](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/research/repository-baseline.md)
- [完整来源要求和冲突](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/research/source-requirements.md)
- [导入校验](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/research/import-verification.json)
- [规划校验](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/research/plan-validation.json)
- [独立规划复核](../../.trellis/tasks/11-14-oh-my-tools-v2-plan/research/plan-review.md)

## Staged result

| Version | Deliverable |
| --- | --- |
| V2.0 | 基线与ADR、共用底座、原生主窗口、旧功能回归 |
| V2.1 | Agent + Worktree并行闭环 |
| V2.2 | Project Workspace + Container + Doctor |
| V2.3 | GitLab只读 + Log Center |
| V2.4 | TLS公有证书诊断 + CLI/stdio只读MCP |

用户本轮明确宿主为现有 native `apps/mac-devpilot`，保留独立 Web/Tauri 和其平台支持。保留 YAML/信任/所有权及单目标信号安全；SQLite/JSON 路径迁移、长期 Agent 监督/退出和共享查询 DTO 留待阶段设计评审。原生 CLI/MCP 默认按需 stdio 只读。

本轮沿用并更新母任务与 WP0–WP14 共 16 个 planning 任务，重新核验归档及全部解压字节。下一候选为 [WP0 基线核验](../../.trellis/tasks/11-14-v2-wp0-baseline/prd.md)，包含此前约 83% CPU 的开放问题。V2.0–V2.3 的验收与本地候选门禁分别由 WP2/WP5/WP8/WP10 承担；WP13/WP14 汇总最终 V2.4 验收交付。尚未运行 task.py start 或产品实现/测试/build；各阶段启动前分别收敛并评审。
