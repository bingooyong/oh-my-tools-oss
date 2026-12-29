# Keep Awake, Clipboard Auto-Clear, URL Cleaner & Unified Shortcuts

## 1. Scope / Trigger

Applies to:
- `DevPilotCore`: `KeepAwakeModels.swift`, `URLCleanerEngine.swift`, `Tests/DevPilotCoreTests/PackACoreTests.swift`.
- `Apps/MacDevPilot`: `KeepAwakeController.swift`, `KeepAwakeViews.swift`, `ClipboardPasteboard.swift`, `ClipboardPreferences.swift`, `ClipboardController.swift`, `ClipboardSettingsView.swift`, `ClipboardPanel.swift`, `DevPilotShortcutSettings.swift`, `ServiceMenuView.swift`, `SettingsWindowController.swift`, `AlfredCommandCoordinator.swift`, `MacDevPilotApp.swift`.
- Isolated harness & verification script: `Tests/NativePackAHarness/NativePackAHarness.swift`, `scripts/verify-pack-a.py`.

## 2. Keep Awake (`KeepAwakeModels.swift`, `KeepAwakeController.swift`, `KeepAwakeViews.swift`)

- **Public IOKit only (+0 TCC, 0 idle polling, zero `sudoers`/`pmset`/clamshell/jiggle)**:
  - `IOKitKeepAwakeBackend` uses `IOPMAssertionCreateWithName` (`PreventUserIdleSystemSleep`, plus `PreventUserIdleDisplaySleep` when `!allowDisplaySleep`). Switching presets or toggling `allowDisplaySleep` **acquires the new assertion before releasing the old one**; toggling `allowDisplaySleep` replaces in place without resetting `expiresAt`, `relativeDeadline`, or `expirationTask`.
  - `IOKitPowerMonitor` uses event-driven `IOPSNotificationCreateRunLoopSource` mounted only while active, with balanced `Unmanaged.passRetained` / `release()` after `CFRunLoopRemoveSource`. Returning `false` flags `powerMonitoringDegraded`. Desktop Macs without internal batteries report `(isOnBattery: false, batteryPercent: nil)`.
- **Timing & battery guards**:
  - Built-in pills: `15m`, `30m`, `60m`, `120m`, `240m`, `480m`, `∞`, plus `直到…` (`KeepAwakeSchedule.nextOccurrence` with DST `.nextTimePreservingSmallerComponents` + `.first`).
  - Relative durations use monotonic `ContinuousClock`; `until(Date)` uses wall `Date` and re-checks on `NSWorkspace.didWakeNotification` and `NSSystemClockDidChange`.
  - Low-battery policy (`thresholdPercent` in `[10, 15, 20, 25, 30]`, default `20`) is checked immediately on activate and on every power-source notification.
  - Status bar uses a static badge only (no 1 Hz timer).
  - `shutdown()` synchronously releases the active assertion, cancels the expiry task, stops power monitoring/observers, and absorbs later `activate()` calls.
- **Preferences (`KeepAwakePreferencesStore`)**:
  - Key `devpilot.keepAwake.preferences.v1` (`schemaVersion: 1`, `4,096`-byte cap); active running state is **never** persisted.
  - Pure-Swift RFC 8259 `KeepAwakeStrictJSONValidator` runs before `JSONDecoder` and rejects UTF-8 BOM, duplicate keys (including `\uXXXX` escape equivalents), unknown/missing keys at every nesting level (root, `settings`, `batteryPolicy`), explicit `null`, non-integer numbers, and invalid thresholds.
  - `KeepAwakeBatteryPolicy` also enforces strict custom `Codable` decoding in `DevPilotCore`.
  - Corrupt storage enters fail-closed recovery preserving raw bytes; `resetPreservingBackup()` writes a binary plist backup to `devpilot.keepAwake.recoveryBackup` (1 MiB cap) and verifies read-back before resetting.
- **Inline `/awake` command**: Routed via `KeepAwakeCommandParser` inside `AlfredCommandCoordinator` `.clipboardSearch`.
- **Non-blocking follow-up**: In `KeepAwakeController.swift:852–868`, `store.save(next)` is not rolled back if the rare in-place assertion re-acquire fails while toggling `allowDisplaySleep`; the user sees an error message and can retry.

## 3. Clipboard Auto-Clear & On-Demand URL Cleaner

