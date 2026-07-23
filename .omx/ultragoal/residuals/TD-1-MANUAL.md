# Residual — TD-1 manual macOS checklist

## Incomplete
Interactive GUI verification of tray / global hotkey / single-instance / autostart on a real macOS session.

## Why soft residual
Automated gates cover Rust command mapping + keyboard model; OS-level tray/hotkey needs human or UI automation environment.

## Next safe action
1. `pnpm tauri:dev`
2. Execute `docs/04-development/macos-phase1-checklist.md` P1-M1…P1-M10
3. Append results to `.omx/ultragoal/evidence/TD-1-VERIFY.md`
