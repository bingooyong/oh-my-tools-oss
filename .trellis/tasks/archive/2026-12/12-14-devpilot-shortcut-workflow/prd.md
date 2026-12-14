# MacDevPilot clipboard and Alfred shortcut separation

## Goal

Separate the instant clipboard panel shortcut from the Alfred-style command workbench, migrate legacy defaults safely, and verify hotkey conflict handling.

## Requirements

- `⌘1` is the default global shortcut for the clipboard history panel. Its callback opens `ClipboardPanelController` directly so clipboard selection, copy, paste, and focus handback stay on the fast path.
- `⌘⇧Space` is the default global shortcut for the Alfred-style Quick Command workbench. The workbench remains the single command surface for `/find`, `/wf`, built-in tools, services, ports, and `@bot` routes.
- Existing user-defined clipboard, workbench, and file-search shortcuts remain unchanged. A stored workbench value equal to the shipped legacy default `⌥Space` may be migrated to `⌘⇧Space`; the migration must preserve the versioned envelope and fail-closed recovery behavior.
- The existing independently configurable file-search shortcut remains available as an optional direct entry point. `/find` and `/wf` continue to work from the workbench and remain controlled by their existing feature flags.
- The shared Carbon registry must continue to arbitrate clipboard, workbench, file-search, and Smart Break registrations. Internal duplicate shortcuts must report a conflict and leave the previous working registration active.
- Settings labels, default-reset actions, and focused tests must describe and exercise the two distinct entry points.

## Constraints

- Scope is limited to MacDevPilot App/Core shortcut preferences, routing wiring, settings copy, and focused tests. Do not change file-search authorization, workflow execution, gateway transport, clipboard capture policy, or unrelated project files.
- Preserve existing preferences bytes on decode failure. Do not read secrets or user files.
- Keep `/find` and `/wf` disabled unless their existing feature flags are enabled.

## Acceptance Criteria

- [x] A fresh preferences store reports clipboard `⌘1` and workbench `⌘⇧Space` defaults.
- [x] Launch wiring routes the clipboard hotkey to the clipboard panel and the workbench hotkey to the Quick Command panel.
- [x] Legacy `⌥Space` workbench data migrates only under the documented legacy-default rule, while a different custom shortcut round-trips unchanged.
- [x] Internal duplicate hotkeys are rejected without unregistering the prior owner, and the previous owner remains registered.
- [x] Focused Core/App checks, strict Swift formatting, `git diff --check`, and an arm64 Debug build pass.
- [x] An independent read-only review confirms the shortcut separation, migration boundary, and no regressions to `/find` or `/wf` routing.
