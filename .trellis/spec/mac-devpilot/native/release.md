# Mac DevPilot release contract

## Scope

Native macOS App publication only. ToolDock/Tauri remains on its independent `v*` workflow. Mac DevPilot tags are `mac-devpilot-vX.Y.Z`, matching Info.plist; do not move an existing tag, overwrite a Release asset, change repository visibility or claim Developer ID/notarization for ad-hoc builds.

## Build and package

Read `apps/mac-devpilot/docs/RELEASE.md`. Provision tmux and Node under the controlled Homebrew paths before Core integration tests; missing tools fail tests. Build from the exact clean tag using `build-app.sh --configuration Release --local`, then `package-release.py --tag <tag>`. That script packages an existing bundle; it cannot prove which source built an arbitrary externally supplied App, so the preceding same-checkout build is mandatory.

Public assets are an explicit allowlist: universal DMG, INSTALL.md, SERVICE-CATALOG.md, SMART-BREAK.md, standalone AI configuration prompt, disabled example YAML, release-provenance.json and SHA256SUMS.txt. DMG includes App, Applications symlink and five documents only. Private config/trust/ownership, Smart Break preferences/history, logs, rollback and raw local verification directories are never release payload. Retain detailed verification separately in the repository/Actions artifacts. Keep package DOCUMENTS and workflow expected-asset sets synchronized; existing immutable releases retain their original payload.

## Validation and publication

Verify both App/Runner contain arm64+x86_64, strict signatures, AppIcon/CFBundleIcon* bundle metadata, bundle/helper refusal, read-only DMG mounted payload hashes and checksums. Never launch the service-capable user App for packaging. Reject existing nonempty output. Detach owned mounts before cleanup; failed detach preserves stage.

Workflow uses read-only build permission, independent publication with contents:write, verifies remote tag commit and drafts/uploads/verifies before publishing. `latest=false` keeps ToolDock Latest unchanged. Never interpolate untrusted dispatch input directly into shell source; use env plus strict tag validation.

If GitHub rejects hosted jobs because billing/quota prevents starting any step, record the actual annotation and report CI unavailable. Authorized local fallback runs the same tests/build/package on the exact tag, labels source as local in release notes, uploads and downloads assets to verify checksum, then publishes. Do not alter billing or register a self-hosted runner without separate authorization. This fallback does not turn hosted CI failure into PASS.
