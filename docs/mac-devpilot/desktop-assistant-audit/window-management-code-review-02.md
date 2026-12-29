# MacDevPilot Window Management — Phase C Pattern 05 Code Audit (Round 2)

- **Pattern**: Pattern 05 (`review-critique`), Round 2 cross-family read-only code review (**exit cap reached: max 2 `REVISE` rounds → escalate to coordinator/human**)
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Direct read-only `codex exec` fallback confirmed by coordinator (`orca` runtime unavailable).
- **Scope**: Re-audit of Round-1 fixes for C01–C10, C12 (both sites), C13 (C11 deferred per coordinator #30) against HEAD `73b5ec7f4f1d4f6d5d53c9c1e622c3845ff02fe2` and `verifier`'s 17/17 CLT harness pass (#32).
- **Verification**: Key High/Med `file:line` citations independently re-verified on disk by `red-team`. Static audit only (Xcode license still blocks `xcodebuild` / `SwiftUIMacros`).

## 1. Verdict: **REVISE (Cap reached — escalating to coordinator/user)**

**6 CLOSED** (`C04`, `C05`, `C07`, `C08`, `C09`, `C13`), **1 DEFERRED** (`C11`), **6 PARTIAL** (`C01`, `C02`, `C03`, `C06`, `C10`, `C12`) comprising **3 High + 5 Med** remaining defects.

## 2. C01–C13 Closure Matrix

All App paths resolve under `apps/mac-devpilot/Apps/MacDevPilot/`.

| ID | Status | Exact file:line |
|---|---|---|
| C01 | **PARTIAL** | `WindowLayoutCoordinator.swift:619–635, 692, 723` |
| C02 | **PARTIAL** | `WindowLayoutAXEngine.swift:691`, `QuickCommandPanel.swift:318–325, 361–365, 431, 670–675` |
| C03 | **PARTIAL** | `WindowLayoutAXEngine.swift:525–531, 548–550, 921–924, 945–950, 1025–1041, 1129, 1170–1207, 1288–1289` |
| C04 | **CLOSED** | `WindowLayoutCoordinator.swift:610, 668, 674, 795` |
| C05 | **CLOSED** | `MacDevPilotApp.swift:338` |
| C06 | **PARTIAL** | `WindowLayoutCoordinator.swift:972, 1041` |
| C07 | **CLOSED** | `WindowLayoutAXEngine.swift:460, 1230` |
| C08 | **CLOSED** | `WindowLayoutAXEngine.swift:469` |
| C09 | **CLOSED** | `ClipboardSettingsView.swift:1374, 1383, 1430` |
| C10 | **PARTIAL** | `GlobalHotKeyRegistry.swift:486–491, 540, 566`, `MacDevPilotApp.swift:319–320` |
| C11 | **DEFERRED** | `ClipboardController.swift:282–288` (deferred per coordinator #30) |
| C12 | **PARTIAL** | `WindowLayoutCoordinator.swift:764–768, 991`, `WindowLayoutAXEngine.swift:270–271, 799–807` |
| C13 | **CLOSED** | `MacDevPilotApp.swift:304`, `QuickCommandPanel.swift:307`, `WindowLayoutCoordinator.swift:112` |

## 3. Remaining Blockers (3 High, 5 Med)

### High
1. **R2-H1 (`C01`) — Overlapping same-window restores can pop two history entries for one frame (`WindowLayoutCoordinator.swift:619–625, 723`)**:
   - With history `[R0, R1]`, Restore A and Restore B both peek `R1`. If A completes despite supersession and B applies `R1` again, both completions unconditionally call `commitPop`, deleting `R0` without restoring it. (`cycle` planning similarly reads pre-reconciliation state at `:627–635`.)
   - **Fix**: Serialize same-window planning/reconciliation and bind `commitPop` to the exact expected entry/generation (`NativeWindowLayoutHarness.swift:1212–1226` only tested different window IDs).
2. **R2-H2 (`C03`) — Interrupted EUI acquisition can permanently leave `AXEnhancedUserInterface` disabled (`WindowLayoutAXEngine.swift:525–531, 548–550, 921–924`)**:
   - EUI starts `.enabled`; `writeEnabled(false)` succeeds; cancel/deadline makes `readState()` return `.error`. `flipped = (afterFlip == .disabled)` evaluates `false`, so `release()` skips restoring EUI permanently.
   - **Fix**: Record restoration obligation whenever the disabling write may have executed (not only when readback confirms `.disabled`), preserve an unverified flag, and give cleanup its own bounded budget.
3. **R2-H3 (`C01`/`C03`) — Post-write readback failure reports `.failedUnchanged`/`.cancelled` and drops undo (`WindowLayoutAXEngine.swift:1025–1041`, `WindowLayoutCoordinator.swift:755–760`)**:
   - A position write physically moves the window, then readback exhausts deadline so `lastObserved` stays equal to `preOpRect`. Executor returns `.failedUnchanged` or `.cancelled`, omitting recovery undo history.
   - **Fix**: Track `didAttemptWrite` and readback certainty explicitly; when a write may have taken effect without verified unchanged/reverted frame, return `.partiallyApplied` so `preOpRect` is retained.

### Medium
4. **R2-M1 (`C03`) — Remaining unguarded AX messages (`WindowLayoutAXEngine.swift:945–950, 1170–1207, 1288–1289`)**:
   - `readAppKitFrame` runs position and size reads under one guard; `readRoleSnapshot` takes no cancel/topology predicates; EUI release resets timeout to `0.35s` regardless of operation deadline. *(Note: the timeout-`0` trap IS avoided at `:1129`, though the `0.01s` floor can slightly exceed remaining ms.)*
   - **Fix**: Guard and clamp before each remote AX message (incl. both frame reads) and explicitly separate the bounded cleanup budget.
5. **R2-M2 (`C02`) — Pending async presentation survives panel switches and foreground changes (`QuickCommandPanel.swift:320–325, 361–365, 431, 670–675`)**:
   - `closeForPanelSwitch()` returns early when `window == nil`, bypassing `pendingPresentGeneration &+= 1`; delayed QuickCommand capture opens over Clipboard. Foreground app switch during pending capture isn't invalidated before `makeKey`; `applyInputText("/find ")` drops input when `editor == nil`.
   - **Fix**: Model pending presentation as a cancellable session invalidated on switch/toggle/foreground change, buffering input onto the session.
6. **R2-M3 (`C06`) — Deactivation snapshot still queries focused window asynchronously (`WindowLayoutCoordinator.swift:972`, `WindowLayoutAXEngine.swift:723`)**:
   - `handleAppDeactivated` queues `captureTargetAsync` *after* deactivation; if App A switches W1→W2 while queued, snapshot captures W2. (Nil/non-regular/self/external routing itself is fixed.)
   - **Fix**: Capture/establish the immutable target before activation begins, or fail closed when no pre-activation handle is available.
7. **R2-M4 (`C10`) — Post-recording restoration errors stay invisible in consumer UI (`GlobalHotKeyRegistry.swift:486–491`, `MacDevPilotApp.swift:319–320`, `AlfredCommandCoordinator.swift:637–638`, `SmartBreakController.swift:353`)**:
   - Aggregate callback refreshes only window layout; Alfred and Smart Break keep cached `isHotKeyRegistered == true` / `error == nil` if another app stole their chord during recording suspension.
   - **Fix**: Publish per-owner restoration results and refresh Alfred/Smart Break registration/error UI state when suspension ends.
8. **R2-M5 (`C12`) — Liveness pruning uses `.optionOnScreenOnly`, dropping undo for minimized / other-Space windows (`WindowLayoutCoordinator.swift:764–768`, `WindowLayoutAXEngine.swift:270–271, 799–807`)**:
   - With 17+ windows in history, minimizing W1 or moving it to another Space causes `liveWindowKeys` to treat W1 as dead and wipe its undo stack.
   - **Fix**: Query `.optionAll` (or non-on-screen window list) for history liveness, separate from `.optionOnScreenOnly` used for capture validation.

## 4. Escalation Note (Pattern 05 Cap)

Per Pattern 05 (`max 2 REVISE rounds then escalate`), **Round 2 concludes the automatic review loop**. Note that **all 3 High items (R2-H1, R2-H2, R2-H3) are concrete, narrow safety/correctness fixes** localized to `WindowLayoutAXEngine.swift` and `WindowLayoutCoordinator.swift` (plus the 5 Med items above, and the already-deferred `C11`). Recommend coordinator/user authorize **one targeted hardening pass** before accepting the Xcode license and running full `verify.sh` / UI harnesses.

## 5. Final Hardening Patch Verification & Verdict Flip — **APPROVED**

Coordinator authorized one targeted hardening pass (#36). `@app-eng` patched all 8 items (#37, #39) and `@verifier` confirmed `verify-window-layout.py` **PASS (exit 0, 18/18 assertions, Swift 6 strict concurrency + `-warnings-as-errors`)** (#40). `red-team` directly inspected and verified every patch on disk:

- **R2-H1 (`C01`)**: `WindowLayoutCoordinator.swift:727–729` gates `history.commitPop(for:)` on `history.peek(for: historyKey) == expectedRestoreTop`. Verified with overlapping same-window restore harness test. **CLOSED.**
- **R2-H2 (`C03`)**: `WindowLayoutAXEngine.swift:539–555` sets `originalFlippedFromTrue = !definitivePreDeliveryFailure` on `.error` readback after `writeEnabled(false)`. Verified with `.cannotComplete` vs `.invalidUIElement` harness tests. **CLOSED.**
- **R2-H3 (`C01`/`C03`)**: `WindowLayoutAXEngine.swift:1082–1095, 1107–1115` tracks `didWriteAnything` and `didReadPostWriteFrame` so any post-write cancel/topology/readback-error/timeout returns `.partiallyApplied(..., reverted: false)`. **CLOSED.**
- **R2-M1 (`C03`)**: `WindowLayoutAXEngine.swift:971–990, 1259–1267, 1383–1388` guards both `readAXPosition` and `readAXSize`, uses local `func canQuery()` in `readRoleSnapshot`, and bounds EUI release with `releaseDeadline` + `clampTimeout` (never timeout `0`). **CLOSED.**
- **R2-M2 (`C02`)**: `QuickCommandPanel.swift:327–334, 372–383` unconditionally bumps `pendingPresentGeneration &+= 1` in `closeForPanelSwitch()` (even when `window == nil`), clears buffered input, and aborts async present if foreground changed to another external PID. **CLOSED.**
- **R2-M3 (`C06`)**: `WindowLayoutCoordinator.swift:989–996` retains deactivation snapshot only when `deactivationSnapshotGeneration == gen && systemApps.frontmostApp()?.isSelf == true`, releasing stale handles otherwise, with explicit macOS timing-bound comment. **CLOSED.**
- **R2-M4 (`C10`)**: `GlobalHotKeyRegistry.swift:374`, `AlfredCommandCoordinator.swift:658–666`, `MacDevPilotApp.swift:321–328` refresh cached Alfred/SmartBreak registration state after recording-lease restoration. **CLOSED.**
- **R2-M5 (`C12`)**: `WindowLayoutAXEngine.swift:273–275, 826` switches `liveWindowKeys` to `currentAllWindows()` (`[.optionAll, .excludeDesktopElements]`). **CLOSED.**

**Final Phase C Pattern 05 Code Audit Verdict: `APPROVED`** (with `C11` `ClipboardController.swift:282–288` documented as deferred pre-existing follow-up per #30, and full `xcodebuild` / `SwiftUIMacros` / UI harnesses pending user accepting `sudo xcodebuild -license`).

