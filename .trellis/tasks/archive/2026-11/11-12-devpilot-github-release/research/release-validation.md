# Release validation

Source/tag: `443fd12894fcea073e2ac4c8c0f536d2139f4448`, `mac-devpilot-v0.1.0`. Feature commit `3d06e6c`; release infrastructure commit `443fd12`. Main fast-forwarded and pushed. Product/source commit remained clean through build and tag-guarded package.

Local exact-tag Core first run: one 60s legacy Dashboard concurrency timeout. Both targeted parameter cases then passed unchanged, and full rerun passed 462 tests / 44 suites. No timeout changes or skipped tests. Separate read-only review found no concrete product deadlock; scheduling sensitivity is plausible but root cause unproven. Preserve all evidence, not 'fixed'.

Local exact-tag universal Release build, strict App/Runner ad-hoc signatures, helper refusal, explicit six-entry DMG payload, read-only mount and hashes: PASS. Public release includes seven allowlisted assets, no private state.

Hosted Actions runs 43165362827 (Release),43165363040 (native),43165363067 (web/rust CI) all rejected before any step started with billing/spending-limit annotation. Account settings unchanged; no self-hosted runner or CI green claim. Release notes explicitly explain local fallback.

Download verification and final publication evidence are recorded in `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.0/verification.json` (PASS). Seven downloaded assets and GitHub server-side digests match; release published 2026-11-12T06:36:09Z, repository private, ToolDock Latest unchanged.
