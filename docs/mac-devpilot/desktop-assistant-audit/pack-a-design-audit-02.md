# MacDevPilot Pack A + Window Repeat-Cycle — Pattern 11 Design Audit (Round 2)

- **Pattern**: Pattern 11 (`adversarial-audit`), Round 2 direct verification
- **Auditor (`red-team`)**: Direct line-by-line verification of Round-1 Codex GPT-6.1-Sol findings (**F01–F13** + citations) against revised `.trellis/tasks/12-29-macdevpilot-pack-a-quick-tools/{prd.md,design.md,implement.md}`
- **Stage 0 Orca fallback provenance**: Round 1 ran via direct read-only `codex exec` (`gpt-6.1-sol`, coordinator-confirmed Orca fallback).

## 1. Verdict: **APPROVED**

All **3 High** and **10 Med** Round-1 findings, citation corrections, ownership updates, and static TCC scan scope are **CLOSED** and consistent across `prd.md`, `design.md`, and `implement.md`.

## 2. F01–F13 Closure Matrix

| ID | Status | Verified Location |
|---|---|---|
| F01 (High) | **CLOSED** | `design.md:11`, `prd.md:54` — dropped "绝不误清"; documents narrow cross-process `NSPasteboard` TOCTOU boundary |
| F02 (High) | **CLOSED** | `design.md:208–214, 234`, `implement.md:17` — `GlobalHotKeyRegistry.replaceWindowLayoutGroup` group-replacement transaction + ownership added |
| F03 (High) | **CLOSED** | `design.md:14, 155, 250`, `prd.md:75` — explicitly forward-upgrade compatible only; downgrade-safe claim removed |
| F04 (Med) | **CLOSED** | `design.md:191–192`, `prd.md:54` — paused/disabled gating documented; arms on enable; `autoClearLastSelfClearCount`/`baseline` prevents self-clear re-arm |
| F05 (Med) | **CLOSED** | `design.md:193`, `prd.md:55` — separates `willSleep`, `screensDidSleep`, `com.apple.screenIsLocked` (`DistributedNotificationCenter`), and `sessionDidResignActive` |
| F06 (Med) | **CLOSED** | `design.md:169–181` — `startMonitoring -> Bool`, immediate `currentStatus()` check, `generation` guard, `Unmanaged.passRetained`/balanced release, desktop Mac safe fallback |
| F07 (Med) | **CLOSED** | `design.md:178–179`, `prd.md:41` — `ContinuousClock` for relative durations, `Date` + wake/clock-change re-check for `until`, DST `.nextTimePreservingSmallerComponents` + `.first` |
| F08 (Med) | **CLOSED** | `design.md:182`, `prd.md:42` — frozen `devpilot.keepAwake.preferences.v1` (`schemaVersion: 1`, `4,096` B, strict decode, read-back verified backup, zero writes when missing) |
| F09 (Med) | **CLOSED** | `design.md:94–103`, `prd.md:59–61` — raw-slice reconstruction, strict single `%XX` param-name decode, rejects `userinfo`, non-empty `utm_` suffix, domain-scoped `si`/`spm` |
| F10 (Med) | **CLOSED** | `design.md:194`, `prd.md:63–64` — `ClipboardSecretScanner` re-check + explicit disclosure that `.applyTransform` uses standard non-transient `deliver(...)` |
| F11 (Med) | **CLOSED** | `design.md:130–136, 215–217`, `prd.md:91` — `attemptedStepIndex` separated from `settledRect` so min-width refusal on `1/4` still advances |
| F12 (Med) | **CLOSED** | `design.md:129`, `prd.md:92` — `floor`/`ceil(windowGap/2)` applied consistently to edge `.custom` axes (`.center` exempt) |
| F13 (Med) | **CLOSED** | `design.md:203`, `implement.md:26` — optional `windowLayout` unwrapped into `@ObservedObject` child view |
| Citations & scan | **CLOSED** | `prd.md:21–24`, `implement.md:38` — corrected `AlfredCommandCoordinator.swift:705–732`, `ClipboardPreferences.swift:78–105`, `ClipboardPanel.swift:668–678`; added `KeepAwake*.swift` & `URLCleaner*.swift` static TCC/private-API scan |

**Phase B implementation notes (non-blocking)**:
- When implementing F11 (`attemptedStepIndex` advancing on refusal), ensure `effectiveTargetSpec` compares `currentRect` against the **last known settled rect** (falling back to `preOpRect` when a refused step kept the window unchanged) so the cursor doesn't reset back to `0` on the very next press after a `1/4` refusal.
- Ready for Phase B implementation & later Phase C Pattern 05 code audit.
