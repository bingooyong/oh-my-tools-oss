# Ports final safety and wiring review

Date: 2026-11-11 (Asia/Shanghai). Task: `.trellis/tasks/archive/2026-11/11-10-ports-07-native-ui`.

This is a source review plus targeted repairs, not a module-delivery PASS. The root session owns serial Swift builds/tests and native interaction evidence. No production application, real Colima/dsh session, business log, token, argv or environment was used as a fixture.

## Scope and independence

Reviewed the parent PRD/design, frozen `research/contracts.md`, acceptance matrix and native Ports/lifecycle contracts against the current scanner/parser, inventory, details/privacy, resolver, generic terminator, service router/controller/dashboard, preferences/audit composition, App wiring, Ports/settings/menu views and associated fixture/test paths.

The reviewer authored the current `PortServiceStopRouter` and its tests, the owned TERM integration tests, and the service pre-submission fixes below. Review of those files is **not independent author review**. Other Core/UI code was read against its actual call paths; this document does not represent an exhaustive external security audit.

## Findings (fixed)

1. **Service policy/configuration could change during the inner terminal proof.** The router finished its outer checks before awaiting `DshLifecycleController.stop`, whose own fresh tmux/listener verification could suspend again. Added a Ports-specific guarded stop requirement with a default implementation that refuses unsupported conformers, and carried it through the shared dashboard lane. The real controller calls the guard after its inner proof; the router rechecks live policy/configuration, cancellation, expiry and exact affected identities. The controller then synchronously rechecks native terminal records, foreground members and expiry before command submission. Ordinary service-card Stop keeps its existing entry point and behavior. Added router inner-await mutation/cancellation/expiry regressions and direct controller guard/native-check regressions.

   Files: `DshLifecycleModels.swift`, `DshLifecycleController.swift`, `ServiceDashboardModel.swift`, `PortServiceStopRouter.swift`, `DshLifecycleTests.swift`, `PortServiceStopRouterTests.swift` under the Core package. Native `ports.md` documents the contract.

2. **A zero-command service refusal was reported as an action already performed.** The router previously mapped every controller failure to `didAct=true`, including busy, expired or changed-identity refusals before `send-keys`. `DshStopSubmissionResult` now carries the lifecycle result separately from `didSubmit`; the router preserves zero-command refusals and guard reasons. Submission means handed to the controlled executor, not proof of C-c delivery. Regression coverage includes refusal plus failed result audit, and submitted tmux failure versus success.

3. **Owned TERM tests depended on readable host login ancestry.** Their actual test-runner ancestor chain reaches a root-owned `login` whose `proc_pidinfo` returns EPERM. Production correctly fails closed. Only the integration fixture now supplies the test runner's real native stamp with an explicit synthetic parent=1; other metadata requests refuse. Target stamps, lsof queries, dynamic endpoints and the single exact owned-PID TERM remain real. Evidence explicitly records this synthetic ancestry boundary; pure tests continue to cover production ancestry refusal.

   File: `PortsTerminationIntegrationTests.swift`. The three scenarios cover normal exit, ignored TERM without escalation, and a new owned PID reoccupying the original endpoint, with sibling identity preservation and release-file cleanup.

4. **Secondary sockets could change during the inner service await.** Independent review of the initial guard patch identified that the controller's inner proof covers its configured port, while a verified process can also listen on secondary ports. The final guard now performs exactly one additional bounded fresh all-visible scan and compares every socket belonging to the stored affected PID set before checking current configuration/policy/native identities. It deliberately does not recurse into association/controller verification. The inner-await regression matrix now includes changed secondary sockets, partial scans and wrong scopes; all must refuse without submission.

5. **Wall-clock rollback could extend a consumed service confirmation.** The outer service proof now holds an injected monotonic deadline alongside its display `Date`. Every boundary check, pending-proof reclamation and expiry timer respects both clocks. Tests cover rollback during the inner controller await and expired pending-lane reclamation despite rollback. The inner controller retains its existing wall-clock contract, but the mandatory outer Ports guard enforces this module's monotonic bound.

6. **First-install audit initialization missed its parent directory.** `LocalMaintenanceRuntime.makePortAudit` selected `Application Support/MacDevPilot/PortsAudit`, while `OperationJournal` intentionally creates only the last component. Root repaired the runtime factory to create only the application's parent with mode0700, reject symlinks/wrong ownership/non-private existing directories without changing their permissions, and then construct the journal. The reviewer read this repair and its positive fresh-install and negative unsafe-parent tests; all passed in the final Core run. Journal path/link protections remain intact.

