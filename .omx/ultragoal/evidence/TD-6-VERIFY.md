# TD-6-VERIFY (2026-07-23T07:59:50.147Z)

## Pass
| Item | Evidence |
| --- | --- |
| CI PR gates | `.github/workflows/ci.yml` web vitest + plugin-sdk + cargo test |
| Release workflow skeleton | `.github/workflows/release.yml` macOS tauri build + checksums |
| Updater soft-fail | `updater.rs` unit tests |
| Signing docs | `docs/05-release/code-signing.md`, `notarization.md`, `updater.md` |

## Residual (expected soft)
| Item | Note |
| --- | --- |
| Apple signing/notarization secrets | not in repo — unsigned path success per plan |
| Live GH Actions run on remote | local files only until push |
| Universal binary preference | single arch CI runner ok |

Residual: `.omx/ultragoal/residuals/TD-6-SIGNING.md`
