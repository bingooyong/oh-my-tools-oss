# Pre-publication source and CI review

Reviewed 2026-11-12 by the independent Trellis check lane. Scope: prior Ports/icon/service-catalog source and evidence waiting for commit, source correspondence, private-data/package boundaries and clean-runner prerequisites. This is not a new full runtime/security review. No product files, git state or services were changed; only this report was written.

## Findings

### CI dependency provisioning must be explicit

`DshLifecycleIntegrationTests.swift:88` and `PortsServiceStopIntegrationTests.swift:189` use `#require(IntegrationTools.find())`; missing tools fail tests rather than skipping. `IntegrationTools.find()` requires tmux and node. `ToolLocator.swift:19` searches `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`, so a Node version available only through a runner tool-cache PATH is insufficient.

The existing `.github/workflows/mac-devpilot.yml` records tool versions with `doctor.sh` but does not install or assert tmux/node before `verify.sh unit`; doctor treats those tools as optional. Recommendation: provision/check both tools at the controlled paths before Core tests in native CI and the new release workflow. Do not rely on an unpinned runner image's incidental inventory. This is a concrete prerequisite gap, not evidence that every macos-15 image currently lacks the tools. Left for the root/release lane because workflow editing is outside this review's ownership.

### No publication-content blocker found in the prior candidate set

- Enumerated 385 individual modified/untracked files at audit start. All were within `apps/mac-devpilot`, `docs/mac-devpilot`, `.trellis`, or `HANDOFF.md`; later new release-lane files also remain within scope. This count is distinct from Git's directory-collapsed status count.
- No candidate larger than 5 MiB, symlink, Mach-O/ZIP signature, `build/`, `.build/`, `ManagedServices/`, rollback, raw `config.yaml`, trust record or preferences snapshot was found. `.gitignore` excludes build/SwiftPM artifacts, credentials, logs and local rollback staging.
- All **129** entries in `apps/mac-devpilot/docs/evidence/ServiceCatalog/source-hashes.json` exactly matched current source/document bytes. The prior validated product source has not drifted.
- Bounded candidate-text patterns for private-key headers, GitHub/API token forms, JWTs and credential query URLs found no real credential. The sole query-URL match is explicitly synthetic fixture data in `ProcessArgumentPrivacyTests.swift:19`, using `example.test` and `SYNTHETIC_*`; it was inspected and retained. No matched values were copied into this report.
- Recorded absolute local paths, process IDs, checksums and build commands are diagnostics; no backing user configuration/ownership/log bytes were included. The icon context image is a cropped menu-bar strip showing icons only. Native UI evidence is labelled synthetic.
- The second `.pbxproj` candidate is an intentional icon-task baseline snapshot, not an accidental duplicate application project.

## Portability inspection

- Package manifest requests Swift tools 6.0/macOS14; Xcode project explicitly uses Swift6 strict concurrency and macOS14. Existing `macos-15` runner must supply an Xcode Swift6 toolchain; actual workflow compilation is the final evidence.
- Added App files and the icon asset catalog are referenced in the Xcode Sources/Resources phases. Core SwiftPM discovery includes the new source/test files; Yams is pinned by revision in manifest/resolved metadata.
- ProcessFixture executable is an explicit test dependency and is found beside the loaded XCTest bundle before the local fallback path. No product path is compiled to the developer home. Real integration resources use random private tmux sockets/dynamic ports/owned fixtures; no production dsh/Colima/3080 action was discovered in test entry points.
- Inspected newer native UI/proc APIs have macOS14-compatible use; no concrete missing SDK guard was identified. This source inspection is not Intel/macOS14 runtime validation.

## Verification performed

- `git diff --check`: PASS.
- `ruff check` and `ruff format --check` on existing verify-managed-runtime.py, verify-ports-ui.py, verify-ports-lsof.py and verify-settings-window.py: PASS.
- `shellcheck` on build-app.sh, verify.sh and doctor.sh: PASS.
- Recursive `xcrun swift-format lint --strict` over App, Core sources/tests and native harnesses: PASS.
- Production source-hash comparison: 129/129 PASS.
- No Swift build/type-check or test run was executed by this lane, as requested. Root owns serial builds, workflow tests and final release verification. New release script/workflow require their own review after the implementation lane finishes.
