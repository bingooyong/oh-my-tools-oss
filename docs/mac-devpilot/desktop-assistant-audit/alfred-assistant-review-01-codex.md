# Alfred Assistant Cross-Family Read-Only Review 01

Verdict: `REVISE`

Summary of checks run:

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter "FileSearchTests|WorkflowGatewayTests|BuiltInToolsAndTranslationTests|ClipboardSecretScannerTests|WorkflowContractsTests" --disable-sandbox` — PASS (49 tests in 5 suites).
- `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py` — PASS (10 native harness assertions, including file-search exclusions, transient clipboard markers, workflow execution, HUD close, and 920pt settings layout).
- Read-only inspection of the requested `git diff main..HEAD` core, app, test, harness, and verification files.

```json
[
  {
    "id": "ALF-001",
    "severity": "High",
    "file": "apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:1195-1215",
    "issue": "The production HTTPS transport accepts a response when URLSessionTaskTransactionMetrics does not provide a remoteAddress. The endpoint-binding check is conditional on `if let connectedIP`, so a missing metric falls through and returns the HTTP response, despite the gateway contract requiring actual peer-address verification.",
    "repro_or_evidence": "`EphemeralHTTPSGatewayTransport.send` performs the DNS preflight in `resolveEndpointEvidence` and marks `addressBindingVerified: true` at lines 1074-1087, then at lines 1195-1215 only validates `GatewayConnectionPolicy` inside `if let connectedIP`. Any run with an empty transactionMetrics list or nil `tx.remoteAddress` therefore sends the credential-bearing request and accepts the response without actual peer verification. The focused tests pass because they use `FakeGatewayTransport`; the native harness does not exercise a live gateway transport.",
    "recommended_fix": "Fail closed when metrics are absent: require a non-nil remote address, reject empty transaction metrics, and validate that address against the resolved/authorized set before returning any response. Keep the DNS result as preflight evidence only, never as a substitute for the post-connect metric."
  },
  {
    "id": "ALF-002",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:411-414",
    "issue": "Private-gateway authorization requires both an authorized host and an authorized IP address, but the changed settings model and UI persist only authorizedHosts. A private gateway configured through Settings can never satisfy the policy and every request is rejected as unauthorized before transport.",
    "repro_or_evidence": "`GatewayConnectionPolicy.validate` requires `profile.authorizedHosts.contains(host)` and `profile.authorizedAddresses.contains(address)` for `.privateGateway` (lines 411-414). `StoredGatewaySettings.makeProfile` passes only `authorizedHosts` and leaves `authorizedAddresses` at its default empty set (`CommandPreferencesStore.swift:240-252`); the Settings save path sets only `next.authorizedHosts` from the URL host (`AlfredSettingsViews.swift:327-329`). Configure a private gateway such as `https://10.0.0.5/v1` or a private DNS name, save it, and invoke `@bot`/model refresh: DNS evidence contains the private IP, but the profile has no authorized address, so `privateGatewayRequiresAuthorization` is thrown and the request cannot run.",
    "recommended_fix": "Persist an explicit authorized-address set alongside authorizedHosts and populate it from a reviewed DNS preflight or an explicit user authorization step; pass that set into `GatewayProfile` and invalidate it when the endpoint revision changes. Alternatively, change the policy/UI contract to require only host authorization, but make the chosen rule explicit and test it end to end."
  }
]
```

## Round 2

Commit re-verified: `aaf5f0e` (`fix(mac-devpilot): fail closed on missing HTTPS peer metrics and persist private-gateway authorized addresses (ALF-001/002)`).

Verdict: `APPROVE`

Summary of checks run:

- Read-only inspection of the Round 1 fixes in `EphemeralHTTPSGatewayTransport`, `StoredGatewaySettings`, `GatewaySettingsView`, `AlfredCommandCoordinator.saveGatewayConfiguration`, and their regression tests.
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter "FileSearchTests|WorkflowGatewayTests|BuiltInToolsAndTranslationTests|ClipboardSecretScannerTests|WorkflowContractsTests" --disable-sandbox` — PASS (50 tests in 5 suites).
- `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py` — PASS (11 native harness assertions, including missing/nil/mismatched/proxied/valid HTTPS peer metrics and the private-gateway persistence regression).
- `git diff --check` — PASS.

```json
[]
```
