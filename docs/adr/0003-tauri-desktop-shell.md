# ADR 0003: Tauri 2 desktop shell placement

## Status

Accepted (2026-07-23)

## Decision

Use `apps/desktop/src-tauri` (`@tooldock/desktop`) loading `apps/web` via Vite dev URL / dist. Minimal capabilities. Tray/hotkey deferred to phase 1.
