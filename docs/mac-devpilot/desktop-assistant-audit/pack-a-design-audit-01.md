# MacDevPilot Pack A + Window Repeat-Cycle — Pattern 11 Design Audit (Round 1)

- **Pattern**: Pattern 11 (`adversarial-audit`), read-only design review
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Direct read-only `codex exec` fallback confirmed by coordinator (`orca` runtime unavailable).
- **Audited package**: `.trellis/tasks/12-29-macdevpilot-pack-a-quick-tools/{prd.md,design.md,implement.md}`
- **Verification**: Key High/Med `file:line` references independently re-verified on disk by `red-team`. Static audit only (no repo edits, builds, or pasteboard probes).

## 1. Verdict: **REVISE**

**3 High + 10 Med** design-contract defects block approval. Public-API/+0-TCC/0-idle-polling direction is solid (no `sudoers`/clamshell/jiggle/`CGEventTap`/private APIs), but several overstated safety/downgrade promises and lifecycle/transaction gaps must be tightened before Phase B.

## 2. Findings Table

| ID | Severity | Dimension | Summary | Exact file:line |
|---|---|---|---|---|
| F01 | **High** | 3, 7 | Cross-process `changeCount` check + `clearContents()` is not atomic; "绝不误清" claim is false | `prd.md:54`, `ClipboardPasteboard.swift:43–48`, `design.md:187` |
| F02 | **High** | 5, 7 | Single-owner hotkey replace ≠ group preset transaction; partial failure splits persisted settings & active registrations | `design.md:205`, `WindowLayoutCoordinator.swift:208–218`, `GlobalHotKeyRegistry.swift:388–431` |
| F03 | **High** | 5 | Dual-writing `cycleMode` + `sideRepeatCyclesThirds` does **not** make old binaries downgrade-safe (old strict validator rejects unknown `cycleMode` & keycode `51`) | `design.md:237`, `WindowLayoutPreferences.swift:297–303, 349–364`, `WindowLayoutModels.swift:395–401` |
| F04 | Med | 3 | Auto-clear lacks lifecycle decoupling from paused/disabled capture & self-clear suppression (re-arming on own `clearContents()` changeCount) | `design.md:182, 187`, `ClipboardController.swift:658–667, 684–728, 763–764` |
| F05 | Med | 3 | `screensDidSleepNotification` ≠ Screen Lock (`⌃⌘Q` lock fires before display sleeps; display sleep can fire unlocked) | `prd.md:55`, `ClipboardController.swift:1007–1049` |
| F06 | Med | 2 | Power monitor lacks registration-failure result, initial low-battery check on activate, generation guard, and `Unmanaged` retain/release ownership contract | `design.md:168–178` |
| F07 | Med | 2, 3 | Expiry lacks explicit clock choice (continuous/wall across sleep), wake re-check, and DST missing/repeated-time policy | `design.md:67–71, 178, 187` |
| F08 | Med | 2, 7 | `devpilot.keepAwake.preferences.v1` "fail-closed" lacks frozen schema, byte cap, strict decode, backup key & recovery contract | `design.md:177` (cf. `WindowLayoutPreferences.swift:25–29, 92–147`) |
| F09 | Med | 4, 7 | URL cleaner needs raw-slice reconstruction (preserve `&&`, empty values, duplicate params, flags, encodings), strict `%XX` decoding, userinfo policy, and domain-scoping for ambiguous `si`/`spm` | `design.md:90–101` |
| F10 | Med | 4, 6 | Reusing `ClipboardPanel` `.applyTransform` path does **not** run secret scan or add `transient`/`concealed` markers (`restore(text:)` writes plain text + restore marker only) | `design.md:190`, `ClipboardPanel.swift:668–678`, `ClipboardController.swift:1424–1445`, `ClipboardPasteboard.swift:119–127` |
| F11 | Med | 5 | Updating cycle state only on `.applied` traps windows whose min-width rejects `1/4` (stuck retrying `1/4`, never reaching `3/4`) | `design.md:204`, `WindowLayoutGeometry.swift:293–294, 375–378` |
| F12 | Med | 5 | `.custom` branch ignores `windowGap` (`WindowLayoutGeometry.swift:282–313`), causing inconsistent gaps across cycle steps | `design.md:144–148`, `WindowLayoutGeometry.swift:206–241, 282–313` |
| F13 | Med | 6 | Optional `windowLayout: WindowLayoutCoordinator? = nil` is not SwiftUI-observed unless unwrapped into an `@ObservedObject` subview / publisher adapter | `design.md:195–199`, `DevPilotShortcutSettings.swift:4–6`, `WindowLayoutCoordinator.swift:48–58` |

## 3. Required Fixes (High + Med)

