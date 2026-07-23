# ADR 0005: Tool registry as single source of truth

## Status
Accepted (2026-07-23)

## Context
First-usable ToolDock must prevent dual registration: menus, routes, search, favorites, and recent must not drift from a hand-maintained list for the five MVP tools.

## Decision
1. Introduce `ToolDefinition` + `createToolRegistry()` under `apps/web/src/tools/registry/`.
2. Adapter maps IT-Tools `defineTool` meta → `ToolDefinition` (strangler).
3. MVP tools freeze routes:
   - `/uuid-generator`
   - `/base64-string-converter`
   - `/json-prettify`
   - `/url-encoder`
   - `/date-converter`
4. Anti-drift hard gate (P2-T15): Vitest fails if any MVP id is missing, duplicated, or route-mismatched.
5. Favorites/recent store **path ids only** — never tool input payloads.

## Consequences
- New tools still register via IT-Tools `defineTool` + category list; registry derives indexes.
- Later Worker plugins append `ToolDefinition` entries without forking nav wiring.
- Non-MVP tools remain adapter-backed without full normalize residual.
