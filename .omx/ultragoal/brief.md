# PRD: 2FA Multi-Account Tool

## Goal

Ship an independent `/2fa` page in ToolDock for local-only multi-account TOTP management while preserving `/otp-generator` unchanged.

## Principles

1. Secrets stay on-device and out of logs and network requests.
2. Reuse the existing tested OTP service and repository UI/storage patterns.
3. Keep the first release browser/Tauri compatible without a backend adapter.
4. Make partial imports recoverable: valid records succeed while invalid lines remain actionable.
5. Keep the UI compact, stable during one-second refreshes, and responsive.

## Decision Drivers

- One implementation must work in browsers and the Tauri WebView.
- Account data may be temporary, but users need predictable local persistence and backup.
- QR images must be decoded entirely in memory.

## Options

### Selected: localStorage + jsQR adapter

- Use the existing `@vueuse/core/useStorage` pattern with a versioned `{ version: 1, accounts: [...] }` payload.
- Add `jsqr` behind a tool-local adapter for in-memory image decoding.
- Advantages: smallest architecture, same behavior in web/Tauri, no backend or worker protocol.
- Costs: origin/site-data loss remains possible; jsQR maintenance is stagnant and must be isolated behind an adapter.

### Alternative: IndexedDB + qr-scanner

- Better suited to larger data and active QR scanning, but adds async storage complexity and worker/camera machinery not required for image uploads.

### Rejected: Tauri SQLite + ZXing

- More durable desktop storage, but creates a dual runtime/backend abstraction and violates the simple browser-capable first-release boundary.

## Product Requirements

- Accept one Base32 secret per line and pipe-delimited account lines where field 3 is the TOTP secret.
- Derive a display identity from email or UID, then immediately discard passwords, email passwords, extra fields, and the raw source line.
- Report invalid line numbers/reasons without blocking valid records.
- Normalize secrets conservatively and deduplicate across text, QR, JSON, and existing storage.
- Keep stable IDs so live code refresh never reorders rows.
- Show account identity, masked secret, formatted OTP, remaining seconds, and copy/edit/delete actions.
- Search accounts and support clear-all with confirmation.
- Import TOTP `otpauth://` QR images; reject unreadable images, non-TOTP URIs, wrong protocols, missing secrets, and profiles other than SHA1/six digits/30 seconds.
- Persist locally by default with an explicit data-loss note.
- Support versioned JSON import/export. Export containing secrets requires an explicit warning/confirmation; cancel creates no file.
- Use the shared clipboard composable and copy exactly six digits.

## Architecture And Touchpoints

- New tool-local modules under `apps/web/src/tools/2fa/`: types, parser, URI import, storage codec, JSON import/export, QR adapter, Vue page, tests, fixtures.
- Reuse `generateTOTP` from `otp-code-generator-and-validator/otp.service.ts`; extend shared OTP code only when a regression test requires it.
- Register `/2fa` in `apps/web/src/tools/index.ts` without changing the existing OTP route.
- Add English and Chinese title/description/UI messages.
- Keep QR decoding behind a tool-local adapter. Before adding `jsqr`, record its exact pinned version, Apache-2.0 compatibility, release/maintenance status, unpacked and production-bundle size, TypeScript declaration strategy, WebKit/Tauri smoke result, and confirmation that decoding performs no runtime network activity. If any gate fails, re-evaluate `qr-scanner` or `@zxing/browser` rather than weakening the checks.
- Add focused Playwright coverage for the critical workflow and responsive layout.

## Delivery Sequence

1. Lock parser, URI, storage-codec, JSON, and OTP-vector behavior with unit tests.
2. Implement pure tool-local domain modules and conservative normalization/deduplication.
3. Add the isolated QR decoding adapter and fixtures.
4. Build the responsive Vue UI with stable timers, copy, edit/delete, search, clear, and import/export.
5. Register/localize the tool and add E2E coverage.
6. Run target tests, typecheck, lint, build, and desktop/mobile browser verification.

## Risks And Mitigations

- Local storage loss: show origin-local limitations and provide confirmed JSON backup/restore.
- Plaintext exports: require explicit risk confirmation; do not generate on cancel.
- QR decoder stagnation: isolate it, validate package license/bundle/runtime, and retain `qr-scanner` as a replacement path.
- One-second UI churn: compute codes from stable records and update only derived code/time fields.
- Credential exposure: never render/log hidden fields; test negative privacy paths.
- Corrupt/old storage: version and validate the payload, recover to an empty state with an actionable error.

## Deliberate Pre-Mortem

1. Wrong OTP from URI profile fallback: a QR declares SHA256, eight digits, or a non-30-second period and the app silently computes SHA1/6/30. Mitigation: parse every profile parameter, accept only SHA1/6/30 in v1, and test explicit rejections.
2. Credential leakage: a pipe-delimited import causes passwords or email passwords to enter storage, export, DOM, logs, requests, or screenshots. Mitigation: discard non-authenticator fields at the parser boundary and assert sentinel values never cross any output boundary.
3. Local storage corruption/loss: malformed payloads crash the page or clearing origin data removes accounts without recovery. Mitigation: strict versioned codec, non-crashing recovery/error state, visible origin-local warning, and confirmed JSON backup/restore.

## Observability Contract

- No production telemetry, logging, or network reporting is added for secret-bearing operations.
- Errors exposed to users are typed reason codes with line/image context and no raw secret material.
- Tests attach console and request listeners with unique sentinels and fail if any secret/credential appears.

## ADR

Decision: use localStorage through the established VueUse pattern and a tool-local QR decoder adapter; `jsqr` is the preferred lightweight candidate only after the dependency evidence gate passes.

Drivers: browser/Tauri parity, simplicity, local-only privacy, existing repository patterns.

Alternatives considered: IndexedDB + qr-scanner; Tauri SQLite + ZXing.

Why chosen: the expected account payload is small, image upload does not need camera/worker infrastructure, and a backend adapter would expand scope without improving the core workflow.

Consequences: persistence remains tied to origin/site data; export warning is mandatory; non-authenticator credential fields are intentionally not retained; QR decoding dependency must stay replaceable.

Follow-ups: consider encrypted backup or desktop-specific durable storage only as a separate product decision.

## Agent Staffing

- `executor`: implement the feature and focused tests.
- `test-engineer`: strengthen parser/storage/UI test coverage if gaps appear.
- `verifier`: validate commands and acceptance evidence.
- `code-reviewer`: merge-readiness and architectural review.
- `designer` or `vision`: responsive visual QA when browser screenshots expose issues.

Default follow-up is Ultragoal with one executor lane; Team is unnecessary unless implementation reveals independent UI/domain lanes. Ralph remains an explicit fallback only.
