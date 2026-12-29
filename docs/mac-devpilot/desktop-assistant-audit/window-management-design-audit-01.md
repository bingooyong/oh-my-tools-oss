# MacDevPilot Window Management — Pattern 11 Design Audit (Round 1)

- **Pattern**: Pattern 11 (`adversarial-audit`), read-only design review
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Orca runtime unavailable (`orca agent installed/models --json` → `runtime_unavailable`, `~/Library/Application Support/orca/orca-runtime.json` absent); coordinator confirmed direct read-only `codex exec` fallback (`gpt-6.1-sol`).
- **Audited package**: `.trellis/tasks/12-28-macdevpilot-window-management/{prd.md,design.md,implement.md}` against HEAD `73b5ec7f4f1d4f6d5d53c9c1e622c3845ff02fe2`
- **Verification**: All disputed `file:line` references independently re-verified on disk by `red-team` before issuing this report.
- **No source edits, builds, app launches, or permission probes performed.**

## 1. Verdict: **REVISE**

4 **High** + 7 **Med** design-contract defects block approval. Interaction tradeoffs (deferring `CGEventTap` drag-to-edge to Phase 2, press-to-toggle `⌃⌥Space`, inline `/win` routing, optional DI, `WindowLayout*.swift` naming) are sound; target identity, EUI ownership semantics, hotkey recording/rollback, fail-closed persistence/concurrency, and geometry edge cases need hardening before Phase B.

## 2. Findings Table

