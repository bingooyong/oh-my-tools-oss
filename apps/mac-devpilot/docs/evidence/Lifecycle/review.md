# Lifecycle / Settings Trellis review

Review date: 2026-11-10. Trellis task: [11-10-devpilot-lifecycle-settings](../../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-lifecycle-settings/prd.md).

Source review and scoped delivery verification pass for the Colima/dsh controls and settings task. No remaining actionable source defect was found. Final builds, universal packaging and installation have passed; [verification.json](verification.json) records the results and the broader product gates that remain outside this task.

## Scope reviewed

- Active PRD/design and ADR-007's fixed-service boundary; generic Runner/IPC/YAML lifecycle work remains separate.
- Colima start/stop, coordinator serialization, preflight and post-operation probes.
- Fixed dsh launch, controlled environment and nested runtime validation; exact-session Stop preparation, expiring one-use confirmation, OS process/foreground/listener ancestry and post-Stop checks.
- Dashboard concurrency, startup-once opt-ins, menu visibility, preference validation/migration and actual login-item status handling.
- Known-home/NVM discovery without shell initialization, including the distinction between a launch candidate and an existing standalone pnpm root eligible for Stop verification.
- Native settings presentation, menu controls, component selection, Xcode membership, isolated native harness, smoke scripts and test isolation.

## Findings (fixed)

1. **A startup caller could resume before a shared refresh published its state.** [ServiceDashboardModel.swift](../../../Packages/DevPilotCore/Sources/DevPilotCore/ServiceDashboardModel.swift) now publishes status and clears refresh state inside the shared task before it completes. Regression coverage includes startup joining a menu-owned query with and without menu cancellation. Explicit lifecycle operations continue independently of menu dismissal.

2. **Alert dismissal could consume the pending dsh confirmation before the Stop action.** [ServiceMenuView.swift](../../../Apps/MacDevPilot/ServiceMenuView.swift) leaves presentation-binding dismissal side-effect free; explicit Cancel/Stop actions handle the confirmation. The native harness exercises actual alert buttons and verifies exactly one fake Stop call, with no Stop on cancellation.

3. **A visible settings window could remain inactive and non-key.** The strict native harness reproduced this on the unlocked console session, including normal LaunchServices launch. [SettingsWindowController.swift](../../../Apps/MacDevPilot/SettingsWindowController.swift) now shows/fronts the retained window and then calls `NSApplication.activate(ignoringOtherApps: true)` for the explicit settings action. The installed SDK documents this behavior and marks deprecation as future-only. The final harness passed with the exact production presenter and no harness activation assistance; accessory policy was not changed.

4. **Runtime discovery missed the user's valid Node/pnpm installation.** Bounded known-home and canonical NVM-version discovery now supplies both the locator and the controlled PATH. No shell profiles or inherited PNPM_HOME are used. The fixed controller also disables Corepack networking and download prompts; unit and isolated integration assertions cover these environment values.

5. **The existing dsh terminal's standalone pnpm root differed from the selected launch executable.** [DshLifecycleController.swift](../../../Packages/DevPilotCore/Sources/DevPilotCore/DshLifecycleController.swift) recognizes this only during Stop verification: two fixed home pnpm v11 store roots, canonical numeric version, 64 lowercase hexadecimal directory, exact package layout, regular canonical native executable and matching bounded `@pnpm/exe` metadata. Binary and metadata filesystem stamps are bound into the private confirmation proof and rechecked. This does not add launch candidates or relax UID/cwd/foreground/ancestry/session checks. Positive layout, invalid file/layout and replacement tests pass; read-only preparation against the user's service succeeds.

6. **Production-launch verification could trigger newly added saved auto-start actions.** [smoke.py](../../../scripts/smoke.py) now checks only the bundle/helper, including its default invocation. The former production-launch [UITest](../../../Tests/UITests/MacDevPilotUITests.swift) explicitly fails BLOCKED before launch instead of silently skipping or passing. Native settings/alert behavior uses a separate fake-backed App, isolated defaults and no real login-item controller.

7. **Native harness failures were ambiguous, and LaunchServices exit alone could mask App failure.** [verify-settings-window.py](../../../scripts/verify-settings-window.py) uses a unique per-run evidence directory, waits for the isolated App and requires a fresh completion report. The harness has a bounded lifetime and condition-specific diagnostics. Artifacts are copied to the final evidence directory only after assertions pass.

8. **The standard unit verifier differed from the passing Core invocation.** [verify.sh](../../../scripts/verify.sh) now includes `--no-parallel`, matching the recorded full-suite run and avoiding interference between process-global descriptor fixtures.

## Findings (not fixed)

No unresolved actionable defect remains within the reviewed implementation scope. The following are explicit acceptance boundaries:

- Actual menu-bar clicking, Command-comma interaction, VoiceOver and Intel runtime interaction are not proven by the settings presenter harness. A dedicated fake-backed UI-test target is still needed for full menu interaction; the production-bundle UITest is intentionally blocked.
- Real Colima/dsh start/stop and real `SMAppService` registration were not exercised. Lifecycle execution uses isolated fixtures; real service verification was read-only and did not submit the Stop confirmation.
- Sessions without a provable listener/foreground chain, or with attached/shared/ambiguous layout, remain ineligible for Stop. There is no force fallback or claim of generic process ownership.

## Verification

- **Lint:** strict Swift format, Ruff check/format, ShellCheck, plist validation and diff checks pass. Reviewer also verified both smoke invocation forms against a temporary fake bundle with no App executable.
- **TypeCheck:** Swift 6 warnings-as-errors Core build/test and the final native harness compilation pass. All four final Debug/Release × arm64/x86_64 builds pass, as does [UITest compilation](../../../build/evidence/controls-uitest-build.json); UITests were not executed against the production App.
- **Tests:** [focused verification](../../../build/evidence/controls-focused-verified.json): **100 tests / 11 suites**. [Full Core verification](../../../build/evidence/controls-core-full.json): **196 tests / 20 suites**. This includes the isolated real tmux lifecycle fixture.
- **Native settings/alerts:** [verified harness command](../../../build/evidence/controls-native-settings-verified.json) and [result](UI/settings-window-result.json) pass: visible, key, active, close/reopen reuse, preference retention, actual Stop/Cancel button actions, no real service/login actions. No test-only activation helper remains.
- **Real read-only runtime:** [record](../../../build/evidence/controls-runtime-final.json) reports Colima running, dsh session/port present, HTTP 401 and Stop preparation ready; `serviceMutations=false`, `stopSubmitted=false`.
- **Visual inspection:** all eight [UI previews](UI/) were inspected. Running/stopped menus, all-hidden state and both settings tabs fit without clipping in the captured appearances; required controls remain present.
- **Package and installation:** the [universal package](../../../build/evidence/controls-universal-package.json) contains arm64/x86_64 App and helper executables with verified local signatures, licenses and bundle smoke checks. [Installation](../../../build/evidence/controls-install.json) at `/Applications/MacDevPilot.app` passed signature and executable-byte checks; PID 88072 survived startup with accessory policy. The previous PID 4754 quit normally and its build remains available. Installation enabled neither login registration nor service auto-start.

No new dependencies, commits, pushes or publication were introduced by this review. The pre-existing user App and real services were not driven by reviewer tests.
