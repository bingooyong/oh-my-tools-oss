# Codex W0 implementation audit

- Task: `.trellis/tasks/12-12-alfred-workflows-openai-gateway`
- Scope: read-only review of the current W0 implementation
- Reviewer: Codex
- Date: 2026-12-13
- Verdict: **REVISE — full validation is blocked**

## Findings

### W0-001 — High — Core build is currently broken in the shared confirmation path

`ServiceCatalogModel.confirmStop()` passes the result of `ConfirmationArbiterStore.approve(...)` directly into a `guard` condition at `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:275-278`. The store method returns `ConfirmationProposal`, not `Bool`, so Swift compilation fails with `cannot convert value of type 'ConfirmationProposal' to closure result type 'Bool'` at line 277.

Reproduction:

```text
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel
```

Result: failed during `ServiceCatalogModel.swift` compilation. The W0 Core test suite cannot run until the approval result is converted to a boolean success condition or handled with `do/catch`.

### W0-002 — High — Required strict formatting gate is failing across W0 files

The required command

```text
xcrun swift-format lint --strict \
  apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift \
  apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfirmationArbiter.swift \
  apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift \
  apps/mac-devpilot/Apps/MacDevPilot/ConfirmationArbiter.swift \
  apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift \
  apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift \
  apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift \
  apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift \
  apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift \
  apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift
```

fails with line-length, add-lines, and indentation diagnostics in `Apps/MacDevPilot/ConfirmationArbiter.swift:65,119`, `Apps/MacDevPilot/MacDevPilotApp.swift:231-235`, `Apps/MacDevPilot/PortsView.swift:389`, `Apps/MacDevPilot/SettingsWindowController.swift:170-171,430`, and `Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:276,281,326`. The W0 check gate is therefore not green.

### W0-003 — Medium — Legacy `ServiceMenuView` callers receive a private confirmation store

`ServiceMenuView` declares an `@ObservedObject` confirmation store and creates a new default store when no store is supplied at `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:14,21-27`. Existing native settings and ports harnesses construct `ServiceMenuView(model:onOpenSettings:)` without supplying the store. Their `ServiceCatalogModel` instances also commonly use the default `confirmationStore: nil` initializer. In that combination, `ServiceCatalogModel` can create `pendingStop` without publishing into the view's newly created store, while `ownsStopConfirmation` at `ServiceMenuView.swift:101-107` requires that private store to contain the proposal. The stop overlay is then not rendered and the existing caller cannot complete the stop flow.

Either all callers need the same shared store, or the view must derive ownership from the model when the model is operating without a store. The current optional/default combination does not preserve the prior behavior for those callers.

### W0-004 — Medium — App and Core keep duplicate routing implementations

`PanelRouter` in `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:58-91` is the Core routing contract, while `QuickCommandRouter` in `apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:38-76` independently implements the same command prefixes and feature gates. The App controller uses the duplicate at `QuickCommandPanel.swift:88-90,223-225`. The two contracts already differ in available controls and state representation, including Core's `hasMarkedText` and `clipboardSearchLocked` parameters, which the App router does not expose. Future changes can therefore pass Core tests while the native panel follows different behavior. The W0 implementation should route through one contract or add an explicit parity test covering both entry points.

## Verified positive paths

- `QuickCommandRouter.route` preserves all input when `currentMode.isTargetMode` is true at `QuickCommandPanel.swift:43-45`, addressing the previously reported unconditional active-mode fallback.
- `/find` and `/wf` are guarded by `extensionsApproved` at `QuickCommandPanel.swift:46-55`, and Core defaults both flags to `false` at `WorkflowContracts.swift:14-21`.
- The application constructs one Core-backed `ConfirmationArbiterStore` and passes it to the catalog, settings, ports, and menu at `MacDevPilotApp.swift:126-151,180-185`.
- `GlobalHotKeyRegistry` maps `eventHotKeyExistsErr` to `.conflict` at `GlobalHotKeyRegistry.swift:134-143` and dispatches non-main-thread callbacks through `Task { @MainActor ... }` at `GlobalHotKeyRegistry.swift:211-218`.
- The Xcode project includes the three new App files in both file references and the Sources phase at `MacDevPilot.xcodeproj/project.pbxproj:33-35,68-70,84,109`.

## Gate decision

Do not enter full W0 validation or claim implementation readiness. Fix W0-001 and W0-002 first. Resolve W0-003 before relying on existing native harnesses. W0-004 should be closed before adding file-search or workflow execution paths so command behavior has one authoritative contract.
