# CPU loop evidence — MacDevPilot

All measurements taken on the user's machine against the **installed Release build**
`/Applications/MacDevPilot.app` (version 0.1.0 (1), ad-hoc signature, `com.bingooyong.mac-devpilot`).

## 1. Symptom

```
$ ps -p 33003 -o pid=,%cpu=,rss=,etime=,time=
  33003  99.3 234912  2-23:18:49  1635:58.92
```

- main thread pinned at ~90–99% of one core
- RSS 235 MB after 2d23h (fresh instance of the same binary: 31 MB)
- cumulative CPU 27 hours over 71 hours of wall time

## 2. Main-thread profile

`sample 33003 8` → 4182 main-thread samples, of which:

| share | frames |
|---|---|
| 4057 / 4182 | `NSDisplayCycleObserverInvoke` → `-[NSWindow(NSConstraintBasedLayoutInternal) layoutIfNeeded]` → `-[NSView _layoutSubtreeWithOldSize:]` → `+[NSAnimationContext runAnimationGroup:]` → `ViewGraphRootValueUpdater.render(interval:updateDisplayList:targetTimestamp:)` |
| 2335 | `__NSWindowGetDisplayCycleObserverForLayout_block_invoke` → `-[NSWindow layoutIfNeeded]` |
| 1720 | `NSHostingView.updateConstraints()` → `updateWindowContentSizeExtremaIfNecessary()` → `minSize()` → `MenuBarExtraLayout.sizeThatFits(in:context:child:)` (1703) |
| 1175 | `ObservationCenter.invalidate(_:onChangeIn:)` → `ObservationGraphMutation.cancel()` → `ObservationTracking.cancel()` → `ObservationRegistrar.Context.cancel(_:)` |
| 191 + 113 | `AnyKeyPath.hash(into:)` inside `Set<AnyKeyPath>` removal |
| 57 / 35 | `ServiceMenuView.servicesContent.getter`, `ServiceMenuView.serviceCard(_:)` |

Interpretation: every frame the AppKit display cycle re-lays-out the window, SwiftUI re-measures the
**MenuBarExtra** content tree, and SwiftUI tears down and re-registers the whole observation graph.
The `AnyKeyPath` set operations are the cost of tearing down observation registrations — i.e. the
view graph is being **rebuilt**, not merely repainted.

## 3. It is the MenuBarExtra panel, not the Settings window

The instance had four windows:

```
$ (lldb) [[NSApp windows] valueForKey:@"title"]  →  "", "", "DevPilot 设置", ""
$ (CGWindowList) owner=DevPilot layer=101 370x515   ← MenuBarExtra panel (retained)
                        layer=0   54x54
                        layer=0   800x712 onscreen=1  ← Settings window
```

Hiding the visible Settings window with `orderOut:` left CPU at ~75–80%:

```
36.5  77.1  69.3  75.4  64.1  79.3  80.2  80.7
```

So the Settings window is not the driver. The MenuBarExtra panel is.

`ServiceMenuView.swift:262-263` documents the retention directly:

> MenuBarExtra can retain its SwiftUI content after ordering its window out.

## 4. It is runtime state, not the code

The **same installed binary** was quit and relaunched:

```
$ open -a /Applications/MacDevPilot.app
$ (new instance) %cpu → 0.6 0.9 0.6 0.9 0.0 0.0 0.1 0.3 0.6 1.2
$ (new instance) rss → 31440 KB
```

The app was already running for 48 minutes when this was measured, with the Settings window open,
and stayed idle. Same binary, same config file, same preferences.

## 5. The trigger chain

### 5.1 The poll

`ServiceCatalogModel.swift:110-116`:

```swift
public func watchConfiguration() async {
  await load()
  while !Task.isCancelled {
    do { try await Task.sleep(for: .seconds(2)) } catch { return }
    await reload()
  }
}
```

### 5.2 The transient empty publication

`ServiceCatalogPreferences.swift:67-86`, `reload()`:

```swift
revision = Self.fingerprint(object)
values = [:]                 // ← published, transient
...
values = envelope.byServiceID // ← published again
```

Every 2 seconds the preferences store publishes an **empty** map and then the real one.

### 5.3 The order change

`ServiceCatalogModel.swift:52-61`, `visibleServices` sorts by `favorite` → `sortIndex` → name → id.
With the transient empty map every service falls back to defaults (`favorite: false, sortIndex: 0`),
so the sort collapses to name order.

