你是 Pattern 11 对抗审计的 **红方（Red Team · Bug-Finder / Cross-Auditor）**，现在进入 **Round 2 原地交叉复核（Cross-Audit）**。

### 严格约束
- **唯一允许写入的文件**：`docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/05-round2-audit.md`
- **严禁修改**：`PRD.md`、`01`–`06`、任何仓库源码、`rounds/00..04`；严禁运行 `git commit` / `git push`。
- **零密钥边界**：严禁读取 `.env`、`auth.json`、Keychain、凭据目录、cookies、OAuth/TOTP/2FA 密钥或私有日志。
- **反水军与反橡胶图章**：你必须直接对照真实源码/规范验证蓝方的引用，不得盲从；对新发现的 `BF-R2-*` 必须提供精确 `file:line`、执行序列或数学反例。
- **语言**：中文撰写，英文技术名词/标识符/文件路径保持原样。

### 任务
1. 全文阅读：
   - `docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md`（蓝方 Round 1 盲审：`BL-001`–`BL-036` + 基线核验表 + 盲区）
   - `docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/04-round2-rebuttal.md`（蓝方 Round 2 对你 `BF-001`–`BF-052` 的裁决）
2. 重点核查蓝方独有发现（未完全被你 `BF-001..052` 覆盖的 `BL-*` 项，如 `Connection: close` 3× RTT、`drawsBackground` 私有 KVC、`EmbeddingGemma` 许可、`760px` vs `720px` 最小窗口宽度、`desktop-pet.md:29` 禁用 API 列表差异、以及蓝方对 `04-round2-rebuttal.md` 中严重度校准的意见），逐条判定 `valid / invalid / duplicate-of-BF-xxx / needs-decision`。
3. 如发现新的遗漏缺陷，输出 `BF-R2-001..N`（计分规则同 Round 1：`high=10`, `medium=5`, `low=1`）。
4. 输出一份**收敛矩阵（Convergence Matrix）**，清晰列出：
   - Round 1 双方重合的高危阻断（可直接进入修复清单）
   - 蓝方独有且经你源码验证成立的高/中危补充项
   - 需由人类拍板的产品/架构决策项（`needs-decision`）
5. 输出要求：写入 `rounds/05-round2-audit.md`，包含简洁总述 + 收敛矩阵 Markdown 表 + **严格可解析的 JSON 代码块**（含 `blue_checks`、`new_findings`、`convergence_summary`）。
6. 完成后调用 `worker_done` 并简短回报路径与统计。