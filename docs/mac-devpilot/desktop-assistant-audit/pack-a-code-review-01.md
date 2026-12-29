# MacDevPilot Pack A + Window Repeat-Cycle — Phase C Pattern 05 Code Audit (Round 1)

- **Pattern**: Pattern 05 (`review-critique`), cross-family read-only code review
- **Auditor (`red-team`)**: Cross-family GPT-6.1-Sol via direct `codex exec --sandbox read-only --ephemeral --skip-git-repo-check` (OpenAI Codex v0.180.0, provider `custom`, reasoning `high`)
- **Stage 0 Orca fallback provenance**: Direct read-only `codex exec` fallback confirmed by coordinator (`orca` runtime unavailable).
- **Scope**: 24 Pack A + Window Repeat-Cycle files (3 new Core, 5 modified Core, 2 new App, 14 modified App/project) over `2c4c84c819591085cda7dbd8057330ecbbb308a2` against approved design audits (`pack-a-design-audit-01/02.md`).
- **Verification**: Key High/Med `file:line` references independently re-verified on disk by `red-team`. Static audit only (builds/tests already verified green by `verifier` in #76). Deferred `C11` (`ClipboardController.swift:282–288`) and previously approved WindowLayout Round-2 items not re-reported.

## 1. Verdict: **REVISE**

**1 High + 5 Med + 2 Low** defects found (`1` `core-eng`, `6` `app-eng`, `1` shared `PA02`). Public APIs, +0 TCC, zero idle polling, Clipboard auto-clear, `IOKitPowerMonitor` `Unmanaged` lifetime, dual-assertion rollback, R2-H1 guarded `commitPop`, and Pet 0-TCC isolation all passed static inspection cleanly!

## 2. Findings Table

Paths below are relative to `apps/mac-devpilot/`.

| ID | Severity | Owner | Summary | Exact file:line |
|---|---|---|---|---|
| PA01 | **High** | `app-eng` | `⌘C` (`copySelected`) copies `item.copyValue` directly, bypassing `ClipboardSecretScanner` rejection on `cleanurl` results | `Apps/MacDevPilot/AlfredCommandCoordinator.swift:1002–1007, 1091–1100, 1321` |
| PA02 | Med | `core-eng` + `app-eng` | `KeepAwakePreferencesStore` calls `JSONDecoder` directly (no dup-key / `\uXXXX` pre-validation) and `KeepAwakeBatteryPolicy` accepts unknown nested keys including `null` | `Apps/MacDevPilot/KeepAwakeController.swift:225–230`, `Packages/DevPilotCore/Sources/DevPilotCore/KeepAwakeModels.swift:68–83` |
| PA03 | Med | `app-eng` | Toggling `allowDisplaySleep` while active calls `activate(activePreset)`, silently resetting the entire bounded countdown (e.g. 14m elapsed → fresh 15m) | `Apps/MacDevPilot/KeepAwakeController.swift:595–598, 688–703` |
| PA04 | Med | `app-eng` | `replaceWindowLayoutGroup` only reuses an existing registration when both **owner and chord** match, so swapping two existing actions' chords (`leftHalf ↔ rightHalf`) fails | `Apps/MacDevPilot/GlobalHotKeyRegistry.swift:515–524` |
| PA05 | Med | `app-eng` | `WindowLayoutCoordinator` passes `suspended: true` during recording suspension, hitting the ignored-app branch that clears `reservedShortcuts` and `suspendedRegistrations` | `Apps/MacDevPilot/WindowLayoutCoordinator.swift:382`, `Apps/MacDevPilot/GlobalHotKeyRegistry.swift:470–483` |
| PA06 | Med | `core-eng` | `URLCleanerEngine.clean` only rejects ASCII `<= 0x20 || 0x7F`, allowing embedded Unicode whitespace/controls (`\u{00A0}`, `U+0085`) | `Packages/DevPilotCore/Sources/DevPilotCore/URLCleanerEngine.swift:65` |
| PA07 | Low | `app-eng` | `ShortcutsConflictSummaryBanner` omits `clipboard` launcher `.conflict`/`.unavailable` status from conflict total | `Apps/MacDevPilot/DevPilotShortcutSettings.swift:488–505` |
| PA08 | Low | `app-eng` | Search bar does not filter panel-local shortcuts (`Esc`, etc.) | `Apps/MacDevPilot/DevPilotShortcutSettings.swift:347–362` |

## 3. Detailed Fixes & Counterexamples

- **PA01 (High, `app-eng`)**: Submit `cleanurl https://example.com/?key=ghp_<24 A's>&utm_source=test`. `Return` rejects via `ClipboardSecretScanner`, but `⌘C` hits `copySelected()` (`:1091–1100`) and copies `item.copyValue` without scanning. **Fix**: Route both `Return` and `⌘C` for cleaned-URL candidates through a single helper that runs `ClipboardSecretScanner` immediately before writing.
- **PA02 (Med, `core-eng` + `app-eng`)**: `{"stopOnLowBattery":true,"thresholdPercent":20,"unexpected":null}` decodes as valid under synthesized `KeepAwakeBatteryPolicy`, and direct `JSONDecoder` misses duplicate JSON keys (incl. `\uXXXX`). **Fix**: Add a raw UTF-8 strict JSON pre-validator in `KeepAwakePreferencesStore` (or reuse Core strict-JSON validator helper) rejecting duplicate keys, unknown keys at every nesting level, and explicit `null`; tighten `KeepAwakeBatteryPolicy` decoding to reject unknown/`null` keys.
- **PA03 (Med, `app-eng`)**: Activate `15m` at 10:00; toggle `允许显示器休眠` at 10:14 → `activate(activePreset)` restarts a full 15m timer (expiry jumps to 10:29). **Fix**: Replace the IOKit assertion (acquire new → release old) independently without touching `activeDeadline`, `continuousDeadline`, or expiry task.
- **PA04 (Med, `app-eng`)**: Custom config maps `leftHalf = ⌃⌥→`, `rightHalf = ⌃⌥←`; applying minimal preset attempts a fresh exclusive registration for `⌃⌥←` while `rightHalf` still owns it, failing a valid swap. **Fix**: Index existing window-group registrations by **chord** and stage ownership/callback transfers until `persist()` succeeds; only register genuinely new chords, and release tokens absent from the final token set.
- **PA05 (Med, `app-eng`)**: Apply preset while another feature's recording lease is active. `suspended: true` triggers `if suspended { unregisterAllWindowLayout() }`, erasing logical reservations and `suspendedRegistrations` so another feature can steal the chord and lease end cannot restore the saved preset. **Fix**: Separate ignored-app deactivation from temporary recording suspension (never pass `isRecordingSuspended` into the ignored-app `suspended` branch; keep candidate reservations and suspended callbacks staged while recording).
- **PA06 (Med, `core-eng`)**: `https://example.com/a\u{00A0}b?utm_source=x` passes the ASCII-only byte check at `URLCleanerEngine.swift:65`. **Fix**: Check `trimmed.unicodeScalars` against `.whitespacesAndNewlines` and `.controlCharacters` (plus ASCII `<= 0x20 || 0x7F`) before slicing.
- **PA07 / PA08 (Low, `app-eng`)**: Include `clipboard.hotKeyStatus` (`.conflict`/`.unavailable`) in `ShortcutsConflictSummaryBanner`; apply the search query to panel-local shortcut rows and hide the section if empty.

## 4. Verified Invariants Summary

| Group | Result | Notes |
|---|---|---|
| 1. Public APIs, +0 TCC, zero idle polling | **PASS (static)** | Public IOKit only, inactive = 0 assertions/timers/sources/writes, publisher-driven badge |
| 2. Keep Awake lifecycle, power, clocks, prefs | FAIL | PA02–PA03; `Unmanaged` lifetime, dual-assertion rollback, run-loop modes, desktop Mac & wake/clock rechecks all PASS |
| 3. Clipboard auto-clear | **PASS (static)** | `changeCount` check, self-clear suppression, history untouched, all 4 sleep/lock/session events gated, TOCTOU disclosed |
| 4. URL Cleaner & copy policy | FAIL | PA01, PA06; raw slices, encodings, fragments, strict `%XX` name decode, `utm_` suffix & domain-scoping all PASS |
| 5. Window cycles & preset transaction | FAIL | PA04–PA05; ordinary persist rollback, cycle compat, refused-step advance, R2-H1 `commitPop` & edge `windowGap` all PASS |
| 6. Shortcut overview, DI, app wiring | FAIL | PA07–PA08; live `@ObservedObject` window overview, optional DI defaults, `project.pbxproj` & Pet 0-TCC isolation all PASS |
