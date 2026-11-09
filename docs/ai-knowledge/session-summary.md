# Session Summary

## 2026-08-13

- Registered the ToolDock dev server as a machine-wide managed service `tooldock-web` via `bingoo services` (brew-services style). Port **51174** (not 5174, to avoid conflicts), health URL `http://localhost:51174/`.
- Service runs the vite binary directly (`apps/web/node_modules/.bin/vite --port 51174 --strictPort --host localhost`); `pnpm --filter it-tools exec vite` fails under no-TTY (pnpm deps check aborts), and `--host localhost` binds IPv6 so `127.0.0.1` health probes fail while `localhost` works.
- Diagnosed a machine-wide memory stall: `AI_API_Atlas/.claude/hooks/check-java-compile.sh` fires a synchronous `mvn compile` per Java edit; concurrent triggers piled up 81 stuck maven processes (~3.2GB) and filled swap to 96%. All residuals were cleaned; memory freed to 61% and load dropped 73→3.9 without reboot.
- No source code changes in this repo this session; worktree keeps prior uncommitted 2FA/converter work untouched.

## 2026-08-07

- Implemented the `/2fa` multi-account authenticator with batch parsing, QR and Google Authenticator migration import, local persistence, confirmed plaintext backup, editing, search, deletion, TOTP refresh, responsive UI, localization, unit tests, and Playwright coverage.
- Added `@nuintun/qrcode@5.0.3` for browser-only QR image decoding with bounded resource use.
- Fixed unrelated Vue/TypeScript errors in existing tools and shared UI so `apps/web` typecheck is clean.
- Extended `/cpa-sub2api-converter` to preserve already-valid sub2api account objects and wrap consecutive JSON pasted after arbitrary instruction text. Full `accounts` bundles without `type/version` are also accepted.
- Added converter regressions using synthetic credentials only.

Verified: 53 Vitest files and 237 tests passed with jsdom, typecheck passed, targeted lint passed, Vite production build passed, and `git diff --check` passed.

Not freshly verified: the 2FA Playwright spec and the repository-wide lint command.