## Findings (not fixed in this review)

1. **PORT-G16 remains unverified by this review.** The automated synthetic harness reports `AUTOMATED_CHECKS_PASS_INTERACTION_PENDING`. Its AppKit button hit-test/focus/programmatic confirmation checks and previews are useful, but that evidence explicitly records `menuHitTest=false`, `keyboardVerified=false`, and `voiceOverVerified=false`. The first-pass observation contains `MenuBarExtraWindow` and fake confirm/cancel counters, but startup programmatic checks already produce those counts. It does not prove actual menu confirmation/cancellation or keyboard/VoiceOver completion; see `native-interaction.md`. Root must attach the actual interaction evidence before marking G16 PASS or package/install/archive.

2. **Wording recommendation resolved after this review:** `PortActionResult.message` now says “请求已提交，但结果审计写入失败；请刷新状态。” The author-independent follow-up in `final-review-service.md` verifies this correction and its regression. This records the follow-up result without expanding this reviewer's original authorship or scope.

No unresolved blocking Core finding remains in the reviewed scope after the repairs above. Non-atomic external state changes after the final read remain a documented platform limitation, not a claim of atomic process/command authorization.

## Reviewed behavior and evidence boundaries

- Generic TERM reserves the exact target before suspension, consumes private proofs once, binds native sec/usec/UID/path and complete sockets/policy/configuration/association, writes intent, obtains a second fresh query, and performs one positive-PID TERM after a final synchronous identity/deadline/cancellation check. All original endpoints are rescanned to distinguish exit, listener release, continued listening and reoccupation. No KILL, group signal or escalation path is present.
- Inventory owns scoped generations and fresh-flight barriers; stale display fallback never becomes ready action evidence. Invalid/truncated/permission-failed scanner results do not become globally empty observations. Resolver hints restrict actions but never establish ownership, and verified secondary dsh members route through the service controller.
- The App shares its inventory, controller and operation lane. Current scanner timeout and audit retention are fetched from fresh Ports preferences. Settings validate complete snapshots, preserve invalid raw values, reject stale drafts and require explicit recovery with an embedded original-value backup. Normal termination defaults off and force remains unsupported.
- Details are on demand and recheck identity before publication and opening directories. Argument handling reads only a bounded native argc header and emits constant hidden markers; raw string regions are not decoded into UI/cache/journal. No inferred Open Web action is presented.
- The menu-bar label remains icon-only. Pending confirmation blocks/hides the whole background menu from hit testing and accessibility; Cancel receives focus and the destructive action has no Return shortcut. Unconfirmed preparation/selection is cancelled when hidden; an explicitly confirmed action has its own lifetime. These source checks do not substitute for PORT-G16.
- Real TERM fixtures allow only their owned positive target PID and SIGTERM after synchronous native birth/UID/executable checks, reject all-visible inventory queries, use dynamic ports excluding 3080, and clean up with private release files. Synthetic service classification and ancestry are disclosed. Existing private-tmux integration has separate ownership boundaries.

## Verification

- Lint: strict `xcrun swift-format lint --strict` passed for this review's seven Swift files; `git diff --check` passed for the reviewed Core/spec changes.
- TypeCheck: PASS for the reviewed Core source via root's full `swift test -Xswiftc -warnings-as-errors --no-parallel` build. Separate native App/architecture build results remain root-owned evidence.
- Tests: `final-core-tests.json/.txt`, current evidence refreshed by root: started 2026-11-10T19:10:38.488313Z on macOS26.6.2 arm64, exit0, **393 tests / 38 suites PASS**. The log explicitly includes the final secondary-socket/partial/wrong-scope matrix, both monotonic rollback regressions, fresh-install/unsafe-parent audit checks, direct controller guarded-stop tests and all three owned TERM scenarios. The original review used a 392/37 run; the current evidence file has since been refreshed and also covers the full owned service route. This metadata refresh is not a new independent review of that fixture. Earlier `safety-runtime-tests` (74/8) and `full-tests` (338/34) are historical, not the final count.
- Native UI: `native-ui.json/.txt` records automated synthetic model/native-button checks; actual menu/keyboard/VoiceOver acceptance is pending. G16 is not PASS.
- No child build/test invocation was run during the root's compile ownership. Final source hashes and current build/test/gate results belong in the root's consolidated verification record.
