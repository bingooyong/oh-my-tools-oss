# Mac DevPilot release contract

## Scope

Native macOS App publication only. ToolDock/Tauri remains on its independent `v*` workflow. Mac DevPilot tags are `mac-devpilot-vX.Y.Z`, matching Info.plist; do not move an existing tag, overwrite a Release asset, change repository visibility or claim Developer ID/notarization for ad-hoc builds.

Batch fixes and features for the next release. A new version, release tag, or GitHub publication requires the repository owner's explicit request for a new release. Normal development can use local builds for verification.

## Build and package

Read `apps/mac-devpilot/docs/RELEASE.md`. Provision tmux and Node under the controlled Homebrew paths before Core integration tests; missing tools fail tests. Build from the exact clean tag using `build-app.sh --configuration Release --local`, then `package-release.py --tag <tag>`. That script packages an existing bundle; it cannot prove which source built an arbitrary externally supplied App, so the preceding same-checkout build is mandatory.

Public assets are an explicit allowlist: universal DMG, INSTALL.md, SERVICE-CATALOG.md, SMART-BREAK.md, standalone AI configuration prompt, disabled example YAML, release-provenance.json and SHA256SUMS.txt. DMG includes App, Applications symlink and five documents only. Private config/trust/ownership, Smart Break preferences/history, logs, rollback and raw local verification directories are never release payload. Retain detailed verification separately in the repository/Actions artifacts. Keep package DOCUMENTS and workflow expected-asset sets synchronized; existing immutable releases retain their original payload.

## Signing profiles

`build-app.sh` and `package-release.py` accept `--signing-profile adhoc|self-signed|developer-id`. Both default to `adhoc`: existing invocations keep their behavior (the default provenance only gains the additive `signingProfile` field), the Release workflow needs no change and published ad-hoc assets are untouched. Owner decision Q-10: personal use adopts the Dev/Test self-signed profile first; Developer ID with notarization is deferred.

| Profile | Build (`build-app.sh`) | Package check on App and Runner (`package-release.py`) | Purpose |
| --- | --- | --- | --- |
| `adhoc` | `--sign - --timestamp=none`; no identity | `Signature=adhoc` line | Default and CI. The designated requirement follows the cdhash, so every rebuild changes the code identity and Keychain ACL grants do not survive it. |
| `self-signed` | `DEVPILOT_SIGN_IDENTITY` required; `--options runtime --timestamp=none`, Runner then App | Not ad-hoc, at least one `Authority=` line, a `TeamIdentifier=` line (`not set` allowed) and no `Developer ID Application:` authority | Local Dev/Test builds meant to keep a stable designated requirement across rebuilds. |
| `developer-id` | `DEVPILOT_SIGN_IDENTITY` required; `--options runtime --timestamp` (Apple timestamp server, needs network) | Not ad-hoc, `Authority=Developer ID Application:` and a `TeamIdentifier` that is neither empty nor `not set` | Team distribution. Signing only; notarization is out of scope. |

- `build-app.sh` validates arguments before `xcodebuild` starts. An unknown profile, a missing profile value, or `self-signed`/`developer-id` without a non-blank `DEVPILOT_SIGN_IDENTITY` exits 64 before any build step. The identity (a codesign certificate name or SHA-1 hash) is passed only to `codesign --sign`: the scripts never create, import or read certificates or keychains and never print the identity. `codesign` itself may still prompt for keychain access.
- `self-signed` means certificate-signed and not Developer ID Application. A self-created certificate reports `TeamIdentifier=not set`; an Apple Development certificate reports its team. Both are accepted. A Developer ID Application signature is rejected under `self-signed` so provenance cannot understate it.
- The signature decision is the pure `signature_problems(display, profile)` in `package-release.py`, fed the stderr of `codesign --display --verbose=4`. Keys are the text before the first `=`; `Signature size=` is not `Signature=`. Values are trimmed before validation: a blank `TeamIdentifier` never passes, `developer-id` rejects `not set` in any casing, and `self-signed` accepts a non-blank identifier or `not set`. The returned problems never contain certificate names.
- `test_package_release_signing.py` covers the accept/reject matrix (each profile accepts only its own signature class), the `verify_bundle` wiring with faked commands, the provenance record and the `build-app.sh` argument checks. Run `python3 -m unittest apps/mac-devpilot/scripts/test_package_release_signing.py -v`. These tests must not call `codesign`, read a keychain or start a build.
- `--display` text classifies a signature; it does not evaluate certificate trust, and a certificate can carry a misleading name. `codesign --verify --deep --strict` remains mandatory, and a `developer-id` record is not evidence of notarization or Gatekeeper acceptance. `package-release.py` never notarizes and keeps writing `"notarized": false`.
- `release-provenance.json` records `"signingProfile"` (`adhoc`, `self-signed` or `developer-id`) beside the human-readable `"signing"` label, which stays `ad-hoc` for the default profile.
- `build-app.sh` signs without entitlements, including no Debug `get-task-allow`. Hardened Runtime therefore also restricts debugging, library loading and Apple Events in `self-signed` and `developer-id` bundles; debug from the Xcode build instead.
- EXP-01 (real Keychain prompt measurement across two rebuilds, ad-hoc versus self-signed) is NOT_RUN pending an interactive GUI session. Until it runs, a stable designated requirement and fewer Keychain prompts are unverified and no prompt count may be claimed.

## Validation and publication

Verify both App/Runner contain arm64+x86_64, strict signatures that match the requested signing profile (including the mounted DMG copy), AppIcon/CFBundleIcon* bundle metadata, bundle/helper refusal, read-only DMG mounted payload hashes and checksums. Never launch the service-capable user App for packaging. Reject existing nonempty output. Detach owned mounts before cleanup; failed detach preserves stage.

Workflow uses read-only build permission, independent publication with contents:write, verifies remote tag commit and drafts/uploads/verifies before publishing. `latest=false` keeps ToolDock Latest unchanged. Never interpolate untrusted dispatch input directly into shell source; use env plus strict tag validation.

If GitHub rejects hosted jobs because billing/quota prevents starting any step, record the actual annotation and report CI unavailable. Authorized local fallback runs the same tests/build/package on the exact tag, labels source as local in release notes, uploads and downloads assets to verify checksum, then publishes. Do not alter billing or register a self-hosted runner without separate authorization. This fallback does not turn hosted CI failure into PASS.
