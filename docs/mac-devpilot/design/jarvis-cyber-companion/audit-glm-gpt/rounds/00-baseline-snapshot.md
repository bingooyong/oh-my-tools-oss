# Stage 0B · 对抗审计基线快照（Pattern 11 · GLM vs GPT）

- **审计目标目录**：`docs/mac-devpilot/design/jarvis-cyber-companion/`
- **Git 分支 / 提交**：`main` @ `68a5c79ec6ca929459f9740087ecec3096e54c43`
- **Stage 0A 实时探测模型阵容**（2027-01-01，Orca v1.4.329 `agent installed` + `agent models` 实时探测）：
  - **蓝方（Blue Team · Architect / Defender）**：Orca agent `zcode`，模型 `account:zai-individual-coding-plan/GLM-5.4`（`--effort high`，备选 `GLM-5.3`；注：`pi` 在本机未安装，`zcode` 为当前实时探测到的 GLM 承载 Agent）
  - **红方（Red Team · Bug-Finder / Falsifier）**：Orca agent `codex`，模型 `gpt-6.3-astra`（`--effort high`，备选 `gpt-6.2-sol` / `gpt-6.1-sol`）
  - **独立裁判（Referee）**：协调者（Gemini，第三独立厂商家族）

## 冻结文件 SHA-256 校验和

| 文件路径 | SHA-256 |
| --- | --- |
| `docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md` | `cb15fb9ff870e0cac340459bc5d2f56927188cad0f2a79d8a2298e15f034e007` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md` | `0782f864d91c69b0a5afeaab6d8ee705c91ac14b20e49d84afa28b6b3e472b39` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md` | `924a5cbbdf99aca6ff70676531bc5bd7c23f4d28a9677ac5ef40c8e6fe7d5b1a` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md` | `7f78249a3e6f91587d85f60aa0b7efa891565593222eb5d52e0dff362f195100` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md` | `720451bf1556c7465d259f0afec7fe5d495ce0fe0a37957a6c32a353d52dc255` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md` | `b8dfeb0a15bf2a727ce9c4cd776910e4aca5a02991c5c80b5bfebfea3dc794d0` |
| `docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md` | `84a46e535f30b9fa7f01d3a7fbf575d1a2059d2f9073f5b42d933320709a031b` |
| `docs/mac-devpilot/research/jarvis-cyber-companion/README.md` | `c61c91d72abdc704e22207f37f54f121852634c9bef778798cfdd74f42c1200e` |

## 源码锚点与规范锚点

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift`
- `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift`
- `apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift`
- `.trellis/spec/mac-devpilot/native/index.md` 及 `local-llm-and-organizer.md`、`desktop-pet.md`、`alfred-assistant.md`、`mcp-bridge.md`、`window-management.md`、`smart-break.md`、`ui-design-system.md`
- 仓库根目录 `LICENSE`（GNU GPL v3）

## 强制边界与写隔离规则

1. **单文件写入隔离**：蓝方只写 `rounds/02-round1-blue.md`（Round 2 只写 `rounds/04-round2-rebuttal.md`）；红方只写 `rounds/03-round1-red.md`（Round 2 只写 `rounds/05-round2-audit.md`）。
2. **严禁修改**：`PRD.md`、`01`–`06`、任何仓库源码、以及 `git commit` / `git push`。
3. **零密钥边界**：严禁读取 `.env`、`auth.json`、Keychain、凭据目录、cookies、OAuth/TOTP/2FA 密钥或私有会话日志。
4. **证据纪律**：每条缺陷/硬化建议必须引用精确 `file:line`、具体执行序列或数学反例；量化指标标注 `[实测基线]` / `[推导估算]` / `[待业务拍板]`。
