# Stage 0：仓库基线只读快照（`00-repo-baseline-snapshot.md`）

- **快照日期**：2026-12-06
- **主工作区**：`/Users/example/orca/workspaces/oh-my-tools/langouste`
- **当前分支与提交**：`bingooyong/plan-desktop-assistant-local` @ `c6a3060`（与 `main` / `origin/main` 同步）
- **其他分支与工作树（严格只读、禁止写入/清理）**：
  - `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools`（`main` @ `c6a3060`，干净，严禁触碰）
  - 其余本地特性分支（`feat/devpilot-clipboard`、`feat/devpilot-ports`、`feat/mac-devpilot`、`feat/smart-break` 等）相对 `main` 均 `ahead=0`
- **唯一待审计主规划文档**：
  - [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md)（492 行、6 个主章节、5 个开放决策 `OD-1..OD-5`）

## 核心核验目录与锚点文件
- **App 与 UI 层**：`apps/mac-devpilot/Apps/MacDevPilot/`（`MacDevPilotApp.swift`、`ServiceMenuView.swift`、`ClipboardController.swift`、`ClipboardPanel.swift`、`ClipboardHotKey.swift`、`ClipboardPasteboard.swift`、`ClipboardPreferences.swift`、`ClipboardSettingsView.swift`、`PortsView.swift`、`SettingsWindowController.swift`、`SmartBreakController.swift`、`SmartBreakDetectors.swift`、`SmartBreakViews.swift`、`BreakOverlayCoordinator.swift`、`Info.plist`）
- **核心 Swift 6 包**：`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`（`ClipboardCapturePolicy.swift`、`ClipboardDiskStorage.swift`、`ClipboardHistoryRepository.swift`、`ProcessExecutor.swift`、`CommandPolicy.swift`、`ManagedRunnerTransport.swift`、`ManagedTmuxController.swift`、`LaunchAuthorizationBroker.swift`、`SafeProcessTerminator.swift`、`ProcessProtectionPolicy.swift`、`ConfigRepository.swift`、`ConfigRepositoryStorage.swift`、`DiagnosticRedactor.swift`、`OperationJournal.swift`、`SmartBreakScheduler.swift`、`SmartPauseEngine.swift`、`PortInventoryService.swift`、`LsofListenerScanner.swift`）
- **Runner**：`apps/mac-devpilot/Tools/DevPilotRunner/main.swift`
- **V2 既有规划与资源门禁**：`docs/oh-my-tools-v2/PLAN.md`、`docs/oh-my-tools-v2/MACDEVPILOT-MODULES.md`、`docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md`
- **ToolDock 与本地规范**：`apps/web/src/tools/index.ts`、`apps/desktop/package.json`、`.trellis/spec/mac-devpilot/native/clipboard.md`

## 审计硬性纪律（所有 Worker 必须遵守）
1. **单文件写入隔离**：每个 Worker 每轮只允许写入各自唯一指定的 `docs/mac-devpilot/desktop-assistant-audit/rounds/` 文档；严禁改动业务代码、`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、他人回合文档或其他工作树；严禁运行 `git commit`、`git push`、`xcodebuild` 或操作 `/Applications/MacDevPilot.app`。
2. **零秘钥 / 零隐私**：严禁读取 `~/.hermes/.env`、`auth.json`、`config.yaml`、`~/.openclaw/openclaw.json`、`~/.openclaw/credentials/`、`~/Library/Application Support/MacDevPilot/`、Cookie、Token、OAuth/TOTP 材料或任何真实聊天会话记录。
3. **口径三分法**：所有数据、指标与前提必须标注 `[实测基线]`、`[统计推导/工程估算]` 或 `[待业务与合规签署]`，禁止将未验证假设伪装成实测事实。
4. **实证优先**：空泛挑刺不计分，每条缺陷/反例必须给出精确 `file:line`、时序推演或定量算式，并提供可验证的修复路径。
