# Desktop assistant Phase 0

Source plan: `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md` (v2.0, §4–§5) and
`docs/mac-devpilot/desktop-assistant-audit/adversarial-audit-ledger.md` (§8 EXP list).
Owner sign-off 2026-12-10: Q-01..Q-12 adopted as recommended (see plan §6).

## Scope (Track A Phase 0, zero new trust surface)

| Lane | Deliverable | Gate |
| --- | --- | --- |
| L1 redactor | `DiagnosticRedactor` patterns compiled once, linear-time scanning; behaviour-preserving | EXP-06: 4/8/64 KiB adversarial input < 100 ms each in tests |
| L2 secret guard | `ClipboardSecretScanner` (L1 reject rules) covering PEM, Bearer, provider keys, JWT, DSN credentials, webhooks, otpauth URIs; no bare high-entropy rejection | EXP-03: >= 300 synthetic labelled samples, measured recall/false-positive rates reported and asserted |
| L3 PNG/QR | Every stored PNG re-encoded or stripped of tEXt/iTXt/zTXt/eXIf chunks; QR payloads starting `otpauth://` rejected | BF-001 synthetic fixtures blocked |
| L4 signing | `build-app.sh` / `package-release.py` accept `--signing-profile adhoc|self-signed|developer-id`; default stays `adhoc` | Existing ad-hoc path unchanged; profile validation tested |

## Out of scope

Phase 1a+ UI (QuickCommandPanel, @bot, Arbiter), Keychain migration, notarization, EXP-01
real Keychain prompt measurement (needs an interactive GUI session; recorded as NOT_RUN).

## Acceptance

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` passes.
- New tests for every lane; cross-family read-only audit has no open High finding.
- Spec updates in `.trellis/spec/mac-devpilot/native/` so the regressions cannot recur.
