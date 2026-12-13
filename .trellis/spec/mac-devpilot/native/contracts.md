# Native execution and build contracts

## 1. Scope / Trigger

Applies to Mac DevPilot App, Core, Runner and build/verification scripts. Repository commands never launch or stop the user's dsh/Colima implicitly.

## 2. Signatures

- `Process` receives executable URL and an argument array, never a concatenated shell command.
- `MacDevPilot` is the Xcode App scheme; minimum macOS 14, Swift language mode 6, complete concurrency diagnostics.
- Planned scripts are `verify.sh`, `doctor.sh`, `build-app.sh`. Unsupported or not-yet-implemented test suites must exit nonzero, not report PASS.
- Runner must reject launch requests until the authorization/ownership contract is implemented in DP-05; a version/help entry point is safe for scaffold verification.

## 3. Contracts

- No execution/IO/signals in SwiftUI Views. GUI starts without automatic service mutations.
- Runtime paths come from configuration, never a compiled user home path.
- Core/test sources must actually be referenced by SPM/Xcode targets; an unused test file is not coverage.
- App embeds Runner under `Contents/Helpers/`; build scripts preserve argv boundaries and compiler exit status.
- Test cleanup only affects the precise processes/sockets/files the test created.

## 4. Validation & Error Matrix

| Observation | Required handling |
| --- | --- |
| Colima list is one JSON object per line | Decode NDJSON as well as supported fixture formats; malformed output is Unknown |
| Colima status uses stderr | Preserve both streams; empty stdout is not Stopped |
| Existing dshweb / listener 3080 | External until proven by a DevPilot launch record + live identity |
| Host pnpm 12.15.0 vs dsh declaration 11.28.5 | Surface version/path discrepancy; do not modify dsh or install silently |
| Unknown helper arguments | Nonzero usage/error exit, no process spawn |
| Missing Xcode / test suite / signing material | Explicit diagnostic and nonzero/BLOCKED, not fake PASS |

## 5. Good / Base / Bad Cases

- Good: build locally, run a bundled helper `--version`, record real exit codes; services remain untouched.
- Base: command discovery and list/status are read-only; capture only required sanitized fields.
- Bad: reuse `deepseek-harness/tmp/start-dsh-web.sh`, which kills port occupants; assume a same-name session belongs to DevPilot.

## 6. Tests Required

- Scaffold: app/helper compilation and embedding, helper rejection of unsupported launch requests, App launch smoke with an exclusively owned process.
- Core behavior: state/evidence, argv injection, timeout/draining, ownership/identity, config persistence and UI tests are introduced in their DP tasks, not replaced by tests that merely assert constants.
- `verify.sh all` must identify omitted suites and fail until mandatory coverage exists.

## 7. Wrong vs Correct

Wrong: `tmux "cd ... && pnpm ... '$PWD/patch'"` or a helper that passes unknown argv to a shell.

Correct: compute an absolute patch path from validated workingDirectory and use structured requests; validate tmux's own command semantics using an isolated test socket. The DP-00 pure-string experiment showed PWD expands at the caller before the inner cd.

## 8. Menu bar identity

Use `Assets.xcassets/MenuBarIcon.imageset` as the18pt monochrome template (18px at1×,36px at2×). SwiftUI uses `Image("MenuBarIcon").renderingMode(.template)` and retains the DevPilot accessibility name/status-item identifier, without visible text. Approved design sources are in `docs/mac-devpilot/design/icon/`. Resource-only changes verify the compiled asset, native Bundle image size/template, universal package and settings-preserving install; do not rerun service lifecycle actions to verify an icon.

## 9. Application bundle icon (AppIcon)

### 9.1 Scope / Trigger

Applies to `MacDevPilot.app` application icon assets (`Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/`), Xcode target build settings, `scripts/generate-app-icon.py`, `scripts/smoke.py`, and local `/Applications/MacDevPilot.app` installation.

### 9.2 Signatures

- Generator: `python3 apps/mac-devpilot/scripts/generate-app-icon.py` (uses `/opt/homebrew/bin/rsvg-convert`, Pillow, NumPy; writes all 10 macOS slot PNGs + `Contents.json`).
- Xcode target `MacDevPilot` (`MacDevPilot.xcodeproj/project.pbxproj`, Debug `A10000000000000000000111` & Release `A10000000000000000000112`): `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;`.
- Smoke validator: `python3 apps/mac-devpilot/scripts/smoke.py [--bundle-only] <MacDevPilot.app>` (exits nonzero on missing icon metadata/files; emits `"appIcon": "AppIcon"` in JSON output).

