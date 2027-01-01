# Child F: Determinate Backup Progress & Zero-Mutation Capture Rules

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).

## Scope
- `ClipboardBackup.swift`: add `ClipboardBackupProgress` and optional `onProgress` callbacks on `export`/`read` (default `nil` preserves compatibility).
- New `ClipboardCaptureRule.swift`: deterministic zero-mutation `ClipboardAutomationCatalog` (`version = 1`, `autoRulesEnabled = false`, 6 non-regex conditions, 4 metadata-only actions: `skipCapture`, `assignGroup`, `addTags`, `setFavorite` — zero auto-`pin`, zero content mutation).
- `ClipboardPreferences.swift`: `ClipboardAutomationPreferences` under `devpilot.clipboard.automation.v1` (fail-closed corrupt-byte retention, ≤ 64 KiB).
- `ClipboardController.swift`: `backupProgress`, rule evaluation strictly after `ClipboardCapturePolicy` / `ClipboardSecretScanner`, rule CRUD & reset helpers.
- `ClipboardSettingsView.swift`: determinate `.dpclip` `ProgressView` + `"自动整理规则"` card & rule editor sheet reusing `DevPilotApplicationPickerSheet`.
- Unit tests in `ClipboardWave2CoreTests.swift`.
