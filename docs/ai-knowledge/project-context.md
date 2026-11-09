# Project Context

## Web Runtime

- Vue 3 and Vite application: `apps/web`.
- Tool registrations: `apps/web/src/tools/index.ts`.
- Recommended local development endpoint: `http://127.0.0.1:5174/`.
- Machine-wide managed dev server (2026-08-13): `bingoo services start tooldock-web` → `http://localhost:51174/`（端口避开 5174；必须直接调 `node_modules/.bin/vite`，`--host localhost` 绑 IPv6，健康检查用 `localhost` 而非 `127.0.0.1`）。
- Component tests require jsdom.

## 2FA Architecture

- Route: `/2fa`.
- Existing single-account route `/otp-generator` is separate and must remain available.
- TOTP generation reuses `otp-code-generator-and-validator/otp.service.ts`.
- Input parsing, Google migration parsing, image validation, QR decoding, storage, and UI are separate modules under `apps/web/src/tools/2fa/`.
- Persistence is versioned plaintext `localStorage` under `tooldock.2fa.accounts.v1`.
- QR decoding uses `@nuintun/qrcode`; image pixels stay in browser memory.

## Converter Architecture

- Route: `/cpa-sub2api-converter`.
- `converter.core.ts` is a browser-local port with `@ts-nocheck`; typed boundaries live in `cpa-sub2api-converter.service.ts`.
- Parsing supports whole JSON, arrays, NDJSON, consecutive JSON sequences embedded in prose, files, individual sub2api accounts, and full account bundles.
- Existing sub2api account objects are preserved instead of being reinterpreted as CPA providers.

## Runtime State

- No OMX mode was active at the 2026-08-07 handoff.
- The repository has an intentionally dirty worktree containing the completed feature and unrelated retained edits.
- Managed service `tooldock-web` registered in `~/.config/bingoo/services/tooldock-web.conf`; logs at `apps/web/_runtime/tooldock-web.log`.

## Related Machine-Wide Tooling

- `bingoo` (`~/.local/bin/bingoo`): brew-services-style manager for local background services. Config `~/.config/bingoo/services/*.conf`; docs `~/.config/bingoo/README.md`; agent skill `~/.config/opencode/skills/bingoo-services/SKILL.md`.
- Host memory gotcha (2026-08-13): `AI_API_Atlas/.claude/hooks/check-java-compile.sh` spawns a synchronous `mvn compile` per Java edit and can pile up dozens of stuck processes under concurrent edits, exhausting swap. If the machine slows down, check `ps -eo pid,command | grep -E "plexus|check-java"` and kill residuals (keep `ai-service` on 8083 and `Customer360Application` on 28080).