### 9.3 Contracts

- `Assets.xcassets/AppIcon.appiconset/` contains only `Contents.json` (`idiom: "mac"`) and the 10 distinct macOS slot PNGs (`icon_16x16.png` through `icon_512x512@2x.png`); never place `.svg`, `.py`, or preview files inside `Assets.xcassets/` (avoids `actool` warnings).
- Even with `GENERATE_INFOPLIST_FILE = NO`, `actool` automatically compiles `Contents/Resources/AppIcon.icns`, adds `AppIcon` `Icon Image` renditions to `Contents/Resources/Assets.car`, and merges `CFBundleIconFile = AppIcon` + `CFBundleIconName = AppIcon` into built `Contents/Info.plist`; do not hand-duplicate those keys in source `Apps/MacDevPilot/Info.plist`.
- macOS icon geometry: `1024×1024` RGBA transparent canvas with Apple continuous-corner squircle (`824×824` centered at `(512, 512)`, matching `RoundedRectangle(cornerRadius: 185.4, style: .continuous)`), transparent corners, and outer shadow bounded inside `(60, 60)–(964, 964)`.
- Small sizes (`16×16`, `32×32`) render directly at target pixel dimensions with heavier strokes and simplified glow; `AppIcon` evolves the `D` + `>_` brand identity without modifying `MenuBarIcon.imageset`.

### 9.4 Validation & Error Matrix

| Condition / Gotcha | Required handling |
| --- | --- |
| Missing `ASSETCATALOG_COMPILER_APPICON_NAME` | `actool` omits `AppIcon.icns` and `CFBundleIcon*` -> `smoke.py` fails closed |
| `rsvg-convert` (Cairo) 8-bit dark gradient banding | Render background gradients in float32 with deterministic TPDF dithering in Python/NumPy before compositing vector foreground |
| Stacked `<feDropShadow>` primitives inside one `<filter>` under `librsvg` | Earlier shadow silently dropped -> render multi-stage tile drop shadow via Pillow Gaussian blur |
| Replacing `/Applications/MacDevPilot.app` in-place while running or without refreshing LaunchServices | Gracefully quit `MacDevPilot` (leaves managed `tmux` sessions running), back up old bundle under `build/rollback-*`, stage via `ditto` + verify `codesign` + atomic `mv` swap, then run `touch /Applications/MacDevPilot.app` and `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/MacDevPilot.app` |
| Worktree build with `-skipPackageUpdates` when `build/SourcePackages` is absent | Seed `apps/mac-devpilot/build/SourcePackages` from existing checkout cache or resolve pinned `Package.resolved` first |

### 9.5 Good / Base / Bad Cases

- Good: Release universal build has zero `actool` warnings, `smoke.py` passes with `"appIcon": "AppIcon"`, `assetutil --info` lists both `AppIcon` (10 renditions) and `MenuBarIcon` (1×/2×), and `NSWorkspace.shared.icon(forFile: "/Applications/MacDevPilot.app")` resolves the custom icon.
- Base: `generate-app-icon.py` asserts exact dimensions, RGBA mode, transparent corners, and 1024px alpha bounds inside `60..964`.
- Bad: Full-bleed `1024×1024` square icon, loose `.svg`/`.py` inside `Assets.xcassets`, overwriting running `/Applications/MacDevPilot.app`, or skipping `lsregister -f` + `NSWorkspace` visual verification.

### 9.6 Tests & Verification Required

- `python3 apps/mac-devpilot/scripts/generate-app-icon.py`
- `apps/mac-devpilot/scripts/verify.sh unit`
- `apps/mac-devpilot/scripts/build-app.sh --configuration Release --local`
- `python3 apps/mac-devpilot/scripts/smoke.py --bundle-only <app>`
- `xcrun --sdk macosx assetutil --info <app>/Contents/Resources/Assets.car`
- `python3 apps/mac-devpilot/scripts/package-release.py` + `shasum -a 256 -c SHA256SUMS.txt`
- Post-install: render `NSWorkspace.shared.icon(forFile: "/Applications/MacDevPilot.app")` to PNG and visually inspect.

### 9.7 Wrong vs Correct

