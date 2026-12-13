# Referee Verdict

**REVISE（2026-12-13）**

本次独立复核读取了两任务的 PRD、设计、实施、JSONL、task metadata、Round 1/2 报告和现有源码；只读、不读秘密、不改业务代码。五个旧 High 必须逐条按当前行号判断，结果全部仍 active，因此不能 APPROVE。

| 旧 High | 当前判定 | 当前行号与理由 |
|---|---|---|
| **B-02** Track B S3 | **valid** | `WFG/design.md:7,20,27` 虽将定时器/事件移出当前实现，但缺时区/DST、租约、冲突 fail-closed、唤醒补跑和签署条件；`WFG/implement.md:16,19` 仍有残余冲突。 |
| **B-04** A′ 跨任务入口 | **valid** | `FSP/design.md:4,21` 只有文件搜索侧 BLOCKED；`WFG/design.md:7,25`、`WFG/implement.md:4` 未冻结网关命令词、热键归属和仲裁；`FSP/implement.md:11` 与 `WFG/implement.md:14` 各自要求设置 UI。源码 `SettingsWindowController.swift:124-131,182-187` 仍是五项 segmented Picker/400pt，`MacDevPilotApp.swift:184-206` 仍是四路面板优先级。 |
| **B-05** 网关预算/ATS/阶段 | **valid** | `WFG/design.md:12` 的数值已修正为 16 KiB/16 MiB/64 KiB/4096/30s/120s/一次重试，但 `WFG/prd.md:9,12` 与 `WFG/design.md:12,20` 仍冲突；`Apps/MacDevPilot/Info.plist:25-35` 只放行 127.0.0.1 HTTP，`ConfigurationValidation.swift:183-211` 又接受 localhost/::1/127/8，三态 trust class 和发布策略未闭合。 |
| **B-06** 预览与路径安全 | **valid** | `FSP/design.md:10,24,27,36` 同时保留正文预算、P1 预览和 MVP 仅元数据；`:11,21,27` 未把预览固定到同一身份复核/描述符链并给出脱敏失败合同，普通硬链接与 TOCTOU negative matrix 也未落到 implement。 |
| **B-07** 性能与验收 | **valid** | `FSP/design.md:32` 有 N>=30、heartbeat 和报告路径，但无 fixture 拓扑、深度/扇出/Unicode/链接比例、索引条数/字节上限、冷构建预算和双架构口径；`FSP/implement.md:16` 仍缺 swift-format 环境前置/NOT_RUN 与 R-01..R-07 证据合同。 |

Medium 重新计数为 **14 条总项，13 条 active（11 valid、2 needs-decision），1 条 invalid**。唯一 invalid 是 R2-016：`WFG/design.md:32,35` 已补 transient marker、ActionOrigin、生态白名单和 ProposalDTO；R2-009（S3 解锁）与 R2-019（本地读取信任面账本）仍是 needs-decision，签署前不能视为通过。

实现前 BLOCKED 门禁：A′ 单面板/全局热键/设置导航与现有模态仲裁；`ConfirmationArbiter` 单槽/400ms/显隐解耦；`EgressGate` 单在途、反压、16 KiB 请求与无 DONE typed failure；三态 trust class、endpoint revision、proxy/ATS；预览身份复核、脱敏、硬链接/TOCTOU 负面矩阵；Track B S3 与新增本地读取信任面预算签署；`EXP-01`/`CR-L2-006/007`；共享 FileSearch DTO、优先级和精确验收命令。

该裁决只覆盖规划完整性；没有把任何计划、静态检查、历史报告或局部源码事实当作实现完成。
