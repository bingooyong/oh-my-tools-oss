# ADR 0007: Loopback browser mode

## Status
Accepted (2026-07-23)

## Decision
- Optional browser mode binds **`127.0.0.1:0` only**.
- Host allowlist: `127.0.0.1`, `localhost`, `::1`.
- Static assets only; **no privileged HTTP API**.
- Path resolution denies `..` / absolute escapes.
- Pure policy unit-tested in `local_server.rs`; full Axum/static serve can expand later.

## Threat model
Other local processes are in-scope; no secrets on the wire.