Wrong: Adding full-bleed PNGs, omitting `ASSETCATALOG_COMPILER_APPICON_NAME`, or overwriting running `/Applications/MacDevPilot.app` without `lsregister -f`.

Correct: Generate Apple continuous-squircle padded PNGs via `generate-app-icon.py`, wire `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` in Debug & Release configs, enforce icon presence in `smoke.py`, atomically replace after graceful quit + rollback backup, refresh with `touch` + `lsregister -f`, and verify visually via `NSWorkspace`.

## 10. Local install provenance and runtime verification

### 10.1 Scope / Trigger

Applies whenever a locally built `MacDevPilot.app` replaces `/Applications/MacDevPilot.app`, and whenever a user reports that a shipped feature "does not work" on the installed build.

### 10.2 Signatures

- `python3 apps/mac-devpilot/scripts/package-release.py --app <app> --output-dir <dir>` writes `release-provenance.json` (`sourceCommit`, `executables["Contents/MacOS/MacDevPilot"].sha256`) next to `SHA256SUMS.txt`.
- Install guard: `git rev-parse HEAD` must equal `release-provenance.json:.sourceCommit`; `shasum -a 256 <installed>/Contents/MacOS/MacDevPilot` must equal `release-provenance.json:.executables["Contents/MacOS/MacDevPilot"].sha256`.
- Runtime check: `NSRunningApplication.runningApplications(withBundleIdentifier: "com.bingooyong.mac-devpilot")`, filtered on `bundleURL`/`executableURL` equal to the installed path.

### 10.3 Contracts

- Never debug a feature against the installed bundle before proving the installed bundle is the current candidate. A stale `/Applications/MacDevPilot.app` presents the previous release's behavior and makes correct code look broken.
- Install order is fixed: verify provenance and digests, back up the live bundle, request a normal quit of the exact installed instance, swap atomically with `renamex_np`, re-verify digests and signature on the installed path, launch, assert one running instance from that path, and keep the rollback bundle.
- A failed launch after the swap restores the previous bundle and relaunches it. Both bundles are retained when rollback cannot complete.
- User data and preferences survive installation; the install flow never writes the clipboard preference key, the private Clipboard directory or the history database.

### 10.4 Validation & Error Matrix

| Condition | Required handling |
| --- | --- |
| Installed digest differs from the candidate digest | Treat the installed bundle as stale; rebuild and reinstall before investigating feature behavior. |
| Another bundle with the same identifier is running | Refuse the swap and report the conflicting path instead of terminating it. |
| Provenance `sourceCommit` differs from `git rev-parse HEAD` | Abort before touching `/Applications`. |
| Launch assertion fails after the swap | Roll back to the backup bundle, relaunch it, and report the failure with both bundle paths. |
| Managed `tmux` sessions exist | The app quit must not stop the managed `tmux` server; verify the session list afterwards. |

### 10.5 Good / Base / Bad Cases

- Good: installed digest equals the provenance digest, one instance runs from `/Applications/MacDevPilot.app`, and a synthetic clipboard probe is visible in the private history database within the sampler interval.
- Base: the feature is unavailable only because the build predates it; the digest comparison identifies that immediately.
- Bad: copying an image and concluding capture is broken while the installed bundle still contains a text-only build.

### 10.6 Tests & Verification Required

- `apps/mac-devpilot/scripts/build-app.sh --configuration Release --local` and `package-release.py`, then `shasum -a 256 -c SHA256SUMS.txt`.
- Post-install digest comparison against `release-provenance.json`, `codesign --verify --deep --strict`, and `lipo -info` for both architectures.
- Runtime probe against the private history database: write a unique synthetic text token, then a synthetic PNG, and confirm both rows appear without reading back unrelated stored content.
- Real global hotkeys and permission prompts require a human session with Accessibility and clipboard authorization; automated synthetic key events do not satisfy this gate.

### 10.7 Wrong vs Correct

Wrong: Accept "the feature is broken" as a code defect and start changing the capture logic while `/Applications/MacDevPilot.app` still holds an older binary.

Correct: Compare the installed executable digest with the candidate digest first, reinstall the current build, then reproduce against the production install with synthetic probes.

## 11. QuickCommand W0 routing and confirmation contract

### 11.1 Scope / Trigger

Applies to the shared QuickCommand panel, `PanelRouter`, `ConfirmationArbiterStore`, service stop confirmation, port process confirmation, and settings recovery confirmation. The contract is required because these App and Core layers share one input surface and one confirmation slot.

