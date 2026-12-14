# Design

## Entry-point contract

`ClipboardController` remains the owner of the clipboard hotkey and its callback. `MaintenanceApplicationCoordinator` binds that callback to `showClipboard()`, which presents `ClipboardPanelController` directly. `AlfredCommandCoordinator` owns the workbench hotkey and continues to call `onToggleQuickCommand`, which presents `QuickCommandPanelController`.

The defaults are intentionally separate. `ClipboardHotKey.defaultClipboard` is `⌘1`. `SmartBreakShortcut.defaultQuickCommand` becomes `⌘⇧Space`. File search keeps Option + grave (ANSI 50, no Shift).

## Preference migration

The clipboard preference payload keeps schema version 1. A missing clipboard preference payload receives the new default. Existing payloads preserve their explicit `shortcut`, including `nil`, so a user who removed the shortcut is not silently re-enabled.

`QuickCommandHotKeyPreferencesStore` keeps schema version 1. A missing workbench payload receives `⌘⇧Space`. A decoded legacy `⌥Space` migrates to `⌘⇧Space` once when `legacyDefaultMigrationCompleted` is absent or false. The migration preserves `enabled`. Workbench migration and explicit saves set the marker to true so a later manual `⌥Space` persists. File shortcut saves omit the marker. Corrupt, oversized and unsupported payloads, including explicit null markers, suspend registration and retain their bytes.

## Registration and routing

The shared `GlobalHotKeyRegistry` rejects a duplicate without displacing its current owner. At startup, register custom workbench and file-search bindings before the new `⌘1` clipboard default. Register file search before the `⇧⌘Space` workbench default. When recording suspends both command shortcuts, restore the active owner first. A failed default registration can be retried after resolving the conflict.

The active panel hands its original window or external app to the next panel during a switch. Passive focus loss clears the handoff. Escape or a successful clipboard copy returns focus. In a focused clipboard panel the registered digit chord copies the corresponding filtered item unless composition is active. The workbench hides that digit hint and routes `/find ` and `/wf ` according to their respective flags.

## Settings and verification

Update only the shortcut labels and explanatory copy in the clipboard and Alfred settings views. Add Core preference tests for both defaults and migration, plus App-level source/behavior checks for callback wiring where the existing harness supports them. Run focused Core tests, strict format, `git diff --check`, and the arm64 Debug Xcode build.
