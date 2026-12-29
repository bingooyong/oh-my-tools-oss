# MacDevPilot Window Management — Phase C Pattern 05 Code Audit (Round 1)

- **Pattern**: Pattern 05 (`review-critique`), cross-family read-only code review
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Direct read-only `codex exec` fallback confirmed by coordinator (`orca` runtime unavailable).
- **Scope**: 11 new files (6 Core + 1 Core tests + 4 App) and 9 modified App/project files (`+695/-94` lines) against HEAD `73b5ec7f4f1d4f6d5d53c9c1e622c3845ff02fe2` and approved design package (`design.md`, `window-management-design-audit-01/02.md`).
- **Verification**: All key `file:line` citations independently re-verified on disk by `red-team`. Static audit only (no repo edits, builds, or TCC probes; `xcodebuild` remains env-blocked on Xcode license agreement).

## 1. Verdict: **REVISE**

**2 High + 10 Med + 1 Low** defects found — all owned by `app-eng` (note: **C11** touches existing `ClipboardController.swift`, outside the original 8-file wiring list; coordinator approval or follow-up tracking needed). Pure `DevPilotCore` logic (`WindowLayoutPreferences.swift`, `WindowLayoutGeometry.swift`, `WindowLayoutHistory.swift`, `WindowLayoutCommandParser.swift`, `WindowLayoutShortcut.swift`) passed static inspection cleanly!

## 2. Findings Table

| ID | Severity | Owner | Summary | Exact file:line |
|---|---|---|---|---|
| C01 | **High** | `app-eng` | Superseding an operation discards its undo bookkeeping, including completed/unreverted writes | `WindowLayoutCoordinator.swift:615` |
| C02 | **High** | `app-eng` | Synchronous `captureTargetSync` (`queue.sync`) and `retainHandle`/`releaseHandle` block MainActor behind remote AX calls | `WindowLayoutAXEngine.swift:605, 665, 674` |
| C03 | Med | `app-eng` | Cancellation, topology & deadline checks miss individual AX messages in `applyPositionSizePosition`, EUI acquire, and settle reads | `WindowLayoutAXEngine.swift:810–816, 878–880, 950–957` |
| C04 | Med | `app-eng` | Hotkey, Menu Bar, and Picker commits leak captured AX handles (`refCount` starts at 1, retained to 2, released once to 1) | `WindowLayoutAXEngine.swift:647`, `WindowLayoutCoordinator.swift:595, 599, 709` |
| C05 | Med | `app-eng` | Successful `/win` execution (`nil` return) is converted into `"窗口布局不可用。"` via `??` operator | `MacDevPilotApp.swift:335–336`, `WindowLayoutCoordinator.swift:487`, `AlfredCommandCoordinator.swift:903` |
| C06 | Med | `app-eng` | Menu Bar fallback stores only `lastExternalApp` (not a pre-activation window handle) and runs even when frontmost app is neither eligible external nor DevPilot | `WindowLayoutCoordinator.swift:514, 874–879, 912–921` |
| C07 | Med | `app-eng` | Mixed-layer same-bounds CG windows bypass layer whitelist (`hasNonZeroLayerMatch` discarded) | `WindowLayoutAXEngine.swift:230, 1051` |
| C08 | Med | `app-eng` | `>= 80` vs `> 80` mismatch: generated `80×80` layout (`center 10%` on `800×600`, `screenGap = 32`) cannot subsequently be captured/restored | `WindowLayoutGeometry.swift:305`, `WindowLayoutAXEngine.swift:406–407` |
| C09 | Med | `app-eng` | `ClipboardHotKeyRecorder` lacks `didResignKey` observer, so activating another app mid-recording leaves every global hotkey suspended | `ClipboardSettingsView.swift:1373` |
| C10 | Med | `app-eng` | Failed hotkey restoration after recording silently drops reservations and leaves `GlobalSmartBreakHotKeyAdapter.isRegistered` stale (`true`) | `GlobalHotKeyRegistry.swift:475, 523` |
| C11 | Med | `app-eng` / `coord` | Replacement transaction excludes clipboard preference persistence (`ClipboardController` saves after `hotKey.replace` already unregistered old chord) | `GlobalHotKeyRegistry.swift:412`, `ClipboardController.swift:282–288` |
| C12 | Med | `app-eng` | `history.prune(keeping: Set(cycleByWindow.keys))` wipes valid undo history for live non-cycled / custom-layout windows — in BOTH `pruneExitedHistoryIfNeeded` AND `handleAppTerminated` | `WindowLayoutCoordinator.swift:682–686, 883–887` |
| C13 | Low | `app-eng` | Disabled/recovery state still invokes `onBeforePresent` capture hook unnecessarily (early-returned inside coordinator, still fires hook) | `MacDevPilotApp.swift:304`, `QuickCommandPanel.swift:292` |

