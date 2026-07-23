# TD-5-VERIFY (2026-07-23T07:59:50.147Z)

## Pass
| Item | Evidence |
| --- | --- |
| Iframe protocol v1 | `apps/web/src/plugins/iframe/protocol.ts` + 3 tests |
| Session binding / type whitelist | protocol tests |
| Sandbox default | `IFRAME_SANDBOX = allow-scripts` (no same-origin) |
| Example | `plugins/examples/markdown-preview` |

## Residual
| Item | Note |
| --- | --- |
| Vue host iframe mount + permission grant UI | soft |
| Integrity hash checks on install | soft |

Residual: `.omx/ultragoal/residuals/TD-5-HOST-UI.md`
