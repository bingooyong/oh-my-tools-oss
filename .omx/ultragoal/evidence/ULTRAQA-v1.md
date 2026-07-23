# UltraQA evidence v1

## Hostile scenarios covered by automated tests
| Scenario | Coverage |
| --- | --- |
| Registry dual-write / MVP drift | P2-T15 fail-closed tests |
| Path traversal plugin entry | Rust plugin_install tests |
| Oversized package | MAX_PACKAGE_BYTES test |
| Non-loopback bind | assert_loopback rejects 0.0.0.0 |
| Host header spoof | HTTP 403 on evil.example |
| URL path traversal | resolve + live 400 |
| Worker timeout | PluginWorkerRuntime timeout test |
| Permission deny | permission_denied test |
| Invalid iframe protocol / session spoof | iframe protocol tests |
| Updater misconfig | soft Failed, never panic |

## Residual hostile cases (manual / future)
| Scenario | Status |
| --- | --- |
| Tray double-click races | manual checklist |
| Hotkey OS permission denied | manual |
| Gatekeeper unsigned app | expected without secrets |
| Malicious .toolpack zip bomb | size limit partial; deeper zip bomb residual |

## Verdict
**pass_with_soft_residuals** — automated hostile cases for first-usable + security boundaries green; interactive desktop cases residual.
