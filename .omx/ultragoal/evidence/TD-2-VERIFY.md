# TD-2-VERIFY evidence — FIRST USABLE (2026-07-23T06:28:12.356Z)

## Composite gate (§5.1)
| Gate | Result |
| --- | --- |
| Phase 2 suite P2-T1…T15 automated | **PASS** (Vitest 43 files / 169 tests) |
| Registry single source (P2-T1) | `createToolRegistry` + derivation helpers |
| Anti-drift hard gate (P2-T15) | `registry.test.ts` fail-closed |
| Search zh/en keywords (P2-T2) | MVP_ZH_KEYWORDS in adapter |
| Favorites/recent path-only (P2-T3/T4/T13) | `recent-tools.ts` + store wiring + Home Recent |
| UUID/Base64/JSON/URL/timestamp edges | dedicated `*.models.test.ts` / `base64.mvp.test.ts` |
| Offline MVP (P2-T10) | `offline-mvp.test.ts` no fetch/XHR/WS |
| Unit suite log | `/tmp/tooldock-vitest-p2c.log` EXIT 0 |

## Manual residual
| Item | Status |
| --- | --- |
| Clipboard UX (P2-T11) | manual — inherits IT-Tools copy buttons |
| Error UX / dark mode (P2-T12/T14) | manual smoke |
| Full desktop GUI first-usable walkthrough | residual with TD-1 manual |

## Artifacts
- Registry: `apps/web/src/tools/registry/`
- ADR: `docs/adr/0005-tool-registry.md`
- Guide: `docs/04-development/create-a-tool.md`
- Overview: `docs/01-architecture/tool-registry.md`