## 3. Key Fixes & Counterexamples

- **C01 (High)**: Op A moves W1; before A's MainActor continuation finishes, Op B calls `cancelActiveOperation()` replacing `activeOperationID`. A fails `guard self.activeOperationID == operationID` (`WindowLayoutCoordinator.swift:615`) and drops W1's undo frame. **Fix**: Reconcile physical outcome (`.applied` / unreverted `.partiallyApplied` / `.restore` `commitPop`) into history unconditionally; gate only UI status/focus updates on `activeOperationID == operationID`.
- **C02 (High)**: MainActor calls `captureTargetSync`, which executes `queue.sync` behind any running apply/settle plus remote AX reads. **Fix**: Provide async capture before panel `orderFront` (preserving capture-before-present ordering without blocking MainActor); enqueue `retainHandle`/`releaseHandle` asynchronously where ordering is preserved by FIFO serial queue.
- **C03 (Med)**: Topology change during `readAXSize` at `WindowLayoutAXEngine.swift:952` or `955` still writes `writePoint` on line 957. Settle sleeps away remaining budget then reads (`:878–880`). **Fix**: Check cancellation, `isTopologyValid()`, and remaining budget immediately before every AX message and constrain per-message timeout to remaining budget.
- **C04 (Med)**: Capture allocates `refCount = 1`; `executeCapturedTarget` retains to `2` and releases to `1`; hotkey, menu bar, and picker commit (`:709`) never release the initial reference (and early rejections at `:547, :581` release a borrowed panel ref unevenly). **Fix**: Adopt explicit transfer vs borrow ownership semantics (e.g., `consumeCapturedTarget` or explicit `releaseInitialRef` in callers) so every exit path balances to `0`.
- **C05 (Med)**: `executeQuickCommand` returns `nil` for success (`WindowLayoutCoordinator.swift:487`). `MacDevPilotApp.swift:335–336` writes `windowLayout?.executeQuickCommand(...) ?? "窗口布局不可用。"`, turning success into an error and leaving QuickCommand open (`AlfredCommandCoordinator.swift:903`). **Fix**: `guard let windowLayout else { return "窗口布局不可用。" }; return windowLayout.executeQuickCommand(...)`.
- **C06 (Med)**: `handleAppDeactivated` saves only `WindowLayoutAppInfo`, not the window handle (`WindowLayoutCoordinator.swift:874–879`). While DevPilot is frontmost, A switches W1→W2; Menu Bar click resizes W2. Also `resolveAppForMenuOrPicker` (`:912–921`) falls back even when frontmost is neither DevPilot nor eligible external. **Fix**: Retain a validated pre-activation window handle on deactivate (when enabled) and only fall back when `frontmostApp()?.isSelf == true`.
- **C07 (Med)**: One PID has same-bounds windows at CG layers `0` and `3`. `matchUniqueNormalWindow` sets `hasNonZeroLayerMatch = true`, which `readRoleSnapshot` discards (`WindowLayoutAXEngine.swift:1051`). **Fix**: Reject when `hasNonZeroLayerMatch == true` (mixed-layer ambiguity fails closed).
- **C08 (Med)**: `WindowLayoutGeometry.swift:305` clamps `center 10%` on `800×600` (`screenGap = 32`) to `80×80`; `WindowLayoutTargetValidator.validateWindow` (`WindowLayoutAXEngine.swift:406–407`) requires strict `> 80`, rejecting subsequent restore! **Fix**: Allow `>= minimumDimension` (or check `restoreReference != nil` bypass) consistently across capture/validate/restore (and add `80×80` round-trip test).
- **C09 (Med)**: `ClipboardHotKeyRecorder` (`ClipboardSettingsView.swift:1373`) has no `NSWindow.didResignKeyNotification` observer; switching apps mid-recording leaves the global lease held indefinitely. **Fix**: Observe host window key resignation and release via idempotent `stopRecording()`, cleaning up observer on view removal/dismantle.
- **C10 (Med)**: If another app grabs Smart Break's chord during recording suspension, restoration fails (`GlobalHotKeyRegistry.swift:475`), drops reservation, and leaves `GlobalSmartBreakHotKeyAdapter.isRegistered == true` (`:523`). **Fix**: Derive `isRegistered` dynamically from live registry state (like `GlobalCommandHotKeyAdapter`), surface per-owner restoration failure error, and clear stale flags.
- **C11 (Med — scope note)**: Existing `ClipboardController.swift:282–288` saves preferences *after* `hotKey.replace` already unregistered the old chord. **Fix** (needs coordinator approval for `ClipboardController.swift` or explicit follow-up ticket): wrap persist-before-release-old transaction, or track as pre-existing caller gap.
- **C12 (Med — 2 sites)**: Both `pruneExitedHistoryIfNeeded` (`WindowLayoutCoordinator.swift:682–686`) AND `handleAppTerminated` (`:883–887`) call `history.prune(keeping: Set(cycleByWindow.keys))`, wiping valid undo history for ALL live non-cycled / custom-layout windows! **Fix**: Track/expose `history.allKeys` (or filter `history` only by `pid` on termination, and pass `history.allKeys` to `liveWindowKeys` for pruning).
- **C13 (Low)**: Gate `onBeforePresent` inside `QuickCommandPanel.swift` / `MacDevPilotApp.swift:304` so disabled/recovery state doesn't invoke the capture callback at all.

