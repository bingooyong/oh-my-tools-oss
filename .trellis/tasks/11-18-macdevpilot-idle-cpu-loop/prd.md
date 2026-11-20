# Fix MacDevPilot idle CPU loop from unconditional @Published republish

## Goal

MacDevPilot must sit idle at negligible CPU. Today the app can sustain **~90% of one core on the
main thread with no user interaction**, grow RSS from ~31 MB to ~235 MB, and starve its own
1 Hz heartbeat. The user-visible outcome: a menu-bar utility that costs nothing when idle, and
that stays correct when the configuration file changes underneath it.

## Background — confirmed facts

Measured on the live process (PID 33003, Release build, running 2d23h) and on a freshly launched
copy of the **same binary** (PID 86239, then PID 886 after a reboot). Full measurements are in
`research/cpu-loop-evidence.md`.

| Observation | Evidence |
|---|---|
| Main thread is ~100% busy inside the AppKit display cycle | `sample`: 4182 of 4182 main-thread samples land under `NSDisplayCycleObserverInvoke` → `-[NSWindow layoutIfNeeded]` → SwiftUI `ViewGraphRootValueUpdater.render(interval:updateDisplayList:targetTimestamp:)` |
| The cost is SwiftUI **measurement + observation teardown**, not app work | Hot frames: `MenuBarExtraLayout.sizeThatFits` (1703 samples), `ObservationCenter.invalidate` → `ObservationGraphMutation.cancel()` → `ObservationTracking.cancel()` (1175 samples), `AnyKeyPath.hash` inside `Set<AnyKeyPath>` removal (191+113 samples) |
| The loop re-measures the **MenuBarExtra** panel every frame | `NSHostingView.updateConstraints()` → `updateWindowContentSizeExtremaIfNecessary()` → `minSize()` → `MenuBarExtraLayout.sizeThatFits` (1720 samples) |
| It is **runtime-state triggered**, not inherent to the code | Same binary, fresh launch: CPU 0.0–1.6%, RSS 31 MB. The old instance: CPU 90–99%, RSS 235 MB, `MALLOC_SMALL` 391 MB |
| It is **not** the Settings window | `orderOut` on the visible 800×712 Settings window left CPU at ~75–80% |
| The hot view is the MenuBarExtra popover, not the Settings content | The hot subtree is `MenuBarExtraLayout`; the app-side hot frames are `ServiceMenuView.servicesContent.getter` and `ServiceMenuView.serviceCard(_:)` |
| The MenuBarExtra **panel is retained after closing** | `MenuWindowVisibility` exists precisely because "MenuBarExtra can retain its SwiftUI content after ordering its window out" (`ServiceMenuView.swift:262-263`) |
| CPU spikes recur on a **~2 second period** | `ServiceCatalogModel.watchConfiguration()` sleeps 2 s between reloads (`ServiceCatalogModel.swift:110-116`); the fine-grained CPU timeline of the fresh instance shows spikes every ~2 s |
| The reload path publishes state unconditionally | `ServiceCatalogPreferencesStore.reload()` sets `values = [:]` (line 70) then `values = envelope.byServiceID` (line 80) on every call. `ServiceCatalogModel.apply()` assigns `errorMessage` (line 367) and `trustedServiceIDs` (line 375) unconditionally |
| The transient empty-preferences state **reorders** `visibleServices` | `visibleServices` sorts by `favorite`, `sortIndex`, then name. With real prefs the order is `[colima.default, mineru.webui, dsh.web]`; with the transient `[:]` state it is `[colima.default, dsh.web, mineru.webui]` — order changes with stable service IDs; row destruction is not established |
| Simpler causes are ruled out | Three isolated SwiftUI repros (indeterminate `ProgressView` in a hidden window; `MenuWindowVisibility`-style occlusion read; a real `NSStatusItem` panel opened then ordered out) all measured 0.0% CPU |

## Requirements

- **R1 — No transient empty-preferences publication.** `ServiceCatalogPreferencesStore.reload()`
  must not publish an intermediate `values = [:]` state. It must decode into a local value and
  assign changed fields only, so no-op reload is silent and observers never see a cleared intermediate map.
- **R2 — No unconditional `@Published` writes on unchanged state.** `ServiceCatalogModel.apply()`
  must publish nothing when the repository revision/read-only state and displayed error/trust
  are unchanged. Suppress identical error/trust assignments; preserve the existing genuine
  revision-change invalidation branch in full. Publishing an
  identical value still notifies SwiftUI and invalidates the view graph.
- **R3 — Stable `visibleServices` ordering.** The order of `visibleServices` must not observe a transient reset during unchanged reloads. It must be deterministic for a given configuration and
  preference set, and stable across reloads that change nothing.
- **R4 — The 2-second watcher keeps its current semantics.** `watchConfiguration()` continues to
  poll every 2 s and continues to reflect external `config.yaml` edits without a restart. R1–R3 must
  not weaken that. When the file *has* changed, the new state must still reach the UI.
