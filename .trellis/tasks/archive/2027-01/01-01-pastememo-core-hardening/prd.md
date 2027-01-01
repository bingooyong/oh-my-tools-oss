# Child 1: Core Clipboard Hardening & Pure-Swift Primitives

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).

## Scope
- `ClipboardCapturePolicy.swift`: add `"com.enpass.Enpass"` and `"in.sinew.Enpass-Desktop"` to `defaultExcludedBundleIDs` (11 → 13).
- `ClipboardTextTransform.swift`: add `.collapseBlankLines` (`"合并空行"`).
- `URLCleanerEngine.swift`: add optional `extraTrackingParameters: Set<String> = []` parameter (normalized, capped at 100).
- New `ClipboardColorParser.swift`: bounded pure-Swift color parser (`#RGB`/`#RGBA`/`#RRGGBB`/`#RRGGBBAA`, `rgb`/`rgba`/`hsl`/`hsla`) and `HEX`/`RGB`/`RGBA`/`HSL` formatter.
- New `ClipboardTransformRecipe.swift`: 1–6 step recipe runner with 5 built-in presets, 64 KiB/NUL/non-empty checks, and final `ClipboardSecretScanner` egress check.
- New `ClipboardQueueSplitter.swift`: bounded delimiter splitter (`newline`/`comma`/`semicolon`/`tab`/`custom`), empty trimming, per-segment `ClipboardSecretScanner` filtering, max 50 items cap.
- Focused unit tests + `apps/mac-devpilot/scripts/verify.sh unit`.

## Ordering
No dependencies; runs in Wave 1A in parallel with `appearance-prefs-impl`.
