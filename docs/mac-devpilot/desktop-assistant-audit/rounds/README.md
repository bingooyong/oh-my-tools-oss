# 对抗性多智能体审计原始轮次归档（`rounds/`）

> **只读存证目录**：本目录下的 `00-*` 至 `06-*` 文档为 Orca 受控对抗评审 Run `run_d18b4fa1a8b3`（基线分支 `bingooyong/plan-desktop-assistant-local @ c6a3060`，评审日期 `2026-12-06`）各异构专家的一手原始产出，按“单轮单文件写入隔离”原则**原样封存（Verbatim）**，未经协调者删改。

## 关联主文档与裁决台账

- **审计后定稿主规划（v2.0）**：[DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](../../DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md)
- **Referee 终裁与跨轮次追踪台账**：[adversarial-audit-ledger.md](../adversarial-audit-ledger.md)

## 轮次文件清单一览（含精确行数与 SHA-256 校验和）

| 序号 | 档案文件 | 轮次 | 执行角色与模型 | Dispatch / Task ID | 最终状态 | 行数 | 字节数 | SHA-256 | 核心产出摘要 |
| :---: | :--- | :---: | :--- | :--- | :---: | ---: | ---: | :--- | :--- |
| 00 | [00-repo-baseline-snapshot.md](./00-repo-baseline-snapshot.md) | Stage 0 | Coordinator 只读快照 | — | 封存 | 23 | 3,505 | `4e97f3d184be2509bc8cf601b5c53c9945300fb1405fc3aa70533bc2d74424d9` | 分支/工作树基线、核心核验文件锚点、零秘钥与口径三分法纪律 |
| 01 | [01-round1-gemini-arch.md](./01-round1-gemini-arch.md) | Round 1 | W1 系统与 Swift 6 架构师（`antigravity/gemini-4-neon`） | `ctx_be2f7d6cf41c` / `task_38cd7ccee141` | `succeeded` | 377 | 62,524 | `619271caab6cacead1695cba38148593d1684f249e442b49db32cbc8dfda51f2` | `ARCH-001..012`（7 High / 4 Med / 1 Low = 91 分）、Swift 6 补丁、双配置内存预算与 `1A/1B` 拆分 |
| 02 | [02-round1-gpt-bugfinder.md](./02-round1-gpt-bugfinder.md) | Round 1 | W2 需求澄清与形式化反例审计（`codex/gpt-6.1-sol`） | `ctx_138ad674d971` / `task_a22fea231e52` | `succeeded` | 442 | 51,901 | `58f89c448e8224ab996880ffa11d3004357d86c004a05057b03a176b10723558` | `REQ-001..020`、`BF-001..012`（2 High / 9 Med / 1 Low = 66 分）、PNG `tEXt` 与正则可复现反例 |
| 03 | [03-round1-claude-redteam.md](./03-round1-claude-redteam.md) | Round 1 | W3 红队安全 & 产品范围审计（`claude/fable` / GLM-5.4） | `ctx_656c2cd445fd` / `task_906c78947603`（原 `ctx_5910824c73b1` 配额中止） | `succeeded` | 1,395 | 111,033 | `4525b4aa27fb3299b0e86dacd9b3cd9475e6027fc8291b1786094c082343b6d4` | `SEC-001..021`（7H/12M/2L）、`SCOPE-001..022`（8H/13M/1L）、`EXP-01..06` 与业务合规签署项 |
| 04 | [04-round2-gemini-rebuttal.md](./04-round2-gemini-rebuttal.md) | Round 2 | W1 架构师交叉质证与收敛辩护（`antigravity/gemini-4-neon`） | `ctx_8289eca50f74` / `task_8eac6798d70f` | `succeeded` | 375 | 46,414 | `e634e756e67f0f1d3116fc34e1ccd7df6b76efe4c1548ae3a76df2123bb88834` | 38 条交叉裁决（34 `confirmed` / 0 `false-positive` / 4 `disputed`）、五大技术交锋修订与 `ConfirmationArbiter` |
| 05 | [05-round2-gpt-crossaudit.md](./05-round2-gpt-crossaudit.md) | Round 2 | W2 形式化交叉证伪与收敛矩阵（`codex/gpt-6.1-sol`） | `ctx_47b29ac26e29` / `task_cfc036f5fbd9` | `succeeded` | 893 | 71,485 | `eb175b641315494a5bc32c118925becc168ca1ca2177186139eff4d29ec8e6d4` | 62 条机读裁决、7 条 Round 2 补丁反例 `BF-R2-001..007`（1H/6M = 40 分）、25 行 `REQ/OD` 互斥收敛矩阵 |
| 06 | [06-round2-claude-rebuttal.md](./06-round2-claude-rebuttal.md) | Round 2 | W3 红队复核与范围收口（`claude/fable` / GLM-5.4） | `ctx_d95741d71f1c` / `task_f6275fa23e36`（写完报告后于 21:16 触发周配额 429 并由协调者 cleanly stop） | `stopped`（完整落盘 `775` 行，无缺页） | 775 | 55,750 | `5fd1ee8d58c9863f2ae5e5633d0d775211bd59416e2ee0773773dbb04ae64568` | 对 `ARCH-001..012`（11 `confirmed` / 1 `disputed`）与 `BF-001..012`（12 `confirmed`）裁决、`R2-EXP-01..05`、Track A/B 拆分与 `B+′` |

> **完整性说明**：
> - `ctx_5910824c73b1`（原 W3 `antigravity/claude-opus-5-5`）在触发第三方 5 小时配额 429 后未改动任何文件即由协调者停止，随后切换 `claude/fable`（GLM-5.4）在 `ctx_656c2cd445fd` 完整交付 `03-round1-claude-redteam.md`。
> - `ctx_d95741d71f1c`（Round 2 W3 `claude/fable`）已于 21:13 完整写入并复核 775 行 `06-round2-claude-rebuttal.md`，在发送结束回执阶段遇到周限额 429 后由协调者执行 `worker-stop` 收口。
