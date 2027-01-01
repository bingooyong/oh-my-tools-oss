# Child D: Pure-Swift Code Preview & Unified Color Category

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).

## Scope
- `ClipboardLibrary.swift`: unify `ClipboardContentCategory.classify(_:)` `.color` check with `ClipboardColorParser.parse(_:)`.
- New `ClipboardCodeHighlighter.swift`: pure-Swift, `Sendable`, linear-time single-pass tokenizer & language detector (≤ 64 KiB, zero JSC, zero backtracking regex, byte-for-byte round-trip invariant).
- `ClipboardPanel.swift`: detached off-main `ClipboardCodePreview` with ephemeral language override (`devpilot.clipboard.codeLanguage`) and 4-theme syntax colors meeting ≥ 4.5:1 WCAG contrast on `palette.panel` and `palette.well`.
- Unit tests in `ClipboardWave2CoreTests.swift`.