- **R5 — Idle cost is negligible.** With the app running and no user interaction, sustained
  main-thread CPU must stay low and must not grow with uptime.
- **R6 — Regression coverage.** Tests must fail against the current implementation and pass after
  the fix, covering: no transient empty publish on reload; no `@Published` write when state is
  unchanged; `visibleServices` order stability across a no-op reload and across a real configuration
  change.
- **R7 — Existing behaviour is preserved.** Service trust, save/import/export, stop-confirmation
  ownership, and the Smart Break / Ports surfaces keep their current contracts and tests.

## Acceptance Criteria

- [x] **AC1 (R1, R6).** A test asserts that reloading unchanged preferences publishes **zero notifications**; a changed complete
  `values` map is emitted **exactly once** and never publishes an empty `values` map in between.
  It fails on the current implementation.
- [x] **AC2 (R2, R6).** A test asserts that applying a repository state whose revision and content are
  unchanged produces **no** `@Published` change notifications on `ServiceCatalogModel`. It fails on
  the current implementation.
- [x] **AC3 (R3, R6).** A test asserts `visibleServices` returns the same ordered ID list before and
  after a no-op reload, with no intermediate preference reset visible during reload. It fails on the current implementation.
- [x] **AC4 (R4).** A test asserts that editing `config.yaml` externally is still picked up by the
  watcher path and that the new configuration reaches `configuration` / `revision`.
- [x] **AC5 (R5).** On a Release build of the app, launched fresh and left idle for at least 10
  minutes, sustained main-thread CPU stays below a small fraction of a core, and RSS does not grow
  materially over that window.
- [x] **AC6 (R5).** With the MenuBarExtra panel opened once and then closed — the retained-panel
  case that triggered the original report — main-thread CPU returns to the idle baseline instead of
  staying pinned.
- [ ] **AC7 (R7).** The full DevPilotCore test suite and the native harness suites pass, with no
  change to service trust, save/import/export, stop-confirmation or Smart Break behaviour.

## Out of scope

- Changing the 2-second watcher cadence itself (that is specified behaviour, and R4 keeps it).
- Redesigning the MenuBarExtra panel or its visibility detection.
- Reworking `ServiceCatalogModel`'s public API surface or the stop-confirmation ownership model.
- Any change to `config.yaml` schema, trust records, or the login-item integration.
- The separate long-term memory growth of the app (RSS 31 MB → 235 MB over 3 days) beyond what R1–R3
  already address; if it persists after this fix it needs its own task.

## Technical Notes

- `ServiceCatalogPreferencesStore.reload()` (`ServiceCatalogPreferences.swift:67-86`) currently sets
  `values = [:]` before decoding. Decoding into a local and assigning once removes the transient
  state that reorders `visibleServices`.
- `ServiceCatalogModel.apply()` (`ServiceCatalogModel.swift:348-377`) writes `errorMessage` (367) and
  `trustedServiceIDs` (375) on every call. Both should be guarded by an equality check.
- `visibleServices` (`ServiceCatalogModel.swift:52-61`) is a computed property that sorts on every
  access and is read three times per `ServiceMenuView` body evaluation
  (`ServiceMenuView.swift:145-153`). Its ordering must not flip between two publications of the same
  logical preference state.
- The relevant spec is `.trellis/spec/mac-devpilot/native/service-catalog.md`, which already states:
  "The App-owned watcher reloads every two seconds" and "Loading, watching, importing ... cause no
  configured probe, lifecycle action or login registration." R1–R3 keep both true.

## Open Questions

None. The remaining uncertainty is technical (how to suppress the transient publish without changing
observable behaviour), and is addressed in `design.md`.


## Codex independent review — 2026-11-20

The no-op contract takes precedence over earlier “exactly once on unchanged reload” wording.
Unchanged preferences (including absent/corrupt/future payloads) must emit zero notifications
from values, revision, error and objectWillChange. Decode into locals, then compare each published
field before assignment; a genuinely changed map is emitted once in full, never cleared in between.
Regression tests subscribe to $values (drop the initial emission) for the new map; objectWillChange
is a will-set notification and must not be mistaken for a post-assignment snapshot.
Missing preferences are writable defaults, not read-only; corrupt/future values remain preserved
and read-only. Snapshotting visibleServices preserves current defaults/read-only semantics and
only gives one evaluation a consistent input; it cannot make different maps produce identical
orders and does not cache across three separate view reads. ForEach IDs remain stable on reorder;
row destruction and a self-sustaining loop are hypotheses pending independent runtime validation.
Live acceptance uses observation only, ≥10 min before menu creation and ≥10 min after creation
and closure. No live config.yaml edits: external-edit/watcher tests use temporary fixture directories.
The existing revision-changed invalidation branch stays intact. Product changes are bounded to
ServiceCatalogPreferences.swift / ServiceCatalogModel.swift and their focused test files; other
periodic publishers are audited and documented separately.
