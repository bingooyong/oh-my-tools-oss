# DevPilotPetKit Cross-Family Read-Only Audit (Codex)

Verdict: **REVISE**

```json
[
  {
    "id": "PET-001",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPackValidator.swift:219-263,332-336",
    "issue": "The PNG validator accepts structurally invalid PNG payloads and preserves unknown critical chunks.",
    "evidence": "[measured] PetPackValidator.inspectPNG accepted a synthetic signature + IHDR + unknown critical ABCD + IEND file with no IDAT and zero CRCs; it also accepted deliberately incorrect IHDR/IEND CRCs. The code bounds chunk lengths and checks names, but never verifies CRCs, requires IDAT, or rejects unknown critical chunks; retainsChunk keeps every chunk whose first byte is uppercase.",
    "fix": "Validate PNG CRC-32 for every chunk, require a valid IHDR/IDAT/IEND sequence, reject unknown critical chunks, and keep the existing dimension/grid checks before import."
  },
  {
    "id": "PET-002",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPackValidator.swift:63-111,154-190; PetPackImporter.swift:39-79",
    "issue": "Pack validation is TOCTOU-prone: metadata is checked by path and file bytes are read later by path, including during the import/install transaction.",
    "evidence": "[exact code path] validatePayload lstat/resolves each entry, then calls Data(contentsOf:) on manifest, sprites, preview, and license URLs. importPack validates the source, writes a staging directory, and later replaces the destination after separate path checks. A same-UID concurrent replacement can change the bytes or path target between these operations.",
    "fix": "Open the pack directory and files with descriptor-relative, no-follow operations; fstat the opened descriptors for UID/link/size and read from those descriptors. Use a held destination directory descriptor and revalidate the destination inode immediately before the atomic rename, while documenting the residual same-UID race."
  },
  {
    "id": "PET-003",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetRadarSnapshot.swift:85-95; apps/mac-devpilot/scripts/devpilot-pet-emit.py:90-117,223-255",
    "issue": "Radar snapshot validation and emission perform path checks followed by path-based I/O, leaving symlink/UID/parent TOCTOU windows and allowing an unsafe explicit --path parent.",
    "evidence": "[exact code path] loadValidated lstat-checks fileURL and then reads Data(contentsOf: fileURL). The emitter checks parent.is_symlink()/target.is_symlink() and then calls os.replace(temporary, target); ensure_parent does not verify parent ownership or mode. A same-UID path-component swap after the check can redirect the read or publish location.",
    "fix": "Use descriptor-relative openat-style operations with O_NOFOLLOW, fstat the opened file and parent directory, require the expected UID and private mode for the default tree, and rename through the held parent descriptor. Restrict or explicitly gate arbitrary --path overrides."
  },
  {
    "id": "PET-004",
    "severity": "Med",
    "file": "apps/mac-devpilot/scripts/devpilot-pet-emit.py:155-193,311-325",
    "issue": "The emitter ignores each existing snapshot's ttlSeconds and uses the caller's new --ttl when retaining agents, so expired agents can be resurrected indefinitely.",
    "evidence": "[measured] A snapshot with ttlSeconds=1 and updatedAtUnix ten seconds old retained its old agent after a second emit with the default ttl=120; the resulting file contained both old and new agents. load_agents compares age only with its ttl argument and never reads payload['ttlSeconds'].",
    "fix": "Parse and clamp the stored ttlSeconds, reject non-finite timestamps, and drop each existing entry when now - updatedAtUnix exceeds that stored TTL (with an explicit future-skew bound) before merging the new agent."
  },
  {
    "id": "PET-005",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetReducer.swift:20-23,102-104",
    "issue": "The reducer keeps a transient mute toggle sticky across later signals even when preferences.muted is false, so state and persisted preference can diverge.",
    "evidence": "[measured] With PetPreferences(muted:false), reducing .userInteraction(.toggleMute) produced isMuted=true; a subsequent tick with the same false preference still produced isMuted=true. A second toggle can clear it, but any intervening non-toggle signal preserves the transient mute because of preferences.muted || state.isMuted. The coordinator currently masks this by writing preferences on its menu callback; direct reducer callers and any future caller that only changes preferences can observe the mismatch.",
    "fix": "Make the preference the single source of truth (set next.isMuted = preferences.muted) and persist mute changes before reducing, or model mute as an explicit preference update rather than a transient reducer toggle."
  },
  {
    "id": "PET-006",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetUI/PetStageCoordinator.swift:298-317,320-324",
    "issue": "A cancelled animation task can clear the bookkeeping for a newer task started before the cancelled task resumes.",
    "evidence": "[exact code path] stopAnimation cancels and nils animationTask; a new startAnimation can then assign a replacement task. The old task always executes self?.animationTask = nil and isAnimationTaskRunning = false after its cancellation path, so a rapid hide/show or phase transition can leave the new animation running without its handle/flag.",
    "fix": "Associate each task with a generation/token and clear state only when the completing task still owns that token; await cancellation or serialize stop/start before creating a replacement."
  },
  {
    "id": "PET-007",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetUI/PetStageCoordinator.swift:367-439",
    "issue": "PetPreviewNSView cancels animation only on reconfiguration/deinit; removing the view from its window does not stop a retained preview task.",
    "evidence": "[exact code path] updateAnimation creates a Task whenever animated, and the class has no viewDidMoveToWindow/willMove hook or equivalent removal check. SwiftUI/AppKit can retain an NSViewRepresentable view after it leaves a window, allowing the frame-stepping task to continue consuming CPU.",
    "fix": "Stop the task when window becomes nil or the view is removed, restart only when attached and visible, and clear the task handle under the same MainActor isolation."
  },
  {
    "id": "PET-008",
    "severity": "Low",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetBubbleCatalog.swift:169-213",
    "issue": "Display-label sanitization handles ESC-[ CSI but leaves OSC/DCS-style escape payloads as visible text and does not remove several zero-width format characters.",
    "evidence": "[exact code path] stripANSISequences only enters a sequence mode for ESC followed by '['; ESC followed by ']' or other string-control introducers is reduced to a bare ESC while its payload remains. sanitizeDisplayLabel removes BiDi controls but not zero-width format characters such as U+200B/U+2060/U+FEFF.",
    "fix": "Use a complete ANSI/string-control state machine (including OSC/DCS/PM/APC terminated by BEL or ST), remove the remaining zero-width/invisible format controls, and add adversarial label tests."
  },
  {
    "id": "PET-009",
    "severity": "Low",
    "file": "apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetRadarSnapshot.swift:40-64,96-113; apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetReducer.swift:67-80,166-173",
    "issue": "Decoded radar totals are not bounded against agent-derived totals, so an input file can fabricate approval/error/success counts and celebrations.",
    "evidence": "[exact code path] synthesized Codable decoding bypasses PetRadarTotals' clamping initializer; decodeValidated checks only schema, agent count, IDs, and freshness. PetReducer trusts snapshot.totals for priority, badges, and celebration keys, while devpilot-pet-emit.py permits independent aggregate overrides.",
    "fix": "Reject negative or oversized totals and require totals to equal recomputed agent counts, or version the schema with an explicit, separately authenticated aggregate mode."
  }
]
```

Summary: Swift 6 package tests passed (10 tests) and the forbidden TCC API scan found no matches.
Summary: The highest-risk gaps are malformed PNG acceptance, path-based TOCTOU checks, stale-agent resurrection, and the reducer mute latch.
Summary: Fix those Med findings and add adversarial lifecycle/PNG/radar tests before approval; no source files were modified in this audit.

## Round 2

Verdict: **APPROVE**

```json
[]
```

Summary: Re-verified PET-001..009 in `46baf87`, including PNG CRC/IDAT/critical-chunk checks, descriptor-backed reads, stored TTL expiry, mute preference authority, animation lifecycle guards, ANSI/zero-width stripping, and bounded radar totals.
Summary: Audited Lane C from `8010eb2`; found no TCC API use, no secret-byte forwarding, no new camera discovery or pet polling timer, no destructive pet-click action, no `DevPilotPetKit` linkage in `DevPilotRunner`, and correct synchronous cleanup and transient pasteboard marking.
Summary: `test_devpilot_pet_emit.py` passed 27 tests, `swift test` passed 11 tests, the native companion verifier passed 11 assertions, and an explicit arm64 `xcodebuild` passed; no source files were modified.