Measured against the user's actual preferences (`devpilot.services.preferences`):

| state | `visibleServices` order |
|---|---|
| real preferences | `[colima.default, mineru.webui, dsh.web]` |
| transient `[:]` | `[colima.default, dsh.web, mineru.webui]` |

`dsh.web` has `sortIndex: 1` in the real preferences and `0` by default, so it moves.

`ServiceMenuView.swift:145-153` keys the `Divider` on `model.visibleServices.last?.id` and reads
`visibleServices` three times per body evaluation (`ForEach`, `.last?.id`, `.count`).

### 5.4 The unconditional model publications

`ServiceCatalogModel.swift:367` and `:375`:

```swift
errorMessage = state.diagnostic?.message ?? uiPreferences.error?.message   // always assigned
...
trustedServiceIDs = trusted                                                // always assigned
```

`@Published` fires on assignment regardless of equality, so every 2-second poll invalidates every
view observing the model — even when nothing changed.

### 5.5 The observation cost

`ServiceCatalogModel.init` forwards the preferences store's changes to itself:

```swift
preferenceSubscription = preferences.objectWillChange.sink { [weak self] _ in
  self?.objectWillChange.send()
}
```

So the transient empty publication in 5.2 propagates: preferences store → catalog model → SwiftUI.

## 6. Periodic CPU signature

A 1-second-resolution CPU timeline of the fresh instance (Settings window open) shows recurring
spikes on a ~2-second period:

```
 17.06    0.0      21.50    3.9      25.96   30.7
 17.31   15.5      21.76   11.3      26.22    0.0
 19.41   19.1      23.61   22.8      28.04   15.6
```

This is the `watchConfiguration()` cadence, confirming the poll is the trigger frequency.

## 7. Rate measurements on the hot instance (lldb, ignore-count breakpoints)

| breakpoint | hits | elapsed | rate |
|---|---|---|---|
| `ServiceMenuView.body.getter` | 61 | 106.7 s | ~0.6 /s |
| `MenuBarExtraLayout.sizeThatFits` | 101 | 57.4 s | ~1.8 /s |
| `ServiceCatalogModel.apply(_:)` | 21 | 18.0 s | ~1.2 /s |
| `SmartBreakController.processTick` (1 Hz reference) | 5 | 9.4 s | ~0.5 /s |
| `NSHostingView.updateConstraints` | 6 | 8.5 s | ~0.7 /s |

The 1 Hz `processTick` reference is measured at ~0.5 /s under the debugger (halved by debugger
overhead), so these are consistent with a ~2-second poll rather than a 60 Hz repaint storm. The
`sample` percentages show the *cost per cycle* is enormous: a single re-measure of the MenuBarExtra
tree occupies a large fraction of the wall clock.

## 8. Isolated repro attempts (negative results)

Two faithful SwiftUI repros were built and measured to rule out simpler causes:

| repro | structure | CPU |
|---|---|---|
| `spinprobe` | hidden `NSWindow` + `NSHostingView` with an indeterminate `ProgressView` | 0.0% |
| `spinprobe2` | hidden `NSWindow` + `NSHostingView` replicating `MenuWindowVisibility` (occlusion read in `updateNSView`), a segmented `Picker`, a `ScrollView`+`LazyVStack` `ForEach` | 0.0% |
| `mbrepro` | real `NSStatusItem` + `NSMenu` whose `menuWillOpen` builds a panel with an indeterminate `ProgressView` and then orders it out | 0.0% |

Conclusion: neither the spinner, nor the occlusion-reading representable, nor the retained panel alone
reproduces the loop. The trigger requires the **catalog model publishing changed state on the 2-second
poll**, which invalidates the SwiftUI graph whose re-measure then re-invalidates it.

The decisive experiment that remains for the fix phase is the AC5/AC6 Release-build measurement on
the real app, because a fresh instance that never opened the menu does not reproduce the symptom.

## 9. Environment notes

- macOS 26.6.2 (Darwin 25.6.0), arm64
- The machine rebooted mid-investigation; the original PID 33003 no longer exists. All "old instance"
  numbers above were captured before the reboot and are preserved here verbatim.
- The instance that replaced it (PID 886) starts at 0.0–1.6% CPU and stays idle.
