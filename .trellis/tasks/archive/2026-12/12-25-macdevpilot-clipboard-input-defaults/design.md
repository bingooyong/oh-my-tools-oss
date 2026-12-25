# Technical design

## Boundaries
- UI change is limited to `ClipboardPanelController.makePanel()` and the native search field configuration in `ClipboardPanel.swift`.
- Default behavior is centralized in `ClipboardSettings` initializers and decoder fallbacks in `ClipboardPreferences.swift`.
- Fail-closed recovery remains explicit and safe by constructing a recovery settings value with capture disabled, session storage, and timed retention.
- Product contract text is updated in `.trellis/spec/mac-devpilot/native/clipboard.md`.

## Data flow
1. `ClipboardPreferences.load()` returns the stored payload when present and valid.
2. If the key is absent, `ClipboardSettings()` supplies capture-on, disk, 30-day defaults.
3. If bytes are invalid or policy validation fails, `load()` returns `needsReset = true` with a safe recovery settings value that cannot capture.
4. `ClipboardController` initializes the repository with the selected policy, starts the existing disk bootstrap task, then reconciles capture and hotkey state.
5. The panel creates a transparent native search field. The SwiftUI history view remains responsible for layout, filter state, and theme palette.

## Compatibility
- Codable enum raw values remain unchanged. `.month` already represents 30 days.
- Explicit old payloads continue to decode unchanged. Missing fields use the new product defaults.
- Existing SQLite schema, retention confirmation, and disk transition transactions remain untouched.

## Visual trade-off
The P2 command input uses an unfilled `NSTextView`. The P1 search field keeps AppKit's search affordances but disables its well/bezel/background drawing. This preserves discoverability while removing the large filled surface that differs from P2.

## Rollback
Reverting the three production source edits and the contract/test updates restores the current behavior. No data migration or destructive cleanup is introduced.