- **Clipboard Auto-Clear (`ClipboardPasteboard.swift`, `ClipboardPreferences.swift`, `ClipboardController.swift`)**:
  - `ClipboardPasteboard.clearContents() -> Int` returns the new `changeCount`.
  - `ClipboardSettings` adds `autoClearDelay: ClipboardAutoClearDelay = .off` and `autoClearOnSleepOrLock: Bool = false` (backward-compatible decoding, rejects explicit `null`).
  - Delayed auto-clear reuses the existing sampling loop (UI notes paused/disabled gating), skips clearing when `pasteboard.changeCount != targetChangeCount`, records `autoClearLastSelfClearCount = cleared` + `baseline = cleared` to avoid self-rearming, and **never deletes saved SQLite/session history**. Documents the narrow cross-process `NSPasteboard` TOCTOU window between checking `changeCount` and calling `clearContents()`.
  - Sleep/lock clearing listens separately to `NSWorkspace.willSleepNotification`, `NSWorkspace.screensDidSleepNotification`, `DistributedNotificationCenter` `com.apple.screenIsLocked`, and `NSWorkspace.sessionDidResignActiveNotification`, unsubscribed cleanly on `shutdown()`.
- **On-Demand URL Cleaner (`URLCleanerEngine.swift`, `ClipboardPanel.swift`, `AlfredCommandCoordinator.swift`)**:
  - Zero polling (`cleanurl ` / `/cleanurl ` command and `.transform` action card).
  - Pure raw-slice query reconstruction (never `URLComponents.queryItems`): preserves `&&`, empty values, duplicate parameters, flags, `%2F`/`%26`/`+`, and `#fragment`.
  - Single-pass strict `%XX` decode for parameter-name matching only (invalid `%ZZ` preserved); `utm_` requires non-empty suffix; domain-scoped `si` (`youtube.com`, `youtu.be`, `open.spotify.com`) and `spm` (`taobao.com`, `tmall.com`, `alicdn.com`, `alipay.com`, `bilibili.com`).
  - Rejects non-`http`/`https`, `userinfo` (`user:pass@`), `> 8,192` UTF-8 bytes, NUL/ASCII control bytes, and embedded Unicode whitespace/control scalars (`\u{00A0}`, `\u{0085}`, `\u{2028}`, etc.).
  - Secret guard: both `Return` (`executePrimary`) and `⌘C` (`copySelected`) in `AlfredCommandCoordinator` route `urlclean.copy` through `copyCleanedURLIfSafe(_:)`, enforcing `ClipboardSecretScanner.shared.firstMatch(in:)` before copying (`secretTransient: true`). `.applyTransform` in `ClipboardPanel` re-checks `ClipboardSecretScanner` and explicitly discloses standard non-transient copy via `deliver(...)`.

## 4. Unified Shortcuts Overview (`DevPilotShortcutSettings.swift`)

- Backward-compatible optional parameters (`windowLayout: WindowLayoutCoordinator? = nil`, `onOpenWindowLayoutSettings`, `onOpenWorkflowSettings`) keep `V21SettingsFixtures` untouched.
- Wraps `windowLayout` in a dedicated `@ObservedObject` child view (`WindowLayoutShortcutsOverviewSection`) so binding/conflict/registration updates refresh live.
- `ShortcutsConflictSummaryBanner` observes `@ObservedObject var clipboard` (counting `.conflict` and `.unavailable` statuses) alongside commands, Smart Break, and window layout conflicts.
- Live search bar filters launcher, window layout, workflow (`workflowShortcutSummaries()`), and panel-local shortcut rows (hiding `panelKeys` when empty).

## 5. Verification Baseline (Post-Audit `Xcode 27.3` `27C47`, Swift `6.4.4`, macOS `27.3.1`)

- `python3 apps/mac-devpilot/scripts/verify-pack-a.py`: **11/11 PASS** (`-swift-version 6 -strict-concurrency=complete -warnings-as-errors`, `renderStatus: PASS`). Includes static 0-TCC/private-API scan over `KeepAwake*.swift`, `URLCleaner*.swift`, and `Pet*.swift`, plus 9 Light/Dark PNG renders under `apps/mac-devpilot/build/evidence/pack-a/`.
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter "PackA|WindowLayout"`: **28/28 PASS** (0.065s). Earlier `"PackA|WindowLayout|Clipboard"` run: **123/123 PASS** (16.977s).
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`: **18/18 PASS**.
- `python3 apps/mac-devpilot/scripts/verify-window-layout.py`: **19/19 PASS** (`settingsViewRender: PASS`).
- `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py`: **PASS**.
- Phase C Pattern 05 cross-family code audit: **APPROVED (0 open High/Med)** — `docs/mac-devpilot/desktop-assistant-audit/pack-a-code-review-01.md` and `pack-a-code-review-02.md`.
- Note: Minor pre-existing visual observation in `shortcuts-overview-dark.png`: blue action links inside the legacy `唤起方式` card are slightly muted on the dark slate card. Deferred carry-over `C11` (`ClipboardController.swift:282–288`) remains tracked separately.
