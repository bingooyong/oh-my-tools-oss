# PasteMemo Parity Wave 1 — 实施计划（implement.md）

## 执行拓扑

- **Wave 1A（并行，文件完全不相交）**
  - [ ] `core-impl`（Child 1 `pastememo-core-hardening`）：修改 `ClipboardCapturePolicy.swift`、`ClipboardTextTransform.swift`、`URLCleanerEngine.swift`；新增 `ClipboardColorParser.swift`、`ClipboardTransformRecipe.swift`、`ClipboardQueueSplitter.swift` 及单元测试；运行 `apps/mac-devpilot/scripts/verify.sh unit`。
  - [ ] `appearance-prefs-impl`（Child 2 基础）：在 `DevPilotAppearance.swift` 新增 `DevPilotUndoToastBanner`、`DevPilotApplicationPickerSheet`；在 `ClipboardPreferences.swift` 新增 `ClipboardPanelPositionMode` 与尺寸字段及向后兼容解码/校验。
- **Wave 1B（串行，依赖 Wave 1A）**
  - [ ] `controller-impl`（Child 2+3 控制器）：在 `ClipboardController.swift` 接入 `.privateState` `CGEventSource`、面板位置/尺寸设置方法、5s 单槽撤销（删除 + 队列）、`ClipboardPasteQueueItem`（`.entry`/`.textSlice`）及队列导航/重排/反转/文本切分/安全清除。
- **Wave 1C（并行，依赖 Wave 1B）**
  - [ ] `settings-ui-impl`（Child 2 设置页）：在 `ClipboardSettingsView.swift` 接入 `DevPilotApplicationPickerSheet`、排除应用图标/名称显示、面板定位模式选择器与“重置面板尺寸”按钮；保留原有 `accessibilityIdentifier`。
  - [ ] `panel-impl`（Child 3 面板 + Child 2 预览/定位）：在 `ClipboardPanel.swift` 接入 4 种 0-TCC 定位与尺寸记忆、5s 撤销提示条、颜色色块与离线链接卡片、面板内 `⌘K` 命令面板叠加层、`.transform` 多步配方链路、`.queue` 拆分入队与导航/重排/反转/只读配方 `→ diff` 预览。
- **Verification Gate（Pattern 05，独立只读，最多 2 轮 `REVISE`）**
  - [ ] `core-verifier`：运行 `verify.sh unit`、`DevPilotPetKit` SwiftPM 测试、`verify.sh scaffold`、`verify-clipboard-preview.py --filters`、`verify-clipboard-sampler.py`（如可执行）与 `git diff --check`，并审查安全/契约边界。
  - [ ] `ui-auditor`：依据 `.trellis/spec/mac-devpilot/native/ui-design-system.md` 审计 `DevPilotAppearance.swift`、`ClipboardSettingsView.swift`、`ClipboardPanel.swift` 及 4 主题对比度/截图证据。
- **Spec Sync & Wrap-Up**
  - [ ] 更新 `.trellis/spec/mac-devpilot/native/clipboard.md` 与 `clipboard-library.md`。
  - [ ] 复核 `git status --porcelain` 与 `git diff --check`，产出 Phase 3.4 提议提交清单待用户确认。

## 验证命令

```sh
apps/mac-devpilot/scripts/verify.sh unit
swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors
apps/mac-devpilot/scripts/verify.sh scaffold
python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py --filters --output-dir apps/mac-devpilot/build/evidence/clipboard-filters
git diff --check
```

## Wave 2 执行拓扑

- **Wave 2A（并行，文件完全不相交；Core 测试使用独立 `--scratch-path` 避免 `.build/.lock` 竞争）**
  - [ ] `core-code-backup-impl`（Child D+F Core）：`ClipboardLibrary.swift`、`ClipboardBackup.swift`、新增 `ClipboardCodeHighlighter.swift`、`ClipboardCaptureRule.swift`、`ClipboardWave2CoreTests.swift`。
  - [ ] `core-mcp-impl`（Child E Core）：新增 `ClipboardMCPEngine.swift`、`ClipboardMCPServer.swift`、`ClipboardMCPBridgeTests.swift`。
  - [ ] `prefs-automation-impl`（Child E+F Prefs）：`ClipboardPreferences.swift`（`mcpEnabled`、`mcpSourceAppBlocklist`、`ClipboardAutomationPreferences`）。
- **Wave 2B（串行，依赖 Wave 2A）**
  - [ ] `controller-wave2-impl`：`ClipboardController.swift`（MCP 服务生命周期、`backupProgress`、`onCaptureMetadata` 规则评估与 CRUD）。
- **Wave 2C（并行，依赖 Wave 2B）**
  - [ ] `settings-wave2-impl`：`ClipboardSettingsView.swift`（`.dpclip` 进度条、`AI Agent 接口 (MCP)` 卡片、`自动整理规则` 卡片与编辑器）。
  - [ ] `panel-wave2-impl`：`ClipboardPanel.swift`（离主线程 `ClipboardCodePreview`、临时语言切换与 4 主题 ≥ 4.5:1 语法着色）。
- **Verification Gate（Pattern 05，独立只读，最多 2 轮 `REVISE`）**
  - [ ] `core-verifier` + `ui-auditor` 全量复验。
