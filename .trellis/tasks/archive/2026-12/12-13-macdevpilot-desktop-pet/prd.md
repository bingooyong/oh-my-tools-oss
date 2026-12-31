# MacDevPilot Standalone Desktop Pet Companion (`DevPilotPetKit`)

Source plan: `docs/mac-devpilot/DESKTOP-PET-COMPANION-PLAN.md` (v1.1, autonomous sign-off 2026-12-13).
Baseline: `main @ 1e0286b`.

## Autonomous Decisions (First Principles + JEV)
- **Standalone reusable module**: Ship `apps/mac-devpilot/Packages/DevPilotPetKit/` (`DevPilotPetCore` + `DevPilotPetUI`, zero dependency on `DevPilotCore` or `MacDevPilot`) so any macOS app or AI agent ecosystem can embed or integrate it cleanly.
- **Built-in original art (4 packs)**: `devpilot.pip.aloha` (chunky outlined 2.5D coral-amber voxel mascot Pip in tropical shirt), `devpilot.pip.hoodie`, `devpilot.pip.astro`, and `devpilot.nyan.bit` (minimalist 8-bit pixel cat), bundled via `Bundle.module`. Zero copied third-party sprites/trademarks.
- **Open-format extensibility**: Support `PetPack` v1 (`pet.json` + PNG spritesheet compatible with `8×9`, `8×11`, `16×16`, `32×32` grids) with safe custom `.petpack` importer (PNG chunk-stripping, `<= 2 MiB`, `<= 512×512`, `<= 256` cells, zero symlinks/hardlinks/traversal/scripts, pixel-only — never overrides speech or behavior).
- **Multi-agent integration (respecting `Q-11`)**:
  - Tier 0: MacDevPilot Services, Ports, Clipboard Secret Guard (rule ID only), Smart Break (warning/active/fullscreen/lock/sleep).
  - Tier 1a: Orca presence + click-to-activate (`NSWorkspace`, 0 TCC, 0 subprocesses).
  - Tier 1b: Read-only `radar.v1.json` `DispatchSource` watcher (`0700/0600`, `<= 64 KiB`, schema-validated) + standalone zero-dep CLI emitter `apps/mac-devpilot/scripts/devpilot-pet-emit.py` and `apps/mac-devpilot/docs/PETS.md`. Zero silent edits to `~/.claude`/`~/.codex`/`~/.hermes`.
- **Default visibility**: Code default `enabled = false` (zero windows/timers/observers when disabled), with one-click toggle & live preview in both Menu Bar and Settings → 桌宠.
- **Hard security & power invariants**: 0 TCC permissions, 0 polling timers, 0 fps static frame in `idle`/`sleeping`, 100% compile-time speech templates (zero free-text / zero secret leakage), click navigates only (never executes destructive actions).

## Acceptance
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors` passes.
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` passes.
- `verify-pet-companion.py`, `verify-clipboard-sampler.py`, `verify-settings-window.py`, `test_package_release_signing.py`, `test_devpilot_pet_emit.py`, and 0-TCC static gate pass.
- Cross-family read-only audit has 0 open High findings.
- Universal Release built, packaged, verified with `smoke.py` + `SHA256SUMS`, atomically installed to `/Applications/MacDevPilot.app` (with rollback backup), and launched cleanly.
- Trellis spec (`.trellis/spec/mac-devpilot/native/desktop-pet.md`), `HANDOFF.md`, and session journal updated, merged to `main`, and pushed to `origin`.
