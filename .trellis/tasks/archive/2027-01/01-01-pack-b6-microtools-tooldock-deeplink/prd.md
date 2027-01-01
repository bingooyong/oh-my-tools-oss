# B6: Micro-Tools & ToolDock Deep-Link (/tool)

Parent: [01-01-pack-b-dev-essentials](../01-01-pack-b-dev-essentials/prd.md).
- `DevMicroToolsEngine.swift`: `cron`, `chmod`, `unit` (no stale FX), `tz` wired into `BuiltInToolsEngine.evaluate` (leaving `emptyStateCatalog()` untouched).
- `BundledToolboxCatalog.swift`: curated verified slugs from `apps/web/src/tools/` + strict slug validation; `BundledToolbox.open(toolSlug:)`; `/tool` command + `regex`/`diff` deep-link hints.
