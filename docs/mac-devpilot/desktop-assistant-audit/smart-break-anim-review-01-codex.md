# Smart Break ambient animation review 01

## Verdict

REVISE

## Summary of checks run

- Audited `git diff main..HEAD` for commit `ca41eadf611b90f2fefa99680da7c6d85ebe9c63` on `feat/macdevpilot-smart-break-animations`, limited to the five requested files.
- Read `.trellis/spec/mac-devpilot/native/smart-break.md` and the native contracts index. The review checked schema-version handling, v1 migration, fail-closed recovery, SwiftUI lifecycle behavior, display/session state, accessibility identifiers, keyboard exit paths, rendering bounds, and the no-extra-runtime/TCC/network constraints.
- Ran `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter SmartBreakPreferencesTests`. Result was 13 tests passed in 1 suite.
- Ran `git diff --check main..HEAD` for the five scoped files. It passed with no whitespace errors.
- Confirmed the changed source has no added `Timer`, network, subprocess, `CGEventTap`, or global event-monitor implementation. `SmartBreakAmbientCanvas` uses static star/firefly tables, and the settings thumbnail path contains no `TimelineView`.
- Confirmed the six existing overlay accessibility identifiers remain present, synchronous `dismiss()` sets `state.isVisible = false` before clearing each window's content view, and the focused Core tests cover missing-field migration, unknown theme strings, and non-null wrong-type examples.

## Findings

```json
[
  {
    "id": "SB-ANIM-001",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakSettings.swift:256-261",
    "issue": "Explicit JSON null is accepted as if the new field were missing. `decodeIfPresent` returns nil for both an absent key and a key whose value is null, so stored `overlayTheme: null` and `ambientAnimationEnabled: null` silently become the default `.breathingHalo` and `true` instead of throwing DecodingError and entering fail-closed recovery. This violates the contract that wrong JSON types are rejected while preserving the original bytes.",
    "repro_or_evidence": "The decoder calls `try c.decodeIfPresent(SmartBreakOverlayTheme.self, forKey: .overlayTheme) ?? overlayTheme` at line 256-258 and `try c.decodeIfPresent(Bool.self, forKey: .ambientAnimationEnabled) ?? ambientAnimationEnabled` at lines 259-261. Foundation decoding confirms `decodeIfPresent` yields nil for explicit null. The existing `overlayThemeAndAmbientAnimationPersistMigrateAndFailClosed` test covers an unknown string, a string in the Bool field, and a number in the theme field at `apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/SmartBreakPreferencesTests.swift:414-428`, but does not cover explicit null.",
    "recommended_fix": "Distinguish absence from null before applying defaults. For each new field, use `if c.contains(.overlayTheme) { overlayTheme = try c.decode(SmartBreakOverlayTheme.self, forKey: .overlayTheme) }` and the equivalent `contains` plus `decode` path for `ambientAnimationEnabled`, retaining the default only when `contains` is false. Add null fixtures that assert `requiresRecovery` and byte-for-byte preservation of the original UserDefaults Data."
  }
]
```

The focused preference suite passed, but the explicit-null recovery contract is not covered or enforced. No other High or Medium issue was verified in the scoped diff.

## Round 2

### Verdict

APPROVE

### Summary of checks run

- Re-verified commit `baab4cfcff80a0b4a3330c542bafe912fb99805a` and its parent fix for `SB-ANIM-001` on `feat/macdevpilot-smart-break-animations`.
- Confirmed `SmartBreakSettings.init(from:)` now uses `c.contains(.overlayTheme)` with `try c.decode(SmartBreakOverlayTheme.self, forKey: .overlayTheme)` and the equivalent `contains` plus `decode(Bool.self, ...)` path for `ambientAnimationEnabled` at `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakSettings.swift:256-261`. Missing keys still retain initialized v2 defaults, while explicit JSON null now throws and reaches `SmartBreakPreferencesStore.failClosed` without rewriting the stored Data.
- Confirmed `SmartBreakPreferencesTests.swift:414-429` includes explicit-null fixtures for both new fields and asserts recovery, disabled values, and exact original-byte preservation.
- Ran `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter SmartBreakPreferencesTests`. Result was 13 tests passed in 1 suite.
- Ran `git diff --check main..HEAD` for all five scoped files. It passed with no whitespace errors.
- Rechecked the prior scope. All six existing overlay accessibility identifiers remain present, `dismiss()` marks the state invisible before clearing windows, the settings view has no `TimelineView`, the ambient Canvas remains click-through and accessibility-hidden, and the scoped diff adds no network, subprocess, TCC, timer, or global event-monitor implementation.

### Findings

```json
[]
```

The Round 1 Medium finding is fixed and covered by the new regression fixtures. No remaining High or Medium issue was verified in the requested scope.
