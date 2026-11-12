# Trellis check review

## Scope

Reviewed the generic service catalog storage, editor, model, managed tmux Runner, local driver bridge, Ports association wrapper, App composition, menu, Settings view, and isolated tests against `prd.md`, `design.md`, and the native package contracts.

## Fixed during review

- Trust confirmation now carries the service ID and exact catalog revision captured when the confirmation opens. An external YAML edit while the dialog is open cannot approve a different execution plan.
- Import carries the exact revision captured after the import confirmation; a concurrent edit is rejected instead of being overwritten.
- Startup captures a revision and stops the batch when the catalog changes. A service added or edited during an in-flight startup cannot be launched by that startup.
- Repository observations carry a monotonic per-instance sequence. The main-actor model ignores out-of-order async reload/apply results, including a late old result after a newer read-only diagnostic.
- The local runtime revokes the captured managed controller before configuration replacement, guards actor reentrancy with a configuration generation and `readyDigest`, and no longer reports a still-running stop as successfully stopped.

## Findings not fixed

- Log parent-directory replacement can still redirect an explicitly trusted log path because the Runner uses `O_NOFOLLOW` on the final file but does not hold/revalidate every ancestor directory. The configured log file is user-trusted and output is not read back by the App; hardening this requires a larger path-ownership contract and should be tracked separately.
- `ConfigRepository`/`ManagedOwnershipStore` POSIX identity checks document that arbitrary same-UID concurrent rename races cannot be made fully atomic. This is an acknowledged platform limitation, with held descriptors, rechecks, and fail-closed behavior.
- Native VoiceOver speech acceptance remains deferred by the user and is not a release blocker.

## Evidence gaps

- No real user Colima/dsh/3080 lifecycle was touched. Generic lifecycle evidence uses private tmux sockets and dynamic Node/Python listener ports.
- Native settings/menu harnesses are source-checked and prepared; the root session must run the serial Swift/Xcode build and harness commands before delivery.

## Final root verification — 2026-11-12

The earlier serial-build/harness gaps above are closed within the documented local scope: 462/44 Core tests, final universal Debug and Release, managed Node/Python lifecycle, settings and Ports catalog harnesses, actual synthetic Settings/menu-content observation, production codec examples, static checks and DMG/install verification. See `apps/mac-devpilot/docs/evidence/ServiceCatalog/verification.json`. Actual VoiceOver and the precise CUA/menu-bar limits remain explicit; the two residual path/POSIX findings above remain documented, not marked fixed.