- **F01 (High)**: Drop the absolute "绝不误清" claim; document the unavoidable narrow TOCTOU window between `pasteboard.changeCount` read and `clearContents()` under public AppKit APIs (check right before clearing + best-effort guarantee).
- **F02 (High)**: Define a real group-replacement transaction for 7-key/17-key presets (validate candidate set internally + register all new chords before releasing removed chords + rollback newly added chords on any failure + persist **after** commit); add `GlobalHotKeyRegistry.swift` to `app-eng` ownership!
- **F03 (High)**: Drop the false downgrade-safety claim for dual-writing `cycleMode` into `devpilot.windowManagement.preferences.v1`. Either scope explicitly to **forward-upgrade compatibility (new reads old)** or store `cycleMode` in a separate optional key (`devpilot.windowManagement.cycleMode.v1`) so the existing v1 schema stays 100% readable by older binaries (still note `51: "⌫"` cannot be validated by older binaries).
- **F04 (Med)**: Define auto-clear behavior while capture is paused/disabled/excluded, arm explicitly on enabling setting, and consume the `clearContents()` return `changeCount` so self-clear never re-arms the delay timer.
- **F05 (Med)**: Separate `willSleepNotification`, `screensDidSleepNotification`, and actual screen-lock (`com.apple.screenIsLocked` via `DistributedNotificationCenter` + `sessionDidResignActiveNotification`), and explicitly define which events trigger clearing and how lock is tested separately from display sleep.
- **F06 (Med)**: `startMonitoring` must return `Bool`/status (fail closed on `CFRunLoopSource` failure), check `currentStatus()` immediately on activation (already low battery → don't activate), guard callbacks with run generation, document `Unmanaged` retain/release pairing and exact RunLoop/mode teardown, and read power status safely via `kIOPSPowerSourceStateKey` + normalized `current/max` (desktop Macs without battery → unknown, never force-unwrap).
- **F07 (Med)**: Use a sleep-spanning clock for relative durations; retain wall-clock `Date` for `until` with wake/clock-change re-check and generation guard; freeze DST spring-forward (skip/next valid) and fall-back (first occurrence) rules.
- **F08 (Med)**: Freeze `devpilot.keepAwake.preferences.v1` envelope (`schemaVersion: 1`, max bytes, strict decoding/unknown/duplicate-key rejection, fail-closed recovery + backup key, missing key = defaults with zero writes).
- **F09 (Med)**: Reconstruct cleaned URL from raw query slices (preserving `&&`, empty values, duplicate params, flags, `%2F`/`%26`/`+`, `#fragment`); decode param name strictly once before lowercase matching; freeze `%ZZ` / userinfo / outer-whitespace / `utm_` empty-suffix rules; domain-scope ambiguous params (`si` → YouTube/Spotify or opt-in; `spm` → Taobao/Ali/etc. or explicit list).
- **F10 (Med)**: Explicitly specify URL-cleaner copy output policy (e.g., `SystemClipboardPasteboard.writeTransient` vs normal history write + secret re-check), do not claim `.applyTransform` already provides transient/concealed markers.
- **F11 (Med)**: Separate attempted step index from settled rect so a min-width refusal on `1/4` advances/skips cleanly (bounded retry or explicit notice) instead of deadlocking at `1/4`.
- **F12 (Med)**: Apply `windowGap` consistently to edge `.custom` axes (`.left/.right/.top/.bottom`) while keeping `.center` exempt, with non-zero gap tests.
- **F13 (Med)**: Unwrap `windowLayout` into a dedicated child view holding `@ObservedObject var coordinator: WindowLayoutCoordinator` + `@ObservedObject var store: WindowLayoutPreferencesStore` so live changes refresh the Shortcuts overview without relying on unrelated publishers.

## 4. Citation Corrections & Verified Claims

- `AlfredCommandCoordinator.swift` inline `/pet`/`/win` route is at lines **705–732** (not `685–696`).
- `ClipboardPreferences.swift`: validation & `64 * 1024` limit are at lines **78–105** (no standalone `validate()` or `maxStoredBytes`).
- `BuiltInToolsEngine.swift:100–158`: no prefix collision with `cleanurl `.
- `NativePetHarness.swift:377–404`: 0-TCC scan covers PetKit & `Pet*.swift` only — add explicit static scan over `KeepAwake*.swift` and `URLCleaner*.swift` in `verify-pack-a.py`.
- `MacDevPilotApp.swift:60–86`: publisher-driven status-item badge needs zero polling.
- Ownership matrix: add `GlobalHotKeyRegistry.swift` to `app-eng` for F02 group replacement transaction.
- Quantitative test counts in PRD should be tagged `[推导估算]` (planning targets, not measured baselines).

## 5. Dimension Pass/Fail Matrix

| Dimension | Result |
|---|---|
| 1. Public API, +0 TCC, 0 idle polling | **PASS (design boundary)** |
| 2. Keep Awake lifecycle, power, schedule, prefs | **FAIL** (F06–F08) |
| 3. Clipboard auto-clear | **FAIL** (F01, F04, F05, F07) |
| 4. URL Cleaner | **FAIL** (F09, F10) |
| 5. Window cycle & preset compat | **FAIL** (F02, F03, F11, F12) |
| 6. Shortcuts overview, DI, harness | **FAIL** (F10, F13 + `GlobalHotKeyRegistry` ownership) |
| 7. First-principles / JEV rigor | **FAIL** (overstated atomicity & downgrade claims) |
