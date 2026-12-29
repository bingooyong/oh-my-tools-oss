# MacDevPilot Pack A + Window Repeat-Cycle — Phase C Pattern 05 Code Audit (Round 2)

- **Pattern**: Pattern 05 (`review-critique`), Round 2 direct verification
- **Auditor (`red-team`)**: Direct line-by-line verification of Round-1 Codex GPT-6.1-Sol findings (**PA01–PA08**) on disk after `@core-eng` (#80), `@app-eng` (#81), and `@verifier` (#84) completed fixes & regression tests
- **Stage 0 Orca fallback provenance**: Round 1 ran via direct read-only `codex exec` (`gpt-6.1-sol`, coordinator-confirmed Orca fallback).

## 1. Verdict: **APPROVED**

All **1 High**, **5 Med**, and **2 Low** findings (**PA01–PA08**) are verified **CLOSED** on disk with **0 open High/Med defects**.

## 2. PA01–PA08 Closure Matrix

| ID | Severity | Status | Verified Location & Notes |
|---|---|---|---|
| PA01 | High | **CLOSED** | `AlfredCommandCoordinator.swift:1002–1005, 1095–1113` — both `Return` and `⌘C` (`copySelected`) route through `copyCleanedURLIfSafe(_:)` running `ClipboardSecretScanner.shared.firstMatch(in:)` before writing; verified by `pa01_cleanurl_cmd_c_enforces_secret_scanner` |
| PA02 | Med | **CLOSED** | `KeepAwakeModels.swift:88–108` (`KeepAwakeBatteryPolicy` custom `Codable` rejecting unknown/missing/`null` keys) + `KeepAwakeController.swift:226–232, 261–271` (`KeepAwakeStrictJSONValidator` rejecting BOM, dup keys incl. `\uXXXX`, unknown/missing/`null` at all nesting levels); verified in `PackACoreTests` & `keep_awake_preferences_fail_closed_and_backup` |
| PA03 | Med | **CLOSED** | `KeepAwakeController.swift:861–872` — replaces IOKit assertion in place (acquire new → release old) without calling `activate(preset)`, preserving `expiresAt`/`relativeDeadline`/`expirationTask`; verified by `pa03_allow_display_sleep_toggle_preserves_deadline` |
| PA04 | Med | **CLOSED** | `GlobalHotKeyRegistry.swift:491–564` — indexes existing window-group registrations by chord (`oldByChord`), reuses tokens across intra-group swaps, mutates live maps only after `persist()` commits, and unregisters only unused old tokens; verified by `window_layout_group_replace_transaction_and_rollback` |
| PA05 | Med | **CLOSED** | `WindowLayoutCoordinator.swift:381–384` — passes only `isPausedForIgnoredApp` as `suspended`, keeping `reservedShortcuts` and `suspendedRegistrations` staged during recording suspension; verified by `verifier` (#84) |
| PA06 | Med | **CLOSED** | `URLCleanerEngine.swift:65–72` — rejects embedded Unicode whitespace and control characters via `unicodeScalars` (`CharacterSet.whitespacesAndNewlines` / `.controlCharacters`); verified in `PackACoreTests` (`\u{00A0}`, `\u{0085}`, `\u{2028}`) |
| PA07 | Low | **CLOSED** | `DevPilotShortcutSettings.swift:493–500` — `ShortcutsConflictSummaryBanner` observes `clipboard` and counts `.conflict`/`.unavailable` |
| PA08 | Low | **CLOSED** | `DevPilotShortcutSettings.swift:348–362` — `panelKeys` filters rows via `matchesQuery` and hides empty section |

## 3. Verification Summary

- `python3 apps/mac-devpilot/scripts/verify-pack-a.py`: **11/11 PASS** (Swift 6 strict concurrency + `-warnings-as-errors`, `renderStatus: PASS`)
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter "PackA|WindowLayout"`: **28/28 PASS**
- `python3 apps/mac-devpilot/scripts/verify-window-layout.py`: **19/19 PASS**
- `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py`: **PASS**
- Previously verified in #76: `DevPilotCore` (`PackA|WindowLayout|Clipboard` 123/123), `DevPilotPetKit` (18/18), `verify-pet-companion.py`, `verify-clipboard-sampler.py`, `verify-settings-window.py`, `verify-smart-break.py`, `verify.sh build` (Debug+Release `arm64`+`x86_64`), `bundle`, `smoke`.

**Minor non-blocking observation**: In `KeepAwakeController.swift:852–868`, if `store.save(next)` succeeds while toggling `allowDisplaySleep` and `assertionBackend.acquire(...)` fails immediately afterwards, UI shows an error message while the saved preference stays at the new value. Acceptable for MVP (next activation honors the preference; user can retry).

**Carry-over**: Deferred `C11` (`ClipboardController.swift:282–288`) remains tracked as a pre-existing follow-up. No source or `.trellis/` files were edited by `red-team`.
