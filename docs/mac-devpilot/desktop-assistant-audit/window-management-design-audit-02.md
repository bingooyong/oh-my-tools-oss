# MacDevPilot Window Management — Pattern 11 Design Audit (Round 2)

- **Pattern**: Pattern 11 (`adversarial-audit`), Round 2 read-only verification
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Direct read-only `codex exec` fallback confirmed by coordinator (`orca` runtime unavailable).
- **Audited package**: Revised `.trellis/tasks/12-28-macdevpilot-window-management/{prd.md,design.md,implement.md}`

## 1. Verdict: **REVISE (4 surgical fixes remaining; 9/11 Round-1 findings CLOSED)**

## 2. WM-01..WM-11 Closure Matrix

| ID | Status | Notes |
|---|---|---|
| WM-01 | **CLOSED** | Synchronous immutable target capture specified for all 3 entry points (`design.md:276–279`, `prd.md:55,69`). *See new Med note below on Menu Bar stale capture.* |
| WM-02 | **CLOSED** | Owner-token, process-incarnation-scoped EUI leases & idempotent release specified (`design.md:294–305`). |
| WM-03 | **CLOSED** | Strict `kAXWindowRole` / `kAXStandardWindowSubrole`, modal, exact layer `0`, size & writability fail-closed checks (`design.md:283–292`). |
| WM-04 | **OPEN (minor)** | `WindowLayoutProcessIncarnation.launchTimeMicros` is non-optional `UInt64`, yet comment says `nil` when unavailable (`design.md:152–155, 282`); `implement.md:18` lacks explicit `proc_pidinfo` fallback test item. |
| WM-05 | **CLOSED** | Shared recording leases & `ClipboardSettingsView` / `SmartBreakViews` scope added (`design.md:264–268`, `implement.md:16–17`). |
| WM-06 | **CLOSED** | Atomic register-candidate-before-release-old replacement (`design.md:264–267`, `implement.md:16`). |
| WM-07 | **CLOSED** | `@MainActor`, `baseline`/`revision`, verified writes, `onStateDidChange` reconciliation (`design.md:210–225, 333`, `implement.md:10`). |
| WM-08 | **PARTIAL** | JSON object wire format frozen, but `JSONDecoder` does not detect duplicate keys; need explicit duplicate-key UTF-8 JSON pre-scanner / raw parser contract (`design.md:334–355`, `implement.md:10`). |
| WM-09 | **CLOSED** | Partial-failure rollback/retain & `restore` `peek → apply → commitPop` (`design.md:307–315`, `implement.md:6,18`). |
| WM-10 | **CLOSED** | Undersized target clamping/rejection, topology generation, mirror dedup, rounding & exact `accepts` bounds (`design.md:317–325`, `implement.md:6`). |
| WM-11 | **CLOSED** | Dedicated serial executor, `1.2s` deadline, `0.35s` timeout & cancellation checks (`design.md:307–308`, `implement.md:18`). |

Round-1 citation corrections verified repaired in `prd.md:21–36`.

## 3. Remaining Surgical Blockers

1. **High — Swift 6 isolation boundary for `AXUIElement` (`design.md:277–278, 308`)**: `WindowLayoutCapturedTarget` carries `axElement` across `MainActor ↔ WindowLayoutAXExecutor` without a frozen `Sendable`/handle contract under `SWIFT_STRICT_CONCURRENCY = complete` (`project.pbxproj:142–143`).
   - **Fix**: Keep `AXUIElement` handles confined inside `WindowLayoutAXExecutor` behind an opaque `Sendable` handle (`WindowLayoutTargetHandle`), exposing only immutable value snapshots to `MainActor`.
2. **Med — Menu Bar stale capture (`design.md:279`, `ServiceMenuView.swift:855–872`, `implement.md:24`)**: `NSWorkspace.didActivateApplicationNotification` does not fire when the user switches W1→W2 inside the same external app or opens `MenuBarExtra` while the external app remains frontmost.
   - **Fix**: When a Menu Bar action fires while an external app is frontmost, resolve that app's live focused window synchronously on the executor; when DevPilot is frontmost, use the snapshot captured right before DevPilot activated (e.g. `didDeactivateApplicationNotification` or synchronous menu-open hook) and add harness coverage.
3. **Med — Duplicate JSON key enforcement (`design.md:334–355`, `implement.md:10`)**: Swift's `JSONDecoder` ignores duplicate keys inside objects.
   - **Fix**: Require a strict pre-decode JSON scanner/parser rejecting duplicate keys per object scope (plus unknown/missing keys, explicit `null`, bare `NaN`/`Infinity`) before `JSONDecoder`, with duplicate-key unit tests.
4. **Med/Low — `WM-04` optionality & `proc_pidinfo` test owner (`design.md:152–155, 282`, `implement.md:18`)**: Clarify `launchTimeMicros: UInt64` is non-optional on `WindowLayoutProcessIncarnation` while the *field* on target/history is `WindowLayoutProcessIncarnation?` (never sentinel `0`), and add `proc_pidinfo(PROC_PIDTBSDINFO)` + `launchDate` fallback test item to `implement.md:18`.
5. **Low — Rollback file count typo (`design.md:391`, `implement.md:54`)**: Still says "6 个现有文件" after adding `ClipboardSettingsView.swift` and `SmartBreakViews.swift` (now **8** existing files).

## 4. Final Patch Verification & Verdict Flip — **APPROVED**

All 5 items above were patched by `@architect` (#17) and directly verified on disk by `red-team`:
- **Swift 6 `AXUIElement` boundary**: `design.md:277` confines `[UUID: AXUIElement]` exclusively inside `WindowLayoutAXExecutor` and exposes only opaque `Sendable` `WindowLayoutTargetHandle`. **CLOSED.**
- **Menu Bar stale capture**: `design.md:280` resolves the live focused window when an external app is frontmost and falls back to the pre-activation snapshot only when DevPilot is frontmost; harness assertion added in `implement.md:34`. **CLOSED.**
- **Duplicate JSON key enforcement**: `design.md:355` mandates a custom raw UTF-8 JSON pre-validator (no `JSONSerialization`) rejecting duplicate keys per object scope including `\uXXXX` escape-equivalent keys. **CLOSED.**
- **`WM-04` optionality & `proc_pidinfo` test owner**: `design.md:152–160, 283` clarifies non-optional `launchTimeMicros: UInt64` (`> 0`) vs optional `incarnation: WindowLayoutProcessIncarnation?` (no `0` sentinel); `implement.md:18, 34` includes `proc_pidinfo → launchDate → nil` fallback testing. **CLOSED.**
- **Rollback file count typo**: Updated to **8** existing files (`implement.md:54`, `design.md`). **CLOSED.**

**Final Pattern 11 Design Audit Verdict: `APPROVED` — Ready for Phase B implementation.** (Carry these exact contracts into Phase C Pattern 05 code audit.)