## 4. Verified Invariants Summary

| Area | Status | Notes |
|---|---|---|
| 1. Default-off / 0-TCC / 0-idle-CPU | Narrow FAIL | Core gating passes; C13 remains |
| 2. Swift 6 boundary / handles | FAIL | `AXUIElement` stays queue-confined; C04 handle leak |
| 3. Focus / whitelist | FAIL | `/win` & picker identity sound; C06–C07 |
| 4. Incarnation / `windowID` | PASS (qualified) | Overflow-checked `proc_pidinfo`→`launchDate`→`nil`, no `0` sentinel; C07 mixed-layer |
| 5. EUI owner-token leases | PASS (static) | Distinct states, macOS 27 readback, idempotent release, reused-PID check; timing C02–C03 |
| 6. Executor / transaction / settle | FAIL | C01–C03 |
| 7. Hotkeys / recording | FAIL | Register-new-before-old & separate reservations sound; C09–C11 |
| 8. Preferences / JSON pre-validator | **PASS (static)** | Escapes, surrogate pairs, scoped dup keys, controls, nulls, overflow, trailing garbage, caps, baseline & backup verified |
| 9. Geometry / parser / history | FAIL (integration) | Pure Core math/parser/20-frame cap pass; C08, C12 |
| 10. UI / `project.pbxproj` / 0-TCC | FAIL (integration) | C05; `project.pbxproj` unique refs OK, zero `Pet*.swift` / forbidden tokens |
