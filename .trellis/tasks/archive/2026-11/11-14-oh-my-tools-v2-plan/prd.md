# MacDevPilot V2.0–V2.4 — 文档归档与模块规划

- Date: 2026-11-14
- Status: planning; final planning draft, implementation not authorized
- Owner: lvyong
- Target: existing native mac-devpilot package; Web/Tauri remain independent

## Goal and user value

将用户提供的完整产品工程文档保存在 `docs/`，将其与真实仓库核对，形成可以按阶段推进的 Trellis 工作包、增量架构、需求追溯和验收门禁。目标产品是在现有原生菜单栏工具基础上建立本地 AI Developer Workbench。本轮交付规划，不实现九个模块。

## Background and confirmed facts

- 用户明确要求“放在 docs 中，然后 use trellis 规划”，已授权文档导入、创建规划任务及只读研究。
- 原文件保留在 Downloads；ZIP归档为 `docs/Oh-My-Tools-V2.0-Complete-Documentation.zip`，解压目录为 `docs/Oh-My-Tools-V2.0-Documentation/`。38个Markdown文件含清单，37项清单SHA256、ZIP CRC、归档/解压原字节全部验证通过；见 `research/import-verification.json`。
- 既有草案记录基线 main、HEAD 4a7ee26；本轮开始已有 19 项未追踪文档/任务，逐字节确认是同一来源包后沿用。既有 DP/Smart Break/审计任务均保留，历史测试结果不作为新的 V2 验收。
- 导入来源明确规定保留已验证架构（`docs/Oh-My-Tools-V2.0-Documentation/README.md:76`）。原生目标现有工程是 `apps/mac-devpilot`；Vue/Tauri工具箱和Plugin SDK是独立产品面（`research/repository-baseline.md`）。
- Native部署目标为macOS14，保留arm64/x86_64构建；独立Tauri目标为macOS12（`apps/mac-devpilot/Packages/DevPilotCore/Package.swift:6`、`apps/desktop/src-tauri/tauri.conf.json:38`）。
- 九个模块尚未形成V2集成产品。可复用底座包括有限ProcessExecutor、ToolLocator、ConfigRepository、脱敏审计、服务目录/Colima/tmux控制、Ports及Smart Break；准确锚点、缺口见 `research/repository-baseline.md`。
- 用户本轮明确为 MacDevPilot 规划后续模块，并确认更新 Trellis 规划任务。此前约 83% CPU 的报告尚未定位；短时启动监控未复现，范围与测量缺口见 `docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md`。
- 文档标题V2.0包含V2.0–V2.4路线图（`docs/Oh-My-Tools-V2.0-Documentation/docs/00-总纲/03-版本路线图.md:12`），不是首期一次性交付九个模块。

## Requirements

| ID | Outcome | Acceptance |
| --- | --- | --- |
| P-01 | 原始ZIP和可读文档完整归档，导入原文不改动 | 导入校验报告全PASS |
| P-02 | 以真实源码/规格区分复用、缺口、冲突和历史证据 | 两份带file:line研究记录覆盖九模块/四产品面 |
| P-03 | 持久化整体PRD、增量设计、执行步骤、依赖DAG与追溯 | 三份母规划及任务DAG/RTM存在且互相一致 |
| P-04 | WP0–WP14建立实际Trellis子任务，范围/依赖/验收/上下文明确 | 15个子任务及其PRD/design/implement/双JSONL均可验证 |
| P-05 | 保持规划与阶段实施边界 | 全部planning；待后续阶段批准，不执行task.py start |
| P-06 | 低常驻资源成为各模块的验收要求 | WP0 测量、WP1 冻结预算、各工作包及逐版本 Q-016 追溯完整 |

## In scope and release boundaries

| Release | Work packages | Result |
| --- | --- | --- |
| V2.0 | WP0–WP2 | 基线/ADR、模块与查询底座、配置兼容、原生主窗口和旧功能回归 |
| V2.1 | WP3–WP5 | Agent Center、Worktree及并行闭环 |
| V2.2 | WP6–WP8 | Project Workspace、Container、只读Doctor |
| V2.3 | WP9–WP10 | GitLab只读聚合、Log Center |
| V2.4 | WP11–WP12 | 公有证书/TLS、按需CLI/只读stdio MCP |
| V2.0–V2.3 门禁 | WP2 / WP5 / WP8 / WP10 | 各阶段关闭前验收累计适用功能并生成本地候选证据 |
| V2.4 最终 | WP13–WP14 | 全量集成、候选交付与文档汇总 |

