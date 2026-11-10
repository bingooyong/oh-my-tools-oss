# DP-03 independent quality review

2026-11-09: native reviewer `executor_policy_review` read the final DP-03 source/tests, task contract, package integration and icon-only App change. No remaining actionable defect reported. Reviewer ran scoped diff checks; the primary agent owns compiler, test and build evidence.

Findings closed with regressions:

- Executable path grants now bind file identity and reject replacement/in-place modification.
- Sensitive key redaction covers bare and quoted/escaped keys, spaces and delimiters without leaking a credential suffix. Over-capacity secrets omit output; incomplete final lines are dropped.
- Journal initializes through a held FD, closes on throwing paths, rechecks 0700 directory permissions and rejects links/identity replacement. Rotation retains the configured most recent files.
- Executor uses bounded chunked draining, a shared capture cap and exactly-once completion. Timeout/cancel uses only held positive-PID TERM with fresh start-time comparison.
- Pre-cancel does not spawn; descendant marker survives parent TERM; inherited pipes do not block forever; ignored TERM remains supervised and naturally exits. Global FD tests are serialized; fixtures have finite fallback lifetimes.
- MenuBarExtra label contains only the hammer Image. Accessibility name remains available without consuming visible menu-bar space.

Final tests: 60 tests in 6 suites, warnings-as-errors; focused executor 10 and redaction 14 pass. Debug/Release × arm64/x86_64 build pass. Machine evidence is in `apps/mac-devpilot/docs/evidence/DP-03/verification.json`.

Known limits: POSIX identity-to-signal and path-to-exec checks are not atomic; FD-relative journal writes cannot detect every concurrent pathname rename. Node availability is not publisher attestation. Unknown unmarked secrets still need diagnostic preview. Core is not yet wired to service controls; DP-01 menu/Settings interaction acceptance remains separate.
