# Native clipboard history

## Scope and trigger

Applies to the native menu entry, search panel, clipboard settings, sampler, hotkey, history repository and SQLite storage.

## Signatures and data

- ClipboardController owns capture, pasteboard access, hotkey registration and workspace notifications on the main actor. Start and shutdown follow application lifecycle.
- ClipboardCapturePolicy gates metadata and text. ClipboardHistoryRepository serializes mutations and persistence. ClipboardEntry carries the stable ID, original text, capture time, optional source, pin and persistence state.
- Preferences use devpilot.clipboard.preferences.v1. The private Clipboard directory stores optional SQLite history.sqlite3, application ID 0x44504342, schema version 1. Directory and files require current ownership and restricted permissions (0700 and 0600).

## Contracts

- Capture, disk persistence and the global shortcut each default off. On enabling or resuming, establish a new change-count baseline. Unchanged versions never read text, write history, or publish an unchanged UI snapshot. During shutdown cancel sampler and hotkey work and synchronously close the panel.
- Read a single eligible item. Evaluate protected, transient, external file and image types and known excluded application candidates before requesting text. Foreground candidates provide best-effort attribution. Heuristics are incomplete. Keep source content, search text and content hashes out of logs. AppKit may return more than the 64 KiB adoption limit.
- Restore text with an item and self marker via currentHostOnly. Verify the write and identify it by exact change count and matching token. A subsequent external change is eligible for sampling. The user pastes with the normal system command.
- Regular capture retention is 24h/7d/30d, default 7d. Limits are 500 regular entries, 50 pinned entries and 8 MiB total text. Pinned entries do not expire. Initial persistence consent applies to subsequent captures and explicit saves.
- SQLite uses transactions, rollback journaling, schema and identity validation, and last-good read-only behavior on faults. The primary database and journal ceilings are 32 MiB and 48 MiB. Logical deletion applies to live history and does not erase separately retained OS snapshots.

## Validation and error matrix

| Condition | Handling |
| --- | --- |
| Invalid settings or unsupported database schema | Keep original bytes. Default capture off for invalid settings. Provide explicit recovery. |
| Newer macOS denies background access, or a read is ambiguous | Stop capture, preserve existing history, expose settings and retry. If the board-level type list is unavailable, stop before requesting items or payload. An explicit empty type list can describe an empty board. |
| Clipboard changes after metadata validation | Reject the read result. Bind payload reads to the item whose metadata was validated. |
| Hotkey collision | Preserve any successfully registered old hotkey and keep the menu entry usable. |
| Transaction or delete fails | Keep last-good history and report failure. |
| Process exits during a confirmed disk reset | Recover under the private directory lock. A pending reset restores the original files. A committed reset keeps the verified replacement and completes cleanup. Preserve conflicting or unrecognized files and report storage unavailable. |
| Break overlay, service/port stop or Ports settings recovery confirmation | Defer picker presentation and close a showing picker. |

## Good, base and bad cases

- Good. After opt-in and a later copy, a user can search for the record and restore it. The app drops its own write and continues tracking later external copies.
- Base. The feature starts disabled and offers menu access and settings.
- Bad. Reading clipboard payload on every timer tick or using the occupied production session as a test fixture.

## Required checks

- Core tests cover filtering, exact bytes, pinned and retention bounds, SQLite mode transitions, deletion rollback and unsupported files.
- Disk reset fixtures cover partial moves, replacement installation before and after the commit marker, and ambiguous staging that must preserve original bytes.
- The isolated sampler drives permissions, source and ownership races, no-op sampling, disable and hotkey conflict. The native settings harness exercises the panel with a named board and window-local key events.
- Real global shortcut, permission prompts, macOS 14 hardware and retained-panel CPU checks need separate evidence.

## Wrong and correct

Wrong. After inspecting one eligible item, fetch the board's first item again to read its text.

Correct. Retain the eligible item snapshot, validate the surrounding change count, and drop the payload if the board changes.
