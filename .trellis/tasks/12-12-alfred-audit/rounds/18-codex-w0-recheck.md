# Codex W0 recheck

- Task: `.trellis/tasks/12-12-alfred-workflows-openai-gateway`
- Scope: read-only closure review after W0 fixes
- Reviewer: Codex
- Date: 2026-12-13
- Verdict: **APPROVE for entering full W0 validation**

## Closure checks

### W0-001 build failure — closed

`ServiceCatalogModel.confirmStop()` now treats the throwing approval result as a success condition with `(try? confirmationStore.approve(...)) != nil` at `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:276-285`. The Core package compiled and the full test suite completed successfully.

Observed command result:

```text
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore \
  -Xswiftc -warnings-as-errors --no-parallel
```

`604 tests in 55 suites passed`.

### W0-002 format failure — closed

The strict formatter check completed with exit code 0 for the W0 Core and App files, including `ServiceCatalogModel.swift`, `ConfirmationArbiter.swift`, `MacDevPilotApp.swift`, `PortsView.swift`, `SettingsWindowController.swift`, `ServiceMenuView.swift`, `ServicesSettingsView.swift`, `QuickCommandPanel.swift`, and `GlobalHotKeyRegistry.swift`.

### W0-003 legacy confirmation compatibility — closed

`ServiceMenuView` now resolves an explicitly supplied store or the model's shared store at `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:22-38`. When a legacy model has no store, `usesLegacyConfirmation` allows the existing model-owned pending proposal to render and block the menu at `ServiceMenuView.swift:104-124`. This preserves harness callers that construct the view without a store while the application path uses the process-wide store.

### W0-004 active-mode and routing behavior — closed for W0 entry gate

The active-mode fallback remains constrained in `QuickCommandPanel.swift:43-55`. A selected target mode returns the submitted input unchanged. `/find` and `/wf` are considered only when extensions are explicitly approved. Core `PanelRouter` independently confirms the same default-off and selected-mode behavior in `WorkflowContracts.swift:63-91`, with regression coverage in `WorkflowContractsTests.swift:5-55`.

The App and Core routers remain separate implementations. This is a Medium maintainability risk for later feature slices, but it is documented and does not block the W0 validation pass because both current contracts have matching default and active-mode semantics.

## Shared confirmation and hot-key checks

- The application creates one `ConfirmationArbiterStore` at `MacDevPilotApp.swift:126-130` and passes it to `ServiceCatalogModel`, `SettingsWindowController`, `PortsViewModel`, and `ServiceMenuView` at `MacDevPilotApp.swift:130,149-151,180-185` and `MacDevPilotApp.swift:12-19`.
- Service, port, and settings approval paths validate proposal ID and owner before calling approval, and use button approval at `ServiceCatalogModel.swift:280-285`, `PortsView.swift:359-363`, and `SettingsWindowController.swift:440-444`.
- `GlobalHotKeyRegistry` maps `eventHotKeyExistsErr` to conflict and forwards non-main-thread Carbon callbacks to the main actor at `GlobalHotKeyRegistry.swift:134-143,200-220`.
- The Xcode project includes the three new App source files in both file references and the Sources phase at `MacDevPilot.xcodeproj/project.pbxproj:33-35,68-70,84,109`.

## Build evidence

```text
xcodebuild -project apps/mac-devpilot/MacDevPilot.xcodeproj \
  -scheme MacDevPilot -configuration Debug -sdk macosx -arch arm64 \
  build CODE_SIGNING_ALLOWED=NO
```

Result: `BUILD SUCCEEDED`.

`git diff --check` also passed for the report and current worktree changes.

## Remaining validation state

The following remain runtime or platform checks and were not claimed by this recheck:

- real menu interaction and physical global hot-key dispatch
- Chinese IME GUI behavior and VoiceOver
- macOS 14 and Intel validation
- packaging, installation, and launch from `/Applications`
- real file-search/workflow execution, gateway, Keychain, cloud, and network paths

The W0 implementation can proceed to the full-scope validation step. The duplicate App/Core router should be consolidated or covered by parity tests before enabling file-search and workflow execution in a later slice.
