# Child 2: Shared UI Primitives, Undo, Rich Previews & 0-TCC Positioning

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).

## Scope
- `DevPilotAppearance.swift`: add `DevPilotUndoToastBanner` and `DevPilotApplicationPickerSheet` using design-system tokens (all 4 themes).
- `ClipboardPreferences.swift`: add `ClipboardPanelPositionMode` (`.screenCenter` default, `.remembered`, `.cursor`, `.menuBarIcon`), `panelWidth`, `panelHeight` with backward-compatible v1 decoding and bounds validation.
- `ClipboardController.swift`: add `updatePanelPositionMode`, `updatePanelSize`, `resetPanelSize`, and single-slot 5s `undoBanner` (covering delete undo + queue remove/clear undo, cleared on sleep/lock/shutdown).
- `ClipboardSettingsView.swift`: add `"选择应用..."` (`devpilot.clipboard.pickExcludedApp`), app icons/names for excluded IDs, position mode picker (`devpilot.clipboard.positionMode`), and `"重置面板尺寸"` button; preserve `devpilot.clipboard.exclusionInput` and `devpilot.clipboard.addExclusion`.
- `ClipboardPanel.swift`: 4 zero-TCC positioning modes + resize persistence, 5s undo toast overlay, color swatch card (`HEX/RGB/RGBA/HSL` non-mutating copy), and static offline link card (`URLCleanerEngine`).

## Ordering
Depends on Child 1 (`ClipboardColorParser`, `URLCleanerEngine` extra params). UI primitive & prefs work runs in Wave 1A; controller in Wave 1B; settings/panel in Wave 1C.