母任务拥有来源、阶段映射、交叉验收和规划评审；子任务拥有各交付。parent/children不是依赖机制，实际顺序以 `task-dag.json` 和子任务依赖为准。

## Key compatibility and safety decisions

- 按本轮明确目标在 native MacDevPilot 中增量扩展；本轮不改产品名称/bundle ID/发布前缀、不重写 Vue/Tauri、不开放浏览器到 native 执行权限。
- 保留权威config.yaml、原字节/备份、service-trust/ManagedServices及各原生偏好。源JSON/SQLite/OhMyTools路径方案保持WP1待审ADR；未获批准不迁移或新增依赖。
- 全局Observation/Query经显式适配，不覆盖既有公共Codable DTO或 `Observation<Value>`；查询不能产生授权，Unknown不显示Healthy。
- 新增Agent仅有进程/tmux存活证据时保持Unknown。现有有限执行器最长600s（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:42`）；长会话监督与退出属于独立设计，不取消现有上限冒充实现。
- 遵守当前单目标身份校验/信号与精确tmux证明；禁止Process.terminate、进程组/后代批量kill和自动KILL。TERM忽略或无法证明安全退出时记录cleanupPending/阻断验收，不能假称无残留（`.trellis/spec/mac-devpilot/native/processes.md:35`）。
- GitLab/Doctor/MCP首期只读；Container本地Host；TLS P0仅公有PEM/DER，不导入P12私钥。Worktree不自动删除/merge/push；危险操作按明确对象逐次确认。
- 测试仅使用test-owned资源，保持生产App/服务/配置独立。新主窗口不得自动启动服务；已登记持久服务的现有退出语义保持原样。

## Acceptance criteria for this planning delivery

- AC-01：原始ZIP与复制ZIP SHA256一致，38个解压文件与ZIP逐字节一致，37项清单hash通过。
- AC-02：保留原始28条DAG边，额外5条集成依赖明确标为本地规划追加，15节点图无环；父子链接准确。
- AC-03：G-001–010、RTM-001–012、Q-001–016、E2E-01–08全部映射到工作包和待执行Test ID/观察结果；状态统一PLANNED，不伪造PASS。
- AC-04：沿用的 16 个任务保持 planning，PRD/design/implement 与两份非空有效 spec/research JSONL 存在；仓库相对文档引用可达。
- AC-05：独立规划复核完成，问题修正或明确阶段阻断；本轮仅更新归档证据与本路线规划，不修改产品源码、依赖或其他任务。
- AC-06：五个版本门禁有明确所有者与累计前置条件；Q-016 覆盖 WP0–WP14，资源矩阵可执行，约 83% CPU 的开放问题不被短时低占用结果关闭。

## Out of scope

本轮不进行产品实现、产品测试/build、Provider/Keychain/真实服务扫描、应用替换/安装、发布/提交/推送、Stitch生成或签名公证。V2.x不增加任意动态代码插件、常驻HTTP MCP/新daemon、远程Docker Fleet、GitLab/MCP写工具、自动修复/强制清理、Agent对话全文保存或私钥导出。

## Risks, deferred work and phase readiness

WP0只读源码审查已作为本轮证据输入；正式工具链/隔离Core回归需在WP0执行，不能算已完成。WP1需最终评审共享DTO、配置/历史存储、资源预算、主窗口行为和生命周期ADR。WP3长会话/TTY/Provider版本、WP7Docker、WP9GitLab、WP11系统TLS与WP12MCP/进程间只读访问需要对应阶段官方/版本证据。新持久Agent模式在安全退出未证明前不得启用；现有服务持久语义不改变。

历史未证实的Intel/macOS14、VoiceOver/菜单hit-test、Smart Break物理信号继续留有独立验收缺口。未来签名/公证/Hosted CI不可用时明确BLOCKED或本地候选等级。

本轮规划交付没有待澄清的阻断问题；后续阶段仍需刷新证据和各自最终评审。全路线图是backlog；下一候选仅WP0。批准母规划不等于自动批准所有子任务实现或远端发布。
