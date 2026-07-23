# Code signing (macOS)

## Required secrets (optional for CI green)
| Secret | Purpose |
| --- | --- |
| `APPLE_CERTIFICATE` | Base64 Developer ID Application cert (.p12) |
| `APPLE_CERTIFICATE_PASSWORD` | Cert password |
| `APPLE_SIGNING_IDENTITY` | e.g. `Developer ID Application: …` |
| `APPLE_ID` / `APPLE_PASSWORD` / `APPLE_TEAM_ID` | Notarization |
| `TAURI_SIGNING_PRIVATE_KEY` (+ password) | Tauri updater signatures |

## Soft residual policy
If secrets are absent, **unsigned / ad-hoc local and CI builds are success** for phase 6. Do not block phases 0–5.

## Local unsigned build
```bash
pnpm --filter it-tools exec vite build
pnpm tauri:build
```
