# MacDevPilot Open-Source Desktop Pet Market — Cross-Family Read-Only Audit (Pattern 05)

**Audit target:** commit `32c868c6ae3fff666390bf002d594d2b58e1ccea` (`git diff main..HEAD`), read-only review.

**Prior design audit used:** `pet-market-red-audit.md` (Pattern 11). The implementation addresses the prior design areas with URL allowlists and redirect validation, Codex image preflight/transcoding, descriptor-relative staging, built-in ID rejection, read-only Codex scanning, lazy market networking, 0-TCC scanning, normalized geometry/filter selection, pagination, bounded thumbnail work, and metadata sanitization.

## Verification evidence

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`: **PASS**, Swift Testing reported 17 tests in 2 suites with 0 failures.
- `python3 apps/mac-devpilot/scripts/verify-pet-companion.py`: **PASS**, 12 assertions; static zero-TCC scan reported no violations.
- `python3 apps/mac-devpilot/scripts/verify-pet-market.py`: **PASS**, 6 assertions; thumbnail peak concurrency 4; clean shutdown assertion passed.
- `git diff --check main..HEAD`: **PASS**.

## Contract review

- **PET-MKT-C1:** HTTPS, userinfo, local/IP-literal rejection, source host allowlists, two-hop redirect validation, and public direct-peer checks are present. The peer-metrics gate has a fail-open empty-metrics path (finding below).
- **PET-MKT-C2:** Codex adapter preflights byte count, frame count, dimensions, pixel count, bit depth, and decoded-byte budget before ImageIO decode; spritesheet and preview paths use it. `PetSpriteLayer` also checks size, frame count, and dimensions before decode.
- **PET-MKT-C3:** Staging is descriptor-relative, uses `renameatx_np`, rejects built-in IDs, supports explicit replacement, and verifies the committed inode/owner. Replacement identity is not fully bound through the commit (finding below).
- **PET-MKT-H1:** `~/.codex/pets` is opened read-only with `O_NOFOLLOW`; entries and files use descriptor-relative opens/stat checks, hardlinks and symlinks are rejected, and imports write only to the MacDevPilot destination.
- **PET-MKT-H2/H3/H4:** Market creation and the default Installed tab are zero-request; explicit Market actions start cancellable work; the static 0-TCC gate passes; AppKit state is main-actor isolated and package compilation is warning-clean under Swift 6.
- **PET-MKT-V1/V2:** 48×52 packs normalize to the tested geometry, larger cells select `.linear`, classic cells select `.nearest`, and the edgePeek superset invariant passes across scales/corners.
- **PET-MKT-V3/V4/V5:** Filtering precedes 24-item pagination; thumbnail work is deduplicated and capped at four concurrent tasks with generation cancellation; labels, author, license, source URLs, and digests are sanitized/bound for installed content.

## Findings

The transport verifier snapshots `recordedFailure` and `collectedMetrics`, then only iterates direct metrics. If `collectedMetrics` is empty, `verifyCollectedPeerMetrics()` returns successfully, allowing a request with no collected transaction metrics to be accepted. The explicit fail-closed contract requires an empty metrics collection to fail.

Replacement validation accepts `allowReplace == true` without requiring `expectedExistingDigest`, and the expected digest/inode is checked before staging but the destination is not revalidated immediately before `RENAME_SWAP`. The market and UI call sites pass `allowReplace: true` with no expected digest, so a changed destination can be replaced after the earlier check.

Verdict: REVISE

[
  {
    "id": "PET-MKT-C1-EMPTY-PEER-METRICS",
    "severity": "High",
    "file": "apps/mac-devpilot/Apps/MacDevPilot/PetMarketController.swift:194-208",
    "summary": "verifyCollectedPeerMetrics returns success when collectedMetrics is empty, so a request with no transaction metrics can pass the peer-verification gate.",
    "fix": "Fail closed when the snapshot metrics array is empty before iterating it; add a regression test that exercises the empty-collection case and preserves the proxy/direct policy."
  },
  {
    "id": "PET-MKT-C3-REPLACE-IDENTITY-TOCTOU",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPackImporter.swift:281-369",
    "summary": "Replacement allows allowReplace without an expected old digest and does not compare the previously checked destination identity immediately before renameatx_np(RENAME_SWAP); callers pass allowReplace true with no digest.",
    "fix": "Require an expected existing digest for every replacement, retain and recheck the old destination inode/owner immediately before the swap, and reject the operation if either digest or identity changed."
  }
]

## Round 2 — commit `06c8c56f34c533437b5d2c9cbda985ee2b518f16`

Round 2 re-verification covered the fixes for both Round 1 High findings and reran the requested focused checks.

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`: **PASS**, 17 tests in 2 suites, 0 failures.
- `python3 apps/mac-devpilot/scripts/verify-pet-companion.py`: **PASS**, 12 assertions, including the static zero-TCC gate.
- `python3 apps/mac-devpilot/scripts/verify-pet-market.py`: **PASS**, 7 assertions, including `peerMetricsFailsClosedOnEmptyNilAndPrivateDirect`; thumbnail peak concurrency was 4 and shutdown passed.
- Live source check: `https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets.json` returned valid JSON with 388 entries.
- `git diff --check 32c868c..HEAD`: **PASS**.

