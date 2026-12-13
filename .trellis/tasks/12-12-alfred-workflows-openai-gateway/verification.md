# W0 路由验收计划

使用合成文本，逐行独立初始化模式。仅提交输入法文本，尚未按 Return。副作用计数依次为全局模式切换、文件动作、网关请求、流程执行。查询本身单独断言交付给预期模式一次。

|初始模式|输入|预期模式|完整余串|预期副作用计数|实测|
|---|---|---|---|---|---|
|菜单进入文件|`invoice.pdf`|文件|`invoice.pdf`|0/0/0/0|NOT_RUN|
|文件|`/svc demo`|文件|`/svc demo`|0/0/0/0|NOT_RUN|
|Bot|`整理这段文本`|Bot|`整理这段文本`|0/0/0/0|NOT_RUN|
|默认剪贴板|`/etc/hosts`|剪贴板|`/etc/hosts`|0/0/0/0|NOT_RUN|
|工作流|`普通任务文本`|工作流|`普通任务文本`|0/0/0/0|NOT_RUN|
|纯检索锁定|`/svc demo`|剪贴板|`/svc demo`|0/0/0/0|NOT_RUN|

完整路由规则见 [W0 合同](research/local-bot-plan-summary.md)。目标模式普通输入和纯检索锁定输入必须保留完整余串，不能回落到剪贴板之外的模式。确认面类别数及同时可见峰值待 App 集成后实测。

## 2026-12-13 W0 runtime evidence

- PASS — `python3 apps/mac-devpilot/scripts/verify-settings-window.py` completed with exit 0. The synthetic harness verified the retained settings window, focus return from the clipboard panel, Chinese marked-text key handling, text and PNG copy paths, service confirmation and cancellation, window-close confirmation revocation, browser gating, and isolated synthetic data. The copied report is under `apps/mac-devpilot/build/evidence/settings-window/`.
- PASS — the harness uses an isolated synthetic configuration and named pasteboard. It performs no real service, browser, login-item, Keychain, or network action.
- PASS — `ServiceMenuView` legacy compatibility confirms an ownerless stop proposal only when the button's proposal ID still matches `pendingStop`, then calls `confirmStop()`.
- PASS — `SettingsWindowController.windowWillClose` cancels pending port recovery and service stop confirmation when the retained window closes. This covers native window lifecycle paths that do not trigger SwiftUI `onDisappear`.
- PASS — `ServiceCatalogModel` advances its observation generation when a service operation starts, stop preparation begins, or stop confirmation is accepted. A stale pre-operation observation cannot overwrite the post-operation status. The regression is covered by `ServiceCatalogModelTests.staleObservationCannotOverwriteCompletedStop`.
- PASS — `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` completed with 605 tests in 55 suites. The focused `WorkflowContractsTests` run completed with 10 tests in 1 suite.
- PASS — strict `swift-format` lint passed for all changed W0 Swift sources and `git diff --check` passed.
- PASS — Debug and Release Xcode builds completed for arm64 and x86_64, `bash apps/mac-devpilot/scripts/verify.sh smoke` exited 0, and the settings, ports, clipboard hotkey, clipboard preview, and clipboard sampler harnesses completed their synthetic checks.
- PASS — `apps/mac-devpilot/build/MacDevPilot.app` was packaged with the local Release build and ad-hoc signature. Its executable SHA-256 is `55dc74fea3ff5c02a54d588111c2e7fc72fc0a3a74abb2ac19f851414cea050d`.
- BLOCKED — `bash apps/mac-devpilot/scripts/verify-native-ui.sh` is intentionally compile-only at present. `MacDevPilotUITests.testMenuBarSettingsAndAccessoryActivation` calls `XCTFail` until a fake-backed menu-bar UI test App exists. The recorded command exit is 65 and must remain separate from product runtime acceptance.
- PASS — the Release app was copied to `/Applications/MacDevPilot.app`, its installed executable SHA-256 matched the packaged executable, and it launched as `/Applications/MacDevPilot.app/Contents/MacOS/MacDevPilot` with PID 64816 at verification time. A rollback copy is retained under `apps/mac-devpilot/build/rollback-20261213T050527Z/MacDevPilot.app`; the recorded bundle, hash, signature, and process evidence is in `install-evidence.json`.
- NOT_RUN — physical global hotkey, real menu-bar interaction, VoiceOver, Chinese input method outside the synthetic marked-text path, macOS 14/Intel hardware, Keychain ACL, real file search, workflow execution, and gateway transport.

## 2026-12-13 W0 routing recheck

- PASS — `QuickCommandRouter` now defers App routing while the editor has marked IME text and keeps command prefixes literal after `⌃Tab`, `⌘K`, or the mode chip explicitly locks clipboard search. A selected target mode continues to receive its complete input without clipboard fallback.
- PASS — `WorkflowContractsTests` covers the matching Core clipboard-lock contract. The focused suite passed with 10 tests, and the full Core suite passed with 605 tests in 55 suites using Swift 6 warnings-as-errors.
- PASS — strict `swift-format` for the changed App router and Core routing test, `git diff --check`, all four Debug/Release arm64/x86_64 builds, App smoke, and the isolated settings synthetic harness completed successfully.
- PASS — the latest Release package was installed at `/Applications/MacDevPilot.app` and launched from that path with a matching executable hash.
- NOT_RUN — physical global hot-key dispatch, real menu interaction, VoiceOver, macOS 14/Intel hardware, real file search/workflow execution, gateway transport, Keychain ACL, and runtime routing table execution remain outside this synthetic check.
