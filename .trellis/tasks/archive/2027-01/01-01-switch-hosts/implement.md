# SwitchHosts Wave 1 MVP 实施计划（implement.md）

- **Wave S-1A（并行，文件完全不相交）**
  - [ ] `hosts-spec-adr-impl` (T0)：`SECURITY.md`（`ADR-HOSTS-01`）、`.trellis/spec/mac-devpilot/native/hosts-manager.md`、`index.md`
  - [ ] `hosts-core-store-impl` (T1)：`HostsModels.swift`、`HostsAggregator.swift`、`HostsStore.swift`、`HostsStoreAggregatorTests.swift`
  - [ ] `hosts-writer-impl` (T2)：`HostsPrivilegedWriter.swift`、`HostsPrivilegedWriterTests.swift`
- **Wave S-1B（串行，依赖 S-1A）**
  - [ ] `hosts-app-ui-impl` (T3 UI)：`HostsManagerController.swift`、`HostsManagerViews.swift`
- **Wave S-1C（串行，依赖 S-1B；唯一 `project.pbxproj` 所有者）**
  - [ ] `hosts-shell-wiring-impl` (T3 接线)：`project.pbxproj`、`SettingsWindowController.swift`、`MacDevPilotApp.swift`、`ServiceMenuView.swift`、`AlfredCommandCoordinator.swift`
- **Verification Gate（Pattern 05，独立只读，最多 2 轮 `REVISE`）**
  - [ ] `core-verifier-sh` + `ui-auditor-sh`
