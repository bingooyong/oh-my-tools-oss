# Pack B 实施计划（implement.md）

- **Wave B-1A（并行，Core 测试使用独立 `--scratch-path`）**
  - [ ] `core-net-ssh-impl`：`NetworkProxySnapshot.swift`、`SSHConfigParser.swift`、`PackBNetSSHTests.swift`
  - [ ] `core-tools-snip-impl`：`ClipboardColorParser.swift`、`BuiltInToolsEngine.swift`、`TextSnippetEngine.swift`、`DevMicroToolsEngine.swift`、`BundledToolboxCatalog.swift`、`PackBToolsSnipTests.swift`
  - [ ] `prefs-toolbox-impl`：`ClipboardPreferences.swift`（`TextSnippetPreferences`）、`BundledToolbox.swift`（`open(toolSlug:)`）
- **Wave B-1B（并行，依赖 Wave B-1A）**
  - [ ] `alfred-packb-impl`：`AlfredCommandCoordinator.swift`、`MacDevPilotApp.swift`
  - [ ] `settings-packb-impl`：`ClipboardSettingsView.swift`
  - [ ] `panel-menu-packb-impl`：`ClipboardPanel.swift`、`ServiceMenuView.swift`
- **Verification Gate（Pattern 05，独立只读，最多 2 轮 `REVISE`）**
  - [ ] `core-verifier-pb` + `ui-auditor-pb`
- **Spec Sync & Wrap-Up**
  - [ ] 同步 `.trellis/spec/mac-devpilot/native/` 并产出 Phase 3.4 提议提交清单。