### 11.2 Signatures

- `PanelRouter.route(input:currentMode:featureFlags:hasMarkedText:clipboardSearchLocked:) -> PanelRoutingResult` is pure and preserves the complete input for a selected target mode.
- `QuickCommandRouter.route(submittedText:currentMode:extensionsApproved:hasMarkedText:clipboardSearchLocked:) -> QuickCommandRoute` remains available to isolated callers. Production passes `featureFlags:` with independent file and workflow preferences and forwards marked text and clipboard locking to `PanelRouter`.
- `ConfirmationArbiterStore.present(owner:proposal:at:id:)`, `approve(proposalID:input:at:)`, and `cancel(proposalID:)` are the only shared-slot mutations.
- `ServiceCatalogModel`, `PortsViewModel`, and `PortsSettingsDraft` accept the same optional `ConfirmationArbiterStore` instance.

### 11.3 Contracts

- `/svc `, `/port `, `/tool `, and `@bot ` are exact prefix matches. `/find ` and `/wf ` require explicit feature flags and remain disabled by default.
- Once a target mode is selected, all subsequent text stays in that mode. A normal text submission in file, workflow, service, port, tool, or Bot mode never falls back to clipboard search.
- Marked IME text defers routing. `⌃Tab`, `⌘K`, and the mode chip return to clipboard mode without consuming the marked composition.
- One `ConfirmationArbiterStore` instance is created by the App composition root and passed to every confirmation owner. The proposal ID and owner must match on approval or cancellation.
- The shared arbiter accepts at most one proposal, enforces a 400 ms cooldown, and requires button approval for destructive or trust-changing actions. Menu dismissal only hides the surface and does not cancel a prepared operation.
- A compatibility view without a shared store may use its model's legacy confirmation state for isolated harnesses. The production composition root must always inject the shared store.
- Closing the retained settings window cancels pending port recovery and service-stop confirmations at the AppKit window delegate boundary. SwiftUI `onDisappear` is not the only lifecycle signal.
- Service operation start, stop preparation, and accepted stop confirmation advance the catalog observation generation. An observation that began before an operation cannot publish after the operation's newer status observation.

### 11.4 Validation & Error Matrix

| Condition | Required handling |
| --- | --- |
| `/find ` or `/wf ` with its flag disabled | Treat the complete input as clipboard text |
| Ordinary text submitted in a selected target mode | Deliver the complete text to that target mode |
| Text marked by the IME | Return a deferred routing result and wait for composition completion |
| Second confirmation while a proposal is active | Reject with an occupied result and leave the existing proposal unchanged |
| Unknown proposal ID or owner mismatch | Reject as stale and perform no action |
| Return key used for a destructive or trust-changing proposal | Reject with `returnKeyNotAllowed` |
| Confirmation store unavailable in an isolated legacy harness | Use the harness model's existing local pending state and keep production injection mandatory |

### 11.5 Good / Base / Bad Cases

- Good: file mode receives `invoice.pdf` unchanged, while default mode receives `/etc/hosts` as a clipboard query.
- Base: a service stop proposal is visible only to its owner and is approved once by the explicit button.
- Bad: a normal file-mode query is routed to clipboard search, or a second owner approves the first owner's proposal.

### 11.6 Tests Required

- Core tests cover default feature flags, exact prefixes, selected-mode ownership, IME deferral, DTO provenance, single-slot occupancy, stale IDs, button-only approval and cooldown.
- Service catalog tests hold an in-flight observation across a confirmed stop and assert that the stale result cannot overwrite the post-operation observation.
- App/build checks cover the shared store passed through `MacDevPilotApp`, `ServiceMenuView`, `SettingsWindowController`, `PortsViewModel`, and `ServiceCatalogModel`.
- Native GUI acceptance must exercise the four W0 routing cases in `verification.md`, real menu entry, physical global hotkeys, Chinese IME composition, VoiceOver, and focus loss. Unrun cases remain `NOT_RUN`.

### 11.7 Wrong vs Correct

Wrong: create a confirmation object in the coordinator while service, port, and settings views keep separate stores, or route ordinary text from an active file mode back to clipboard search.

Correct: inject one `ConfirmationArbiterStore` from the composition root and preserve every submitted character in the selected mode, with routing and approval tests asserting the exact mode, remainder, owner, proposal ID, and side-effect count.
