# ADR 0006: Worker-first plugin runtime

## Status
Accepted (2026-07-23)

## Decision
1. Plugin manifest schema v1 (`tool.manifest.json`) validated in TS (`@tooldock/plugin-sdk`) and Rust (`plugin_install`).
2. Default third-party runtime is **Worker** — no DOM/Tauri/FS/net unless permission-gated.
3. Install path validation is **Rust-side**: package size, entry path traversal, no absolute paths, manifest schema.
4. Native binary dynamic load remains **out of scope**.
5. Proof migration: `plugins/examples/base64-worker`.

## Consequences
- Host core does not need recompile for Worker plugins once installer lands.
- Iframe is phase 5 with stricter sandbox + session-bound postMessage.
