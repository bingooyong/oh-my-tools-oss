# Acceptance

Implemented and locally verified 2026-11-28. User authorized task creation and continued implementation; no second implementation permission was requested.

- Cards display all configured ports and a separate HTTP(S) origin with a Chrome button. No hardcoded user service port; health subpaths are replaced with `/`.
- Core full regression: **532 tests / 50 suites PASS**. New projection tests cover configured8091, multiple ports, absent expected ports, default80/443, IPv4/IPv6/localhost, health subpaths, invalid/non-loopback URLs and Colima.
- Final native settings harness PASS: **50 synthetic services / 17 previews**; actual NSButton.performClick dispatches exact8091 root URL to an injected opener, fixed missing/failure messages, unknown/401/403 navigation, conflict/read-only/stale target refusal and disabled-ancestor zero dispatch. No real browser/service/login actions.
- Independent trellis-check fixed disabled-parent inheritance and strengthened click assertions. Swift6 complete-concurrency warnings-as-errors typecheck, Swift-format/Ruff/diff checks PASS.
- Debug and Release universal builds PASS; App and Runner each contain arm64/x86_64. Release bundle/helper refusal and signature checks PASS. Local signed artifact: `apps/mac-devpilot/build/MacDevPilot.app`.
- Light/dark browser-card images were visually inspected. The initial native run failed an existing window key/active assertion before browser tests; retained the failure record. Final reviewed-source full run passed the same assertion without weakening its timing or semantics.

Evidence: `apps/mac-devpilot/docs/evidence/ServiceBrowserShortcuts/verification.json` and sibling command records/screenshots. Raw command logs remain locally under ignored `apps/mac-devpilot/build/evidence/ServiceBrowser/`.

Limits: actual Chrome navigation/page load, physical MenuBarExtra hit-testing, VoiceOver, Intel/macOS14 physical runtime and a new idle soak were not proven. CUA access to the isolated App was unavailable; programmatic native assertions and generated previews are the UI evidence. No installation/replacement, production service action, configuration edit, push or release. Existing installed App PID856 remained running during final checks. Other historical tasks retain their own open gates.