`PET-MKT-C1-EMPTY-PEER-METRICS` is fixed: `verifyPeerMetrics` rejects an empty metrics array, nil direct peer, and private direct peer; the fetcher awaits `didFinishCollecting` with a bounded timeout before verification. `PET-MKT-C3-REPLACE-IDENTITY-TOCTOU` is fixed at the replacement boundary: a non-empty expected digest is mandatory, the existing `sprites.png` digest and `st_dev`/`st_ino`/`st_uid` are checked through the open descriptor, identity is rechecked immediately before `RENAME_SWAP`, and the swapped-out inode is verified with rollback on mismatch. The package tests also assert nil-digest rejection, and all replacement callers now pass the installed digest.

One residual descriptor-boundary issue remains. After the committed destination FD is checked, the importer calls the path-based `PetPackValidator.validate(directory: destinationURL, ...)`; a same-UID actor could replace that path after the FD check and cause validation and the returned `PetPack.directoryURL` to refer to a different tree. The commit therefore fixes the replacement decision race but does not yet satisfy the strict “verify the committed tree again from descriptors” contract.

Verdict: REVISE

[
  {
    "id": "PET-MKT-C3-POSTCOMMIT-PATH-TOCTOU",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPackImporter.swift:422-437",
    "summary": "After descriptor-relative inode verification, post-commit validation reopens the destination through destinationURL by path, so a same-UID rename race can make validation and the returned directoryURL refer to another tree.",
    "fix": "Perform post-commit manifest/image validation through the already verified destination descriptor (or add a descriptor-relative validator) and construct the returned pack from that descriptor; do not rely on a path-based validation after the inode check."
  }
]

## Post-Round-2 Resolution (Coordinator)

- `PET-MKT-C3-POSTCOMMIT-PATH-TOCTOU` (Med) resolved in `PetPackImporter.swift`: replaced the post-commit path-based `PetPackValidator.validate(directory: destinationURL, ...)` call with `validateCommittedDescriptor(_:directoryURL:expectedSpritesPNG:hasPreview:)`, which enumerates entries via `fdopendir(dup(committedFD))` and validates `pet.json`, `sprites.png` (exact byte match + PNG structure/geometry), and optional `preview.png` directly through the already verified `committedFD` (`openat(..., O_RDONLY | O_NOFOLLOW)`) before returning `PetPack`.
- Re-verified: `DevPilotPetKit` 17/17 tests PASS (`-warnings-as-errors`), `verify-pet-companion.py` 12/12 PASS, `verify-pet-market.py` 7/7 PASS.
