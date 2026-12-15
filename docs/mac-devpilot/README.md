# Mac DevPilot 文档索引

Mac DevPilot 是本仓库内的 **macOS 原生菜单栏应用**，源码在 `apps/mac-devpilot/`。它集中管理本机开发服务、TCP 监听端口和剪贴板历史，并提供命令工作台、桌宠和智能休息。

从应用 README 进入源码构建和工程目录。本索引汇总安装、验收、安全合同和历史设计。[应用 README](../../apps/mac-devpilot/README.md)

## 使用与交付

| 文档 | 位置 | 内容 |
| --- | --- | --- |
| **DevPilot 现状介绍** | [`apps/mac-devpilot/docs/DEV-PILOT-OVERVIEW.zh-CN.md`](../../apps/mac-devpilot/docs/DEV-PILOT-OVERVIEW.zh-CN.md) | 产品定位、技术架构、功能模块、配置与数据保存、已交付功能和验证记录 |
| 验证指南 | [`apps/mac-devpilot/Tests/README.md`](../../apps/mac-devpilot/Tests/README.md) | Core、原生夹具、快捷键、视觉对照和安装验收 |
| 历史验收 | [阶段验收](../../apps/mac-devpilot/docs/ACCEPTANCE.md) | 已记录的验收范围、证据和复现入口 |
| 安装说明 | [`apps/mac-devpilot/docs/INSTALL.md`](../../apps/mac-devpilot/docs/INSTALL.md) | 安装位置、权限、首次使用 |
| Alfred 工作台 | [开发合同](../../.trellis/spec/mac-devpilot/native/alfred-assistant.md) · [验收索引](../../apps/mac-devpilot/docs/ACCEPTANCE.md#命令工作台与工作流) | 快捷键、授权目录搜索、工作流、网关与安装版验证记录 |
| 服务目录配置 | [`apps/mac-devpilot/docs/SERVICE-CATALOG.md`](../../apps/mac-devpilot/docs/SERVICE-CATALOG.md) | YAML 服务定义、可信度模型、导入导出 |
| 智能休息 | [`apps/mac-devpilot/docs/SMART-BREAK.md`](../../apps/mac-devpilot/docs/SMART-BREAK.md) | 工作/休息节奏、抑制条件、覆盖层行为 |
| 安全边界 | [`apps/mac-devpilot/docs/SECURITY.md`](../../apps/mac-devpilot/docs/SECURITY.md) | 入口索引；合同本体见 `planning/SECURITY.md` |
| 发布流程 | [`apps/mac-devpilot/docs/RELEASE.md`](../../apps/mac-devpilot/docs/RELEASE.md) | 版本号来源、打包、签名与发布校验 |

## 规划与设计

| 文档 | 内容 |
| --- | --- |
| [`Mac-DevPilot-PRD-SDD-V1.0.md`](Mac-DevPilot-PRD-SDD-V1.0.md) | 2026-11-09 的需求、技术选型和设计基线 |
| [`planning/`](planning/) | 详细设计与验收契约：`DESIGN.md`、`ACCEPTANCE.md`、`SECURITY.md`、`TRACEABILITY.md`、`baseline.md`、`dag.json` |
| [`planning/ADR/`](planning/ADR/) | 架构决策记录：原生技术选型、进程所有权、任务顺序、配置契约、验收分层、服务控制、端口清单与终止 |
| [`MacDevPilot-Service-Configuration-AI-Prompt.md`](MacDevPilot-Service-Configuration-AI-Prompt.md) | 供 AI 生成服务配置的提示词模板 |
| [`devpilot.example.yaml`](devpilot.example.yaml) | 示例服务配置（Colima + dsh + Node + Python） |

## 开发规范

代理和贡献者先读应用目录的 [AGENTS.md](../../apps/mac-devpilot/AGENTS.md)，再按改动范围查阅对应的原生合同。

| 规范 | 覆盖 |
| --- | --- |
| [`index.md`](../../.trellis/spec/mac-devpilot/native/index.md) | 开发前检查清单与质量门禁 |
| [`contracts.md`](../../.trellis/spec/mac-devpilot/native/contracts.md) | 核心执行、构建、命令路由与确认合同 |
| [`domain.md`](../../.trellis/spec/mac-devpilot/native/domain.md) | 领域状态、操作、边界类型与配置校验 |
| [`processes.md`](../../.trellis/spec/mac-devpilot/native/processes.md) | 命令边界、生命周期、输出限额与诊断存储 |
| [`tmux-authorization.md`](../../.trellis/spec/mac-devpilot/native/tmux-authorization.md) | 授权核心与只读 tmux 发现 |
| [`service-catalog.md`](../../.trellis/spec/mac-devpilot/native/service-catalog.md) | 服务目录、配置、信任、迁移、空闲发布合同 |
| [`clipboard.md`](../../.trellis/spec/mac-devpilot/native/clipboard.md) | 剪贴板捕获、SQLite schema、密钥守卫与图像净化 |
| [`ports.md`](../../.trellis/spec/mac-devpilot/native/ports.md) | 端口清单、筛选收藏与原生交互夹具 |
| [`alfred-assistant.md`](../../.trellis/spec/mac-devpilot/native/alfred-assistant.md) | 命令工作台、文件搜索、工作流和网关 |
| [`desktop-pet.md`](../../.trellis/spec/mac-devpilot/native/desktop-pet.md)、[`pet-market.md`](../../.trellis/spec/mac-devpilot/native/pet-market.md) | 桌宠、宠物包与市场 |
| [`smart-break.md`](../../.trellis/spec/mac-devpilot/native/smart-break.md) | 休息调度、偏好持久化与系统信号 |
| [`colima.md`](../../.trellis/spec/mac-devpilot/native/colima.md)、[`maintenance.md`](../../.trellis/spec/mac-devpilot/native/maintenance.md)、[`lifecycle-settings.md`](../../.trellis/spec/mac-devpilot/native/lifecycle-settings.md) | Colima 适配器、维护卡片与已知服务控制 |
| [`release.md`](../../.trellis/spec/mac-devpilot/native/release.md) | 构建打包、三档签名 profile 与发布校验 |

## 专题计划与交接

| 文档 | 内容 |
| --- | --- |
| [`PORTS-PLAN.md`](PORTS-PLAN.md) | 端口清单与安全终止的分阶段计划 |
| [`TRELLIS-PLAN.md`](TRELLIS-PLAN.md) | 任务依赖与验收门禁 |
| [`Mac-DevPilot-Codex-Trellis-Execution-Prompt.md`](Mac-DevPilot-Codex-Trellis-Execution-Prompt.md)、[`Mac-DevPilot-Stitch-Design-Prompt.md`](Mac-DevPilot-Stitch-Design-Prompt.md) | 实施与视觉原型的提示词 |
| [`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`](DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md) | 桌面助手 / 本地机器人方案 |
| [`PHASE0-HANDOFF.md`](PHASE0-HANDOFF.md) | 桌面助手 Phase 0 的交接记录 |
| [`desktop-assistant-audit/`](desktop-assistant-audit/) | 跨模型对抗审计记录与结论 |

## V2 路线

[`../oh-my-tools-v2/MACDEVPILOT-MODULES.md`](../oh-my-tools-v2/MACDEVPILOT-MODULES.md) 记录 V2.0–V2.4 的原始模块规划与工作包依赖。

桌面助手 Track A 裁剪了 WP6（Workspace）、WP7（Container）和 WP11（TLS/PKI）。WP10（Log Center）调整为 `@bot` 只读输入，WP12（CLI/MCP Bridge）延后至 Track B。路线里的 V2.1 指原计划的工作包阶段。原生 UI V2.1 是后续界面重构的设计版本，应用版本以 Info.plist 为准。范围决策见 [桌面助手方案](DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md) 和 [Phase 0 交接](PHASE0-HANDOFF.md)。

## 维护提示

- 应用源码与验证脚本在 `apps/mac-devpilot/`；本地验证入口是 `apps/mac-devpilot/scripts/verify.sh`。
- 验收证据在 `apps/mac-devpilot/docs/evidence/` 和各 Trellis 任务的 `verification.md`。
- 改代码前先读 `.trellis/spec/mac-devpilot/native/` 下的规范，以及本目录 `planning/SECURITY.md` 与 `planning/ADR/002-process-ownership.md`。
