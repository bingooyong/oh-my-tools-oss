# TD-4-VERIFY (2026-07-23T07:59:50.147Z)

## Pass
| Item | Evidence |
| --- | --- |
| Loopback bind only | `local_server` unit tests |
| Path traversal deny | unit + live HTTP test |
| Host allowlist | unit + live HTTP 403 |
| Static serve on 127.0.0.1:0 | `serves_index_on_loopback` ok |
| No /api privileged surface | 404 for /api |
| Tray browser menu | enabled; debug opens dev URL |

## Residual
| Item | Note |
| --- | --- |
| Production tray: start server on packaged `web/dist` + copy URL + stop | partial |
| Security headers beyond nosniff | soft |

Residual: `.omx/ultragoal/residuals/TD-4-TRAY-LIFECYCLE.md`