| ID | Severity | Dimension | Summary | Exact file:line |
|---|---|---|---|---|
| WM-01 | **High** | 2 | `/win` captures an application (`PanelFocusTarget`), not the promised original window; `MenuWindowVisibility` capture runs asynchronously after visibility/key changes | [design.md:261–262](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [ClipboardPanel.swift:54–65](../../../apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift), [ServiceMenuView.swift:855–872](../../../apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift) |
| WM-02 | **High** | 3 | Cancellation's unconditional EUI restoration contradicts per-PID reference counting | [design.md:274–277](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-03 | **High** | 1, 2 | Target exclusion checks `kAXSubroleAttribute` for `"AXSheet"` instead of `kAXRoleAttribute` and admits auxiliary/modal windows | [design.md:263–271](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), reference `loop/Loop/Window Management/Window/Window.swift:90–95` |
| WM-07 | **High** | 1, 6, 7 | Mutable `@unchecked Sendable` `WindowLayoutPreferencesStore` lacks serialization, revision conflict detection, and atomic runtime recovery propagation | [design.md:199–211](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:294–296](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-04 | Med | 2, 8 | `windowID` acquisition (public API vs private `_AXUIElementGetWindow`) and `launchDate == nil` sentinel policy are unresolved | [design.md:147–150](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:268](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), reference `vorssaint-utils/Sources/Vorssaint/Services/Switcher/AXWindowResolver.swift:11–29` |
| WM-05 | Med | 5, 7 | Recording suspension cannot cover existing `ClipboardHotKeyRecorder` (`private isRecording`, no callback) or `SmartBreak` recorder within declared integration scope | [design.md:250](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [ClipboardSettingsView.swift:1331–1372](../../../apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift), [SmartBreakViews.swift:1645–1672](../../../apps/mac-devpilot/Apps/MacDevPilot/SmartBreakViews.swift) |
| WM-06 | Med | 5 | Existing `GlobalHotKeyRegistry.replace` unregisters old chord first and discards `_ = restore(previous)`, so rollback is not atomic | [GlobalHotKeyRegistry.swift:170–183](../../../apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift), [design.md:251](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-08 | Med | 6, 8 | Frozen Swift signatures do not freeze JSON wire format (`[WindowLayoutAction: WindowLayoutShortcut]` encodes as array by default) or strict unknown/null-key decoding | [design.md:56](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:109](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:295](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-09 | Med | 3, 8 | Partial write failures lose undo recoverability, and `restore` pops before verifying execution success | [design.md:283–286](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-10 | Med | 4 | Geometry lacks policy for undersized valid targets (`800×600`, `screenGap=32`, `center 10%` → `73.6×53.6 < 80`), display topology changes during settle, mirrored displays, and exact `accepts` bounds | [design.md:89–92](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:116–143](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:281–285](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md) |
| WM-11 | Med | 3, 7 | Per-message `0.35s` AX timeout does not bound whole-operation blocking (`[推导估算]` ≥7 messages × 3 attempts × 0.35s ≈ `7.35s` on MainActor) | [design.md:34](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [design.md:278–285](../../../.trellis/tasks/12-28-macdevpilot-window-management/design.md), [GlobalHotKeyRegistry.swift:254–270](../../../apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift) |

## 3. Detailed Findings & Recommended Fixes

### WM-01 (High) — Capture an immutable window target before presentation
- **Counterexample**: Open Quick Command from App A / window W1; while typing `/win`, A changes focused/main window to W2. `PanelFocusTarget` (`ClipboardPanel.swift:54–65`) retains only `application`, so execution-time lookup resizes W2. Separately, `MenuWindowVisibility.publishVisibility()` (`ServiceMenuView.swift:855–872`) dispatches an async `Task` after visibility/key changes, so `frontmostApplication` may already be DevPilot.
- **Fix**: Capture a dedicated immutable window-management target (AX element, process incarnation, window identity, presentation generation) *before* presenting either panel (disabled when `enabled == false` to keep `PanelFocusTarget` permission-free). Revalidate that exact target before writing; never re-query another focused/main window after capture. Restore focus conditionally rather than unconditionally activating after async completion.

### WM-02 (High) — Ownership-scoped EUI leases instead of unconditional restore on cancel
- **Counterexample**: Action A suspends EUI on PID P (refcount=1); Action B acquires a second lease on P (refcount=2); cancelling A executes unconditional restore (`design.md:277`) while B is still mid-write. Deferred cleanup can also double-release unless completion and cancellation share an idempotent lease release.
- **Fix**: Track process-incarnation-scoped leases (`originalValue` + exact owner tokens). Release each token idempotently at most once; restore only when the last owner releases *and* this subsystem originally flipped `true → false`. Distinguish read-back `false` from failed/unknown reads. Never restore onto a reused PID. Run the same bounded synchronous cleanup on disable and `shutdown()` before clearing state.

### WM-03 (High) — Validate AX role whitelist, not only subrole blacklist
- **Counterexample**: A window with `AXRole == "AXSheet"`, `AXSubrole == "AXDialog"`, normal layer, writable frame passes the listed predicate because `design.md:268` only checks `AXSheet` in `kAXSubroleAttribute`. Loop checks **role** (`Window.swift:90–95`). Permitted layer range `[kCGNormalWindowLevel, kCGMainMenuWindowLevel)` also admits windows above normal level.
- **Fix**: Require explicit `kAXRoleAttribute == kAXWindowRole` whitelist, explicit subrole policy (reject `AXSheet` role, `AXDialog`/`AXSystemDialog`/`AXFloatingWindow` subroles, modal windows), fail-closed on missing/erroring attributes, and revalidate immediately before mutation.

### WM-07 (High) — Serialize preferences store, add revision checks & runtime recovery propagation
- **Counterexample**: `resetPreservingBackup()` reads original X and verifies backup; concurrent `save` writes Y; reset overwrites Y with defaults without backing up Y. `@unchecked Sendable` (`design.md:199`) allows cross-task calls without synchronization. `reload()` can flip `requiresRecovery` without revoking active hotkeys/listeners. `[推导估算]` Recursive `previousBackup` hits the 1 MiB cap after ~17 distinct 64 KiB payloads before envelope overhead.
- **Fix**: Use `@MainActor` (matching `SmartBreakPreferences.swift:5–6, 145–149`) or a locked immutable snapshot with single serialized writer + `baseline`/revision conflict check (`PortsPreferences.swift:197–213`) + verified write read-back. Wire an atomic coordinator reconcile step on `reload`/`save`/`reset`. Define explicit policy when backup reaches 1 MiB (refuse reset with export/archive guidance; never silently drop old backups).

### WM-04 (Med) — Resolve `windowID` & process-start identity before freezing `WindowLayoutWindowKey`
- **Counterexample**: Two windows in the same PID with identical bounds cannot be disambiguated by bounds-matching CG metadata. Vorssaint uses private `@_silgen_name("_AXUIElementGetWindow")` (`AXWindowResolver.swift:11–29`). Using `0` when `launchDate == nil` disables PID-reuse protection.
- **Fix**: Freeze resolver strategy now (public-API-only session AX identity rejecting ambiguous CG matches vs explicit `[待业务拍板]` decision for `_AXUIElementGetWindow`). When verified launch time is unavailable, skip persistent-key history rather than sharing sentinel `0`.

### WM-05 (Med) — Shared recording-suspension lease across all recorders
- **Counterexample**: User starts recording in `ClipboardHotKeyRecorder` (`ClipboardSettingsView.swift:1331–1372`, private `isRecording`, no callback) and presses `⌃⌥←`; the exclusive Carbon hotkey fires instead of recording. `SmartBreak` also has a separate recorder (`SmartBreakViews.swift:1645–1672`).
- **Fix**: Add shared recording lease suspension covering clipboard, QuickCommand/fileSearch, Smart Break, workflow, and window-layout recorders. Keep logical shortcut reservations separate from active Carbon registrations so suspension does not empty `canUse` conflict checks. Freeze ignored-app policy for `windowPicker` (currently ambiguous at `design.md:290`).

### WM-06 (Med) — Acquire new hotkey before releasing old one
- **Counterexample**: `GlobalHotKeyRegistry.replace` (`GlobalHotKeyRegistry.swift:170–183`) calls `UnregisterEventHotKey(previous.reference)` first. Another app grabs the old chord; the new chord fails; `_ = restore(previous)` fails silently, leaving old prefs with no active hotkey.
- **Fix**: For distinct chords, register the candidate *while keeping* the old registration active, persist/commit, then release the old registration. Handle unchanged chords separately; surface rollback failures explicitly and derive UI state from actual registry state.

### WM-08 (Med) — Freeze JSON wire schema & strict decoding rules
- **Counterexample**: Swift's synthesized `Codable` encodes `[WindowLayoutAction: WindowLayoutShortcut]` as an alternating array (`["leftHalf", {...}, ...]`), not a JSON object, unless custom coding or `CodingKeyRepresentable` is specified. Synthesized decoding ignores unknown keys (including unknown keys set to `null`).
- **Fix**: Freeze golden JSON fixtures, choose object vs array bindings explicitly, reject missing/unknown/duplicate keys, explicit `null`, unknown enums, and non-finite doubles (default `JSONDecoder` already rejects bare `NaN`/`Infinity`).

### WM-09 (Med) — Transactional frame application & peek/commit undo
- **Counterexample**: First `position` write succeeds, `size` write fails; `design.md:285` skips history despite moving the window. `restore` pops before apply; failed restore loses the undo entry permanently.
- **Fix**: Capture pre-operation frame before first write; on partial failure attempt rollback or keep a recoverable undo entry. Implement `restore` as `peek → apply → commitPop`. Define `accepts` directly against saved rect for `restore` (do not copy Vorssaint's `accepts(.restore) == false` at `WindowLayoutSupport.swift:928–931`).

### WM-10 (Med) — Close geometry & display-topology edge cases
- **Counterexample**: `[推导估算]` 800×600 visible frame with `screenGap = 32` leaves `736×536`; `center 10%` produces `73.6×53.6`, below `minimumDimension = 80`. Unplugging the destination display during settle applies a stale rect offscreen. Also Vorssaint's `accepts(.leftHalf)` (`WindowLayoutSupport.swift:837–850`) accepts a full-screen-width rectangle sharing the left edge and height (`overlap = 1.0 > 0.45`).
- **Fix**: Define clamping vs rejection for undersized targets / excessive combined gaps; attach a display-topology generation and cancel/recompute before delayed writes; specify empty/mirrored display handling, deterministic sorting & tie-breakers, single Stage Manager inset application, consistent shared-edge rounding, and exact `accepts` bounds.

### WM-11 (Med) — Bound whole-operation AX execution off MainActor
- **Counterexample**: `[推导估算]` 7+ AX messages × 3 attempts × `0.35s` = `~7.35s` synchronous blocking on MainActor (excluding target checks, EUI, settle), because Carbon callbacks execute on MainActor (`GlobalHotKeyRegistry.swift:254–270`) and Swift `Task` cancellation cannot interrupt a blocking C call.
- **Fix**: Run AX calls on a serialized dedicated executor with a whole-operation deadline, early abort on timeout, and generation/cancellation checks between messages. Keep UI updates on MainActor and document synchronous shutdown/termination reconciliation.

## 4. Verified Accurate Claims & Citation Corrections

- **Accurate**: `project.pbxproj:142–143` (Swift 6, strict concurrency, warnings-as-errors); `/pet` inline route at `AlfredCommandCoordinator.swift:685–690`; `menuBarScreenTopY` primary-origin flip at Vorssaint `WindowLayoutService.swift:2810–2826`; `NativePetHarness.swift:368–405` 0-TCC scan boundary (note: omits `AXIsProcessTrusted`, so passing it does not prove startup TCC safety for `WindowLayout*.swift`).
- **Citation drift to fix in `prd.md`**:
  - Line 21 (`GlobalHotKeyRegistry.swift`): `signature` is line **58** (not 57), `kEventHotKeyExclusive` registration is lines **202–204** (not 186–188), `kEventHotKeyPressed` is lines **231–232** (not 216); `canUse` is **155–159**.
  - Line 23 (`SmartBreakSettings.swift`): `defaultToggle` is lines **72–73** (not 69).
  - Line 33 (`EnhancedUserInterfaceSuspension.swift`): Vorssaint's `resume()` (`lines 36–38`) does **not** read back to verify restoration, and `isEnabled` (`lines 30–33`) maps AX errors to `false`. Update claim to reflect DevPilot's own stronger contract rather than citing Vorssaint as proof.
  - Note: Sequoia tiling defaults cite `WindowGestureSupport.swift:648–661` (reference assumption including Separate Spaces exception, not fresh OS measurement).

## 5. Dimension-by-Dimension Pass/Fail Matrix

| Dimension | Result | Notes |
|---|---|---|
| 1. AX/TCC, default-off, idle lifecycle | **FAIL** | Default-off structure sound; WM-03, WM-07 & `AXIsProcessTrusted` startup check gap remain |
| 2. Focus and target safety | **FAIL** | WM-01, WM-03, WM-04 |
| 3. EUI, cancellation and shutdown | **FAIL** | WM-02, WM-09, WM-11 |
| 4. Displays, coordinates and gaps | **FAIL** | Coordinate flip math passes; WM-10 remains |
| 5. Hotkey arbitration and recording | **FAIL** | WM-05, WM-06, ignored-app picker policy |
| 6. Fail-closed persistence | **FAIL** | WM-07, WM-08, backup cap UX policy |
| 7. DI, harnesses and Swift concurrency | **FAIL** | Optional DI passes; WM-05, WM-07, WM-11 remain |
| 8. First-principles/JEV & MVP completeness | **FAIL** | Deferring `CGEventTap` & press-to-toggle pass; WM-04, WM-08, WM-09 remain |
